# frozen_string_literal: true

require "etc"
require "tmpdir"
require "test/unit/collector/descendant"
require "test/unit/ui/console/testrunner"

# Most of the work is in independent Spinel builds. Keep the other tests in
# one suite and let each free slot pick up the next build, even within a class.
class ParallelSpinel
  def initialize(jobs)
    raise ArgumentError, "Expected a positive number of jobs" unless jobs.positive?
    @jobs = jobs
    @cc_jobs = (Etc.nprocessors / jobs).clamp(1, 16)
    @running = {}
  end

  def run
    groups = Hash.new(0)
    total = suite { |key| groups[key] += 1 }.size
    raise "No Spinel tests selected" if total.zero?
    puts "Running #{total} tests with #{@jobs} processes and up to #{@cc_jobs} C jobs per build"
    started = clock
    assertions = 0
    Dir.mktmpdir("wardite-ci") do |dir|
      begin
        groups.each_with_index do |(key, count), index|
          assertions += finish if @running.size == @jobs
          start(key, count, File.join(dir, index.to_s))
        end
        assertions += finish until @running.empty?
      ensure
        # Stop the compilers as well as their Ruby parents after a failure.
        @running.each_key do |pid|
          Process.kill("TERM", -pid)
        rescue Errno::ESRCH
          # The group has already exited.
        end
        @running.each_key { |pid| Process.wait(pid) }
      end
    end
    puts "Finished in #{(clock - started).round(2)} seconds."
    puts "Parallel suite passed: #{total} tests, #{assertions} assertions"
  end

  private

  def clock
    Process.clock_gettime(Process::CLOCK_MONOTONIC)
  end

  # Discover the expected counts before forking. Each child filters the same
  # tests through Test::Unit so class setup and teardown remain in effect.
  def suite
    collector = Test::Unit::Collector::Descendant.new
    collector.filter = lambda do |test|
      attrs = test.attributes
      next false if attrs["spinel_jit"] && !RUBY_PLATFORM.match?(/arm64-darwin/)

      key = attrs["spinel_group"] || (attrs["spinel_compile"] ? test.name : :other)
      yield key
    end
    collector.collect
  end

  def start(key, count, path)
    # Only the child sets its process group. Wait for that before starting
    # another group, so cancellation can always signal the whole tree.
    IO.pipe do |ready, signal|
      pid = Process.fork do
        ready.close
        Process.setpgrp
        signal.close
        $stdout.reopen(path, "w")
        $stderr.reopen($stdout)
        ENV["WARDITE_CI_CC_JOBS"] = @cc_jobs.to_s
        result = Test::Unit::UI::Console::TestRunner.run(suite { |group| key == group })
        exit false unless result.passed? && result.run_count == count &&
          result.omission_count.zero? && result.pending_count.zero?

        File.write("#{path}.assertions", result.assertion_count)
      end
      @running[pid] = [key, path, clock]
      signal.close
      ready.read
    end
  end

  def finish
    pid, status = Process.wait2
    key, path, started = @running.delete(pid)
    unless status.success? && File.exist?("#{path}.assertions")
      warn File.read(path) if File.exist?(path)
      raise "Failed or incomplete group: #{key} (#{status})"
    end
    puts "  #{(clock - started).round(2)}s  #{key}"
    Integer(File.read("#{path}.assertions"))
  end
end
