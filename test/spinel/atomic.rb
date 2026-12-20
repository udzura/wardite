# frozen_string_literal: true
# rbs_inline: enabled

require "wardite"

# @rbs path: String
# @rbs env: Wardite::HashModule
# @rbs return: Wardite::Efflorescence::VM
def load_worker(path, env)
  instance = File.open(path, "rb") do |file|
    Wardite::BinaryLoader.load_from_buffer(file, import_object: {env: env})
  end
  instance.runtime
end

# @rbs vm: Wardite::Efflorescence::VM
def increment(vm)
  100.times { vm.call_unboxed("add", []) }
end

# @rbs a: Wardite::Efflorescence::VM
# @rbs b: Wardite::Efflorescence::VM
def check_threads(a, b)
  raise "grow" unless a.call_unboxed("grow", []) == 1
  b.call_unboxed("store", [65536, 42])
  raise "read" unless a.call_unboxed("read", [65536]) == 42
  worker = Thread.new { increment(a) }
  increment(b)
  worker.join
  raise "lost update" unless a.call_unboxed("read", [0]) == 200
  raise "timeout" unless b.call_unboxed("wait", [8, 1000000]) == 2
  waited = Thread.new { a.call_unboxed("wait64", [8, 3000000000]) }
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 2.0
  while b.call_unboxed("notify", [8, 1]) == 0
    raise "no waiter" if Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    Thread.pass
  end
  raise "wake" unless waited.value == 0
end

env = Wardite::HashModule.new({})
env.memories[:memory] = Wardite::Memory.new(1, 2, shared: true)
path = ARGV.fetch(0)
check_threads(load_worker(path, env), load_worker(path, env))
puts "shared memory passed"
