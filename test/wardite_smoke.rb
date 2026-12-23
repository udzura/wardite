# frozen_string_literal: true

require "wardite"

wasm = File.expand_path("add.wasm", __dir__)
vm = Wardite.new(path: wasm, enable_wasi: false).runtime
puts vm.call_unboxed("add", [100, 200])
