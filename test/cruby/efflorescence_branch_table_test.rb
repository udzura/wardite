# frozen_string_literal: true

require_relative "../support/test_helper"
require_relative "../support/efflorescence_helper"

class EfflorescenceBranchTableTest < Test::Unit::TestCase
  include EfflorescenceHelper
  E = Wardite::Efflorescence
  SELECT = <<~WAT
    (module (func (export "pick") (param i32) (result i32)
      block $a (result i32)
        block $b (result i32)
          block $c (result i32)
            i32.const 7 local.get 0 br_table $a $c $b $c $a $b $c $b
          end i32.const 10 i32.add
        end i32.const 100 i32.add
      end))
  WAT

  test "dense dispatch preserves result copies, repeated labels and the unsigned default" do
    [{}, {disabled_optimizations: [:all]}, {mir_profile: true}, {enabled_optimizations: [:all]}].each do |options|
      vm = load_efflorescence(SELECT, **options).runtime
      [7, 117, 107, 117, 7, 107, 117, 107].each_with_index do |expected, i|
        assert_equal expected, vm.call_unboxed("pick", [i]), options.inspect
      end
      assert_equal 107, vm.call_unboxed("pick", [-1])
      assert_include vm.dump_mir, "BR_TABLE"
      assert_include vm.metrics.opcode_report, "opcode BR_TABLE 1" if options[:mir_profile]
    end
  end

  test "two tables and a loop backedge survive lazy MIR cache restore" do
    wasm = compile_efflorescence_wat(<<~WAT)
      (module (func (export "loop") (param i32) (result i32)
        block loop
          local.get 0 i32.const 1 i32.sub local.tee 0
          br_table 1 0 0 0 1
        end end
        block block
          local.get 0 br_table 0 1 0 1 1
        end i32.const 99 return end
        local.get 0))
    WAT
    Dir.mktmpdir do |dir|
      [false, true].each do |hit|
        vm = Wardite::BinaryLoader.load_from_buffer(StringIO.new(wasm), mir_cache: dir, enable_wasi: false).runtime
        assert_equal hit, vm.mir_cache_hit
        assert_equal 99, vm.call_unboxed("loop", [4])
        assert_equal 5, vm.call_unboxed("loop", [6])
      end
    end
  end

  test "validation checks all arms, including the default" do
    fn = E::Function.new(0, [:i32], [], 0)
    [[0, 3, 1], [1, 0, -1], []].each do |targets|
      fn.replace_instructions([E::Instruction.new([E::Opcode::BR_TABLE, 0, *targets]),
                               E::Instruction.new([E::Opcode::RETURN, -1])])
      assert_raise(E::TranslationError) { E::RegisterValidation.new.validate(fn) }
    end
  end
end
