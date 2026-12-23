# frozen_string_literal: true

require_relative "../support/test_helper"
require_relative "../support/efflorescence_helper"

class EfflorescenceFiberTest < Test::Unit::TestCase
  include EfflorescenceHelper

  WAT = <<~WAT
    (module
      (import "host" "pause" (func $pause (param i32) (result i32)))
      (import "host" "checkpoint" (func $checkpoint))
      (table 1 funcref)
      (elem (i32.const 0) func $checkpoint)
      (global $shared (mut i32) (i32.const 0))
      (func (export "step") (param i32) (result i32 i32)
        local.get 0 global.set $shared
        local.get 0 call $pause
        local.get 0 i32.add
        local.get 0 i32.const 1 i32.eq
        if call $checkpoint else i32.const 0 call_indirect end
        global.get $shared))
  WAT

  class Recorder
    attr_reader :arguments

    def checkpoint?(host, _registers, _sources)
      host.external.name == :checkpoint
    end

    def save(_instance, frames)
      @arguments = frames.map { |frame| frame.registers.first }
    end
  end

  def runtime
    host = {pause: ->(_store, args) { Fiber.yield(args.first.value) }, checkpoint: ->(*) {}}
    load_efflorescence(WAT, import_object: {host: host}, mir_profile: true).runtime
  end

  test "discard unwinds the suspended stack once and leaves the other task runnable" do
    cleaned = []
    host = {pause: lambda do |_store, args|
      Fiber.yield(args.first.value)
    ensure
      cleaned << args.first.value
    end, checkpoint: ->(*) {}}
    vm = load_efflorescence(WAT, import_object: {host: host}, mir_profile: true).runtime
    a = vm.task("step", [1])
    b = vm.task("step", [2])
    assert_equal 1, a.resume
    assert_equal 2, b.resume
    2.times { a.discard }
    assert_false a.alive?
    assert_raise(Wardite::EvalError) { a.resume }
    assert_equal [1], cleaned
    assert_true b.alive?
    recorder = Recorder.new
    vm.snapshot = recorder
    assert_equal [12, 2], b.resume(10)
    assert_equal [2], recorder.arguments
    assert_false b.alive?
    b.discard
    assert_equal [1, 2], cleaned
    assert_equal 0, vm.instance_variable_get(:@live_calls)
  end

  test "discard before start and after a trap leaves the VM usable" do
    vm = load_efflorescence('(module (func (export "trap") unreachable) (func (export "run") (result i32) i32.const 8))').runtime
    fresh = vm.task("trap", [])
    fresh.discard
    assert_false fresh.alive?
    assert_raise(Wardite::EvalError) { fresh.resume }
    failed = vm.task("trap", [])
    assert_raise(Wardite::Unreachable) { failed.resume }
    failed.discard
    assert_equal 8, vm.task("run", []).resume
    assert_equal 0, vm.instance_variable_get(:@live_calls)
  end

  test "a checkpoint follows the surviving fiber in either resume order" do
    [[1, 2], [2, 1]].each do |first, last|
      vm = runtime
      tasks = {}
      [1, 2].each do |id|
        tasks[id] = Fiber.new { vm.call_unboxed("step", [id]) }
        assert_equal id, tasks[id].resume
      end
      blocked = Recorder.new
      vm.snapshot = blocked
      assert_equal [first + 10, 2], tasks[first].resume(10)
      assert_nil blocked.arguments, "a snapshot cannot capture two live stacks"
      assert_equal 2, vm.metrics.host_calls
      recorder = Recorder.new
      vm.snapshot = recorder
      assert_equal [last + 20, 2], tasks[last].resume(20)
      assert_equal [last], recorder.arguments
      assert_equal 2, vm.metrics.host_calls
    end
  end
end
