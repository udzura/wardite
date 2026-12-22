# frozen_string_literal: true
# rbs_inline: enabled

module Wardite
  module Efflorescence
    module Passes
      # Give single-definition numeric temporaries the same slot when
      # their live intervals do not overlap. A source and
      # destination of the same instruction are deliberately kept distinct.
      class TemporarySlots
        MIN_SLOTS = 256
        UNSEEN = -1
        PINNED = -2

        # @rbs function: Function
        # @rbs return: void
        def self.run(function)
          fixed = function.parameter_count + function.local_count
          return if function.register_count - fixed < MIN_SLOTS
          return if function.uses_eh || !function.handlers.empty? || !function.throw_sites.empty?

          code = function.instructions
          last = Array.new(function.register_count, UNSEEN)
          function.constant_registers.each { |slot| last[slot] = PINNED }
          incoming = Array.new(code.size, code.size)
          code.each_with_index do |op, pc|
            # Include variable call arguments and operands in side tables.
            reads = function.read_count(op)
            i = 0
            while i < reads
              src = function.read_at(op, i)
              raise TranslationError, "invalid MIR register r#{src}" unless src.between?(0, last.size - 1)
              last[src] = last.fetch(src) >= 0 ? pc : PINNED
              i += 1
            end
            dst = Opcode.destination(op)
            if dst >= fixed
              raise TranslationError, "invalid MIR register r#{dst}" if dst >= last.size
              last[dst] = last.fetch(dst) == UNSEEN ? pc : PINNED
            end
            target = Opcode.target_position(op)
            if target >= 0
              record_edge(incoming, pc, op[target])
            elsif op[0] == Opcode::BR_TABLE
              (2...op.size).each { |index| record_edge(incoming, pc, op[index]) }
            end
          end
          assign(function, last, interval_limits(incoming))
        end

        # Keep the earliest branch to each join. A backward edge can
        # revisit a read or leave a value live through another iteration.
        # Never share a temporary across either end of such an edge.
        # @rbs incoming: Array[Integer]
        # @rbs pc: Integer
        # @rbs target: Integer
        # @rbs return: void
        def self.record_edge(incoming, pc, target)
          raise TranslationError, "invalid MIR branch target #{target}" unless target.between?(0, incoming.size - 1)
          if target <= pc
            incoming[target] = PINNED
            incoming[pc + 1] = PINNED if pc + 1 < incoming.size
          elsif pc < incoming.fetch(target)
            incoming[target] = pc
          end
        end

        # For a definition at pc, stop at the nearest later label that can
        # be reached without executing that definition. Branches originating
        # inside the interval are harmless. Each label is pushed and popped
        # at most once, even in functions with thousands of nested branches.
        # @rbs incoming: Array[Integer]
        # @rbs return: Array[Integer]
        def self.interval_limits(incoming)
          limits = Array.new(incoming.size, incoming.size)
          labels = [] #: Array[Integer]
          pc = incoming.size
          while pc > 0
            pc -= 1
            while !labels.empty? && incoming.fetch(labels.fetch(labels.size - 1)) >= pc
              labels.pop
            end
            limits[pc] = labels.fetch(labels.size - 1) unless labels.empty?
            labels << pc if incoming.fetch(pc) < incoming.size
          end
          limits
        end

        # @rbs function: Function
        # @rbs last: Array[Integer]
        # @rbs limits: Array[Integer]
        # @rbs return: void
        def self.assign(function, last, limits)
          code = function.instructions
          fixed = function.parameter_count + function.local_count
          mapping = (0...function.register_count).to_a
          free = {i32: [], i64: [], f32: [], f64: []} #: Hash[Symbol, Array[Integer]]
          # Several slots may expire at a single instruction. Link them
          # through last[dst] once we no longer need that slot's end PC.
          expire = Array.new(code.size, UNSEEN)
          changed = false
          code.each_with_index do |op, pc|
            dst = Opcode.destination(op)
            if dst >= fixed && last[dst] >= pc && last[dst] < limits.fetch(pc)
              pool = free[function.register_types.fetch(dst)]
              if pool
                slot = pool.pop
                if slot
                  mapping[dst] = slot
                  changed = true
                end
                finish = last.fetch(dst)
                last[dst] = expire.fetch(finish)
                expire[finish] = dst
              end
            end
            done = expire.fetch(pc)
            while done >= 0
              free.fetch(function.register_types.fetch(done)) << mapping.fetch(done)
              done = last.fetch(done)
            end
          end
          function.replace_register_references!(mapping) if changed
        end
      end
    end
  end
end
