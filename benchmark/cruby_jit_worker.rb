# frozen_string_literal: true

mode = ARGV.shift
unless defined?(RubyVM::YJIT) && defined?(RubyVM::ZJIT) &&
    [RubyVM::YJIT.enabled?, RubyVM::ZJIT.enabled?] == [mode == "yjit", mode == "zjit"]
  abort "Cannot run #{mode} on #{RUBY_DESCRIPTION}. Use CRuby with both YJIT and ZJIT."
end
exit if ARGV.empty? # Check all three modes before starting any measurements.

require "wardite"
require "json"

wasm, export, warmups, expected, *args = ARGV
args.map! { |arg| Integer(arg) }
expected = Integer(expected)
vm = Wardite.new(path: wasm, enable_wasi: false).runtime
vm.prepare_all
Integer(warmups).times do
  abort "#{mode}/#{export}: wrong warmup result" unless vm.call_unboxed(export, args) == expected
end
start = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)
actual = vm.call_unboxed(export, args)
warm_ns = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond) - start
abort "#{mode}/#{export}: #{actual} != #{expected}" unless actual == expected

stats = case mode
when "yjit" then RubyVM::YJIT.runtime_stats
when "zjit" then RubyVM::ZJIT.stats
end
compiled = stats&.fetch(:compiled_iseq_count)
abort "#{mode}/#{export}: no compiled ISeqs" if mode != "plain" && !compiled.to_i.positive?
puts JSON.generate({actual:, warm_ns:, compiled:})
