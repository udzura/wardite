# frozen_string_literal: true

require "test_helper"
require "wardite/efflorescence/mir_cache"
require_relative "support/efflorescence_helper"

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
end
