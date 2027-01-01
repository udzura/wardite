# frozen_string_literal: true

# Usage: RUNS=9 WARMUPS=2 ruby benchmark/measure_cruby_jits.rb
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "shellwords"

def capture(*command)
  out, err, status = Open3.capture3(*command)
  abort "#{command.shelljoin} failed: #{out}#{err}" unless status.success?
  [out, err]
end

def check_cli(expected, *command)
  out, err = capture(*command)
  abort "#{command.shelljoin}: expected #{expected}, got #{[out, err].inspect}" unless out.empty? && err == "#{expected}\n"
end

def cli_ms(path)
  result = JSON.parse(File.read(path)).fetch("results").fetch(0)
  # Hyperfine 1.x and 2.x both export wall time in seconds.
  seconds = if result.key?("times")
    result.fetch("times").fetch(0)
  else
    result.fetch("measurements").fetch(0).fetch("time_wall_clock").fetch("value")
  end
  seconds * 1000
end

def median(values)
  sorted = values.sort
  (sorted[(sorted.size - 1) / 2] + sorted[sorted.size / 2]) / 2.0
end

Dir.chdir(File.expand_path("..", __dir__))
runs = Integer(ENV.fetch("RUNS", "9"))
warmups = Integer(ENV.fetch("WARMUPS", "2"))
abort "RUNS must be a positive multiple of 3 and WARMUPS must be positive" unless runs.positive? && runs % 3 == 0 && warmups.positive?

%w[RUBYOPT RUBYLIB RUBY_YJIT_ENABLE RUBY_ZJIT_ENABLE WARDITE_YJIT_ON WARDITE_TRACE WARDITE_MIR_CSE].each { |key| ENV.delete(key) }
ENV["WARDITE_MIR_WORKERS"] = "1"
ENV["WARDITE_MIR_JIT"] = "0"
modes = {"plain" => %w[--disable-yjit --disable-zjit], "yjit" => %w[--yjit], "zjit" => %w[--zjit]}
worker = "benchmark/cruby_jit_worker.rb"
runners = modes.transform_values { |flags| [RbConfig.ruby, *flags, "-Ilib"] }
runners.each { |mode, ruby| capture(*ruby, worker, mode) }
tools = %w[wasm-tools wasmtime hyperfine].to_h { |tool| [tool, capture(tool, "--version").first.strip] }
dir = "build/benchmark/cruby-jits/#{Time.now.strftime('%Y%m%d-%H%M%S')}-#{Process.pid}"
FileUtils.mkdir_p(dir)
puts "Writing results to #{dir}"

cases = [
  ["benchmark/i32_mix.wat", "inline_mix", 32, %w[100000 123456789]],
  ["benchmark/i32_mix.wat", "call_mix", 32, %w[100000 123456789]],
  ["benchmark/i32_memory.wat", "array_scan", 32, %w[1000 123]],
  ["benchmark/i64_m4.wat", "alu", 64, %w[20000 123]],
  ["benchmark/float_m5.wat", "float_convert", 64, %w[20000 123]],
  ["examples/i32_bench.wat", "detailed_arithmetic_loop", 32, []]
]
workloads = cases.map do |wat, export, bits, args|
  wasm = "#{dir}/#{File.basename(wat, '.wat')}.wasm"
  unless File.exist?(wasm)
    capture("wasm-tools", "parse", wat, "-o", wasm)
    capture("wasm-tools", "validate", wasm)
  end
  reference = Integer(capture("wasmtime", "run", "-C", "cache=n", "--invoke", export, wasm, *args).first)
  {wat:, wasm:, export:, bits:, args:, reference:}
end

samples = []
workloads.each_with_index do |workload, index|
  wasm, export, bits, args, reference = workload.values_at(:wasm, :export, :bits, :args, :reference)
  # The CLI prints unsigned i64, while call_unboxed returns unsigned i32.
  expected = "return value: I#{bits}(#{bits == 64 ? reference % (1 << 64) : reference})"
  unboxed = bits == 32 ? reference & 0xffffffff : reference
  cli = runners.transform_values { |ruby| [*ruby, "exe/wardite", "--no-wasi", "--invoke", export, "--", wasm, *args] }
  puts "#{export} -> #{expected}"
  warmups.times do |n|
    modes.keys.rotate(index + n).each { |mode| check_cli(expected, *cli.fetch(mode)) }
  end
  runs.times do |n|
    modes.keys.rotate(index + n).each do |mode|
      raw = "#{dir}/#{export}-#{mode}-#{n}.json"
      check_cli(expected, "hyperfine", "--shell=none", "--style=none", "--output=inherit",
        "--runs", "1", "--export-json", raw, cli.fetch(mode).shelljoin)
      out, = capture(*runners.fetch(mode), worker, mode, wasm, export, warmups.to_s, unboxed.to_s, *args)
      samples << {export:, mode:, n:, raw:, cli_ms: cli_ms(raw), **JSON.parse(out, symbolize_names: true)}
    end
  end
end

puts "export,mode,phase,median_ms,mad_ms,min_ms,max_ms"
summary = samples.group_by { |s| s.values_at(:export, :mode) }.flat_map do |(export, mode), rows|
  %i[cli warm].map do |phase|
    values = rows.map { |row| phase == :cli ? row.fetch(:cli_ms) : row.fetch(:warm_ns) / 1_000_000.0 }
    med = median(values)
    mad = median(values.map { |v| (v - med).abs })
    puts "%s,%s,%s,%.3f,%.3f,%.3f,%.3f" % [export, mode, phase, med, mad, values.min, values.max]
    {export:, mode:, phase:, median_ms: med, mad_ms: mad, min_ms: values.min, max_ms: values.max}
  end
end
File.write("#{dir}/results.json", JSON.pretty_generate({ruby: RUBY_DESCRIPTION, tools:, modes:, runs:, warmups:, workloads:, samples:, summary:}))
