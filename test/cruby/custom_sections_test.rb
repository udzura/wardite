# frozen_string_literal: true

require_relative "../support/test_helper"
require "tmpdir"
require_relative "../support/efflorescence_helper"

class CustomSectionsTest < Test::Unit::TestCase
  include EfflorescenceHelper

  def section(name, bytes)
    payload = [name.bytesize].pack("C") + name.b + bytes.b
    [0, payload.bytesize].pack("CC") + payload
  end

  def setup
    wasm = compile_efflorescence_wat('(module (func (export "run") (result i32) i32.const 7))')
    @bytes = wasm.byteslice(0, 8) + section("boot", "\x00\xff") + wasm.byteslice(8..)
    @bytes << section("skip", "x") << section("boot", "") << section("名", "ok")
    @names = ["boot", "名", "absent", "boot"]
    @expected = { "boot" => ["\x00\xff".b, "".b], "名" => ["ok".b], "absent" => [] }
  end

  test "only requested payloads are collected in source order" do
    assert_empty Wardite.new(buffer: StringIO.new(@bytes)).custom_sections
    instance = Wardite.new(buffer: StringIO.new(@bytes), custom_sections: @names)
    assert_equal @expected, instance.custom_sections
    assert_equal Encoding::BINARY, instance.custom_sections["boot"].first.encoding
    assert_equal 7, instance.runtime.call_unboxed("run", [])
  end

  test "file, cold and warm cache and WMIR have the same payloads" do
    Dir.mktmpdir do |dir|
      wasm = File.join(dir, "test.wasm")
      artifact = File.join(dir, "test.wmir")
      File.binwrite(wasm, @bytes)
      assert_equal @expected, Wardite.new(path: wasm, custom_sections: @names).custom_sections
      2.times do
        instance = Wardite.new(path: wasm, custom_sections: @names, mir_cache: dir)
        assert_equal @expected, instance.custom_sections
        assert_equal 7, instance.runtime.call_unboxed("run", [])
      end
      Wardite.new(path: wasm, emit_wmir: artifact)
      assert_equal @expected, Wardite.new(path: artifact, custom_sections: @names).custom_sections
    end
  end

  test "validate names and section boundaries even when skipping the payload" do
    ["\0\1\2", "\0\2\1\xff", "\0\3\1a"].each do |truncated|
      [[], ["a"]].each do |names|
        assert_raise(Wardite::LoadError) do
          Wardite.new(buffer: StringIO.new(@bytes + truncated.b), custom_sections: names)
        end
      end
    end
  end
end
