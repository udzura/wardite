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
end
