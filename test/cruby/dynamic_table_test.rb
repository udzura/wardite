# frozen_string_literal: true

require_relative "../support/test_helper"
require_relative "../support/efflorescence_helper"

class DynamicTableTest < Test::Unit::TestCase
  include EfflorescenceHelper

  def setup
    install = lambda do |store, args|
      memory = store.memories.fetch(0)
      @slot.replace_wasm(memory, 64, args.first.value, "f")
      nil
    end
    @owner = load_efflorescence(<<~WAT, import_object: {h: {install: install}})
      (module
        (type $t (func (result i32)))
        (import "h" "install" (func $install (param i32)))
        (memory (export "memory") 1 1)
        (table 2 2 funcref)
        (func $stub (type $t) i32.const 7)
        (elem (i32.const 1) func $stub)
        (func (export "run") (param i32) (result i32)
          local.get 0 if local.get 0 call $install end
          i32.const 1 call_indirect (type $t)))
    WAT
    @vm = @owner.runtime
    @memory = @owner.store.memories.first
    @table = @owner.store.tables.first
    @slot = @table.function_slot(1)
    @memory.write_bytes(0, [40].pack("V"))
  end

  def write_module(body)
    bytes = compile_efflorescence_wat(<<~WAT)
      (module (import "env" "memory" (memory 1 1))
        (import "env" "table" (table 2 2 funcref))
        #{body})
    WAT
    @memory.write_bytes(64, bytes)
    bytes.bytesize
  end

  def install(add)
    length = write_module(%( (func (export "f") (result i32) i32.const 0 i32.load i32.const #{add} i32.add) ))
    @vm.call_unboxed("run", [length])
  end

  test "install inside an import, recompile, and restore the original stub" do
    original = @table.refs[1]
    assert_equal 7, @vm.call_unboxed("run", [0])
    assert_equal 42, install(2)
    assert_same @memory, @table.refs[1].instance.store.memories.first
    assert_same @table, @table.refs[1].instance.store.tables.first
    assert_equal 43, install(3)
    @memory.write_bytes(0, [44].pack("V"))
    assert_equal 47, @vm.call_unboxed("run", [0])
    assert_predicate @table, :patched
    2.times { @slot.restore }
    assert_same original, @table.refs[1]
    assert_equal 7, @vm.call_unboxed("run", [0])
  end

  test "errors preserve the installed function and guest state" do
    install(2)
    previous = @table.refs[1]
    ['(func (export "f") (param i32))', '(export "f" (memory 0))', '(func (export "wrong"))',
     '(func $init unreachable) (start $init)', '(data (i32.const 0) "X")',
     '(func $bad) (elem (i32.const 1) func $bad)'].each do |body|
      length = write_module(body)
      assert_raise_kind_of(Wardite::LoadError) { @vm.call_unboxed("run", [length]) }
      assert_same previous, @table.refs[1]
      assert_equal 42, @vm.call_unboxed("run", [0])
    end
    assert_raise(Wardite::EvalError) { @memory.load_wasm(65535, 2) }
    assert_raise(Wardite::EvalError) { @table.function_slot(2) }
    assert_raise(Wardite::EvalError) { @table.function_slot(-1) }
    assert_raise(Wardite::LinkError) { @table.function_slot(0) }
  end

  test "preparation never executes the block and reused frames reset locals" do
    length = write_module(<<~WAT)
      (func (export "f") (result i32) (local i32)
        i32.const 0 i32.const 0 i32.load i32.const 1 i32.add i32.store
        local.get 0 i32.const 1 i32.add local.tee 0)
    WAT
    @slot.replace_wasm(@memory, 64, length, "f")
    assert_equal 40, @memory.read_bytes(0, 4).unpack1("V")
    3.times { assert_equal 1, @vm.call_unboxed("run", [0]) }
    assert_equal 43, @memory.read_bytes(0, 4).unpack1("V")
    pool = @table.refs[1].instance.runtime.instance_variable_get(:@table_pool)
    assert_equal 1, pool.created
  end

  test "a stale handle cannot undo another writer's changes" do
    install(2)
    other = @table.function_slot(1)
    length = write_module('(func (export "f") (result i32) i32.const 99)')
    other.replace(@memory.load_wasm(64, length, table: @table), "f")
    assert_raise_message(/stale function slot/) { @slot.restore }
    assert_equal 99, @vm.call_unboxed("run", [0])
    other.restore
    @slot.restore
    assert_equal 7, @vm.call_unboxed("run", [0])
  end
end
