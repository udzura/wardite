# frozen_string_literal: true
# rbs_inline: enabled

module Wardite
  module Efflorescence
    # Verify definite assignment once, after optimization and before execution.
    # This makes stale temporary slots harmless when a frame is reused. Keep
    # states per basic block, rather than per instruction, to bound their size.
    class RegisterValidation
      # Keep each word within Spinel's fixed-width Integer.
      WORD_SHIFT = 5
      WORD_BITS = 1 << WORD_SHIFT
      WORD_MASK = WORD_BITS - 1

      class Block
        attr_reader :first #: Integer
        attr_reader :limit #: Integer
        attr_reader :defined #: Array[Integer]
        attr_reader :successors #: Array[Integer]
        attr_accessor :pending #: bool

        # @rbs first: Integer
        # @rbs limit: Integer
        def initialize(first, limit)
          @first = first
          @limit = limit
          @defined = [] #: Array[Integer]
          @successors = [] #: Array[Integer]
          @reached = false
          @pending = false
        end

        # Incoming facts only lose definitions after the first reachable edge.
        # Return true when a changed block needs to enter the worklist.
        # @rbs incoming: Array[Integer]
        # @rbs return: bool
        def merge(incoming)
          changed = false
          unless @reached
            @defined = incoming.dup
            @reached = true
            changed = true
          else
            index = 0
            while index < @defined.size
              previous = @defined.fetch(index)
              intersection = previous & incoming.fetch(index)
              if intersection != previous
                @defined[index] = intersection
                changed = true
              end
              index += 1
            end
          end
          return false unless changed && !@pending

          @pending = true
          true
        end
      end

      # @rbs function: Wardite::Efflorescence::Function
      # @rbs return: void
      # @rbs ir: Wardite::Efflorescence::IR?
      # @rbs tags: Array[Wardite::Efflorescence::Tag]?
      def validate(function, ir = nil, tags: nil)
        instructions = function.instructions
        raise TranslationError, "Efflorescence: empty MIR function" if instructions.empty?
        validate_types(function, ir, tags)
        if !function.uses_eh && function.handlers.empty? && function.throw_sites.empty? &&
            !function.register_types.include?(:exnref)
          leaders = plain_leaders(instructions)
          if leaders
            validate_plain(function, leaders)
            return
          end
        end

        analysis = Analysis.new(function)
        flow = analysis.flow
        blocks, block_for_pc = build_blocks(analysis.leaders)
        order = reverse_postorder(blocks, block_for_pc, flow)
        validate_blocks(function, blocks, order, block_for_pc, flow)
      end

      private

      # @rbs instructions: Array[Wardite::Efflorescence::Instruction]
      # @rbs return: Array[Integer]?
      def plain_leaders(instructions)
        count = instructions.size
        leaders = Array.new(count, 0)
        leaders[0] = 1
        pc = 0
        while pc < count
          instruction = instructions.fetch(pc)
          opcode = instruction[0]
          case opcode
          when Opcode::BR_TABLE, Opcode::EH_ENTER, Opcode::EH_TRIM, Opcode::THROW, Opcode::THROW_REF, Opcode::COPY_REF
            return nil
          end
          position = Opcode.target_position(instruction)
          if position >= 0
            target = instruction[position]
            raise TranslationError, "invalid MIR branch target #{target}" unless target >= 0 && target < count
            leaders[target] = 1
          end
          pc += 1
          leaders[pc] = 1 if pc < count && (position >= 0 || Opcode.terminal?(opcode))
        end
        leaders
      end

      # @rbs leaders: Array[Integer]
      # @rbs return: [Array[Wardite::Efflorescence::RegisterValidation::Block], Array[Integer]]
      def build_blocks(leaders)
        blocks = [] #: Array[Wardite::Efflorescence::RegisterValidation::Block]
        block_for_pc = Array.new(leaders.size, 0)
        first = 0
        pc = 0
        while pc < leaders.size
          if pc > 0 && leaders.fetch(pc) == 1
            blocks << Block.new(first, pc)
            first = pc
          end
          block_for_pc[pc] = blocks.size
          pc += 1
        end
        blocks << Block.new(first, leaders.size)
        [blocks, block_for_pc]
      end

      # @rbs function: Wardite::Efflorescence::Function
      # @rbs leaders: Array[Integer]
      # @rbs return: void
      def validate_plain(function, leaders)
        instructions = function.instructions
        blocks, block_for_pc = build_blocks(leaders)
        blocks.each do |block|
          instruction = instructions.fetch(block.limit - 1)
          position = Opcode.target_position(instruction)
          block.successors << block_for_pc.fetch(instruction[position]) if position >= 0
          if block.limit < instructions.size && !Opcode.terminal?(instruction[0])
            block.successors << block_for_pc.fetch(block.limit)
          end
        end

        order = block_reverse_postorder(blocks)
        order.each do |index|
          block = blocks.fetch(index)
          if block.successors.empty? && !Opcode.terminal?(instructions.fetch(block.limit - 1)[0])
            raise TranslationError, "MIR falls through without RETURN"
          end
        end
        validate_blocks(function, blocks, order, block_for_pc, nil)
      end

      # @rbs function: Wardite::Efflorescence::Function
      # @rbs blocks: Array[Wardite::Efflorescence::RegisterValidation::Block]
      # @rbs order: Array[Integer]
      # @rbs block_for_pc: Array[Integer]
      # @rbs flow: Wardite::Efflorescence::FlowGraph?
      # @rbs return: void
      def validate_blocks(function, blocks, order, block_for_pc, flow)
        instructions = function.instructions
        register_count = function.register_count
        word_count = (register_count + WORD_MASK) >> WORD_SHIFT
        constants = Array.new(word_count, 0)
        defined = Array.new(word_count, 0)
        (function.parameter_count + function.local_count).times { |register| mark(defined, register) }
        function.constant_registers.each do |register|
          mark(constants, register)
          mark(defined, register)
        end
        blocks.fetch(0).merge(defined)
        pending = 1
        while pending > 0
          order.each do |block_index|
            break if pending == 0
            block = blocks.fetch(block_index)
            next unless block.pending

            block.pending = false
            pending -= 1
            defined = block.defined.dup
            pc = block.first
            while pc < block.limit
              instruction = instructions.fetch(pc)
              read_count = function.read_count(instruction)
              ordinal = 0
              while ordinal < read_count
                register = function.read_at(instruction, ordinal)
                unless register >= 0 && register < register_count && marked?(defined, register)
                  raise TranslationError, "Efflorescence: function #{function.index}, MIR PC #{pc}: r#{register} read before definition"
                end
                ordinal += 1
              end
              # A CALL result exists only on its normal successor.
              if flow
                flow.exceptional.fetch(pc).each do |clause|
                  edge_defined = defined.dup
                  clause.destinations.each { |register| mark(edge_defined, register) }
                  target = block_for_pc.fetch(clause.target_pc)
                  pending += 1 if blocks.fetch(target).merge(edge_defined)
                end
              end
              destination = Opcode.destination(instruction)
              if destination >= 0
                if destination >= register_count || marked?(constants, destination)
                  raise TranslationError, "Efflorescence: function #{function.index}, MIR PC #{pc}: invalid register destination r#{destination}"
                end
                mark(defined, destination)
              end
              pc += 1
            end
            if flow
              flow.normal.fetch(block.limit - 1).each do |target_pc|
                target = block_for_pc.fetch(target_pc)
                pending += 1 if blocks.fetch(target).merge(defined)
              end
            else
              block.successors.each do |target|
                pending += 1 if blocks.fetch(target).merge(defined)
              end
            end
          end
        end
      end

      # @rbs blocks: Array[Wardite::Efflorescence::RegisterValidation::Block]
      # @rbs block_for_pc: Array[Integer]
      # @rbs flow: Wardite::Efflorescence::FlowGraph
      # @rbs return: Array[Integer]
      def reverse_postorder(blocks, block_for_pc, flow)
        blocks.each do |block|
          flow.normal.fetch(block.limit - 1).each { |pc| block.successors << block_for_pc.fetch(pc) }
          (block.first...block.limit).each do |pc|
            flow.exceptional.fetch(pc).each { |clause| block.successors << block_for_pc.fetch(clause.target_pc) }
          end
        end

        block_reverse_postorder(blocks)
      end

      # Visit predecessors before joins where possible, then revisit changed
      # states across backedges until the worklist is empty.
      # @rbs blocks: Array[Wardite::Efflorescence::RegisterValidation::Block]
      # @rbs return: Array[Integer]
      def block_reverse_postorder(blocks)
        seen = Array.new(blocks.size, false)
        next_edge = Array.new(blocks.size, 0)
        seen[0] = true
        stack = [0]
        postorder = [] #: Array[Integer]
        until stack.empty?
          index = stack.fetch(stack.size - 1)
          successors = blocks.fetch(index).successors
          edge = next_edge.fetch(index)
          if edge == successors.size
            postorder << index
            stack.pop
          else
            target = successors.fetch(edge)
            next_edge[index] = edge + 1
            unless seen.fetch(target)
              seen[target] = true
              stack << target
            end
          end
        end
        postorder.reverse
      end

      # @rbs words: Array[Integer]
      # @rbs register: Integer
      # @rbs return: void
      def mark(words, register)
        index = register >> WORD_SHIFT
        words[index] = words.fetch(index) | (1 << (register & WORD_MASK))
      end

      # @rbs words: Array[Integer]
      # @rbs register: Integer
      # @rbs return: bool
      def marked?(words, register)
        word = words.fetch(register >> WORD_SHIFT)
        (word & (1 << (register & WORD_MASK))) != 0
      end

      # Validate all registers, including unreachable instructions and table-only
      # operands. Numeric registers are checked before flat execution.
      # @rbs function: Wardite::Efflorescence::Function
      # @rbs return: void
      # @rbs ir: Wardite::Efflorescence::IR?
      # @rbs tags: Array[Wardite::Efflorescence::Tag]?
      def validate_types(function, ir, tags)
        function.instructions.each do |instruction|
          opcode = instruction[0]
          if Opcode.memory_site?(opcode)
            index = instruction[1]
            unless index >= 0 && index < function.memory_sites.size
              raise TranslationError, "invalid MIR memory site index"
            end
            site = function.memory_site(index)
            unless site.sources.size == 3 && site.memory_index >= 0 && site.source_memory_index >= 0 &&
                (opcode != Opcode::MEMORY_INIT || site.data_index >= 0)
              raise TranslationError, "invalid MIR memory site operands"
            end
          end
          if Opcode.dynamic_call?(opcode)
            site = function.dynamic_site(instruction[2])
            destination = instruction[1]
            if opcode == Opcode::CALL_HOST
              unless site.host_index >= 0 && site.table_index == -1 && instruction[3] == 0
                raise TranslationError, "invalid MIR host call operands"
              end
            elsif site.host_index != -1 || site.table_index < -1
              raise TranslationError, "invalid MIR indirect call operands"
            end
            unless site.arguments.size == site.parameter_types.size &&
                (site.result_types.empty? ? destination == -1 : destination >= 0)
              raise TranslationError, "invalid MIR dynamic call signature"
            end
            if ir && opcode == Opcode::CALL_HOST
              host = ir.hosts[site.host_index]
              unless host && host.entry.parameter_types == site.parameter_types && host.entry.result_types == site.result_types
                raise TranslationError, "MIR host call signature mismatch"
              end
            end
            ordinal = 0
            if opcode == Opcode::CALL_INDIRECT
              selector = function.read_at(instruction, ordinal)
              if site.table_index < 0
                raise TranslationError, "invalid reference call" unless FunctionEntry.function_ref?(function.register_types.fetch(selector))
              else
                check_register(function, selector, :i32)
              end
              ordinal += 1
            end
            check_reads(function, instruction, site.parameter_types, ordinal, function.read_count(instruction))
            check_result(function, destination, site.result_types)
            next
          end
          read_count = function.read_count(instruction)
          destination = Opcode.destination(instruction)
          if opcode > Opcode::CALL_INDIRECT
            validate_extended_instruction(function, instruction, read_count, destination)
            next
          end
          case opcode
          when Opcode::THROW
            site = function.throw_sites.fetch(instruction[1])
            types = payload_types(tags, site.tag_index, read_count)
            check_reads(function, instruction, types, 0, read_count)
          when Opcode::GLOBAL_GET, Opcode::GLOBAL_SET
            slot = opcode == Opcode::GLOBAL_GET ? destination : instruction[2]
            type = function.register_types.fetch(slot)
            raise TranslationError, "invalid global register" unless type == :i32 || (FunctionEntry.reference?(type) && !FunctionEntry.exception_ref?(type))
          when Opcode::COPY
            type = function.register_types[destination] if destination >= 0
            unless type && (FunctionEntry.numeric_type?(type) || FunctionEntry.reference?(type))
              raise TranslationError, "invalid MIR numeric copy destination r#{destination}"
            end
            check_register(function, instruction[2], type)
          when Opcode::RETURN
            check_result(function, instruction[1], function.result_types)
          when Opcode::CALL
            if ir
              entry = ir.entry_at(instruction[2])
              unless entry.kind == :defined && read_count == entry.parameter_types.size
                raise TranslationError, "invalid MIR direct call signature"
              end
              check_reads(function, instruction, entry.parameter_types, 0, read_count)
              check_result(function, destination, entry.result_types)
            else
              check_reads_of_type(function, instruction, :i32, read_count)
              check_register(function, destination, :i32) if destination >= 0
            end
          else
            expected = opcode == Opcode::COPY_REF || opcode == Opcode::THROW_REF ? :exnref : :i32
            check_reads_of_type(function, instruction, expected, read_count)
            check_register(function, destination, expected) if destination >= 0
          end
        end
        function.handlers.each do |handler|
          handler.clauses.each do |clause|
            types = payload_types(tags, clause.tag_index, clause.payload_registers.size)
            clause.payload_registers.each_with_index do |register, i|
              check_destination(function, register, types.fetch(i))
            end
            check_destination(function, clause.reference_register, :non_null_exn) if clause.reference_register >= 0
          end
        end
      end

      # @rbs function: Wardite::Efflorescence::Function
      # @rbs instruction: Wardite::Efflorescence::Instruction
      # @rbs read_count: Integer
      # @rbs destination: Integer
      # @rbs return: void
      def validate_extended_instruction(function, instruction, read_count, destination)
        opcode = instruction[0]
        types = Opcode.extended_alu_types(opcode)
        if opcode == Opcode::ATOMIC
          site = function.atomic_sites.fetch(instruction[2])
          check_reads(function, instruction, site.parameters, 0, read_count)
          check_result(function, destination, site.results)
        elsif opcode == Opcode::DATA_DROP
          raise TranslationError, "invalid data segment index" if instruction[1] < 0
        elsif opcode.between?(Opcode::TABLE_SET, Opcode::ELEM_DROP)
          check_register(function, destination, :i32) if destination >= 0
        elsif opcode == Opcode::INDEXED_LOAD || opcode == Opcode::INDEXED_STORE
          access = function.indexed_accesses.fetch(instruction[3])
          check_register(function, instruction[2], :i32)
          check_register(function, instruction[1], access.type)
        elsif opcode == Opcode::TABLE_GET
          check_register(function, instruction[2], :i32)
          raise TranslationError, "expected function reference" unless function.register_types.fetch(destination) == :externref || FunctionEntry.function_ref?(function.register_types.fetch(destination))
        elsif opcode == Opcode::REF_AS_NON_NULL
          type = function.register_types.fetch(instruction[2])
          unless FunctionEntry.reference?(type) && FunctionEntry.assignable?(FunctionEntry.non_nullable(type), function.register_types.fetch(destination))
            raise TranslationError, "invalid reference refinement"
          end
        elsif opcode == Opcode::REF_IS_NULL
          type = function.register_types.fetch(instruction[2])
          raise TranslationError, "expected reference" unless FunctionEntry.reference?(type)
          check_register(function, destination, :i32)
        elsif opcode == Opcode::RESULT_SET
          index = instruction[1]
          raise TranslationError, "invalid return index" unless index.between?(1, function.result_types.size - 1)
          check_register(function, instruction[2], function.result_types.fetch(index))
        elsif opcode == Opcode::RESULT_GET
          raise TranslationError, "invalid call result" unless instruction[2] > 0 && destination >= 0
        elsif opcode == Opcode::BR_TABLE
          raise TranslationError, "missing branch table default" if instruction.size < 3
          check_register(function, instruction[1], :i32)
        elsif opcode == Opcode::BR_IF_I32_EQ || opcode == Opcode::BR_IF_I32_NE
          check_reads_of_type(function, instruction, :i32, read_count)
        elsif opcode == Opcode::BR_IF_I64_EQ || opcode == Opcode::BR_IF_I64_NE
          check_reads_of_type(function, instruction, :i64, read_count)
        elsif types
          check_register(function, destination, types.fetch(0))
          check_reads(function, instruction, types, 0, read_count, 1)
        elsif (type = Opcode::EXTENDED_LOAD_TYPES[opcode])
          check_register(function, destination, type)
          check_register(function, instruction[2], :i32)
        elsif (type = Opcode::EXTENDED_STORE_TYPES[opcode])
          check_register(function, instruction[1], type)
          check_register(function, instruction[2], :i32)
        elsif (type = Opcode::EXTENDED_GLOBAL_GET_TYPES[opcode])
          check_register(function, destination, type)
        elsif (type = Opcode::EXTENDED_GLOBAL_SET_TYPES[opcode])
          check_register(function, instruction[2], type)
        else
          raise TranslationError, "unknown extended MIR opcode #{opcode}"
        end
      end

      # @rbs function: Wardite::Efflorescence::Function
      # @rbs instruction: Wardite::Efflorescence::Instruction
      # @rbs types: Array[Symbol]
      # @rbs first: Integer
      # @rbs limit: Integer
      # @rbs type_offset: Integer
      # @rbs return: void
      def check_reads(function, instruction, types, first, limit, type_offset = 0)
        ordinal = first
        while ordinal < limit
          check_register(function, function.read_at(instruction, ordinal), types.fetch(ordinal - first + type_offset))
          ordinal += 1
        end
      end

      # @rbs function: Wardite::Efflorescence::Function
      # @rbs instruction: Wardite::Efflorescence::Instruction
      # @rbs type: Symbol
      # @rbs limit: Integer
      # @rbs return: void
      def check_reads_of_type(function, instruction, type, limit)
        ordinal = 0
        while ordinal < limit
          check_register(function, function.read_at(instruction, ordinal), type)
          ordinal += 1
        end
      end

      # @rbs tags: Array[Wardite::Efflorescence::Tag]?
      # @rbs index: Integer
      # @rbs size: Integer
      # @rbs return: Array[Symbol]
      def payload_types(tags, index, size)
        return Array.new(size, :i32) unless tags

        tag = tags[index] if index >= 0
        types = tag ? tag.parameter_types : [] #: Array[Symbol]
        if (index >= 0 && !tag) || size != types.size
          raise TranslationError, "invalid MIR exception payload"
        end
        types
      end

      # @rbs function: Wardite::Efflorescence::Function
      # @rbs register: Integer
      # @rbs types: Array[Symbol]
      # @rbs return: void
      def check_result(function, register, types)
        if types.empty?
          raise TranslationError, "invalid MIR void result" unless register == -1
        else
          check_register(function, register, types.fetch(0))
        end
      end

      # @rbs function: Wardite::Efflorescence::Function
      # @rbs register: Integer
      # @rbs type: Symbol
      # @rbs return: void
      def check_register(function, register, type)
        actual = function.register_types[register]
        unless register >= 0 && actual && FunctionEntry.assignable?(actual, type)
          raise TranslationError, "invalid MIR register type/index r#{register}"
        end
      end

      # @rbs function: Wardite::Efflorescence::Function
      # @rbs register: Integer
      # @rbs type: Symbol
      # @rbs return: void
      def check_destination(function, register, type)
        dest = function.register_types[register]
        unless register >= 0 && dest && FunctionEntry.assignable?(type, dest) && !function.constant_registers.include?(register)
          raise TranslationError, "invalid catch destination r#{register}"
        end
      end

    end
  end
end
