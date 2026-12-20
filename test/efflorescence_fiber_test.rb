# frozen_string_literal: true

require "test_helper"
require_relative "support/efflorescence_helper"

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
