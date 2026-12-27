# frozen_string_literal: true

require_relative "../support/test_helper"
load File.expand_path("../../bin/ci", __dir__)

class LocalCITest < Test::Unit::TestCase
  # Exercise the reporting protocol without GitHub credentials or a compiler.
  class Runner < LocalCI
    attr_accessor :head, :dirty, :version, :during_run, :output
    attr_reader :posts

    def initialize(mode = "full")
      super
      @posts = []
      @head = "a" * 40
      pin = YAML.load_file(".github/workflows/runtime-tests.yml").dig("jobs", "spinel", "env", "SPINEL_REF")
      @version = "unreleased (#{pin[0, 8]})"
      @output = ["12 tests, 34 assertions, 0 failures, 0 errors, 0 pendings, 0 omissions, 0 notifications"]
    end

    def run
      @during_run&.call
      suite("tests")
    end

    def execute(*)
      @output.each { |line| yield line }
    end

    def capture(tool, command, *args)
      case [tool, command]
      when %w[git rev-parse], %w[gh pr] then @head
      when %w[git branch] then "test-branch"
      when %w[git status] then @dirty ? "?? file" : ""
      when %w[spin --version], %w[spinel --version] then @version
      when %w[gh api] then @posts << args
      else raise "Unexpected command #{tool} #{command}"
      end
    end

    def states
      posts.map { |args| args.grep(/^state=/).fetch(0) }
    end
  end

  test "publish only the requested context with the completed test count" do
    {"full" => "local/spinel-e2e", "jit" => "local/spinel-jit"}.each do |mode, context|
      ci = Runner.new(mode)
      ci.output.unshift(ci.output.first.sub("12 tests", "3 tests")) if mode == "jit"
      ci.report
      assert_equal %w[state=pending state=success], ci.states
      assert_include ci.posts.last, "context=#{context}"
      assert_match(/12 tests passed/, ci.posts.last.last)
    end
  end

  test "refuse a dirty checkout or an unverified toolchain before posting" do
    ci = Runner.new
    ci.dirty = true
    assert_raise_message(/Commit or stash/) { ci.report }
    ci.dirty = false
    ci.version = "unreleased (unknown)"
    assert_raise_message(/Expected Spinel/) { ci.report }
    assert_empty ci.posts
  end

  test "a changed HEAD reports an error against the original commit" do
    ci = Runner.new
    original = ci.head
    ci.during_run = -> { ci.head = "b" * 40 }
    assert_raise_message(/Expected HEAD/) { ci.report }
    assert_equal %w[state=pending state=error], ci.states
    assert_include ci.posts.last, "repos/udzura/wardite/statuses/#{original}"
  end

  test "an interrupted job clears pending and propagates the interrupt" do
    ci = Runner.new
    ci.during_run = -> { raise Interrupt }
    assert_raise(Interrupt) { ci.report }
    assert_equal %w[state=pending state=error], ci.states
  end

  test "failed tests and incomplete summaries cannot post success" do
    ci = Runner.new
    ci.during_run = -> { raise LocalCI::Failure, "failed" }
    assert_raise(LocalCI::Failure) { ci.report }
    assert_equal %w[state=pending state=failure], ci.states

    ci = Runner.new("jit")
    ci.output << "13 tests, 34 assertions, 0 failures, 0 errors, 0 pendings, 1 omissions, 0 notifications"
    assert_raise(LocalCI::Failure) { ci.report }
    assert_equal %w[state=pending state=failure], ci.states
  end

  test "parallel reports use the total after the JIT preflight" do
    ci = Runner.new("jit")
    ci.output << "Parallel suite passed: 107 tests, 3590 assertions"
    ci.report
    assert_match(/107 tests passed/, ci.posts.last.last)
    assert_raise_message(/positive/) { LocalCI.new("full", jobs: 0) }
  end

  test "parallel groups run once and keep shared builds in the same process" do
    output, status = run_groups("pass")
    assert_predicate status, :success?, output
    assert_include output, "Parallel suite passed: 4 tests, 4 assertions"
    assert_equal 1, output.lines.grep(/s  vectors$/).size
  end

  test "incomplete groups never report a passing suite" do
    %w[omit fail exit].each do |mode|
      output, status = run_groups(mode)
      assert_not_predicate status, :success?, output
      assert_include output, "Failed or incomplete group"
      assert_not_include output, "Parallel suite passed"
    end
  end

  private

  def run_groups(mode)
    script = <<~'RUBY'
      require "test/unit"
      require "parallel_spinel"
      Test::Unit::AutoRunner.need_auto_run = false

      class Sample < Test::Unit::TestCase
        test("ordinary") { assert_equal Process.pid, Process.getpgrp }

        attribute :spinel_compile, true
        test "compilation" do
          case ENV.fetch("SAMPLE_RESULT")
          when "omit" then omit
          when "fail" then flunk
          when "exit" then exit! 0
          else assert true
          end
        end

        attribute :spinel_group, :vectors, keep: true
        test("a") { assert true }
        test("b") { assert true }
      end
      ParallelSpinel.new(2).run
    RUBY
    Open3.capture2e({"SAMPLE_RESULT" => mode}, RbConfig.ruby, "-Itest/support", "-e", script)
  end
end
