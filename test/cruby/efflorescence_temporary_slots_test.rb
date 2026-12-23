# frozen_string_literal: true

require_relative "../support/test_helper"
require_relative "../support/efflorescence_helper"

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

  test "a value defined before a forward branch can expire after the join" do
    [[OP::BR_IF, 0, 3], [OP::BR_TABLE, 0, 2, 3, 3]].each do |branch|
      fn = E::Function.new(0, [:i32], [:i32], 1)
      a, b, c = Array.new(3) { fn.allocate_register(0) }
      code = [[OP::COPY, a, 0], branch, [OP::COPY, b, 0], [OP::COPY, 1, a],
        [OP::I32_ADD, c, 0, 1], [OP::RETURN, c]]
      fn.replace_instructions(code.map { |op| E::Instruction.new(op) })
      ops = finish(fn)
      assert_equal ops[0][1], ops[4][1]
      assert_not_equal ops[0][1], ops[2][1]
      assert_equal 4, fn.register_count
    end
  end

  test "a bypassing edge cannot turn an uninitialized read into a valid alias" do
    fn = E::Function.new(0, [:i32], [:i32], 0)
    a, b = Array.new(2) { fn.allocate_register(0) }
    code = [[OP::COPY, a, 0], [OP::BR_IF, 0, 4], [OP::COPY, b, 0],
      [OP::BR, 4], [OP::RETURN, b]]
    fn.replace_instructions(code.map { |op| E::Instruction.new(op) })
    error = assert_raise(E::TranslationError) { finish(fn) }
    assert_include error.message, "read before definition"
  end

  test "a loop can read a value again after its last textual use" do
    wasm = <<~WAT
      (module
        (func (export "run") (param i32) (result i32) (local i32)
          local.get 0 #{"i32.const 1 i32.add " * 300}
          loop (param i32) (result i32)
            local.get 0 i32.add
            local.get 0 i32.const 1 i32.sub local.tee 0
            br_if 0
          end))
    WAT
    [[], [:reuse], [:compact], [:all]].each do |disabled|
      vm = load_efflorescence(wasm, disabled_optimizations: disabled).runtime
      assert_equal 365, vm.call_unboxed("run", [10])
      assert_equal 302, vm.call_unboxed("run", [1])
    end
  end

  test "recursive frames retain the caller's value across forward branches" do
    wasm = compile_efflorescence_wat(<<~WAT)
      (module
        (func $sum (export "run") (param i32) (result i32)
          local.get 0
          if (result i32)
            local.get 0
            #{"block local.get 0 br_if 0 end i32.const 1 i32.add " * 320}
            local.get 0 i32.const 1 i32.sub call $sum i32.add
          else i32.const 0 end))
    WAT
    sizes = [[:reuse], []].map do |disabled|
      vm = Wardite::BinaryLoader.load_from_buffer(StringIO.new(wasm), enable_wasi: false,
        disabled_optimizations: disabled).runtime
      [20, 5].each { |n| assert_equal n * 320 + n * (n + 1) / 2, vm.call_unboxed("run", [n]) }
      vm.ir.functions.first.register_count
    end
    assert_operator sizes.first, :>, 320
    assert_operator sizes.last, :<, 16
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
