# frozen_string_literal: true

require_relative "../support/test_helper"
require "wardite/efflorescence/wasi"
require_relative "../support/efflorescence_helper"

class HostBindingsTest < Test::Unit::TestCase
  include EfflorescenceHelper

  YIELD_WAT = <<~WAT
    (module (import "wasi_snapshot_preview1" "sched_yield" (func $yield (result i32)))
      (export "yield" (func $yield)))
  WAT

  test "host sees selected data and typed imports before initialization and start" do
    bytes = compile_efflorescence_wat(<<~WAT)
      (module (import "env" "memory" (memory 1 2))
        (import "env" "report" (func $report (param i32)))
        (func $init i32.const 0 i32.load8_u call $report)
        (start $init))
    WAT
    bytes << "\0\6\4bootX".b
    observed = []
    host = lambda do |info|
      assert_equal [["env", "report", [:i32], []]], info.function_imports
      assert_equal [["env", "memory", 1, 2, false]], info.memory_imports
      env = Wardite::HashModule.new(report: -> (_store, args) { observed << args.first.value; nil })
      mem = env.memories[:memory] = Wardite::Memory.new(2, 2)
      mem.write_bytes(0, info.custom_sections.fetch("boot").fetch(0))
      { env: env }
    end
    instance = Wardite.new(buffer: StringIO.new(bytes), custom_sections: ["boot"], host: host)
    assert_equal ["X".ord], observed
    assert_equal 2, instance.store.memories.first.current
  end

  test "explicit bindings take precedence and remain reusable" do
    custom = { sched_yield: -> (_store, _args) { 7 } }.freeze
    imports = { wasi_snapshot_preview1: custom }.freeze
    factory = -> (_) { { wasi_snapshot_preview1: { sched_yield: -> (_s, _a) { 5 } } } }
    [true, false].each do |enabled|
      instance = load_efflorescence(YIELD_WAT, host: factory, enable_wasi: enabled, import_object: imports)
      assert_nil instance.wasi
      assert_equal 7, instance.runtime.call_unboxed("yield", [])
      assert_same custom, imports.fetch(:wasi_snapshot_preview1)
    end
    instance = load_efflorescence(YIELD_WAT, host: factory, enable_wasi: true)
    assert_equal 5, instance.runtime.call_unboxed("yield", [])
    empty = {}.freeze
    instance = load_efflorescence(YIELD_WAT, import_object: empty, enable_wasi: true)
    assert_equal 0, instance.runtime.call_unboxed("yield", [])
    assert_empty empty
  end

  test "WASI overrides retain validation and take precedence over unboxed calls" do
    exits = []
    wasi = Wardite::Efflorescence::WasiSnapshotPreview1.new
    wasi.override(:proc_exit, -> (_store, args) { exits << args.first.value; nil })
    wasi.override(:fd_write, -> (_store, _args) { 42 })
    instance = load_efflorescence(<<~WAT, enable_wasi: true, import_object: { wasi_snapshot_preview1: wasi })
      (module (import "wasi_snapshot_preview1" "proc_exit" (func $exit (param i32)))
        (import "wasi_snapshot_preview1" "fd_write" (func $write (param i32 i32 i32 i32) (result i32)))
        (import "wasi_snapshot_preview1" "sched_yield" (func $yield (result i32)))
        (func (export "run") (result i32)
          call $yield i32.const 41 i32.add call $exit
          i32.const 0 i32.const 0 i32.const 0 i32.const 0 call $write))
    WAT
    assert_same wasi, instance.wasi
    assert_equal 42, wasi.invoke(:fd_write, instance.store, *Array.new(4) { Wardite::I32.new(0) })
    assert_equal 42, instance.runtime.call_unboxed("run", [])
    assert_equal [41], exits
    assert_raise_message(/invalid WASI signature/) do
      load_efflorescence(YIELD_WAT.sub("result i32", "result i64"), import_object: { wasi_snapshot_preview1: wasi })
    end
    assert_raise(Wardite::ArgumentError) { wasi.override(:fake, -> {}) }
  end

  test "validation and WMIR compilation skip the host, loading the artifact binds it once" do
    calls = 0
    factory = -> (_) { calls += 1; {} }
    Dir.mktmpdir do |dir|
      file = File.join(dir, "test.wmir")
      load_efflorescence(YIELD_WAT, host: factory, validate_only: true)
      load_efflorescence(YIELD_WAT, host: factory, emit_wmir: file)
      assert_equal 0, calls
      assert_equal 0, Wardite.new(path: file, host: factory).runtime.call_unboxed("yield", [])
      assert_equal 1, calls
    end
  end
end
