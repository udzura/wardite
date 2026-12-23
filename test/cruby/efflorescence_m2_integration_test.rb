# frozen_string_literal: true

require_relative '../support/test_helper'
require_relative '../support/efflorescence_helper'
require_relative '../support/efflorescence_m2_cases'

class EfflorescenceM2IntegrationTest < Test::Unit::TestCase
  include EfflorescenceHelper
  include EfflorescenceM2Cases
  E = Wardite::Efflorescence

  test "full-width stores validate the complete range and loads see growth" do
    [32, 64].each do |width|
      instance = load_efflorescence(<<~WAT)
        (module (memory 1 2)
          (func (export "write") (param i32 i#{width})
            local.get 0 local.get 1 i#{width}.store offset=1 align=1)
          (func (export "read") (param i32) (result i#{width})
            local.get 0 i#{width}.load offset=1 align=1)
          (func (export "grow") i32.const 1 memory.grow drop))
      WAT
      vm = instance.runtime
      last = 65535 - width / 8
      [0, last].each do |address|
        vm.call_unboxed("write", [address, -1])
        assert_equal(width == 64 ? -1 : 0xffffffff, vm.call_unboxed("read", [address]))
      end
      [last + 1, 0xffffffff].each do |address|
        assert_raise(Wardite::EvalError) { vm.call_unboxed("write", [address, 0]) }
        assert_raise(Wardite::EvalError) { vm.call_unboxed("read", [address]) }
      end
      assert_equal(width == 64 ? -1 : 0xffffffff, vm.call_unboxed("read", [last]))
      vm.call_unboxed("grow", [])
      vm.call_unboxed("write", [65536, 42])
      assert_equal 42, vm.call_unboxed("read", [65536])
    end
  end

  test "indexed memory operations retain their target across MIR cache loads" do
    bytes = compile_efflorescence_wat(<<~'WAT')
      (module
        (memory $first 1)
        (memory $second 1 2)
        (data (memory $second) (i32.const 0) "\ff")
        (func (export "run") (result i64)
          i32.const 1 memory.grow $second drop
          i32.const 8 i64.const -42 i64.store $second
          i32.const 0 i32.const 8 i32.const 8 memory.copy $first $second
          i32.const 0 i64.load $first
          i32.const 0 i64.load8_s $second i64.add
          memory.size $second i64.extend_i32_u i64.add))
    WAT
    Dir.mktmpdir do |dir|
      2.times do |i|
        instance = Wardite.new(buffer: StringIO.new(bytes), mir_cache: dir, mir_cache_eager: true)
        assert_equal i == 1, instance.runtime.mir_cache_hit
        assert_equal(-41, instance.runtime.call_unboxed("run", []))
      end
    end
  end

  test 'start exports EH updates memory traps uncaught recovery and frame reuse share one Store' do
    bytes = compile_efflorescence_wat(INTEGRATION_WAT)
    MODES.each do |mode|
      fresh = Wardite::BinaryLoader.load_from_buffer(StringIO.new(bytes), engine: :efflorescence, enable_wasi: false, **mode)
      vm = fresh.runtime
      memory = fresh.store.memories[0]
      assert_same memory, fresh.exports.mappings.fetch('memory')[1]
      assert_same fresh.store.globals[0], fresh.exports.mappings.fetch('g')[1]
      assert_equal 11, vm.call_unboxed('load',[0])
      assert_equal 5, vm.call_unboxed('get',[])
      2.times do
        assert_equal 51, vm.call_unboxed('caught',[])
        assert_equal 2, vm.call_unboxed('get',[])
        assert_equal 40, vm.call_unboxed('load',[4])
        before = memory.data.byteslice(65532,4)
        assert_raise(Wardite::EvalError) { vm.call_unboxed('trap',[]) }
        assert_equal before, memory.data.byteslice(65532,4)
        assert_equal 65536, memory.data.bytesize
        assert_equal 31, vm.call_unboxed('get',[])
        assert_equal 73, vm.call_unboxed('load',[8])
        error = assert_raise(Wardite::UncaughtWasmException) { vm.call_unboxed('uncaught',[]) }
        assert_equal [17], error.payload
        assert_equal 99, vm.call_unboxed('get',[])
        assert_equal 44, vm.call_unboxed('load',[12])
        assert_equal 0xffffffd8, vm.call_unboxed('snapshot',[])
        assert_equal 50, vm.call_unboxed('load',[16])
        assert_equal 0, vm.call_unboxed('reuse',[])
        assert_equal 0, vm.call_unboxed('load',[20])
        assert_equal 42, vm.call_unboxed('pure',[])
      end
      vm.semantic_ir.functions.each_with_index do |fn,i|
        next unless fn.uses_eh
        assert_equal fn.instructions.map(&:operands), vm.optimized_ir.function_at(i).instructions.map(&:operands)
      end
      if mode != {disabled_optimizations: [:all]}
        pure = fresh.export_section.exports.fetch('pure').index
        assert vm.optimized_ir.function_at(pure).instructions.none? { |insn| insn[0] == E::Opcode::CALL }
        reuse = fresh.export_section.exports.fetch('reuse').index
        assert vm.optimized_ir.function_at(reuse).instructions.any? { |insn| insn[0] == E::Opcode::CALL }
      end
    end
  end

  test 'zero-memory endpoints and zero declared maximum are valid without allowing extension' do
    wat = <<~WAT
      (module (memory 0 0) (data "")
        (func (export "grow") (param i32) (result i32) local.get 0 memory.grow)
        (func (export "copy") (param i32 i32 i32) local.get 0 local.get 1 local.get 2 memory.copy)
        (func (export "fill") (param i32 i32 i32) local.get 0 local.get 1 local.get 2 memory.fill)
        (func (export "init") (param i32 i32 i32) local.get 0 local.get 1 local.get 2 memory.init 0))
    WAT
    bytes = compile_efflorescence_wat(wat)
    MODES.each do |mode|
      vm = Wardite::BinaryLoader.load_from_buffer(StringIO.new(bytes), engine: :efflorescence, enable_wasi: false, **mode).runtime
      assert_equal 0, vm.call_unboxed('grow',[0])
      assert_equal 0xffffffff, vm.call_unboxed('grow',[1])
      %w[copy fill init].each do |name|
        assert_nil vm.call_unboxed(name,[0,0,0])
        assert_raise(Wardite::EvalError) { vm.call_unboxed(name,[1,0,0]) }
      end
      assert_equal '', vm.instance.store.memories[0].data
      assert_equal 0, vm.instance.store.memories[0].current
    end
  end

  test 'loader detects malformed global flags data counts and truncated data and memargs' do
    payload = [1,0x7f,2,0x41,0,0x0b]
    bytes = "\0asm\x01\0\0\0".b + [6,payload.size,*payload].pack('C*')
    assert_raise(Wardite::LoadError) { Wardite::BinaryLoader.load_from_buffer(StringIO.new(bytes), enable_wasi: false) }
    bytes = compile_efflorescence_wat(BULK_WAT)
    wrong_count = bytes.sub("\x0c\x01\x03".b, "\x0c\x01\x04".b)
    assert_not_equal bytes, wrong_count
    truncated_data = "\0asm\x01\0\0\0".b + [11,5,1,1,3,97,98].pack('C*')
    [wrong_count, truncated_data].each do |bad|
      assert_raise(Wardite::LoadError) { Wardite::BinaryLoader.load_from_buffer(StringIO.new(bad), enable_wasi: false, engine: :efflorescence) }
    end
    # A valid multi-memory memarg flag cannot be mistaken for an alignment.
    body = Wardite::BinaryLoader.code_body(StringIO.new([0x28,0x40,0,0,0x0b].pack('C*')))
    assert_equal [0, 0], body.first[2]
  end
end
