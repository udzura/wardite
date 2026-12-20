# frozen_string_literal: true
# rbs_inline: enabled

module Wardite
  module Efflorescence
    # A host owns this invocation from creation until it returns or is
    # discarded. No VM registry keeps parked Fibers alive.
    class Task
      class Cancelled < Exception; end

      # @rbs @fiber: Fiber?
      # @rbs vm: Wardite::Efflorescence::VM
      # @rbs name: String | Symbol
      # @rbs arguments: Array[Object?]
      def initialize(vm, name, arguments)
        @started = false
        @fiber = Fiber.new do
          vm.call_unboxed(name, arguments)
        rescue Cancelled
          nil
        end
      end

      # @rbs return: bool
      def alive?
        fiber = @fiber
        fiber ? fiber.alive? : false
      end

      # @rbs value: Object?
      # @rbs return: Object?
      def resume(value = nil)
        fiber = @fiber
        raise Wardite::EvalError, "finished Wasm task" unless fiber && fiber.alive?
        @started = true
        fiber.resume(value)
      end

      # Unwind through the host callback and VM ensures. Simply dropping
      # the last Ruby reference would skip frame and JIT cleanup.
      # @rbs return: void
      def discard
        fiber = @fiber
        return unless fiber
        if @started && fiber.alive?
          raise Wardite::EvalError, "cannot discard the running task" if fiber.equal?(Fiber.current)
          if RUBY_ENGINE == "spinel" || fiber.respond_to?(:kill)
            fiber.kill
          else
            fiber.raise(Cancelled.new)
          end
          raise Wardite::EvalError, "task suspended during cleanup" if fiber.alive?
        end
        @fiber = nil
      end
    end
  end
end
