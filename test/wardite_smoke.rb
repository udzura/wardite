# frozen_string_literal: true

require "wardite"

wasm = File.expand_path("add.wasm", __dir__)
vm = Wardite.new(path: wasm, enable_wasi: false).runtime
before = vm.memory_stats
raise "unexpected eager compilation" unless before[:pending_functions] == 1 && before[:mir_bytecode_bytes] == 0
puts vm.call_unboxed("add", [100, 200])
after = vm.memory_stats
raise "missing prepared function" unless after[:prepared_functions] == 1 && after.fetch(:mir_bytecode_bytes) > 0
raise "sampling compiled code" unless before[:jit_code_bytes] == 0
if RUBY_ENGINE == "spinel" && ENV["WARDITE_MIR_JIT"] == "1" && Wardite::Efflorescence::SpinelJIT::Native.wardite_jit_supported != 0
  raise "missing compiled code" unless after.fetch(:jit_code_bytes) > 0
else
  raise "unexpected JIT code" unless after[:jit_code_bytes] == 0
end
vm.call_unboxed("add", [1, 2])
raise "duplicate code" unless vm.memory_stats[:jit_code_bytes] == after[:jit_code_bytes]
