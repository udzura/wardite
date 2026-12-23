# frozen_string_literal: true

require_relative '../support/test_helper'
require_relative '../support/efflorescence_helper'
require_relative '../support/legacy_wasm_decode'
require 'tempfile'

class EfflorescenceM1LoaderTest < Test::Unit::TestCase
  include EfflorescenceHelper
  E = Wardite::Efflorescence

  def load_wat(wat)
    Wardite::BinaryLoader.load_from_buffer(StringIO.new(compile_efflorescence_wat(wat)), enable_wasi: false)
  end

  test 'unsupported tag and reference features are rejected including dead unexported functions' do
    assert_raise(E::UnsupportedFeature) { load_wat('(module (func (param exnref)))') }
    assert_nothing_raised { load_wat('(module (func (local (ref exn))))') }
  end

  test 'tag validation precedes linking' do
    assert_raise(Wardite::LinkError) { load_wat('(module (import "host" "e" (tag)))') }
    assert_raise(Wardite::InvalidModule) { load_wat('(module (type (func (result i32))) (tag (type 0)))') }
  end

  test 'new structures validate indices depths and payload label types internally' do
    [
      '(module (func unreachable loop (param i32) end))',
      '(module (func unreachable block (result funcref) end))',
      '(module (func unreachable block (param i32) end))',
      '(module (func unreachable throw 0))',
      '(module (tag) (func try_table (catch 1 0) end))',
      '(module (tag) (func try_table (catch 0 9) end))',
      '(module (tag (param i32)) (func block try_table (catch 0 0) end end))',
      '(module (tag) (func block (result i32) try_table (catch 0 0) end unreachable end drop))',
      '(module (func block (result i32) try_table (catch_all_ref 0) end unreachable end drop))',
      '(module (func unreachable local.get 0))',
      '(module (tag) (func (local exnref) local.get 0 i32.eqz drop))',
      '(module (func (local exnref) local.get 0 i32.const 1 i32.const 1 select drop))'
    ].each { |wat| assert_raise(Wardite::LoadError, E::TranslationError) { load_wat(wat) } }
    # Out-of-range type indices are checked by the loader, not wasm-tools.
    bytes = compile_efflorescence_wat('(module (tag) (func throw 0))')
    invalid_tag_type = bytes.sub("\x0d\x03\x01\x00\x00".b, "\x0d\x03\x01\x00\x01".b)
    assert_not_equal bytes, invalid_tag_type
    assert_raise(Wardite::LoadError) { Wardite::BinaryLoader.load_from_buffer(StringIO.new(invalid_tag_type), enable_wasi: false, engine: :efflorescence) }
  end

  test 'malformed blocktypes catch headers and truncated LEB128 fail during decoding' do
    [
      [0x02, 0xff, 0x7f], # value type cannot use an s33 index encoding
      [0x02, 0xc0, 0x7f], # void must also use one byte
      [0x02, 0x80], # truncated signed LEB
      [0x02, 0x80, 0x80, 0x80, 0x80, 0x80, 0x00], # too long s33
      [0x02, 0xff, 0xff, 0xff, 0xff, 0x0f], # outside s33
      [0x02, 0xff, 0x7e], # invalid negative blocktype
      [0x1f, 0x40, 0x01, 0x04], # invalid catch kind
      [0x1f, 0x40, 0x01, 0x00], # missing tag and label
      [0x1f, 0x40, 0x01, 0x02, 0x80], # truncated catch_all label
      [0x1f, 0x40, 0x00], # missing end
      [0x08, 0x80], # truncated tag index
      [0x08, 0xff, 0xff, 0xff, 0xff, 0x10] # exceeds u32
    ].each do |bytes|
      assert_raise(Wardite::LoadError) { Wardite::BinaryLoader.code_body(StringIO.new(bytes.pack('C*'))) }
    end
    # A block type index is s33, so even a multi-byte nonnegative index parses.
    block = Wardite::BinaryLoader.read_blocktype(StringIO.new([0xc0, 0x00].pack('C*')))
    assert_equal 64, block.type_index
    assert_raise(Wardite::LoadError) do
      load_wat('(module (func block (type 8) end))')
    end
  end

  test "shared decode specs match the legacy normal and extended opcode resolver" do
    op = Wardite::Op
    cases = op::NAMESPACES.each_with_index.map do |namespace, opcode|
      [opcode, [], namespace, op::SYMS.fetch(opcode)]
    end
    cases += op::FC_SYMS.each_with_index.map do |code, prefix|
      [0xfc, [prefix], op::FC_OPERANDS[prefix] || :default, code]
    end
    cases.each do |opcode, immediate, namespace, code|
      input = immediate.pack('C*')
      operands = {call_ref: [:u32], return_call_ref: [:u32], select_t: [:select_types], table_get: [:u32], table_set: [:u32], table_size: [:u32],
        table_grow: [:u32], table_fill: [:u32], elem_drop: [:u32], table_copy: [:u32, :u32], table_init: [:u32, :u32]}.fetch(code) { LegacyWasmDecode.operand_of(code) }
      expected = [namespace, code, operands]
      resolved = Wardite::BinaryLoader.resolve_code(opcode.chr(Encoding::BINARY), StringIO.new(input))
      assert_equal expected, resolved
      resolved.last << :u8
      assert_equal expected.last, op.operand_of(code)
      op.operand_of(code) << :u8
      assert_equal expected, Wardite::BinaryLoader.resolve_code(opcode.chr(Encoding::BINARY), StringIO.new(input))
    end

    assert_raise_message(/unsupported code: 255/) { Wardite::BinaryLoader.resolve_code("\xff".b, StringIO.new) }
    assert_equal [:default, nil, []], Wardite::BinaryLoader.resolve_code("\xfc".b, StringIO.new("\xff\x01".b))
    assert_raise_message(/truncated unsigned LEB128/) { Wardite::BinaryLoader.resolve_code("\xfc".b, StringIO.new) }
  end

  test "body decoding preserves byte zero, structured targets, NaN bits, memargs and catch operands" do
    bytes = [
      0x00, 0x04, 0x7f, 0x41, 0, 0x05, 0x41, 1, 0x0b, # unreachable; if (result i32); else; end
      0x43, 0x23, 0x01, 0x80, 0x7f,                       # f32 NaN payload
      0x44, 0x23, 0x01, 0, 0, 0, 0, 0xf0, 0xff,            # f64 NaN payload
      0x28, 0, 7,                                         # i32.load align=0 offset=7
      0xfc, 0x8b, 0, 0,                                   # memory.fill with padded subopcode
      0x1f, 0x40, 2, 0, 0, 3, 3, 4, 0x0b, 0x0b            # try_table catch + catch_all_ref
    ].pack('C*')
    expected = [
      [:default, :unreachable, [], nil, nil],
      [:default, :if, [[-1, [0x7f], [], [:i32]]], 3, 5],
      [:i32, :i32_const, [0], nil, nil],
      [:default, :else, [], nil, nil],
      [:i32, :i32_const, [1], nil, nil],
      [:default, :end, [], nil, nil],
      [:f32, :f32_const, [0x7f800123], nil, nil],
      [:f64, :f64_const, [0xfff0000000000123 - (1 << 64)], nil, nil],
      [:i32, :i32_load, [0, 7], nil, nil],
      [:default, :memory_fill, [0], nil, nil],
      [:default, :try_table, [[-1, nil, [], []], [0, 0, 3, 3, -1, 4]], nil, 11],
      [:default, :end, [], nil, nil],
      [:default, :end, [], nil, nil]
    ]
    Tempfile.create('wasm-body', binmode: true) do |file|
      file.write(bytes)
      file.rewind
      [StringIO.new(bytes), file].each do |input|
        decoded = Wardite::BinaryLoader.code_body(input).map do |namespace, code, operands, else_pc, end_pc|
          values = operands.map do |operand|
            case operand
            when Wardite::Block then [operand.type_index, operand.block_types, operand.parameter_types, operand.result_types]
            when Wardite::FloatImmediate then operand.bits
            when Wardite::OperandVector then operand.entries
            else operand
            end
          end
          [namespace, code, values, else_pc, end_pc]
        end
        assert_equal expected, decoded
        assert_equal [], Wardite::BinaryLoader.code_body(input)
      end
    end
  end

  test "keeping raw section bytes does not resolve indexed blocks before validation" do
    bytes = [7, 1, 5, 0, 2, 0, 11, 11].pack("C*")
    section = Wardite::BinaryLoader.code_section(StringIO.new(bytes), false, true)
    assert_equal bytes.byteslice(1..), section.source_bytes
    code = section.func_codes.first
    block = code.body.first[2].first
    assert_equal 0, block.type_index
    assert_empty block.result_types
    types = Wardite::TypeSection.new
    types.defined_types << []
    types.defined_results << [:i32]
    code.check_features(types)
    assert_equal [:i32], block.result_types
  end

  test "translation reuses one operand buffer across empty, scalar, vector and atomic instructions" do
    bytes = [
      0x41, 0x7f, 0x6a, 0x28, 0x42, 1, 7, 0x0e, 2, 0, 1, 2,
      0xfe, 0x10, 2, 0, 0x0b
    ].pack("C*")
    body = Wardite::CodeSection::CodeBody.new { |code| code.decode_for_translation(bytes) }
    stream = body.translation_body
    scratch = []
    assert_equal 6, body.instruction_count
    assert_equal :i32_const, stream.read(0, scratch)
    assert_equal [-1], scratch
    assert_equal :i32_add, stream.read(1, scratch)
    assert_empty scratch
    assert_equal :i32_load, stream.read(2, scratch)
    assert_equal [2, 7, 1], scratch
    assert_equal :br_table, stream.read(3, scratch)
    assert_equal [0, 1], scratch[0].entries
    assert_equal 2, scratch[1]
    assert_equal :atomic, stream.read(4, scratch)
    assert_equal [0x10, 2, 0, 0], scratch
    assert_equal :end, stream.read(5, scratch)
    assert_empty scratch
    assert_equal :i32_const, stream.read(0, scratch)
    assert_equal [-1], scratch
  end

  test "translation preserves eager structural checks and separate mutable tuple views" do
    loader = Wardite::BinaryLoader
    [[0x41, 1], [0x02, 0x40], [0xfe, 3, 0]].each do |bytes|
      assert_raise(Wardite::LoadError) do
        loader.decode_body(StringIO.new(bytes.pack("C*")), compact: Wardite::TranslationBody.new)
      end
    end
    instance = load_wat(<<~WAT)
      (module
        (func (export "choose") (param i32) (result i32)
          local.get 0 if (result i32) i32.const 42 else i32.const 7 end)
        (func nop nop))
    WAT
    fn, other = instance.store.funcs
    assert_equal 42, instance.runtime.call_unboxed("choose", [1])
    view = fn.body
    assert_same view, fn.body
    assert_same view, instance.code_section.func_codes.first.body
    assert_equal [3, 5], view[1].last(2)
    assert_equal [:i32], view[1][2].first.result_types
    view[2][2][0] = 3
    assert_equal 42, instance.runtime.call_unboxed("choose", [1])
    other.body.first[2] << 99
    assert_empty other.body[1][2]
  end

  test "translation drops private vectors and replays only the inspected body with load-time types" do
    instance = load_wat(<<~WAT)
      (module
        (type $pair (func (result i32 i32)))
        (func (export "sum") (result i32)
          block (type $pair) i32.const 40 i32.const 2 end i32.add)
        (func (export "idle") nop))
    WAT
    first, second = instance.code_section.func_codes
    assert_nil first.translation_body
    assert_nil second.translation_body
    instance.type_section.defined_results.clear
    calls = 0
    trace = TracePoint.new(:call) do |event|
      calls += 1 if event.self.equal?(Wardite::BinaryLoader) && event.method_id == :decode_body
    end
    trace.enable do
      assert_equal 42, instance.runtime.call_unboxed("sum", [])
      assert_equal 0, calls
      body = first.body
      assert_equal [:i32, :i32], body.first[2].first.result_types
      assert_same body, instance.store.funcs.first.body
      assert_equal 1, calls
      body.clear
      assert_equal 42, instance.runtime.call_unboxed("sum", [])
      assert_equal [:nop, :end], second.body.map { |instruction| instruction[1] }
      assert_equal 2, calls
    end
  end

  test "release leaves a caller-supplied instruction array intact" do
    tuples = Wardite::BinaryLoader.code_body(StringIO.new("\x01\x0b".b))
    body = Wardite::CodeSection::CodeBody.new { |code| code.body = tuples }
    body.release_translation_body(Wardite::TypeSection.new)
    assert_same tuples, body.body
  end

  test "eager feature validation resolves the original block and invalidates the summary on access" do
    loader = Wardite::BinaryLoader
    indexed_body = StringIO.new([0x02, 0x00, 0x0b, 0x0b].pack("C*"))
    types = Wardite::TypeSection.new
    types.defined_types << [:i32]
    types.defined_results << [:i64]
    body = Wardite::CodeSection::CodeBody.new { |code| code.decode_from(indexed_body) }
    resolved = []
    trace = TracePoint.new(:call) do |event|
      resolved << event.self if event.defined_class == Wardite::Block && event.method_id == :resolve
      flunk("decoder-owned body used the fallback scan") if event.method_id == :check_instructions
    end
    trace.enable { body.check_features(types) }
    instructions = body.body
    indexed = instructions.first.fetch(2).first
    assert_same indexed, resolved.fetch(0)
    assert_equal [:i32], indexed.parameter_types
    assert_equal [:i64], indexed.result_types
    instructions.first.fetch(2)[0] = Wardite::Block.new(type_index: 8)
    assert_raise_message("invalid block type index 8") { body.check_features(types) }

    assert_equal [:end], loader.code_body(StringIO.new("\x0b".b)).map { |instruction| instruction[1] }
  end

  test "assigning body or instruction bytes clears decoder-owned feature information" do
    loader = Wardite::BinaryLoader
    body = Wardite::CodeSection::CodeBody.new { |code| code.decode_from(StringIO.new("\x0b".b)) }
    replacement = loader.code_body(StringIO.new("\x0a\x0b".b))
    body.body = replacement
    body.check_features(nil)
    replacement.replace(loader.code_body(StringIO.new("\x02\x08\x0b\x0b".b)))
    assert_raise_message("invalid block type index 8") { body.check_features(nil) }

    body.decode_from(StringIO.new("\x0a\x0b".b))
    body.instruction_bytes = nil
    scanned = false
    trace = TracePoint.new(:call) { |event| scanned = true if event.method_id == :check_instructions }
    trace.enable { body.check_features(nil) }
    assert_true scanned
  end

  test "deferred feature failure keeps the original bytes available for retry" do
    family = Wardite::TypeSection.new
    family.defined_types << []
    family.defined_results << [:i32]
    body = Wardite::CodeSection::CodeBody.new do |code|
      code.instruction_bytes = "\x02\x00\x0b\x0b".b
      code.type_section = family
    end
    assert_raise_message("invalid block type index 0") { body.check_features(nil) }
    assert_equal [:i32], body.body.first.fetch(2).first.result_types
  end
end
