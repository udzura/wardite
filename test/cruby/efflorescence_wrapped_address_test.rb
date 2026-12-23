# frozen_string_literal: true

require_relative "../support/test_helper"
require "wardite/efflorescence/mir_cache"
require_relative "../support/efflorescence_helper"

class EfflorescenceWrappedAddressTest < Test::Unit::TestCase
  include EfflorescenceHelper
  E = Wardite::Efflorescence
  OP = E::Opcode

  READ = <<~WAT
    (module (memory 1)
      (func (export "read") (param i64) (result i64)
        local.get 0 i32.wrap_i64 i64.load offset=1 align=1))
  WAT

  test "wrapped load truncates before offset, traps and survives cache reload" do
    Dir.mktmpdir do |dir|
      2.times do |i|
        ins = load_efflorescence(READ, mir_cache: dir)
        vm = ins.runtime
        assert_equal i == 1, vm.mir_cache_hit
        ins.store.memories.first.write_bytes(65528, [-3].pack("q<"))
        assert_equal(-3, vm.call_unboxed("read", [(1 << 32) + 65527]))
        assert_equal [OP::I32_WRAP_I64, OP::I64_LOAD, OP::I64_LOAD],
          vm.ir.function_at(0).bytecode.values_at(0, 3, 4)
        assert_raise(Wardite::EvalError) { vm.call_unboxed("read", [-1]) }
        assert_raise(Wardite::EvalError) { vm.call_unboxed("read", [65528]) }
      end
    end
  end

  test "a standalone wrap must not acquire a memory access" do
    vm = load_efflorescence('(module (func (export "wrap") (param i64) (result i32)
      local.get 0 i32.wrap_i64))').runtime
    assert_equal 0xffffffff, vm.call_unboxed("wrap", [-1])
    fn = vm.ir.function_at(0)
    fn.bytecode[3] = OP::I64_LOAD
    decoder = E::MIRCache::Decoder.allocate
    assert_raise(E::MIRCache::Invalid) { decoder.send(:check_code, fn) }
  end

  test "wrapped stores check the entire destination before writing" do
    wat = <<~WAT
      (module (memory 1)
        (func (export "write") (param i64 i64)
          local.get 0 i32.wrap_i64 local.get 1 i64.store offset=1 align=1))
    WAT
    Dir.mktmpdir do |dir|
      2.times do |i|
        ins = load_efflorescence(wat, mir_cache: dir)
        vm = ins.runtime
        vm.call_unboxed("write", [(1 << 32) + 65527, -7])
        assert_equal i == 1, vm.mir_cache_hit
        assert_equal [OP::I32_WRAP_I64, OP::I64_STORE, OP::I64_STORE],
          vm.ir.function_at(0).bytecode.values_at(0, 3, 4)
        assert_raise(Wardite::EvalError) { vm.call_unboxed("write", [65528, 123]) }
        assert_raise(Wardite::EvalError) { vm.call_unboxed("write", [-1, 123]) }
        assert_equal [-7].pack("q<"), ins.store.memories.first.read_bytes(65528, 8)
      end
    end
  end

  test "a neighboring store must use the wrapped address to be fused" do
    instance = load_efflorescence(<<~WAT)
      (module (memory 1)
        (func (export "write") (param i32 i64 i64) (result i32) (local i32)
          local.get 1 i32.wrap_i64 local.set 3
          local.get 0 local.get 2 i64.store
          local.get 3))
    WAT
    vm = instance.runtime
    assert_equal 73, vm.call_unboxed("write", [5, (1 << 32) + 73, 42])
    assert_equal [42].pack("q<"), instance.store.memories.first.read_bytes(5, 8)
    fn = vm.ir.function_at(0)
    assert_equal [OP::I32_WRAP_I64, 0, OP::I64_STORE], fn.bytecode.values_at(0, 3, 4)
    fn.bytecode[3] = OP::I64_STORE
    assert_raise(E::MIRCache::Invalid) { E::MIRCache::Decoder.allocate.send(:check_code, fn) }
  end
end
