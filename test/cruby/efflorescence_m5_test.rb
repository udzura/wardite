# frozen_string_literal: true

require_relative "../support/test_helper"
require_relative "../support/efflorescence_helper"
require_relative "../support/efflorescence_m5_cases"

class EfflorescenceM5Test < Test::Unit::TestCase
  include EfflorescenceHelper
  include EfflorescenceM5Cases

  test "float callers preserve negative zero when inlining a pure i32 leaf" do
    wat = <<~WAT
      (module
        (func $inc (param i32) (result i32) local.get 0 i32.const 1 i32.add)
        (func (export "run") (result i32) f32.const -0.0 i32.reinterpret_f32 call $inc))
    WAT
    [[], [:all]].each do |disabled|
      vm = load_efflorescence(wat, disabled_optimizations: disabled).runtime
      assert_equal 0x80000001, vm.call_unboxed("run", [])
      calls = vm.optimized_ir.function_at(1).instructions.count { |i| i[0] == Wardite::Efflorescence::Opcode::CALL }
      assert_equal disabled.empty? ? 0 : 1, calls
    end
  end

  test "mixed float host and indirect calls" do
    Dir.mktmpdir("wardite-m5-host") do |dir|
      wat = File.read(File.expand_path("../fixtures/efflorescence/m5_host.wat", __dir__))
      wasm = File.join(dir, "host.wasm")
      File.binwrite(wasm, compile_efflorescence_wat(wat))
      output, status = Open3.capture2e(RbConfig.ruby, "-Ilib", "test/spinel/efflorescence_m5_host.rb", wasm)
      assert status.success?, output
      assert_equal "M5 float host and indirect calls passed\n", output
    end
  end

  test "float Store and EH retain raw bits" do
    Dir.mktmpdir("wardite-m5-store") do |dir|
      wat = File.read(File.expand_path("../fixtures/efflorescence/m5_store_eh.wat", __dir__))
      wasm = File.join(dir, "store.wasm")
      File.binwrite(wasm, compile_efflorescence_wat(wat))
      output, status = Open3.capture2e(RbConfig.ruby, "-Ilib", "test/spinel/efflorescence_m5_store_eh.rb", wasm)
      assert status.success?, output
      assert_equal "M5 float Store and EH passed\n", output
    end
  end

  test "all float ALU and conversion operations match the bit vectors" do
    Dir.mktmpdir("wardite-m5-alu") do |dir|
      wat, vectors = float_vectors(float_alu_cases + float_conversion_cases)
      wasm = File.join(dir, "alu.wasm")
      expected = File.join(dir, "vectors.txt")
      File.binwrite(wasm, compile_efflorescence_wat(wat))
      File.write(expected, vectors)
      output, status = Open3.capture2e(RbConfig.ruby, "-Ilib", "test/spinel/efflorescence_m5_vectors.rb", wasm, expected)
      assert status.success?, output
      assert_equal "M5 vectors passed\n", output
    end
  end

  test "float bit and rounding probes on CRuby" do
    output, status = Open3.capture2e(RbConfig.ruby, "-Ilib", "test/spinel/efflorescence_m5_bits.rb")
    assert status.success?, output
    assert_equal "M5 float bit and rounding probes passed\n", output
  end

  test "float control and public API on CRuby" do
    Dir.mktmpdir("wardite-m5-control") do |dir|
      wasm = File.join(dir, "control.wasm")
      wat = File.read(File.expand_path("../fixtures/efflorescence/m5_control.wat", __dir__))
      File.binwrite(wasm, compile_efflorescence_wat(wat))
      output, status = Open3.capture2e(RbConfig.ruby, "-Ilib", "test/spinel/efflorescence_m5_control.rb", wasm)
      assert status.success?, output
      assert_equal "M5 float control passed\n", output
    end
  end

  test "decoder retains NaN immediates and preserves boxed float values" do
    wasm = compile_efflorescence_wat(<<~WAT)
      (module
        (func (export "f32") (result f32) f32.const -nan:0x123)
        (func (export "f64") (result f64) f64.const -0x0p+0)
        (global f32 (f32.const 0x1p-149)))
    WAT
    instance = Wardite::BinaryLoader.load_from_buffer(StringIO.new(wasm), enable_wasi: false)
    code = instance.code_section.func_codes.first.body.first
    assert_equal 0xff800123, code[2].first.bits
    assert_predicate instance.runtime.call("f32", []).value, :nan?
    assert_equal(-Float::INFINITY, 1.0 / instance.runtime.call("f64", []).value)
    assert_equal 2.0**-149, instance.store.globals.first.value.value
  end
end
