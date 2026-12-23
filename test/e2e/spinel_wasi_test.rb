# frozen_string_literal: true

require_relative "../support/test_helper"
require "open3"
require "tmpdir"
require_relative "../support/efflorescence_helper"

class WarditeSpinelWasiTest < Test::Unit::TestCase
  include EfflorescenceHelper

  def setup
    @binary = ENV["WARDITE_SPINEL_BIN"]
    omit "Run make spinel-test to test the native executable" unless @binary
  end

  test "Spinel polls stdin and a timer together and yields without an errno" do
    wat = <<~WAT
      (module
        (import "wasi_snapshot_preview1" "poll_oneoff" (func $poll (param i32 i32 i32 i32) (result i32)))
        (import "wasi_snapshot_preview1" "sched_yield" (func $yield (result i32)))
        (import "wasi_snapshot_preview1" "fd_read" (func $read (param i32 i32 i32 i32) (result i32)))
        (memory 1)
        (func (export "_start")
          call $yield if unreachable end
          i32.const 16 i32.const 1 i32.store
          i32.const 24 i64.const 1000000 i64.store
          i32.const 0 i32.const 128 i32.const 1 i32.const 192 call $poll if unreachable end
          i32.const 192 i32.load i32.const 1 i32.ne if unreachable end
          i32.const 24 i64.const 0 i64.store
          i32.const 48 i64.const -1 i64.store
          i32.const 56 i32.const 1 i32.store8
          i32.const 0 i32.const 128 i32.const 2 i32.const 192 call $poll if unreachable end
          i32.const 192 i32.load i32.const 2 i32.ne if unreachable end
          i32.const 160 i64.load i64.const -1 i64.ne if unreachable end
          i32.const 168 i32.load i32.const 65536 i32.ne if unreachable end
          i32.const 0 i32.const 256 i32.store
          i32.const 4 i32.const 64 i32.store
          i32.const 0 i32.const 0 i32.const 1 i32.const 8 call $read if unreachable end
          i32.const 8 i32.load i32.const 1 i32.ne if unreachable end
          i32.const 256 i32.load8_u i32.const 65 i32.ne if unreachable end))
    WAT
    Dir.mktmpdir do |dir|
      file = File.join(dir, "poll.wasm")
      File.binwrite(file, compile_efflorescence_wat(wat))
      output, status = Open3.capture2e(@binary, file, stdin_data: "A")
      assert status.success?, output
    end
  end

  test "Spinel WASI writes checked results to guest memory and exits with the guest status" do
    wat = <<~WAT
      (module
        (import "wasi_snapshot_preview1" "clock_time_get" (func $clock (param i32 i64 i32) (result i32)))
        (import "wasi_snapshot_preview1" "fd_write" (func $write (param i32 i32 i32 i32) (result i32)))
        (import "wasi_snapshot_preview1" "proc_exit" (func $exit (param i32)))
        (memory 1)
        (data (i32.const 0) "42\\0a")
        (func (export "_start")
          i32.const 1 i64.const 0 i32.const 24 call $clock if unreachable end
          i32.const 24 i64.load i64.eqz if unreachable end
          i32.const 8 i32.const 0 i32.store
          i32.const 12 i32.const 3 i32.store
          i32.const 1 i32.const 8 i32.const 1 i32.const 65535 call $write
          i32.const 21 i32.ne if unreachable end
          i32.const 1 i32.const 8 i32.const 1 i32.const 16 call $write if unreachable end
          i32.const 16 i32.load i32.const 3 i32.ne if unreachable end
          i32.const 7 call $exit))
    WAT
    Dir.mktmpdir do |dir|
      file = File.join(dir, "wasi.wasm")
      File.binwrite(file, compile_efflorescence_wat(wat))
      [[], ["--new-engine"]].each do |options|
        stdout, stderr, status = Open3.capture3(@binary, *options, "--", file)
        assert_equal 7, status.exitstatus, stderr
        assert_equal "42\n", stdout
      end
      %w[miss hit].each do |cache_state|
        stdout, stderr, status = Open3.capture3({"WARDITE_TRACE" => "1"}, @binary,
          "--mir-cache", File.join(dir, "cache"), "--", file)
        assert_equal 7, status.exitstatus, stderr
        assert_equal "42\n", stdout
        assert_include stderr, "MIR2 cache #{cache_state}:"
      end
      stdout, stderr, status = Open3.capture3(@binary, "--new-engine", "--no-wasi", "--invoke", "_start", "--", file)
      assert_false status.success?
      assert_empty stdout
      assert_include stderr, "module wasi_snapshot_preview1 not found"
    end
  end

  test "Spinel --mir-profile reports WASI commands that return or call proc_exit" do
    [["i32.const 1 drop", 0], ["i32.const 29 call $exit unreachable", 29]].each do |body, code|
      Dir.mktmpdir do |dir|
        file = File.join(dir, "profile.wasm")
        File.binwrite(file, compile_efflorescence_wat(<<~WAT))
          (module
            (import "wasi_snapshot_preview1" "proc_exit" (func $exit (param i32)))
            (func (export "_start") #{body}))
        WAT
        stdout, stderr, status = Open3.capture3(@binary, "--mir-profile", "--", file)
        assert_equal code, status.exitstatus, stderr
        assert_equal "", stdout
        assert_match(/^dispatches=\d+ /, stderr)
        assert_match(code == 0 ? /^opcode RETURN 1$/ : /^opcode CALL_HOST 1$/, stderr)
      end
    end
  end

  test "Spinel WASI reads a preopened file and translates readlink errors" do
    wat = <<~WAT
      (module
        (import "wasi_snapshot_preview1" "path_readlink" (func $link (param i32 i32 i32 i32 i32 i32) (result i32)))
        (import "wasi_snapshot_preview1" "path_open" (func $open (param i32 i32 i32 i32 i32 i64 i64 i32 i32) (result i32)))
        (import "wasi_snapshot_preview1" "fd_read" (func $read (param i32 i32 i32 i32) (result i32)))
        (import "wasi_snapshot_preview1" "fd_close" (func $close (param i32) (result i32)))
        (memory 1)
        (data (i32.const 0) "answer")
        (func (export "_start")
          i32.const 3 i32.const 0 i32.const 6 i32.const 64 i32.const 16 i32.const 80 call $link
          i32.const 28 i32.ne if unreachable end
          i32.const 3 i32.const 1 i32.const 0 i32.const 6 i32.const 0 i64.const 2 i64.const 0
          i32.const 0 i32.const 16 call $open if unreachable end
          i32.const 24 i32.const 64 i32.store
          i32.const 28 i32.const 2 i32.store
          i32.const 16 i32.load i32.const 24 i32.const 1 i32.const 32 call $read if unreachable end
          i32.const 32 i32.load i32.const 2 i32.ne if unreachable end
          i32.const 64 i32.load16_u i32.const 12852 i32.ne if unreachable end
          i32.const 16 i32.load call $close if unreachable end))
    WAT
    Dir.mktmpdir do |dir|
      file = File.join(dir, "wasi.wasm")
      File.binwrite(file, compile_efflorescence_wat(wat))
      File.write(File.join(dir, "answer"), "42")
      stdout, stderr, status = Open3.capture3(@binary, "--new-engine", "--mapdir", "#{dir}:/app", "--", file)
      assert status.success?, stderr
      assert_empty stdout
    end
  end
end
