# frozen_string_literal: true

require_relative "../support/test_helper"
require_relative "../support/efflorescence_helper"

class TableBlockTest < Test::Unit::TestCase
  include EfflorescenceHelper

  CALLBACK = "local.get 0 local.get 1 local.get 2 local.get 3 i32.const 0 call_indirect (type $t)"

  def setup
    @owner = load_efflorescence(<<~WAT, import_object: {env: {pause: ->(*) { Fiber.yield }}})
      (module
        (type $t (func (param i64 i64 i64 i64) (result i64)))
        (import "env" "pause" (func $pause))
        (tag $error)
        (global $g (mut i64) (i64.const 0))
        (memory 1 2)
        (table 2 2 funcref)
        (func $stub (type $t) i64.const 7)
        (func $change (type $t)
          global.get $g local.get 0 i64.add local.get 1 i64.add
          local.get 2 i64.add local.get 3 i64.add global.set $g global.get $g)
        (func (export "suspend") (type $t) call $pause local.get 0)
        (func (export "fail") (type $t) i64.const 42 global.set $g throw $error)
        (elem (i32.const 0) func $change $stub)
        (func (export "wrong") i32.const 1 call_indirect)
        (func (export "run") (param i64) (result i64)
          local.get 0 global.set $g
          block $caught
            try_table (result i64) (catch $error $caught)
              local.get 0 i64.const 2 i64.const 4 i64.const 8
              i32.const 1 call_indirect (type $t)
              global.get $g i64.add
            end
            return
          end
          global.get $g))
    WAT
    @memory = @owner.store.memories.fetch(0)
    @table = @owner.store.tables.fetch(0)
    @slot = @table.function_slot(1)
  end

  def install(body, extra = "")
    bytes = compile_efflorescence_wat(<<~WAT)
      (module
        (type $t (func (param i64 i64 i64 i64) (result i64)))
        (import "env" "memory" (memory 1 2))
        (import "env" "table" (table 2 2 funcref))
        #{extra}
        (func (export "f") (type $t) (local i64) #{body}))
    WAT
    @memory.write_bytes(64, bytes)
    @slot.replace_wasm(@memory, 64, bytes.bytesize, "f")
    @table.refs.fetch(1).instance.runtime
  end

  def run_block(value)
    @owner.runtime.call_unboxed("run", [value])
  end

  test "a callback sees pending globals and publishes changes on return and unwind" do
    block = install(CALLBACK)
    assert_true block.instance_variable_get(:@can_call_block)
    [5, 13, 0, -99].each { |v| assert_equal 2 * (2 * v + 14), run_block(v) }
    @table.set(0, @owner.function_reference("fail"))
    2.times { assert_equal 42, run_block(3) }
    assert_equal 0, block.instance_variable_get(:@live_calls)
    assert_equal 1, block.instance_variable_get(:@table_pool).created
    @slot.restore
    assert_equal 12, run_block(5)
  end

  test "reset locals on reuse and return trapped frames to the pool" do
    block = install("local.get 4 i64.const 1 i64.add local.tee 4 local.get 0 i64.eqz if unreachable end")
    3.times do
      assert_raise(Wardite::Unreachable) { run_block(0) }
      assert_equal 11, run_block(10)
    end
    assert_equal 1, block.instance_variable_get(:@table_pool).created
    assert_raise_message(/type mismatch/) { @owner.runtime.call_unboxed("wrong", []) }
    install("local.get 0 local.get 3 i64.add")
    assert_equal 30, run_block(11)
  end

  test "overlapping fibers keep separate argument registers and clean up discarded stacks" do
    @table.set(0, @owner.function_reference("suspend"))
    block = install("#{CALLBACK} local.get 0 i64.add")
    first = @owner.runtime.task("run", [1])
    second = @owner.runtime.task("run", [7])
    first.resume
    second.resume
    assert_equal 2, block.instance_variable_get(:@live_calls)
    assert_equal 9, first.resume
    assert_equal 21, second.resume
    t = @owner.runtime.task("run", [3])
    t.resume
    t.discard
    assert_equal 0, block.instance_variable_get(:@live_calls)
    assert_equal 1, block.instance_variable_get(:@table_pool).created
  end

  test "the next call sees the imported memory after growth" do
    install("local.get 0 i32.wrap_i64 i64.load")
    assert_raise(Wardite::EvalError) { run_block(65_536) }
    @memory.grow(1)
    @memory.write_bytes(65_536, [123].pack("Q<"))
    assert_equal 65_659, run_block(65_536)
  end

  test "stateful and multi-function targets use normal calls" do
    block = install("global.get 0 i64.const 1 i64.add global.set 0 global.get 0", "(global (mut i64) (i64.const 5))")
    assert_false block.instance_variable_get(:@can_call_block)
    assert_equal [8, 9], [run_block(2), run_block(2)]
    block = install("call $other", "(func $other (result i64) i64.const 5)")
    assert_false block.instance_variable_get(:@can_call_block)
    assert_equal 7, run_block(2)
  end
end
