# frozen_string_literal: true
# rbs_inline: enabled

module Wardite
  module Efflorescence
    module Passes
      # Give single-definition numeric temporaries in a straight-line block
      # the same slot when their live intervals do not overlap. A source and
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
          leaders = Array.new(code.size, false)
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
              mark_target(leaders, op[target])
            elsif op[0] == Opcode::BR_TABLE
              (2...op.size).each { |index| mark_target(leaders, op[index]) }
            end
            leaders[pc + 1] = true if pc + 1 < code.size && (target >= 0 || Opcode.terminal?(op[0]))
          end
          assign(function, last, leaders)
        end

        # @rbs leaders: Array[bool]
        # @rbs target: Integer
        # @rbs return: void
        def self.mark_target(leaders, target)
          raise TranslationError, "invalid MIR branch target #{target}" unless target.between?(0, leaders.size - 1)
          leaders[target] = true
        end

        # @rbs function: Function
        # @rbs last: Array[Integer]
        # @rbs leaders: Array[bool]
        # @rbs return: void
        def self.assign(function, last, leaders)
          code = function.instructions
          fixed = function.parameter_count + function.local_count
          mapping = (0...function.register_count).to_a
          free = {i32: [], i64: [], f32: [], f64: []} #: Hash[Symbol, Array[Integer]]
          # Several slots may expire at a single instruction. Link them
          # through last[dst] once we no longer need that slot's end PC.
          expire = Array.new(code.size, UNSEEN)
          changed = false
          limit = 0
          code.each_with_index do |op, pc|
            if pc == limit
              limit += 1
              limit += 1 while limit < code.size && !leaders[limit]
            end
            dst = Opcode.destination(op)
            if dst >= fixed && last[dst] >= pc && last[dst] < limit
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
