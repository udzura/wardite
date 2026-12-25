# frozen_string_literal: true
# rbs_inline: enabled

require "digest"
require "fileutils"
require "securerandom"
require_relative "mir_artifact"

module Wardite
  module Efflorescence
    # Local, opt-in cache of the verified output of Lowerer. Bump CODE_VERSION
    # when the generated code or its interpretation changes, including opcodes,
    # optimizer/validator fixes, and changes to the metadata used by the VM.
    class MIRCache
      MAGIC = "WARDMIR\0".b
      FORMAT_VERSION = 3
      CODE_VERSION = 30
      DIGEST_SIZE = 32
      LENGTH_SIZE = 8
      INTEGRITY_SIZE = LENGTH_SIZE + 2 * DIGEST_SIZE
      SAMPLE_EDGE = 64 * 1024
      SAMPLE_STEP = 1024 * 1024
      SAMPLE_BLOCK = 4 * 1024
      MAX_BYTES = 256 * 1024 * 1024
      TYPES = %i[i32 i64 f32 f64 exnref non_null_exn funcref externref non_null_func non_null_extern anyref nullref nullfuncref nullexternref nullexnref non_null_any non_null_none non_null_nofunc non_null_noextern non_null_noexn non_null_bottom].freeze
      TYPE_IDS = TYPES.each_with_index.to_h.freeze
      USES_I64 = 1
      USES_FLOAT = 2
      USES_EH = 4
      USES_STORE = 8
      USES_DYNAMIC_CALLS = 16
      HAS_JUMP_TARGETS = 32
      FUNCTION_FLAGS = HAS_JUMP_TARGETS | USES_I64 | USES_FLOAT | USES_EH | USES_STORE | USES_DYNAMIC_CALLS

      class Invalid < StandardError; end

      # Identifies the module, the generated code, and the host build.
      attr_reader :key #: String
      attr_reader :entry_bytes #: Integer

      # All records are little-endian. Vectors carry a nonnegative 32-bit element count.
      # A record count is bounded by the bytes still available to decode it.
      class Reader
        attr_reader :offset #: Integer

        # @rbs bytes: String
        # @rbs offset: Integer
        # @rbs length: Integer?
        def initialize(bytes, offset: 0, length: nil)
          @bytes = bytes
          @offset = offset
          @limit = length ? offset + length : bytes.bytesize
        end

        # A WMIR record gets its own buffer. MIR2 readers use slices of the
        # decoder's original payload by offset, without a second string.
        # @rbs payload: String
        # @rbs return: Integer
        def extra_bytes(payload)
          @bytes.equal?(payload) ? 0 : @bytes.bytesize
        end

        # @rbs length: Integer
        # @rbs return: String
        def bytes(length)
          ensure_bytes(length)
          result = @bytes.byteslice(@offset, length) || raise(Invalid)
          @offset += length
          result
        end

        # @rbs return: Integer
        def integer
          ensure_bytes(4)
          result = @bytes.unpack1("l<", offset: @offset) #: Integer
          @offset += 4
          result
        end

        # @rbs width: Integer
        # @rbs return: Integer
        def count(width)
          length = integer
          raise Invalid if length < 0
          ensure_bytes(length * width)
          length
        end

        # @rbs format: String
        # @rbs width: Integer
        # @rbs return: Array[Integer]
        def vector(format, width)
          length = count(width)
          result = @bytes.unpack("#{format}#{length}", offset: @offset) #: Array[Integer]
          @offset += length * width
          result
        end

        # @rbs target: Array[Integer]
        # @rbs format: String
        # @rbs width: Integer
        # @rbs return: void
        def read_into(target, format, width)
          if RUBY_ENGINE == "spinel"
            length = count(width)
            offset = @offset
            limit = offset + length * width
            target.clear
            IO::Buffer.for(@bytes) do |buffer|
              if width == 8
                while offset < limit
                  target << buffer.get_value(:s64, offset)
                  offset += 8
                end
              else
                while offset < limit
                  target << buffer.get_value(:s32, offset)
                  offset += 4
                end
              end
            end
            @offset = limit
          else
            target.replace(vector(format, width))
          end
        end

        # @rbs return: Array[Symbol]
        def types
          ids = vector("C", 1)
          ids.map do |id|
            next TYPES.fetch(id) { raise Invalid } unless id == 255
            name = bytes(integer)
            raise Invalid unless name.bytesize <= 128 && (name.start_with?("ref:") || name.start_with?("nullable:"))
            name.to_sym
          end
        end

        # @rbs return: void
        def finish
          raise Invalid unless @offset == @limit
        end

        private

        # @rbs length: Integer
        # @rbs return: void
        def ensure_bytes(length)
          raise Invalid if length > @limit - @offset
        end
      end

      class Writer
        attr_reader :bytes #: String

        def initialize
          @bytes = +"".b
        end

        # @rbs *values: Integer
        # @rbs return: void
        def integers(*values)
          @bytes << values.pack("l<*")
        end

        # @rbs values: Array[Integer]
        # @rbs format: String
        # @rbs return: void
        def vector(values, format = "l<")
          integers(values.size)
          @bytes << values.pack("#{format}*")
        end

        # @rbs types: Array[Symbol]
        # @rbs return: void
        def types(types)
          vector(types.map { |type| TYPE_IDS.fetch(type, 255) }, "C")
          types.each do |type|
            unless TYPE_IDS.key?(type)
              name = type.to_s
              integers(name.bytesize)
              @bytes << name
            end
          end
        end

        # @rbs function: Function
        # @rbs return: void
        def function(function)
          flags = 0
          flags |= USES_I64 if function.uses_i64
          flags |= USES_FLOAT if function.uses_float
          flags |= USES_EH if function.uses_eh
          flags |= USES_STORE if function.uses_store
          flags |= USES_DYNAMIC_CALLS if function.uses_dynamic_calls
          flags |= HAS_JUMP_TARGETS if function.has_jump_targets?
          integers(flags)
          types(function.register_types)
          vector(function.initial_registers, "q<")
          vector(function.constant_registers)
          vector(function.bytecode, "q<")
          vector(function.jump_targets) if function.has_jump_targets?
          call_count = function.call_site_count
          integers(call_count)
          call_count.times do |index|
            site = function.call_site(index)
            integers(site.pool_index)
            vector(site.arguments)
          end
          integers(function.dynamic_sites.size)
          function.dynamic_sites.each do |site|
            integers(site.host_index, site.table_index, site.type_index)
            types(site.parameter_types)
            types(site.result_types)
            vector(site.arguments)
          end
          integers(function.indexed_accesses.size)
          function.indexed_accesses.each do |access|
            integers(access.memory, access.offset, access.alignment, access.signed ? 1 : 0, TYPE_IDS.fetch(access.type))
          end
          integers(function.memory_sites.size)
          function.memory_sites.each do |site|
            integers(site.memory_index, site.source_memory_index, site.data_index)
            vector(site.sources)
          end
          integers(function.atomic_sites.size)
          function.atomic_sites.each do |site|
            integers(site.operation, site.memory, site.offset)
            vector(site.sources)
          end
          integers(function.table_sites.size)
          function.table_sites.each do |site|
            integers(site.table, site.source)
            vector(site.table_operands)
          end
          integers(function.throw_sites.size)
          function.throw_sites.each do |site|
            integers(site.tag_index)
            vector(site.payload_registers)
          end
          integers(function.flat_handlers.size)
          function.flat_handlers.each do |handler|
            integers(handler.clauses.size)
            handler.clauses.each do |clause|
              integers(clause.tag_index, clause.reference_register, clause.target_pc, clause.handler_depth)
              vector(clause.payload_registers)
            end
          end
        end
      end

      class Decoder
        include Opcode

        attr_reader :functions #: Array[Function]

        # @rbs return: Integer
        def buffer_bytes
          @payload.bytesize + @reader.extra_bytes(@payload)
        end

        REGISTER_MASKS = Instruction::FIXED_REGISTER_MASKS #: Array[Integer]

        EXTRA_OPERANDS = Opcode::NAMES.each_index.map do |opcode|
          case opcode
          when I32_WRAP_I64 then :wrap
          when BR_TABLE then :jump_table
          when BR then :branch
          when BR_IF, BR_IF_ZERO, BR_IF_I64_EQ, BR_IF_I32_EQ, BR_IF_I32_NE, BR_IF_I64_NE then :conditional
          when CALL then :call
          when CALL_HOST, CALL_INDIRECT then :dynamic_call
          when TABLE_SET..ELEM_DROP then :table
          when INDEXED_LOAD, INDEXED_STORE then :indexed
          when TABLE_GET then :table_get
          when RESULT_SET then :result_set
          when RESULT_GET then :result_get
          when RETURN then :return
          when EH_ENTER then :handler
          when EH_TRIM then :depth
          when THROW then :throw
          when ATOMIC then :atomic
          when DATA_DROP then :data_drop
          when MEMORY_INIT, MEMORY_COPY, MEMORY_FILL then :bulk
          when MEMORY_SIZE, MEMORY_GROW then :memory
          when GLOBAL_GET, I64_GLOBAL_GET, F32_GLOBAL_GET, F64_GLOBAL_GET, EXN_GLOBAL_GET then :global_get
          when GLOBAL_SET, I64_GLOBAL_SET, F32_GLOBAL_SET, F64_GLOBAL_SET, EXN_GLOBAL_SET then :global_set
          when I32_LOAD..I32_STORE16, I64_LOAD..I64_STORE32, F32_LOAD..F64_STORE then :address
          when I32_EXTRACT_I64 then :extract
          when I32_ADD_IMM..I32_SHR_U_IMM then :immediate
          when I32_XOR_SHR_U_IMM, I32_XOR_SHL_IMM then :shift
          end
        end.freeze #: Array[Symbol?]

        # @rbs payload: String
        # @rbs instance: Wardite::Instance
        # @rbs entries: Array[FunctionEntry]
        # @rbs artifact: MIRArtifact?
        def initialize(payload, instance, entries, artifact: nil)
          @artifact = artifact
          @payload_size = artifact ? artifact.payload_size : payload.bytesize
          @payload = payload
          @reader = Reader.new(payload)
          @entries = entries
          @bodies = instance.code_section&.func_codes || []
          @function_indices = instance.import_section.imports.map(&:sig_index) + (instance.function_section&.func_indices || [])
          @type_keys = instance.type_section&.type_keys || []
          @tags = instance.tags
          @functions = []
          @offsets = [] #: Array[Integer]
          @lengths = [] #: Array[Integer]
          @import_count = instance.import_section.imports.size
          @defined_count = entries.size - @import_count
          @data_count = instance.data_section&.segments&.size || 0
          @global_count = instance.import_section.global_imports.size + (instance.global_section&.globals&.size || 0)
          @memory_count = instance.import_section.memory_imports.size + (instance.memory_section&.limits&.size || 0)
          @has_memory = !instance.import_section.memory_imports.empty? || (instance.memory_section&.limits&.size || 0) > 0
          @element_types = instance.elem_section&.element_types || []
          @table_types = instance.import_section.table_imports.map { |entry| entry[2] } + (instance.table_section&.table_types || [])
          @declared_signatures = [] #: Array[[Array[Symbol], Array[Symbol]]]
          types = instance.type_section
          if types
            types.defined_types.each_with_index do |params, index|
              @declared_signatures << [params, types.defined_results.fetch(index)]
            end
          end
        end

        # @rbs layout: String
        # @rbs return: void
        def declare(layout)
          raise Invalid unless @reader.count(8) == @defined_count && @bodies.size == @defined_count
          pairs = @reader.bytes(@defined_count * 8).unpack("l<*") #: Array[Integer]
          @defined_count.times do |index|
            @offsets << pairs.fetch(index * 2)
            @lengths << pairs.fetch(index * 2 + 1)
          end
          raise Invalid unless @reader.bytes(@reader.count(1)) == layout

          @reader.finish if @artifact
          cursor = @reader.offset
          @defined_count.times do |pool_index|
            offset = @offsets.fetch(pool_index)
            length = @lengths.fetch(pool_index)
            raise Invalid unless offset == cursor && length > 0 && length <= @payload_size - cursor
            cursor += length

            index = @import_count + pool_index
            entry = @entries.fetch(index)
            function = Function.new(index, entry.parameter_types, entry.result_types, 0, pool_index: pool_index)
            function.cache_pending = true
            @functions << function
          end
          raise Invalid unless cursor == @payload_size
        end

        # A failed decode must never expose a partially filled function. Keep
        # the slot unavailable even if a Ruby caller catches the error.
        # @rbs function: Function
        # @rbs return: void
        def restore(function)
          index = function.pool_index
          length = @lengths.fetch(index)
          raise Invalid unless length > 0
          @lengths[index] = 0
          offset = @offsets.fetch(index)
          artifact = @artifact
          @reader = if artifact
            Reader.new(artifact.record(offset, length))
          else
            Reader.new(@payload, offset: offset, length: length)
          end
          read_function(@bodies.fetch(index), function)
          read_sites(function, @functions)
          @reader.finish
          check_code(function)
          function.cache_pending = false
        end

        private

        # @rbs body: Wardite::CodeSection::CodeBody
        # @rbs function: Function
        # @rbs return: void
        def read_function(body, function)
          flags = @reader.integer
          raise Invalid unless flags.between?(0, FUNCTION_FLAGS)

          types = @reader.types
          types.each do |type|
            raise Invalid if type.to_s.start_with?("ref:", "nullable:") && !@type_keys.include?(type.to_s.split(":", 2).fetch(1))
          end
          params = function.parameter_types
          first_local = params.size
          function.local_count = body.locals_count.sum
          first_temporary = first_local + function.local_count
          raise Invalid unless first_temporary <= types.size && types.take(first_local) == params

          local_index = first_local
          body.locals_type.each_with_index do |type, index|
            count = body.locals_count.fetch(index)
            raise Invalid unless types.slice(local_index, count)&.all? { |actual| actual == type }
            local_index += count
          end
          function.uses_i64 = (flags & USES_I64) != 0
          function.uses_float = (flags & USES_FLOAT) != 0
          function.uses_eh = (flags & USES_EH) != 0
          function.uses_store = (flags & USES_STORE) != 0
          function.uses_dynamic_calls = (flags & USES_DYNAMIC_CALLS) != 0
          raise Invalid if !function.uses_eh && types.include?(:exnref)

          initial = function.initial_registers
          @reader.read_into(initial, "q<", 8)
          raise Invalid unless initial.size == types.size
          constants = function.constant_registers
          @reader.read_into(constants, "l<", 4)
          previous = first_temporary - 1
          constants.each do |slot|
            raise Invalid unless slot > previous && slot < types.size
            previous = slot
          end
          constant_index = 0
          initial.each_with_index do |bits, slot|
            if slot == constants[constant_index]
              type = types.fetch(slot)
              if FunctionEntry.reference?(type)
                if bits.zero?
                  raise Invalid if FunctionEntry.non_nullable(type) == type
                else
                  key = at(@type_keys, at(@function_indices, bits - 1))
                  raise Invalid unless FunctionEntry.assignable?("ref:#{key}".to_sym, type)
                end
              end
              raise Invalid if (type == :i32 || type == :f32) && !bits.between?(0, 0xffffffff)
              constant_index += 1
            else
              raise Invalid unless bits.zero?
            end
          end
          function.register_types.replace(types)

          code = function.bytecode
          @reader.read_into(code, "q<", 8)
          raise Invalid if code.empty? || code.size % Lowerer::WIDTH != 0
          if (flags & HAS_JUMP_TARGETS) != 0
            @reader.read_into(function.jump_targets, "l<", 4)
            function.jump_targets.each { |target| check_target(target, code.size) }
          end
        end

        # @rbs function: Function
        # @rbs functions: Array[Function]
        # @rbs return: void
        def read_sites(function, functions)
          @reader.count(8).times do
            index = @reader.integer
            raise Invalid unless index.between?(0, @defined_count - 1)
            callee = functions[index] || raise(Invalid)
            site = CallSite.new(callee, [])
            @reader.read_into(site.arguments, "l<", 4)
            check_arguments(function, site.arguments, callee.parameter_types)
            function.add_call_site(site)
          end
          @reader.count(20).times { function.dynamic_sites << read_dynamic_site(function) }
          @reader.count(20).times do
            memory, offset, alignment, sign, type_id = @reader.integer, @reader.integer, @reader.integer, @reader.integer, @reader.integer
            type = at(TYPES, type_id)
            raise Invalid unless memory.between?(1, @memory_count - 1) && FunctionEntry.numeric_type?(type) && sign.between?(0, 1)
            raise Invalid unless alignment.between?(0, type == :i32 || type == :f32 ? 2 : 3)
            function.indexed_accesses << IndexedAccess.new(memory, offset & 0xffffffff, alignment, sign == 1, type)
          end
          @reader.count(16).times { function.memory_sites << read_memory_site(function) }
          @reader.count(16).times do
            operation, memory, offset = @reader.integer, @reader.integer, @reader.integer & 0xffffffff
            raise Invalid unless AtomicSite.valid?(operation)
            if operation == AtomicSite::FENCE
              raise Invalid unless memory.zero? && offset.zero?
            else
              raise Invalid unless memory.between?(0, @memory_count - 1)
            end
            site = AtomicSite.new(operation, memory, offset, @reader.vector("l<", 4))
            check_arguments(function, site.sources, site.parameters)
            function.atomic_sites << site
          end
          @reader.count(12).times do
            table, source = @reader.integer, @reader.integer
            function.table_sites << TableSite.new(table, source, @reader.vector("l<", 4))
          end
          @reader.count(8).times do
            tag = @reader.integer
            registers = @reader.vector("l<", 4)
            check_arguments(function, registers, tag_types(tag))
            function.throw_sites << ThrowSite.new(tag, registers)
          end
          handler_count = @reader.count(4)
          handler_count.times do
            clauses = Array.new(@reader.count(20)) { read_catch(function, handler_count) }
            function.flat_handlers << HandlerDescriptor.new(clauses)
          end
        end

        # @rbs function: Function
        # @rbs return: DynamicCallSite
        def read_dynamic_site(function)
          host_index = @reader.integer
          table_index = @reader.integer
          type_index = @reader.integer
          params = @reader.types
          results = @reader.types
          if host_index == -1
            raise Invalid unless (table_index == -1 || table_index >= 0 && FunctionEntry.function_ref?(at(@table_types, table_index))) &&
              type_index >= 0 && at(@type_keys, type_index).start_with?("f") && @declared_signatures[type_index] == [params, results]
          else
            raise Invalid unless type_index == -1 && table_index == -1 && host_index.between?(0, @import_count - 1)
            host = @entries.fetch(host_index)
            raise Invalid unless params == host.parameter_types && results == host.result_types
          end
          site = DynamicCallSite.new(host_index, [], params, results, table_index: table_index, type_index: type_index)
          @reader.read_into(site.arguments, "l<", 4)
          check_arguments(function, site.arguments, params)
          site
        end

        # @rbs function: Function
        # @rbs return: MemorySite
        def read_memory_site(function)
          memory = @reader.integer
          source = @reader.integer
          data = @reader.integer
          registers = @reader.vector("l<", 4)
          raise Invalid unless memory.between?(0, @memory_count - 1) && source.between?(0, @memory_count - 1) && data.between?(-1, @data_count - 1)
          check_arguments(function, registers, [:i32, :i32, :i32])
          MemorySite.new(registers, memory_index: memory, source_memory_index: source, data_index: data)
        end

        # @rbs function: Function
        # @rbs handler_count: Integer
        # @rbs return: CatchTarget
        def read_catch(function, handler_count)
          tag = @reader.integer
          reference = @reader.integer
          pc = @reader.integer
          depth = @reader.integer
          registers = @reader.vector("l<", 4)
          types = tag == -1 ? [] : tag_types(tag) #: Array[Symbol]
          raise Invalid unless registers.size == types.size
          registers.each_with_index do |slot, i|
            raise Invalid unless FunctionEntry.assignable?(types.fetch(i), at(function.register_types, slot))
          end
          raise Invalid unless reference == -1 || FunctionEntry.exception_ref?(at(function.register_types, reference))
          raise Invalid unless depth.between?(0, handler_count - 1)
          check_target(pc, function.bytecode.size)
          CatchTarget.new(tag, registers, reference, pc, depth)
        end

        # @rbs function: Function
        # @rbs return: void
        def check_code(function)
          code = function.bytecode
          register_count = function.register_count
          pc = 0
          while pc < code.size
            opcode, a, b, c = code[pc], code[pc + 1], code[pc + 2], code[pc + 3]
            if opcode == Lowerer::TAIL_DIRECT || opcode == Lowerer::TAIL_INDIRECT
              raise Invalid unless pc + Lowerer::WIDTH < code.size && code[pc + Lowerer::WIDTH] == RETURN && code[pc + Lowerer::WIDTH + 1] == a
              opcode = opcode == Lowerer::TAIL_DIRECT ? CALL : CALL_INDIRECT
            end
            raise Invalid unless opcode.between?(0, REGISTER_MASKS.size - 1) && opcode != PROFILE
            if opcode.between?(I32_TABLE_STORE8, I64_BYTE_LOOKUP_BR_EQ)
              length = ByteSequences.length(opcode)
              raise Invalid unless pc + length * Lowerer::WIDTH <= code.size
              head = SEQUENCE_HEADS.fetch(opcode - I32_TABLE_STORE8)
              members = Array.new(length) do |i|
                Instruction.new(code[pc + i * Lowerer::WIDTH, Lowerer::WIDTH] || raise(Invalid))
              end
              matched = ByteSequences.match(head, members[0], members[1], members[2], members[3])
              if opcode == I64_BYTE_LOOKUP_BR_EQ
                raise Invalid unless matched == I64_BYTE_LOOKUP && ByteSequences.lookup_branch?(members[3], members[4])
                raise Invalid if members[2][2] == members[0][1] || members[2][2] == members[1][1]
              else
                raise Invalid unless matched == opcode
              end
              opcode = head
            end
            mask = REGISTER_MASKS.fetch(opcode)
            raise Invalid if (mask[0] == 1 && !a.between?(0, register_count - 1)) ||
              (mask[1] == 1 && !b.between?(0, register_count - 1)) ||
              (mask[2] == 1 && !c.between?(0, register_count - 1))

            case EXTRA_OPERANDS[opcode]
            when :wrap
              if c != 0
                raise Invalid unless (c == I64_LOAD || c == I64_STORE) && pc + 2 * Lowerer::WIDTH <= code.size &&
                  code[pc + 4] == c && code[pc + 6] == a
              end
            when :jump_table
              raise Invalid unless b >= 0 && c >= 0 && b < function.jump_targets.size && c < function.jump_targets.size - b
              raise Invalid unless function.register_types.fetch(a) == :i32
            when :branch then check_target(a, code.size)
            when :conditional then check_target(b, code.size)
            when :call
              raise Invalid unless b.between?(0, function.call_site_count - 1)
              site = function.call_site(b)
              expected = site.arguments.size == 1 ? site.arguments.fetch(0) : -1
              raise Invalid unless c == expected
              check_result(function, a, site.callee.result_types)
            when :dynamic_call
              site = at(function.dynamic_sites, b)
              if opcode == CALL_HOST
                raise Invalid unless site.host_index >= 0 && c == 0
              else
                raise Invalid unless site.host_index == -1
                expected_type = site.table_index >= 0 ? :i32 : "nullable:#{@type_keys.fetch(site.type_index)}".to_sym
                raise Invalid unless FunctionEntry.assignable?(at(function.register_types, c), expected_type)
              end
              check_result(function, a, site.result_types)
            when :table
              site = at(function.table_sites, b)
              type = opcode == ELEM_DROP ? :unknown : at(@table_types, site.table)
              expected = case opcode
              when TABLE_GROW then [type, :i32]
              when TABLE_FILL then [:i32, type, :i32]
              when TABLE_SET then [:i32, type]
              when TABLE_INIT, TABLE_COPY
                other = opcode == TABLE_INIT ? at(@element_types, site.source) : at(@table_types, site.source)
                raise Invalid unless FunctionEntry.assignable?(other, type)
                [:i32, :i32, :i32]
              else
                at(@element_types, site.source) if opcode == ELEM_DROP
                [] #: Array[Symbol]
              end
              check_arguments(function, site.table_operands, expected)
              check_result(function, a, opcode == TABLE_SIZE || opcode == TABLE_GROW ? [:i32] : [])
            when :indexed
              access = at(function.indexed_accesses, c)
              raise Invalid unless at(function.register_types, b) == :i32 && at(function.register_types, a) == access.type
            when :table_get then raise Invalid unless at(@table_types, c) == function.register_types[a] && function.register_types[b] == :i32
            when :result_set
              raise Invalid unless a.between?(1, function.result_types.size - 1) && function.register_types[b] == function.result_types[a]
            when :result_get
              raise Invalid unless b.positive?
            when :return then check_result(function, a, function.result_types)
            when :handler then at(function.flat_handlers, a)
            when :depth then raise Invalid unless a.between?(0, function.flat_handlers.size)
            when :throw then at(function.throw_sites, a)
            when :atomic
              check_result(function, a, at(function.atomic_sites, b).results)
            when :bulk
              site = at(function.memory_sites, a)
              raise Invalid unless opcode == MEMORY_INIT ? site.data_index >= 0 : site.data_index == -1
            when :data_drop then raise Invalid unless a.between?(0, @data_count - 1)
            when :global_get then raise Invalid unless b.between?(0, @global_count - 1)
            when :global_set then raise Invalid unless a.between?(0, @global_count - 1)
            when :address then raise Invalid unless @has_memory && c.between?(0, 0xffffffff)
            when :memory then raise Invalid unless c.between?(0, @memory_count - 1)
            when :immediate then raise Invalid unless c.between?(0, 0xffffffff)
            when :extract then raise Invalid unless c.between?(0, (0xffffffff << 6) | 63)
            when :shift then raise Invalid unless c.between?(0, 31)
            end
            pc += Lowerer::WIDTH
          end
        end

        # @rbs tag: Integer
        # @rbs return: Array[Symbol]
        def tag_types(tag)
          at(@tags, tag).parameter_types
        end

        # @rbs function: Function
        # @rbs registers: Array[Integer]
        # @rbs types: Array[Symbol]
        # @rbs return: void
        def check_arguments(function, registers, types)
          raise Invalid unless registers.size == types.size
          registers.each_with_index do |slot, index|
            raise Invalid unless FunctionEntry.assignable?(at(function.register_types, slot), types.fetch(index))
          end
        end

        # @rbs function: Function
        # @rbs slot: Integer
        # @rbs types: Array[Symbol]
        # @rbs return: void
        def check_result(function, slot, types)
          raise Invalid unless types.empty? ? slot == -1 : at(function.register_types, slot) == types.fetch(0)
        end

        # @rbs target: Integer
        # @rbs limit: Integer
        # @rbs return: void
        def check_target(target, limit)
          raise Invalid unless target.between?(0, limit - 1) && target % Lowerer::WIDTH == 0
        end

        # @rbs [T] (Array[T] values, Integer index) -> T
        def at(values, index)
          raise Invalid unless index.between?(0, values.size - 1)
          values.fetch(index)
        end
      end

      # @rbs directory: String
      # @rbs wasm: String
      # @rbs configuration: Configuration
      # @rbs verify: Symbol
      # @rbs eager: bool
      # @rbs artifact: MIRArtifact?
      # @rbs output: String?
      def initialize(directory, wasm, configuration, verify: :checksum, eager: false, artifact: nil, output: nil)
        @artifact = artifact
        @output = output
        @configuration = configuration
        @wasm = output ? wasm : nil
        @source_digest = artifact ? artifact.source_digest : Digest::SHA256.digest(wasm)
        versions = [FORMAT_VERSION, CODE_VERSION].pack("L<2")
        # Keep prior MIR2 and snapshot identities for equivalent pass sets.
        # Newly introduced passes contribute a version only when active.
        disabled = (configuration.disabled - %i[cse fold cfg dce exit_copy licm]).uniq.sort.join(",")
        disabled += "+cse1" if configuration.enabled?(:cse)
        %i[fold cfg dce exit_copy licm].each { |pass| disabled += "+#{pass}1" if configuration.enabled?(pass) }
        key_data = versions + @source_digest + disabled
        key_data = "spinel\0".b + key_data if RUBY_ENGINE == "spinel"
        key = Digest::SHA256.digest(key_data)
        raise Wardite::LoadError, "incompatible WMIR runtime or MIR configuration" if artifact && artifact.key != key
        @key = key
        @header = MAGIC + versions + key
        @directory = File.expand_path(directory)
        @path = artifact ? artifact.path : File.join(@directory, "#{key.unpack1("H*")}.mir2")
        @verify = verify
        @eager = eager
        @decoder = nil #: Decoder?
        @entry_bytes = 0
      end

      # Report retained strings even if the file was unlinked after loading.
      # A WMIR artifact holds the directory after its decoder is released.
      # @rbs return: Integer
      def buffer_bytes
        @decoder&.buffer_bytes || @artifact&.directory_bytes&.bytesize || 0
      end

      # @rbs return: Integer
      def wmir_mapped_bytes
        @artifact&.mapped_bytes || 0
      end

      # @rbs return: Integer
      def wmir_record_bytes
        artifact = @artifact
        artifact ? artifact.payload_size - artifact.directory_bytes.bytesize : 0
      end

      # Restore against module declarations so a miss can decode and check the
      # Wasm bodies before Store initialization or any host lookup.
      # @rbs instance: Wardite::Instance
      # @rbs return: Array[Function]?
      def read_functions(instance)
        return nil if @output
        artifact = @artifact
        payload = artifact ? artifact.directory_bytes : read_verified_payload
        entries = module_entries(instance)
        decoder = Decoder.new(payload, instance, entries, artifact: artifact)
        decoder.declare(declared_layout(instance, entries.size))
        if @eager
          decoder.functions.each { |function| decoder.restore(function) }
        else
          @decoder = decoder
        end
        @entry_bytes = @header.bytesize + INTEGRITY_SIZE + payload.bytesize unless artifact
        if ENV["WARDITE_TRACE"]
          $stderr.puts(artifact ? "WMIR mapped: #{@path}" : "MIR2 cache hit: #{@path}")
        end
        decoder.functions
      rescue SystemCallError, IOError, Invalid
        raise Wardite::LoadError, "invalid WMIR function directory" if @artifact
        $stderr.puts "MIR2 cache miss: #{@path}" if ENV["WARDITE_TRACE"]
        nil
      end

      # @rbs return: bool
      def compiling_artifact?
        !@output.nil?
      end

      # @rbs function: Function
      # @rbs return: void
      def restore_function(function)
        return unless function.cache_pending

        decoder = @decoder || raise(Invalid)
        decoder.restore(function)
      rescue Invalid
        raise Wardite::EvalError, "invalid WMIR function #{function.index} in #{@path}" if @artifact
        raise Wardite::EvalError, "invalid MIR2 function #{function.index} in #{@path}. Delete this cache file and retry."
      end

      # @rbs return: void
      def restore_all
        decoder = @decoder
        return unless decoder

        decoder.functions.each { |function| restore_function(function) }
        @decoder = nil
      end

      # @rbs instance: Wardite::Instance
      # @rbs ir: IR
      # @rbs return: void
      def write_ir(instance, ir)
        layout = encode_layout(instance, ir.entries)
        table = Writer.new
        table.integers(ir.functions.size)
        records = Writer.new
        offset = 8 + 8 * ir.functions.size + layout.bytesize
        ir.functions.each do |function|
          start = records.bytes.bytesize
          records.function(function)
          table.integers(offset + start, records.bytes.bytesize - start)
          if @header.bytesize + INTEGRITY_SIZE + offset + records.bytes.bytesize > MAX_BYTES
            raise Wardite::LoadError, "WMIR exceeds the MIR size limit" if @output
            return
          end
        end
        table.integers(layout.bytesize)
        payload = table.bytes
        payload << layout
        payload << records.bytes
        output = @output
        if output
          MIRArtifact.write(output, @wasm || raise(Invalid), @source_digest, key, @configuration, offset, payload)
          @wasm = nil
          return
        end
        FileUtils.mkdir_p(@directory)
        length = [payload.bytesize].pack("Q<")
        prefix = @header + length + MIRCache.sample_checksum(payload, length) + Digest::SHA256.digest(payload)
        MIRCache.publish(@directory, @path, prefix, payload)
        @entry_bytes = prefix.bytesize + payload.bytesize
      rescue SystemCallError, IOError
        raise if @output
        # Cache I/O is optional once the normal build has succeeded.
        nil
      end

      private

      # @rbs instance: Wardite::Instance
      # @rbs return: Array[FunctionEntry]
      def module_entries(instance)
        imports = instance.import_section.imports
        types = instance.type_section
        entries = [] #: Array[FunctionEntry]
        imports.each_with_index do |import, index|
          params = types&.defined_types&.[](import.sig_index)
          results = types&.defined_results&.[](import.sig_index)
          raise Invalid unless params && results
          entries << FunctionEntry.new(:host, params, results, -1, index)
        end
        instance.each_defined_function do |params, results, _body|
          entries << FunctionEntry.new(:defined, params, results, entries.size - imports.size, -1)
        end
        entries
      rescue Wardite::LoadError
        # Keep the usual Wasm validation path and its errors on a miss.
        raise Invalid
      end

      # @rbs return: String
      def read_verified_payload
        header_size = @header.bytesize
        prefix_size = header_size + INTEGRITY_SIZE
        contents = MIRCache.read_contents(@path, @header, prefix_size)
        length = [contents.bytesize - prefix_size].pack("Q<")
        raise Invalid unless contents.byteslice(header_size, LENGTH_SIZE) == length

        payload = contents.byteslice(prefix_size..) || raise(Invalid)
        digest_offset = header_size + LENGTH_SIZE
        if @verify == :sha256
          digest_offset += DIGEST_SIZE
          digest = Digest::SHA256.digest(payload)
        else
          digest = MIRCache.sample_checksum(payload, length)
        end
        raise Invalid unless contents.byteslice(digest_offset, DIGEST_SIZE) == digest
        payload
      end

      # @rbs payload: String
      # @rbs length: String
      # @rbs return: String
      def self.sample_checksum(payload, length)
        size = payload.bytesize
        return Digest::SHA256.digest(length + payload) if size <= 2 * SAMPLE_EDGE

        sample = length.dup
        sample << (payload.byteslice(0, SAMPLE_EDGE) || raise(Invalid))
        offset = SAMPLE_STEP
        while offset < size
          sample << (payload.byteslice(offset, SAMPLE_BLOCK) || raise(Invalid))
          offset += SAMPLE_STEP
        end
        sample << (payload.byteslice(size - SAMPLE_EDGE, SAMPLE_EDGE) || raise(Invalid))
        Digest::SHA256.digest(sample)
      end

      # Opening without blocking keeps a FIFO from stalling the start of a run.
      # @rbs path: String
      # @rbs header: String
      # @rbs prefix_size: Integer
      # @rbs return: String
      def self.read_contents(path, header, prefix_size)
        contents = File.open(path, File::RDONLY | File::NONBLOCK) do |file|
          stat = file.stat
          raise Invalid unless stat.file? && stat.size <= MAX_BYTES
          file.binmode
          contents = file.read(stat.size) || raise(Invalid)
          raise Invalid unless file.eof?
          contents
        end
        raise Invalid unless contents.bytesize.between?(prefix_size, MAX_BYTES) && contents.start_with?(header)
        contents
      end

      # Exclusive creation protects a concurrent writer's temporary file.
      # Close the file before publishing it under the cache key.
      # @rbs directory: String
      # @rbs destination: String
      # @rbs prefix: String
      # @rbs payload: String
      # @rbs return: void
      # @rbs source: String?
      def self.publish(directory, destination, prefix, payload, source = nil)
        path = File.join(directory, ".wardite-#{SecureRandom.hex(16)}.tmp")
        file = File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600)
        begin
          file.binmode
          file.write(prefix)
          file.write(payload)
          file.write(source) if source
          file.close
          File.rename(path, destination)
        ensure
          file.close unless file.closed?
          File.unlink(path) if File.exist?(path)
        end
      end

      # @rbs instance: Wardite::Instance
      # @rbs count: Integer
      # @rbs return: Writer
      def layout_header(instance, count)
        writer = Writer.new
        imports = instance.import_section.imports
        writer.integers(imports.size, count)
        imports.each do |import|
          writer.integers(import.module_name.bytesize, import.name.bytesize)
          writer.bytes << import.module_name.b << import.name.b
        end
        writer
      end

      # Many functions share a type index. Encode the declared signature once
      # per type when comparing the live module with the serialized IR layout.
      # @rbs instance: Wardite::Instance
      # @rbs count: Integer
      # @rbs return: String
      def declared_layout(instance, count)
        writer = layout_header(instance, count)
        imports = instance.import_section.imports
        signatures = [] #: Array[String]
        types = instance.type_section
        if types
          types.defined_types.each_with_index do |params, i|
            signature = Writer.new
            signature.types(params)
            signature.types(types.defined_results.fetch(i))
            signatures << signature.bytes
          end
        end
        imports.each_with_index do |import, index|
          writer.integers(-1, index)
          writer.bytes << signatures.fetch(import.sig_index)
        end
        instance.function_section&.func_indices&.each_with_index do |type, index|
          writer.integers(index, -1)
          writer.bytes << signatures.fetch(type)
        end
        writer.bytes
      end

      # Include the module's import identities, and every function's signature
      # and index mapping. The live entries and hosts are always linked afresh.
      # @rbs instance: Wardite::Instance
      # @rbs entries: Array[FunctionEntry]
      # @rbs return: String
      def encode_layout(instance, entries)
        writer = layout_header(instance, entries.size)
        entries.each do |entry|
          writer.integers(entry.defined_index, entry.host_index)
          writer.types(entry.parameter_types)
          writer.types(entry.result_types)
        end
        writer.bytes
      end
    end
  end
end
