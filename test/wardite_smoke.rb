# frozen_string_literal: true

require "wardite"

wasm = File.expand_path("add.wasm", __dir__)
vm = Wardite.new(path: wasm, enable_wasi: false).runtime
before = vm.memory_stats
raise "unexpected eager compilation" unless before[:pending_functions] == 1 && before[:mir_bytecode_bytes] == 0
puts vm.call_unboxed("add", [100, 200])
after = vm.memory_stats
raise "missing prepared function" unless after[:prepared_functions] == 1 && after.fetch(:mir_bytecode_bytes) > 0
