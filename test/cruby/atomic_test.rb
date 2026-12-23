# frozen_string_literal: true

require_relative "../support/test_helper"
require "timeout"
require_relative "../support/efflorescence_helper"
require_relative "../support/atomic_cases"

class AtomicTest < Test::Unit::TestCase
  include EfflorescenceHelper
  include AtomicCases

  def linked_vms(count = 2)
    bytes = compile_efflorescence_wat(THREADS)
    @memory = Wardite::Memory.new(1, 2, shared: true)
    env = Wardite::HashModule.new({})
    env.memories[:memory] = @memory
    Array.new(count) { Wardite.new(buffer: StringIO.new(bytes), import_object: {env: env}).runtime }
  end

  test "all integer atomics, wait/notify and fence with optimization, cache and WMIR" do
    bytes = compile_efflorescence_wat(atomic_matrix)
    Dir.mktmpdir do |dir|
      file = File.join(dir, "matrix.wmir")
      [{disabled_optimizations: [:all]}, {mir_profile: true}, {mir_cache: dir}, {mir_cache: dir}].each do |options|
        vm = Wardite.new(buffer: StringIO.new(bytes), **options).runtime
        assert_equal 42, vm.call_unboxed("run", [])
      end
      Wardite.new(buffer: StringIO.new(bytes), emit_wmir: file)
      assert_equal 42, Wardite.new(path: file).runtime.call_unboxed("run", [])
    end
  end

  test "shared memory requires a maximum and exact sharedness when linking" do
    assert_raise(Wardite::ArgumentError) { Wardite::Memory.new(1, nil, shared: true) }
    bytes = compile_efflorescence_wat("(module (memory 1 2 shared))")
    assert_equal 3, bytes.getbyte(-3)
    bytes.setbyte(-3, 2)
    assert_raise_message(/requires a maximum/) { Wardite.new(buffer: StringIO.new(bytes)) }
    [false, true].each do |shared|
      decl = shared ? "1 2 shared" : "1 2"
      wat = %Q{(module (import "env" "memory" (memory #{decl})))}
      env = Wardite::HashModule.new({})
      env.memories[:memory] = Wardite::Memory.new(1, 2, shared: !shared)
      assert_raise(Wardite::LinkError) { load_efflorescence(wat, import_object: {env: env}) }
    end
    assert_nil load_efflorescence('(module (func (export "f") atomic.fence))').runtime.call_unboxed("f", [])
  end

  test "two independent VMs share growth, ordinary accesses and atomic updates" do
    a, b = linked_vms
    assert_equal 1, a.call_unboxed("grow", [])
    assert_equal 0xffffffff, b.call_unboxed("grow", [])
    b.call_unboxed("store", [65536, 42])
    assert_equal 42, a.call_unboxed("read", [65536])
    assert_equal 42, @memory.read_u32(65536)
    threads = [a, b].map { |vm| Thread.new { Array.new(500) { vm.call_unboxed("add", []) } } }
    assert_equal (0...1000).to_a, threads.flat_map(&:value).sort
    assert_equal 1000, @memory.read_u32(0)
  end

  test "overlapping instance loads keep independent decoder positions" do
    bytes = compile_efflorescence_wat(THREADS)
    env = Wardite::HashModule.new({})
    env.memories[:memory] = Wardite::Memory.new(1, 2, shared: true)
    paused, resume = Queue.new, Queue.new
    first = StringIO.new(bytes)
    first.define_singleton_method(:read) do |length|
      if pos.zero?
        paused << true
        resume.pop
      end
      super(length)
    end
    loading = Thread.new { Wardite.new(buffer: first, import_object: {env: env}) }
    Timeout.timeout(5) do
      paused.pop
      second = Wardite.new(buffer: StringIO.new(bytes), import_object: {env: env})
      resume << true
      assert_equal 0, loading.value.runtime.call_unboxed("add", [])
      assert_equal 1, second.runtime.call_unboxed("add", [])
    end
  ensure
    loading&.kill&.join
  end

  test "notify is scoped by address, counts once and wakes both wait widths" do
    a, b, c = linked_vms(3)
    assert_equal 2, a.call_unboxed("wait", [0, 1_000_000])
    assert_equal 0, b.call_unboxed("notify", [0, 1])
    @memory.write_bytes(8, [1].pack("V"))
    assert_equal 1, b.call_unboxed("wait64", [8, -1])
    threads = [Thread.new { a.call_unboxed("wait", [0, -1]) }, Thread.new { b.call_unboxed("wait64", [0, -1]) }]
    Timeout.timeout(5) do
      Thread.pass until threads.all? { |thread| thread.status == "sleep" }
      assert_equal 0, c.call_unboxed("notify", [8, 2])
      assert_equal 0, c.call_unboxed("notify", [0, 0])
      assert_equal 1, c.call_unboxed("notify", [0, 1])
      assert_equal 1, c.call_unboxed("notify", [0, 0xffffffff])
      assert_equal 0, c.call_unboxed("notify", [0, 1])
      assert_equal [0, 0], threads.map(&:value)
    end
  ensure
    threads&.each { |thread| thread.kill.join }
  end

  test "natural alignment, effective address bounds and unshared wait traps" do
    vm = linked_vms.first
    assert_raise_message(/unaligned atomic/) { vm.call_unboxed("read", [1]) }
    assert_raise_message(/bounds memory/) { vm.call_unboxed("read", [65536]) }
    assert_raise_message(/invalid atomic alignment/) do
      load_efflorescence('(module (memory 1) (func unreachable i32.atomic.load align=1 drop))')
    end
    assert_raise_message(/unknown memory/) do
      load_efflorescence('(module (func unreachable i32.atomic.load drop))')
    end
    unshared = load_efflorescence(<<~WAT).runtime
      (module (memory 1)
        (func (export "wait") (result i32) i32.const 0 i32.const 1 i64.const 0 memory.atomic.wait32)
        (func (export "notify") (result i32) i32.const 0 i32.const 1 memory.atomic.notify)
        (func (export "oob") (result i32) i32.const -4 i32.atomic.load offset=4))
    WAT
    assert_raise_message(/expected shared memory/) { unshared.call_unboxed("wait", []) }
    assert_equal 0, unshared.call_unboxed("notify", [])
    assert_raise_message(/bounds memory/) { unshared.call_unboxed("oob", []) }
  end

  test "multi-memory targets the specified memory and checks invalid encodings" do
    instance = load_efflorescence(<<~WAT)
      (module (memory 1) (memory 1 2 shared)
        (func (export "run") (result i32)
          i32.const 0 i32.const 5 i32.atomic.store 1
          i32.const 0 i32.atomic.load 1))
    WAT
    assert_equal 5, instance.runtime.call_unboxed("run", [])
    assert_equal 0, instance.store.memories.first.read_u32(0)
    bytes = compile_efflorescence_wat('(module (func atomic.fence))')
    ["\xfe\x03\x01", "\xfe\x04\x00"].each do |invalid|
      bad = bytes.sub("\xfe\x03\x00".b, invalid.b)
      assert_raise_kind_of(Wardite::LoadError) { Wardite.new(buffer: StringIO.new(bad)) }
    end
  end
end
