# frozen_string_literal: true
# rbs_inline: enabled

module Wardite
  module Efflorescence
    # The numeric 0xfe instructions use the same seven widths in each family.
    # A site keeps its register operands in Wasm order, including the address.
    class AtomicSite
      NOTIFY = 0
      WAIT32 = 1
      WAIT64 = 2
      FENCE = 3
      LOAD = 0x10
      STORE = 0x17
      ADD = 0x1e
      SUB = 0x25
      AND = 0x2c
      OR = 0x33
      XOR = 0x3a
      XCHG = 0x41
      CMPXCHG = 0x48
      ALIGNMENTS = [2, 3, 0, 1, 0, 1, 2].freeze #: Array[Integer]

      attr_reader :operation #: Integer
      attr_reader :memory #: Integer
      attr_reader :offset #: Integer
      attr_reader :sources #: Array[Integer]
      attr_reader :family #: Integer
      attr_reader :alignment #: Integer

      # @rbs operation: Integer
      # @rbs return: bool
      def self.valid?(operation)
        operation.between?(0, FENCE) || operation.between?(LOAD, CMPXCHG + 6)
      end

      # @rbs operation: Integer
      # @rbs memory: Integer
      # @rbs offset: Integer
      # @rbs sources: Array[Integer]
      def initialize(operation, memory, offset, sources)
        @operation, @memory, @offset, @sources = operation, memory, offset, sources
        variant = operation < LOAD ? 0 : (operation - LOAD) % 7
        @family = operation - variant
        @alignment = operation == WAIT64 ? 3 : ALIGNMENTS.fetch(variant)
        @type = (variant == 1 || variant >= 4) ? :i64 : :i32
      end

      # @rbs return: Array[Symbol]
      def parameters
        case @family
        when NOTIFY then [:i32, :i32]
        when WAIT32 then [:i32, :i32, :i64]
        when WAIT64 then [:i32, :i64, :i64]
        when FENCE then []
        when LOAD then [:i32]
        when CMPXCHG then [:i32, @type, @type]
        else [:i32, @type]
        end
      end

      # @rbs return: Array[Symbol]
      def results
        @family == FENCE || @family == STORE ? [] : [@type]
      end
    end

    # A memory owns its lock and address-specific waiters across instances.
    # Notify marks each selected waiter before waking it. A second notify
    # cannot select the same waiter while it is reacquiring the lock.
    class SharedMemoryState
      attr_reader :lock #: Mutex

      class Waiter
        attr_reader :address #: Integer
        attr_reader :condition #: ConditionVariable
        attr_accessor :notified #: bool

        # @rbs address: Integer
        def initialize(address)
          @address = address
          @condition = ConditionVariable.new
          @notified = false
        end
      end

      def initialize #: void
        @lock = Mutex.new
        @waiters = [] #: Array[Wardite::Efflorescence::SharedMemoryState::Waiter]
      end

      # Both methods run with the same lock held as the value comparison.
      # @rbs address: Integer
      # @rbs count: Integer
      # @rbs return: Integer
      def notify(address, count)
        woke = 0
        @waiters.each do |waiter|
          break if woke == count
          next if waiter.notified || waiter.address != address
          waiter.notified = true
          waiter.condition.signal
          woke += 1
        end
        woke
      end

      # @rbs address: Integer
      # @rbs timeout: Integer
      # @rbs return: Integer
      def wait(address, timeout)
        return 2 if timeout.zero?
        waiter = Waiter.new(address)
        deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout / 1e9
        @waiters << waiter
        begin
          until waiter.notified
            if timeout < 0
              waiter.condition.wait(@lock)
            else
              remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
              return 2 if remaining <= 0
              waiter.condition.wait(@lock, remaining > 86400 ? 86400.0 : remaining)
            end
          end
          0
        ensure
          @waiters.delete(waiter)
        end
      end
    end
  end
end
