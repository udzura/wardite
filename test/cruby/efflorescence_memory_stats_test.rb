# frozen_string_literal: true

require_relative "../support/test_helper"
require_relative "../support/efflorescence_helper"

class EfflorescenceMemoryStatsTest < Test::Unit::TestCase
  include EfflorescenceHelper

  test "sampling does not expand, prepare or retain a live view of the module" do
    vm = load_efflorescence(<<~WAT).runtime
      (module
        (memory 1 2)
        (func (export "grow") (result i32) i32.const 1 memory.grow)
        (func (export "unused") (result i32) i32.const 42))
    WAT
    functions = vm.instance_variable_get(:@ir).functions
    packed = functions.map { |fn| fn.instance_variable_get(:@packed_instructions) }
    before = vm.memory_stats
    assert_equal 0, before.fetch(:jit_code_bytes)
    assert_equal [0, 2, 0, 65536], before.values_at(:prepared_functions, :pending_functions,
                                                    :mir_bytecode_bytes, :linear_memory_bytes)
    assert_equal packed.sum(&:size) * 8, before[:mir_instruction_bytes]
    assert_equal before, vm.memory_stats
    functions.each_with_index do |fn, i|
      assert_same packed[i], fn.instance_variable_get(:@packed_instructions)
      assert_nil fn.instance_variable_get(:@instructions)
      assert_nil fn.instance_variable_get(:@bytecode)
    end

    assert_equal 1, vm.call_unboxed(:grow, [])
    after = vm.memory_stats
    assert_equal 0, after.fetch(:jit_code_bytes)
    assert_equal [1, 1, 131072], after.values_at(:prepared_functions, :pending_functions, :linear_memory_bytes)
    assert_equal functions.first.bytecode.size * 8, after[:mir_bytecode_bytes]
    assert_equal 2, before[:pending_functions]
    functions.first.instructions
    assert_equal after, vm.memory_stats
    assert_same packed.last, functions.last.instance_variable_get(:@packed_instructions)
    after.clear
    assert_equal 1, vm.memory_stats[:prepared_functions]
  end

  test "metadata counts register and call vectors without following recursive calls" do
    vm = load_efflorescence(<<~WAT, mir_cache_eager: true, disabled_optimizations: [:all]).runtime
      (module
        (func $loop (param i32) (result i32) local.get 0 call $loop))
    WAT
    fn = vm.ir.functions.fetch(0)
    assert_equal 1, fn.calls.size
    words = fn.parameter_types.size + fn.result_types.size + fn.initial_registers.size +
      fn.register_types.size + fn.constant_registers.size + 1 + fn.calls.first.arguments.size
    assert_equal words * 8, vm.memory_stats[:mir_metadata_bytes]
    assert_equal [1, 0], vm.memory_stats.values_at(:prepared_functions, :pending_functions)
  end

  test "imported functions are excluded and memory aliases count once" do
    env = Wardite::HashModule.new({noop: ->(*) { nil }})
    env.memories[:a] = env.memories[:b] = Wardite::Memory.new(1, 1)
    vm = load_efflorescence(<<~WAT, import_object: {env: env}).runtime
      (module
        (import "env" "noop" (func))
        (import "env" "a" (memory 1))
        (import "env" "b" (memory 1))
        (memory 2))
    WAT
    stats = vm.memory_stats
    assert_equal 3 * 65536, stats[:linear_memory_bytes]
    assert_equal [0, 0, 0], stats.values_at(:pending_functions, :prepared_functions, :mir_metadata_bytes)
  end

  test "MIR2 entry size and retained decoder bytes have different lifetimes" do
    Dir.mktmpdir do |dir|
      wasm = File.expand_path("../add.wasm", __dir__)
      cold = Wardite.new(path: wasm, mir_cache: dir).runtime
      path = Dir[File.join(dir, "*.mir2")].fetch(0)
      size = File.size(path)
      assert_equal [size, 0, 0], cold.memory_stats.values_at(:mir_cache_entry_bytes, :mir_cache_buffer_bytes, :wmir_mapped_bytes)
      eager = Wardite.new(path: wasm, mir_cache: dir, mir_cache_eager: true).runtime
      assert_equal [size, 0, 1], eager.memory_stats.values_at(:mir_cache_entry_bytes, :mir_cache_buffer_bytes, :prepared_functions)

      lazy = Wardite.new(path: wasm, mir_cache: dir).runtime
      File.unlink(path)
      before = lazy.memory_stats
      assert_equal [size, 1, 0], before.values_at(:mir_cache_entry_bytes, :pending_functions, :mir_bytecode_bytes)
      assert_equal size - 120, before.fetch(:mir_cache_buffer_bytes)
      assert_equal 42, lazy.call_unboxed(:add, [40, 2])
      assert_equal before[:mir_cache_buffer_bytes], lazy.memory_stats[:mir_cache_buffer_bytes]
      assert_equal cold.memory_stats[:mir_bytecode_bytes], lazy.memory_stats[:mir_bytecode_bytes]
      lazy.mir_cache.restore_all
      assert_equal 0, lazy.memory_stats[:mir_cache_buffer_bytes]
    end
  end

  test "WMIR separates mapped records from the retained directory and last decoded record" do
    Dir.mktmpdir do |dir|
      path = File.join(dir, "test.wmir")
      Wardite.new(path: File.expand_path("../add.wasm", __dir__), emit_wmir: path)
      vm = Wardite.new(path: path).runtime
      size = File.size(path)
      directory, payload = File.binread(path, 8, 24).unpack("V2")
      File.unlink(path)
      before = vm.memory_stats
      assert_equal [size, payload - directory], before.values_at(:wmir_mapped_bytes, :wmir_record_bytes)
      assert_equal [directory, 0, 1], before.values_at(:mir_cache_buffer_bytes, :mir_cache_entry_bytes, :pending_functions)
      assert_equal 42, vm.call_unboxed(:add, [40, 2])
      assert_equal [payload, 1], vm.memory_stats.values_at(:mir_cache_buffer_bytes, :prepared_functions)
      vm.mir_cache.restore_all
      assert_equal directory, vm.memory_stats[:mir_cache_buffer_bytes]
    end
  end
end
