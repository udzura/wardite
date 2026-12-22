# frozen_string_literal: true

require "test_helper"
require_relative "support/efflorescence_helper"

class EfflorescenceTemporarySlotsTest < Test::Unit::TestCase
  include EfflorescenceHelper
  E = Wardite::Efflorescence
  OP = E::Opcode

  def finish(function)
    E::Passes::TemporarySlots::MIN_SLOTS.times { function.allocate_register(0) }
    E::Optimizer.new(E::Configuration.new([])).finish_function(function)
    E::RegisterValidation.new.validate(function)
    function.instructions.map(&:operands)
  end

  test "a single-definition temporary can be reused only after its last read" do
    fn = E::Function.new(0, [:i32], [:i32], 1)
    a, b, c, d = Array.new(4) { fn.allocate_register(0) }
    one = fn.allocate_constant(1)
    other = fn.allocate_register(0, type: :i64)
    wide = fn.allocate_constant(11, type: :i64)
    code = [[OP::I32_ADD, a, 0, one], [OP::I32_ADD, b, a, one],
      [OP::I32_ADD, c, a, b], [OP::COPY, other, wide], [OP::I32_ADD, d, c, one], [OP::RETURN, d]]
    fn.replace_instructions(code.map { |op| E::Instruction.new(op) })
    ops = finish(fn)
    assert_equal 3, ops.first(3).map { |op| op[1] }.uniq.size
    assert_include [ops[0][1], ops[1][1]], ops[4][1]
    assert_equal :i64, fn.register_types.fetch(ops[3][1])
    assert_equal [1, 11], fn.constant_registers.map { |i| fn.initial_value(i) }
    assert_equal 8, fn.register_count
  end

  test "a multi-definition slot, a loop live-in and an exception function stay separate" do
    [true, false].each do |eh|
      fn = E::Function.new(0, [:i32], [:i32], 0)
      fn.uses_eh = eh
      a, b, c, d = Array.new(4) { fn.allocate_register(0) }
      code = [[OP::COPY, a, 0], [OP::COPY, b, a], [OP::COPY, c, 0],
        [OP::COPY, b, 0], [OP::BR_IF, b, 1], [OP::COPY, d, 0], [OP::RETURN, d]]
      fn.replace_instructions(code.map { |op| E::Instruction.new(op) })
      ops = finish(fn)
      assert_equal 3, ops.first(3).map { |op| op[1] }.uniq.size
      assert_equal ops[1][1], ops[3][1]
      assert_equal eh ? 5 : 4, fn.register_count
    end
  end

  test "reuse preserves the arguments of calls and memory sites in lazy, eager and cached code" do
    wasm = compile_efflorescence_wat(<<~WAT)
      (module
        (type $t (func (param i32 i32 i32) (result i32)))
        (table 1 funcref) (elem (i32.const 0) func $add)
        (memory 1)
        (func $add (type $t) local.get 0 local.get 1 i32.add local.get 2 i32.add)
        (func (export "run") (param i32) (result i32)
          local.get 0 i32.const 2 i32.mul
          local.get 0 #{"i32.const 1 i32.add " * 300}
          i32.const 0 local.get 0 i32.const 3 i32.mul i32.const 1 memory.fill
          i32.const 0 i32.load8_u
          i32.const 0 call_indirect (type $t)
          i32.const 10 i32.const 20 call $add))
    WAT
    Dir.mktmpdir do |dir|
      run = lambda do |**options|
        vm = Wardite::BinaryLoader.load_from_buffer(StringIO.new(wasm), enable_wasi: false, **options).runtime
        [3, 12].each { |n| assert_equal 330 + 6 * n, vm.call_unboxed(:run, [n]) }
        [vm.mir_cache_hit, vm.ir.functions.last.register_count]
      end
      original = run.call(disabled_optimizations: [:reuse]).last
      reduced = run.call.last
      assert_operator original, :>, 256
      assert_operator reduced, :<, 24
      assert_equal reduced, run.call(mir_cache_eager: true).last
      assert_equal [false, reduced], run.call(mir_cache: dir)
      assert_equal [true, reduced], run.call(mir_cache: dir)
      assert_equal [false, original], run.call(mir_cache: dir, disabled_optimizations: [:reuse])
    end
  end
end
