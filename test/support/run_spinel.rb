# frozen_string_literal: true

# Missing binaries would turn the native suite into omissions or CRuby tests.
abort "Expected an executable WARDITE_SPINEL_BIN" unless File.executable?(ENV.fetch("WARDITE_SPINEL_BIN", ""))

pattern = ARGV.delete("--all") ? "../**/*_test.rb" : "../e2e/spinel*_test.rb"
Dir[File.expand_path(pattern, __dir__)].each { |path| require path }

if ARGV.first == "--jobs"
  Test::Unit::AutoRunner.need_auto_run = false
  require_relative "parallel_spinel"
  $stdout.sync = true
  ParallelSpinel.new(Integer(ARGV.fetch(1))).run
end
