# frozen_string_literal: true

require_relative "../support/test_helper"
require "open3"
require "rbconfig"
require_relative "../support/efflorescence_helper"

class EfflorescenceStackLimitsTest < Test::Unit::TestCase
  include EfflorescenceHelper
  VM = Wardite::Efflorescence::VM

  test "the default fits Prism startup without changing the frame limit" do
    assert_equal 1_048_576, VM::MAX_CALLER_SLOTS
    assert_equal 8192, VM::MAX_CALL_FRAMES
  end

  test "the constant is read once at load time and must be positive" do
    ["37", "0", "-1"].each do |value|
      code = "WARDITE_MAX_CALLER_SLOTS = #{value}\n" + <<~RUBY
        require "wardite"
        puts Wardite::Efflorescence::VM::MAX_CALLER_SLOTS
      RUBY
      output, status = Open3.capture2e({"WARDITE_MAX_CALLER_SLOTS" => "99"},
        RbConfig.ruby, "-I#{File.expand_path('../../lib', __dir__)}", "-e", code)
      if value == "37"
        assert_predicate status, :success?, output
        assert_equal "37\n", output
      else
        assert_false status.success?
        assert_include output, "WARDITE_MAX_CALLER_SLOTS must be positive"
      end
    end
  end

  test "narrow recursion reports the frame limit and leaves the VM usable" do
    vm = load_efflorescence(<<~WAT).runtime
      (module
        (func $f (export "run") call $f)
        (func (export "answer") (result i32) i32.const 42))
    WAT
    error = assert_raise(Wardite::StackExhausted) { vm.call_unboxed("run", []) }
    assert_include error.message, "call stack exhausted (MAX_CALL_FRAMES, frames 8192/8192"
    assert_include error.message, "function 0)"
    assert_equal 42, vm.call_unboxed("answer", [])
  end

  test "direct and indirect calls report the outgoing frame at the slot boundary" do
    ["call $f", "i32.const 0 call_indirect (type $t)"].each do |call|
      wasm = compile_efflorescence_wat(<<~WAT)
        (module
          (type $t (func))
          (table 1 funcref) (elem (i32.const 0) func $f)
          (func $f (export "run") (type $t) (local i32 i32 i32 i32) #{call}))
      WAT
      code = <<~RUBY
        WARDITE_MAX_CALLER_SLOTS = 8
        require "wardite"
        vm = Wardite::BinaryLoader.load_from_buffer(StringIO.new(STDIN.binmode.read),
          enable_wasi: false, disabled_optimizations: [:all]).runtime
        begin
          vm.call_unboxed("run", [])
        rescue Wardite::StackExhausted => error
          puts error.message
        end
      RUBY
      output, status = Open3.capture2e(RbConfig.ruby, "-I#{File.expand_path('../../lib', __dir__)}", "-e", code, stdin_data: wasm)
      assert_predicate status, :success?, output
      slots = call == "call $f" ? 8 : 10
      assert_equal "call stack exhausted (MAX_CALLER_SLOTS, frames 2/8192, caller slots #{slots}/8, function 0)\n", output
    end
  end
end
