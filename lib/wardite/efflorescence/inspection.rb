# frozen_string_literal: true
# rbs_inline: enabled

module Wardite
  module Efflorescence
    class Metrics
      attr_reader :opcode_counts #: Array[Integer]
      attr_reader :register_reads #: Integer
      attr_reader :register_writes #: Integer
      attr_accessor :frames_created #: Integer
      attr_accessor :host_calls #: Integer
      attr_accessor :root_defined_entries #: Integer

      def initialize
        @opcode_counts = Array.new(Opcode::NAMES.size, 0)
        @register_reads = 0
        @register_writes = 0
        @frames_created = 0
        @host_calls = 0
        @root_defined_entries = 0
        @indirect_defined_entries = 0
      end

      # @rbs opcode: Integer
      # @rbs reads: Integer
      # @rbs writes: Integer
      # @rbs return: void
      def record(opcode, reads, writes)
        @opcode_counts[opcode] += 1
        @register_reads += reads
        @register_writes += writes
      end

      # @rbs return: Integer
      def dispatches
        @opcode_counts.sum
      end

      # @rbs return: Integer
      def copies
        @opcode_counts[Opcode::COPY]
      end

      # @rbs parameter_count: Integer
      # @rbs return: void
      def enter_indirect_defined(parameter_count)
        @indirect_defined_entries += 1
        @register_writes += parameter_count
      end

      # @rbs return: Integer
      def indirect_calls
        @opcode_counts[Opcode::CALL_INDIRECT]
      end

      # @rbs return: Integer
      def function_entries
        @root_defined_entries + @opcode_counts[Opcode::CALL] + @indirect_defined_entries + @host_calls
      end

      # @rbs return: String
      def report
        counters = "dispatches=#{dispatches} copies=#{copies} register_reads=#{@register_reads} " \
          "register_writes=#{@register_writes} function_entries=#{function_entries} frames_created=#{@frames_created}"
        if @host_calls > 0 || indirect_calls > 0
          counters += " host_calls=#{@host_calls} indirect_calls=#{indirect_calls}"
        end
        counters
      end

      # One "opcode NAME COUNT" line per executed opcode, in opcode order.
      # @rbs return: String
      def opcode_report
        lines = [] #: Array[String]
        @opcode_counts.each_with_index do |count, opcode|
          lines << "opcode #{Opcode::NAMES[opcode]} #{count}" if count > 0
        end
        lines.join("\n")
      end
    end

    # Profiling is compiled into a separate instrumented MIR. The ordinary
    # dispatch loop never tests an enabled flag or updates per-instruction stats.
    class Instrumentation
      # @rbs ir: Wardite::Efflorescence::IR
      # @rbs return: Wardite::Efflorescence::IR
      def instrument(ir)
        output = ir.copy
        output.functions.each { |function| instrument_function(function) }
        output
      end

      # @rbs function: Wardite::Efflorescence::Function
      # @rbs return: void
      def instrument_function(function)
        rewrite = Rewrite.new(function)
        pc = 0
        instructions = function.instructions
        while pc < instructions.size
          instruction = instructions.fetch(pc)
          rewrite.mark(pc)
          reads = function.read_count(instruction)
          writes = Opcode.destination(instruction) >= 0 ? 1 : 0
          writes += instruction.size - 3 if instruction[0] == Opcode::CALL
          limit = pc + (instruction[0].between?(Opcode::I32_TABLE_STORE8, Opcode::I64_BYTE_LOOKUP_BR_EQ) ? ByteSequences.length(instruction[0]) : 1)
          # The fused handler forwards intermediate values without reading
          # their register slots again. The lookup branch also skips two address writes.
          if limit > pc + 1
            reads -= ByteSequences::FORWARDED_READS.fetch(instruction[0] - Opcode::I32_TABLE_STORE8)
          end
          (pc + 1...limit).each do |i|
            member = instructions.fetch(i)
            reads += function.read_count(member)
            writes += 1 if Opcode.destination(member) >= 0
          end
          writes -= 2 if instruction[0] == Opcode::I64_BYTE_LOOKUP_BR_EQ
          rewrite.emit(Instruction.new([Opcode::PROFILE, instruction[0], reads, writes]))
          rewrite.emit(instruction.copy)
          pc += 1
          while pc < limit
            rewrite.mark(pc)
            rewrite.emit(instructions.fetch(pc).copy)
            pc += 1
          end
        end
        rewrite.finish
      end
    end

    class Inspection
      # @rbs ir: Wardite::Efflorescence::IR
      # @rbs return: String
      def disassemble(ir)
        lines = [] #: Array[String]
        ir.hosts.each_with_index do |host, i|
          lines << "host #{i}: #{host.external.name} #{host.entry.parameter_types.inspect} -> #{host.entry.result_types.inspect}"
        end
        ir.functions.each do |function|
          lines << "function #{function.index}: params=#{function.parameter_count} locals=#{function.local_count} registers=#{function.register_count}"
          if function.uses_i64 || function.uses_float
            lines << "  types: #{function.register_types.inspect} -> #{function.result_types.inspect}"
            function.constant_registers.each do |register|
              type = function.register_types.fetch(register)
              value = function.initial_value(register)
              if FloatBits.float_type?(type)
                high = type == :f64 ? I64Arithmetic.high(value).to_s(16).rjust(8, "0") : ""
                low = I64Arithmetic.low(value).to_s(16).rjust(8, "0")
                lines << "  const r#{register}: #{type} 0x#{high}#{low}"
              else
                lines << "  const r#{register}: #{value}"
              end
            end
          end
          function.handlers.each_with_index do |handler, i|
            handler.clauses.each do |clause|
              lines << "  handler #{i}: tag=#{clause.tag_index} payload=#{clause.payload_registers.inspect} ref=#{clause.reference_register} target=#{clause.target_pc} depth=#{clause.handler_depth}"
            end
          end
          function.throw_sites.each_with_index do |site, i|
            lines << "  throw #{i}: tag=#{site.tag_index} payload=#{site.payload_registers.inspect}"
          end
          function.atomic_sites.each_with_index do |site, i|
            lines << "  atomic #{i}: op=0x#{site.operation.to_s(16)} sources=#{site.sources.inspect} memory=#{site.memory} offset=#{site.offset}"
          end
          function.memory_sites.each_with_index do |site, i|
            lines << "  memory #{i}: sources=#{site.sources.inspect} memory=#{site.memory_index} source_memory=#{site.source_memory_index} data=#{site.data_index}"
          end
          function.dynamic_sites.each_with_index do |site, i|
            target = site.host_index >= 0 ? "host=#{site.host_index}" : "table=#{site.table_index}"
            lines << "  call #{i}: #{target} #{site.parameter_types.inspect} -> #{site.result_types.inspect} arguments=#{site.arguments.inspect}"
          end
          function.instructions.each_with_index do |instruction, pc|
            operands = [] #: Array[String]
            index = 1
            while index < instruction.size
              operands << instruction[index].to_s
              index += 1
            end
            name = Opcode::NAMES.fetch(instruction[0])
            lines << "  #{pc}: #{name} #{operands.join(', ')}"
          end
        end
        lines.join("\n")
      end

      # @rbs ir: Wardite::Efflorescence::IR
      # @rbs return: String
      def statistics(ir)
        instructions = 0
        copies = 0
        registers = 0
        ir.functions.each do |function|
          instructions += function.instructions.size
          copies += function.instructions.count { |instruction| instruction[0] == Opcode::COPY }
          registers += function.register_count
        end
        "instructions=#{instructions} copies=#{copies} registers=#{registers}"
      end
    end
  end
end
