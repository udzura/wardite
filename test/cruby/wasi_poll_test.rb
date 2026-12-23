# frozen_string_literal: true

require_relative "../support/test_helper"
require "wardite/wasi"
require "timeout"
require_relative "../support/efflorescence_helper"

class WasiPollTest < Test::Unit::TestCase
  include EfflorescenceHelper
  W = Wardite::Wasi
  WAT = <<~WAT
    (module
      (import "wasi_snapshot_preview1" "poll_oneoff" (func $poll (param i32 i32 i32 i32) (result i32)))
      (import "wasi_snapshot_preview1" "sched_yield" (func $yield (result i32)))
      (import "wasi_snapshot_preview1" "fd_read" (func $read (param i32 i32 i32 i32) (result i32)))
      (memory 1)
      (export "poll" (func $poll))
      (export "yield" (func $yield))
      (export "read" (func $read)))
  WAT

  def setup
    instance = Wardite.new(buffer: StringIO.new(compile_efflorescence_wat(WAT)))
    @vm = instance.runtime
    @memory = instance.store.memories.first
    @wasi = instance.wasi
  end

  def timer(user, ns, clock: 1, flags: 0)
    [user, 0, clock, ns, flags].pack("Q<Cx7Vx4Q<x8vx6")
  end

  def descriptor(user, type, fd)
    [user, type, fd].pack("Q<Cx7Vx28")
  end

  def poll(*subs)
    @memory.write_bytes(0, subs.join)
    # Overlap the output with later subscriptions.
    result = Timeout.timeout(3) { @vm.call_unboxed("poll", [0, 48, subs.size, 512]) }
    assert_equal 0, result
    Array.new(@memory.read_u32(512)) { |i| @memory.read_bytes(48 + 32 * i, 32).unpack("Q<vCx5Q<v") }
  end

  test "yield, relative clock, past absolute clock and unsigned userdata" do
    assert_equal 0, @vm.call_unboxed("yield", [])
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond)
    assert_equal [[7, 0, 0, 0, 0]], poll(timer(7, 2_000_000))
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC, :nanosecond) - start, :>=, 2_000_000
    max = (1 << 64) - 1
    assert_equal [[max, 0, 0, 0, 0], [3, 0, 0, 0, 0]],
      poll(timer(max, 0, clock: 0, flags: 1), timer(2, max), timer(3, 1, flags: 1))
  end

  test "ready reads and writes, a timer and a bad descriptor in one batch" do
    IO.pipe do |reader, writer|
      @wasi.fd_table[0] = reader
      @wasi.fd_table[1] = writer
      writer.write("abc")
      assert_equal [[9, 0, 1, 1, 0], [8, 0, 2, 0, 0], [7, 0, 0, 0, 0], [6, W::EBADF, 1, 0, 0]],
        poll(descriptor(9, 1, 0), descriptor(8, 2, 1), timer(7, 0), descriptor(6, 1, 99))
      @memory.write_bytes(0, [100, 64].pack("V2"))
      Timeout.timeout(3) { assert_equal 0, @vm.call_unboxed("read", [0, 0, 1, 8]) }
      assert_equal 3, @memory.read_u32(8)
      assert_equal "abc", @memory.read_bytes(100, 3)
      writer.close
      assert_equal [[4, 0, 1, 0, 1]], poll(descriptor(4, 1, 0))
    end
  end

  test "input wakes a pending poll before the clock fires" do
    IO.pipe do |reader, writer|
      @wasi.fd_table[0] = reader
      thread = Thread.new { sleep 0.01; writer.write("a") }
      assert_equal [[11, 0, 1, 1, 0]], poll(timer(1, 10_000_000_000), descriptor(11, 1, 0))
      thread.value
    end
  end

  test "a ready regular file reports remaining bytes without changing position" do
    File.open(__FILE__, "rb") do |file|
      file.pos = 3
      @wasi.fd_table[5] = file
      assert_equal [[20, 0, 1, file.size - 3, 0]], poll(descriptor(20, 1, 5))
      assert_equal 3, file.pos
    end
  end

  test "invalid ranges, event types and clock flags never publish partial output" do
    @memory.write_bytes(256, "X" * 128)
    [[65500, 256, 1, 320], [0, 65505, 1, 320], [0, 256, 1, 65533], [0, 256, 0xffffffff, 320]].each do |args|
      assert_equal W::EFAULT, @vm.call_unboxed("poll", args)
    end
    [timer(1, 0, flags: 256), timer(1, 0, clock: 4), descriptor(1, 3, 1)].each do |bad|
      @memory.write_bytes(0, timer(0, 0) + bad)
      assert_equal W::EINVAL, @vm.call_unboxed("poll", [0, 256, 2, 320])
    end
    assert_equal "X" * 128, @memory.read_bytes(256, 128)
  end
end
