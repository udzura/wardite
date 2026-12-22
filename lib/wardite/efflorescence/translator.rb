# frozen_string_literal: true
# rbs_inline: enabled

module Wardite
  module Efflorescence
    # The operand/control stacks exist only during translation. Execution uses
    # typed register banks, absolute PCs and explicit per-frame handler stacks.
    class Translator
      class Control
        attr_reader :kind #: Symbol
        attr_reader :parameters #: Array[Integer]
        attr_reader :entry_stack #: Array[Integer]
        attr_reader :start_pc #: Integer
        attr_reader :result_types #: Array[Symbol]
        attr_reader :result_registers #: Array[Integer]
        attr_reader :patches #: Array[Integer]
        attr_reader :catch_patches #: Array[Wardite::Efflorescence::CatchTarget]
        attr_reader :handler_depth #: Integer
        attr_reader :entry_reachable #: bool
        attr_accessor :polymorphic #: bool
        attr_accessor :has_branch #: bool
        attr_accessor :false_patch #: Integer
        attr_accessor :else_seen #: bool
        attr_accessor :then_reachable #: bool

        # @rbs kind: Symbol
        # @rbs entry_stack: Array[Integer]
        # @rbs start_pc: Integer
        # @rbs result_types: Array[Symbol]
        # @rbs result_registers: Array[Integer]
        # @rbs handler_depth: Integer
        # @rbs reachable: bool
        def initialize(kind, entry_stack, start_pc, result_types, result_registers, handler_depth, reachable)
          @kind, @entry_stack, @start_pc = kind, entry_stack.dup, start_pc
          @result_types, @result_registers = result_types, result_registers
          @handler_depth, @entry_reachable = handler_depth, reachable
          @parameters = [] #: Array[Integer]
          @patches, @catch_patches = [], []
          @has_branch, @else_seen, @then_reachable = false, false, false
          @false_patch = -1
          @polymorphic = false
        end
      end

      BINARY = {
        i32_add: Opcode::I32_ADD, i32_sub: Opcode::I32_SUB, i32_mul: Opcode::I32_MUL,
        i32_xor: Opcode::I32_XOR, i32_shl: Opcode::I32_SHL, i32_shr_u: Opcode::I32_SHR_U,
        i32_eq: Opcode::I32_EQ, i32_ne: Opcode::I32_NE, i32_lts: Opcode::I32_LTS,
        i32_ltu: Opcode::I32_LTU, i32_gts: Opcode::I32_GTS, i32_gtu: Opcode::I32_GTU,
        i32_les: Opcode::I32_LES, i32_leu: Opcode::I32_LEU, i32_ges: Opcode::I32_GES,
        i32_geu: Opcode::I32_GEU, i32_div_s: Opcode::I32_DIV_S, i32_div_u: Opcode::I32_DIV_U,
        i32_rem_s: Opcode::I32_REM_S, i32_rem_u: Opcode::I32_REM_U,
        i32_and: Opcode::I32_AND, i32_or: Opcode::I32_OR, i32_shr_s: Opcode::I32_SHR_S,
        i32_rotl: Opcode::I32_ROTL, i32_rotr: Opcode::I32_ROTR
      }.freeze
      UNARY = { i32_eqz: Opcode::I32_EQZ, i32_clz: Opcode::I32_CLZ,
                i32_ctz: Opcode::I32_CTZ, i32_popcnt: Opcode::I32_POPCNT,
                i32_extend8_s: Opcode::I32_EXTEND8_S, i32_extend16_s: Opcode::I32_EXTEND16_S }.freeze

      I64_ALU = {
        i64_eqz: Opcode::I64_EQZ,
        i32_wrap_i64: Opcode::I32_WRAP_I64,
        i64_eq: Opcode::I64_EQ,
        i64_ne: Opcode::I64_NE,
        i64_lts: Opcode::I64_LTS,
        i64_ltu: Opcode::I64_LTU,
        i64_gts: Opcode::I64_GTS,
        i64_gtu: Opcode::I64_GTU,
        i64_les: Opcode::I64_LES,
        i64_leu: Opcode::I64_LEU,
        i64_ges: Opcode::I64_GES,
        i64_geu: Opcode::I64_GEU,
        i64_clz: Opcode::I64_CLZ,
        i64_ctz: Opcode::I64_CTZ,
        i64_popcnt: Opcode::I64_POPCNT,
        i64_extend8_s: Opcode::I64_EXTEND8_S,
        i64_extend16_s: Opcode::I64_EXTEND16_S,
        i64_extend32_s: Opcode::I64_EXTEND32_S,
        i64_extend_i32_s: Opcode::I64_EXTEND_I32_S,
        i64_extend_i32_u: Opcode::I64_EXTEND_I32_U,
        i64_and: Opcode::I64_AND,
        i64_or: Opcode::I64_OR,
        i64_xor: Opcode::I64_XOR,
        i64_shl: Opcode::I64_SHL,
        i64_shr_s: Opcode::I64_SHR_S,
        i64_shr_u: Opcode::I64_SHR_U,
        i64_rotl: Opcode::I64_ROTL,
        i64_rotr: Opcode::I64_ROTR,
        i64_add: Opcode::I64_ADD,
        i64_sub: Opcode::I64_SUB,
        i64_mul: Opcode::I64_MUL,
        i64_div_s: Opcode::I64_DIV_S,
        i64_div_u: Opcode::I64_DIV_U,
        i64_rem_s: Opcode::I64_REM_S,
        i64_rem_u: Opcode::I64_REM_U,
      }.freeze

      # Natural alignment exponents; alignment is a hint, not an address rule.
      FLOAT_ALU = {
        f32_eq: Opcode::F32_EQ,
        f32_ne: Opcode::F32_NE,
        f32_lt: Opcode::F32_LT,
        f32_gt: Opcode::F32_GT,
        f32_le: Opcode::F32_LE,
        f32_ge: Opcode::F32_GE,
        f32_abs: Opcode::F32_ABS,
        f32_neg: Opcode::F32_NEG,
        f32_ceil: Opcode::F32_CEIL,
        f32_floor: Opcode::F32_FLOOR,
        f32_trunc: Opcode::F32_TRUNC,
        f32_nearest: Opcode::F32_NEAREST,
        f32_sqrt: Opcode::F32_SQRT,
        f32_add: Opcode::F32_ADD,
        f32_sub: Opcode::F32_SUB,
        f32_mul: Opcode::F32_MUL,
        f32_div: Opcode::F32_DIV,
        f32_min: Opcode::F32_MIN,
        f32_max: Opcode::F32_MAX,
        f32_copysign: Opcode::F32_COPYSIGN,
        f64_eq: Opcode::F64_EQ,
        f64_ne: Opcode::F64_NE,
        f64_lt: Opcode::F64_LT,
        f64_gt: Opcode::F64_GT,
        f64_le: Opcode::F64_LE,
        f64_ge: Opcode::F64_GE,
        f64_abs: Opcode::F64_ABS,
        f64_neg: Opcode::F64_NEG,
        f64_ceil: Opcode::F64_CEIL,
        f64_floor: Opcode::F64_FLOOR,
        f64_trunc: Opcode::F64_TRUNC,
        f64_nearest: Opcode::F64_NEAREST,
        f64_sqrt: Opcode::F64_SQRT,
        f64_add: Opcode::F64_ADD,
        f64_sub: Opcode::F64_SUB,
        f64_mul: Opcode::F64_MUL,
        f64_div: Opcode::F64_DIV,
        f64_min: Opcode::F64_MIN,
        f64_max: Opcode::F64_MAX,
        f64_copysign: Opcode::F64_COPYSIGN,
        i32_trunc_f32_s: Opcode::I32_TRUNC_F32_S,
        i32_trunc_f32_u: Opcode::I32_TRUNC_F32_U,
        i32_trunc_f64_s: Opcode::I32_TRUNC_F64_S,
        i32_trunc_f64_u: Opcode::I32_TRUNC_F64_U,
        i64_trunc_f32_s: Opcode::I64_TRUNC_F32_S,
        i64_trunc_f32_u: Opcode::I64_TRUNC_F32_U,
        i64_trunc_f64_s: Opcode::I64_TRUNC_F64_S,
        i64_trunc_f64_u: Opcode::I64_TRUNC_F64_U,
        i32_trunc_sat_f32_s: Opcode::I32_TRUNC_SAT_F32_S,
        i32_trunc_sat_f32_u: Opcode::I32_TRUNC_SAT_F32_U,
        i32_trunc_sat_f64_s: Opcode::I32_TRUNC_SAT_F64_S,
        i32_trunc_sat_f64_u: Opcode::I32_TRUNC_SAT_F64_U,
        i64_trunc_sat_f32_s: Opcode::I64_TRUNC_SAT_F32_S,
        i64_trunc_sat_f32_u: Opcode::I64_TRUNC_SAT_F32_U,
        i64_trunc_sat_f64_s: Opcode::I64_TRUNC_SAT_F64_S,
        i64_trunc_sat_f64_u: Opcode::I64_TRUNC_SAT_F64_U,
        f32_convert_i32_s: Opcode::F32_CONVERT_I32_S,
        f32_convert_i32_u: Opcode::F32_CONVERT_I32_U,
        f32_convert_i64_s: Opcode::F32_CONVERT_I64_S,
        f32_convert_i64_u: Opcode::F32_CONVERT_I64_U,
        f64_convert_i32_s: Opcode::F64_CONVERT_I32_S,
        f64_convert_i32_u: Opcode::F64_CONVERT_I32_U,
        f64_convert_i64_s: Opcode::F64_CONVERT_I64_S,
        f64_convert_i64_u: Opcode::F64_CONVERT_I64_U,
        f32_demote_f64: Opcode::F32_DEMOTE_F64,
        f64_promote_f32: Opcode::F64_PROMOTE_F32,
        i32_reinterpret_f32: Opcode::I32_REINTERPRET_F32,
        i64_reinterpret_f64: Opcode::I64_REINTERPRET_F64,
        f32_reinterpret_i32: Opcode::F32_REINTERPRET_I32,
        f64_reinterpret_i64: Opcode::F64_REINTERPRET_I64,
      }.freeze #: Hash[Symbol, Integer]

      MEMORY_WIDTHS = { i32_load: 2, i32_load8_s: 0, i32_load8_u: 0,
                        i32_load16_s: 1, i32_load16_u: 1,
                        i32_store: 2, i32_store8: 0, i32_store16: 1,
                        i64_load: 3, i64_load8_s: 0, i64_load8_u: 0,
                        i64_load16_s: 1, i64_load16_u: 1, i64_load32_s: 2, i64_load32_u: 2,
                        i64_store: 3, i64_store8: 0, i64_store16: 1, i64_store32: 2,
                        f32_load: 2, f32_store: 2, f64_load: 3, f64_store: 3 }.freeze
      MEMORY_OPCODES = { i32_load: Opcode::I32_LOAD, i32_load8_s: Opcode::I32_LOAD8_S,
                         i32_load8_u: Opcode::I32_LOAD8_U, i32_load16_s: Opcode::I32_LOAD16_S,
                         i32_load16_u: Opcode::I32_LOAD16_U, i32_store: Opcode::I32_STORE,
                         i32_store8: Opcode::I32_STORE8, i32_store16: Opcode::I32_STORE16,
                         i64_load: Opcode::I64_LOAD,
                         i64_load8_s: Opcode::I64_LOAD8_S,
                         i64_load8_u: Opcode::I64_LOAD8_U,
                         i64_load16_s: Opcode::I64_LOAD16_S,
                         i64_load16_u: Opcode::I64_LOAD16_U,
                         i64_load32_s: Opcode::I64_LOAD32_S,
                         i64_load32_u: Opcode::I64_LOAD32_U,
                         i64_store: Opcode::I64_STORE,
                         i64_store8: Opcode::I64_STORE8,
                         i64_store16: Opcode::I64_STORE16,
                         i64_store32: Opcode::I64_STORE32,
                         f32_load: Opcode::F32_LOAD, f32_store: Opcode::F32_STORE,
                         f64_load: Opcode::F64_LOAD, f64_store: Opcode::F64_STORE }.freeze
      STORE_CODES = (MEMORY_WIDTHS.keys + %i[global_get global_set memory_size memory_grow memory_init memory_copy memory_fill]).freeze

      # @rbs @source: Wardite::Efflorescence::Translator::ModuleSource
      # @rbs @instance: Wardite::Instance
      # @rbs @entries: Array[Wardite::Efflorescence::FunctionEntry]
      # @rbs @stack: Array[Integer]
      # @rbs @controls: Array[Wardite::Efflorescence::Translator::Control]
      # @rbs @constants: Hash[Integer, Integer]
      # @rbs @i64_constants: Hash[Integer, Integer]?
      # @rbs @f32_constants: Hash[Integer, Integer]?
      # @rbs @f64_constants: Hash[Integer, Integer]?
      # @rbs @function: Wardite::Efflorescence::Function
      # @rbs @reachable: bool
      # @rbs @wasm_pc: Integer
      # @rbs @handler_depth: Integer

      # @rbs instance: Wardite::Instance
      # @rbs source: ModuleSource
      # @rbs entries: Array[FunctionEntry]
      # @rbs pack: bool
      def initialize(instance, source = ModuleSource.new(instance), entries = [], pack: false)
        @pack = pack
        @source = source
        @inspection_types = nil #: Wardite::TypeSection?
        @instance = instance
        @entries = entries
        @stack, @controls = [], []
        @constants = {}
        @i64_constants = nil
        @f32_constants = nil
        @f64_constants = nil
        @reachable, @wasm_pc, @handler_depth = true, 0, 0
        @function = Function.new(0, [], [], 0)
      end

      # @rbs return: Wardite::Efflorescence::IR
      def link
        hosts = [] #: Array[Wardite::Efflorescence::HostFunction]
        defined_count = 0
        entries = @instance.store.funcs.map do |function|
          if function.is_a?(Wardite::ExternalFunction)
            entry = FunctionEntry.new(:host, function.callsig, function.retsig, -1, hosts.size)
            callable = function.callable #: Wardite::_WasmCallable & Object
            unless callable.respond_to?(:call)
              raise Wardite::LoadError, "import #{function.name} is not callable"
            end
            unboxed_wasi = nil
            if RUBY_ENGINE != "spinel"
              wasi = @instance.wasi
              if wasi && wasi.equal?(function.target_module) && wasi.is_a?(Wardite::Efflorescence::WasiSnapshotPreview1)
                unboxed_wasi = Wardite::Efflorescence::WasiSnapshotPreview1.unboxed_callable(wasi, function)
              end
            end
            hosts << HostFunction.new(function, entry, callable, unboxed_wasi)
            entry
          else
            entry = FunctionEntry.new(:defined, function.callsig, function.retsig, defined_count, -1)
            defined_count += 1
            entry
          end
        end
        IR.new([], entries: entries, hosts: hosts)
      end

      # @rbs linked: Wardite::Efflorescence::IR
      # @rbs return: Wardite::Efflorescence::IR
      def translate(linked = link)
        @entries = linked.entries
        trace = ENV["WARDITE_TRACE"]
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC) if trace
        configured = ENV["WARDITE_MIR_WORKERS"]
        # CRuby serializes Ruby translation under the GVL. On Spinel, avoid
        # starting helpers for tiny modules unless explicitly requested.
        workers = if configured
          configured.to_i.clamp(1, 8)
        elsif RUBY_ENGINE == "spinel" && @entries.size - linked.hosts.size >= 32
          (ENV["SPINEL_WORKERS"] || "8").to_i.clamp(1, 8)
        else
          1
        end
        functions = if workers > 1
          translate_parallel(workers)
        else
          translate_range(0, @entries.size)
        end
        if started
          elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
          $stderr.puts "semantic MIR translation: #{elapsed}"
        end
        IR.new(functions, entries: @entries, hosts: linked.hosts)
      end

      # Partition in module order by decoded instruction count. Each translator
      # owns its stacks and output. Only linked declarations are shared.
      # @rbs workers: Integer
      # @rbs return: Array[Function]
      def translate_parallel(workers)
        store = @instance.store.funcs
        total = 0
        store.each { |wasm| total += wasm.code_body.instruction_count if wasm.is_a?(Wardite::WasmFunction) }
        target = (total + workers - 1) / workers
        starts = [0]
        accumulated = 0
        store.each_with_index do |wasm, index|
          next unless wasm.is_a?(Wardite::WasmFunction)
          if accumulated >= target && accumulated > 0 && starts.size < workers
            starts << index
            accumulated = 0
          end
          accumulated += wasm.code_body.instruction_count
        end
        threads = [] #: Array[Thread]
        begin
          (starts.size - 1).times do |i|
            threads << start_translation(starts.fetch(i), starts.fetch(i + 1))
          end
          tail = translate_range(starts.last || 0, store.size)
        ensure
          # Wait for every worker even when several ranges fail. The earliest
          # range in module order has the same error as serial translation.
          error = nil #: StandardError?
          threads.each do |thread|
            begin
              thread.join
            rescue StandardError => failure
              error ||= failure
            end
          end
          raise error if error
        end
        functions = [] #: Array[Function]
        threads.each { |thread| functions.concat(thread.value) }
        functions.concat(tail)
      end

      # @rbs first: Integer
      # @rbs limit: Integer
      # @rbs return: Thread
      def start_translation(first, limit)
        worker = Translator.new(@instance, @source, @entries, pack: @pack)
        Thread.new do
          Thread.current.report_on_exception = false
          worker.translate_range(first, limit)
        end
      end

      # @rbs first: Integer
      # @rbs limit: Integer
      # @rbs return: Array[Function]
      def translate_range(first, limit)
        functions = [] #: Array[Function]
        index = first
        while index < limit
          wasm = @instance.store.funcs.fetch(index)
          if wasm.is_a?(Wardite::WasmFunction)
            function = translate_function(wasm, index, @entries.fetch(index).defined_index)
            function.pack_instructions! if @pack
            functions << function
          end
          index += 1
        end
        functions
      end

      # Replay the original declarations without re-linking host functions,
      # executing start, or consulting live global/memory/table slots.
      # @rbs linked: IR
      # @rbs bytes: String
      # @rbs return: IR
      def translate_source(linked, bytes)
        @entries = linked.entries
        types = @source.block_types
        bodies = BinaryLoader.decode_code_section(bytes, false, types, compact: true).func_codes
        functions = [] #: Array[Wardite::Efflorescence::Function]
        linked.entries.each_with_index do |entry, index|
          next unless entry.kind == :defined
          body = bodies.fetch(entry.defined_index)
          body.check_features(types)
          wasm = Wardite::WasmFunction.new(entry.parameter_types, entry.result_types, body)
          functions << translate_function(wasm, index, functions.size)
        end
        IR.new(functions, entries: linked.entries, hosts: linked.hosts)
      end

      # @rbs wasm: Wardite::WasmFunction
      # @rbs index: Integer
      # @rbs pool_index: Integer
      # @rbs return: Wardite::Efflorescence::Function
      def translate_function(wasm, index, pool_index)
        FunctionEntry.check_signature(wasm.callsig, wasm.retsig, "function #{index}") unless wasm.retsig.size > 1
        unless wasm.locals_type.all? { |type| FunctionEntry.numeric_type?(type) || FunctionEntry.reference?(type) }
          raise UnsupportedFeature, "Efflorescence: function #{index} has unsupported locals"
        end
        locals = [] #: Array[Symbol]
        wasm.locals_type.each_with_index { |type, i| wasm.locals_count.fetch(i).times { locals << type } }
        initialized = (wasm.callsig + locals).each_with_index.map do |type, i|
          i < wasm.callsig.size || !FunctionEntry.reference?(type) || type != FunctionEntry.non_nullable(type)
        end
        # Newly initialized locals cease to be definite at else/end.
        assignments = [] #: Array[Integer]
        scopes = [] #: Array[Integer]
        @function = Function.new(index, wasm.callsig, wasm.retsig, locals.size, local_types: locals, pool_index: pool_index)
        @stack, @controls = [], []
        @constants = {}
        @i64_constants = nil
        @f32_constants = nil
        @f64_constants = nil
        @reachable, @handler_depth = true, 0
        @controls << new_control(:function, wasm.retsig)
        body = wasm.code_body
        compact = body.translation_body
        operands = [] #: Array[Wardite::operandItem]
        body.instruction_count.times do |pc|
          @wasm_pc = pc
          fail_translation("instruction after function end") if @controls.empty?
          if compact
            code = compact.read(pc, operands)
          else
            instruction = body.body.fetch(pc)
            code, operands = instruction[1], instruction[2]
          end
          if (code == :memory_init || code == :data_drop) && !@source.has_data_count
            raise Wardite::LoadError, "data count section required"
          end
          validate_store_instruction(code, operands) if STORE_CODES.include?(code)
          if BINARY.key?(code)
            right, left = pop_typed(:i32), pop_typed(:i32)
            dst = register
            emit([BINARY.fetch(code), dst, left, right]) if @reachable
            @stack << dst
            next
          elsif UNARY.key?(code)
            source = pop_typed(:i32)
            dst = register
            emit([UNARY.fetch(code), dst, source]) if @reachable
            @stack << dst
            next
          end
          case code
          when :block, :loop, :if, :try_table
            scopes << assignments.size
            block = operands[0]
            fail_translation("expected block signature") unless block.is_a?(Wardite::Block)
            unless (block.parameter_types + block.result_types).all? { |type| FunctionEntry.numeric_type?(type) || FunctionEntry.reference?(type) }
              raise UnsupportedFeature, context("unsupported block signature")
            end
            condition = code == :if ? pop_typed(:i32) : -1
            snapshot_locals if @reachable
            parameters = block.parameter_types.reverse.map do |type|
              value = pop_typed(type)
              value < 0 ? register(type) : value
            end.reverse
            if code == :loop && !parameters.empty?
              slots = block.parameter_types.map { |type| register(type) }
              parallel_copy(slots, parameters) if @reachable
              parameters = slots
            end
            control = new_control(code, block.result_types)
            control.parameters.concat(parameters)
            @stack.concat(parameters)
            if code == :if && @reachable
              control.false_patch = emit([Opcode::BR_IF_ZERO, condition, -1])
            elsif code == :try_table
              @function.uses_eh = true
              clauses = operands[1]
              fail_translation("expected catch clauses") unless clauses.is_a?(Wardite::OperandVector)
              descriptor = make_handler(vector_entries(clauses))
              id = @function.handlers.size
              @function.handlers << descriptor
              emit([Opcode::EH_ENTER, id]) if @reachable
              @handler_depth += 1
            end
            @function.uses_eh = true if block.result_types.include?(:exnref)
            @controls << control
          when :else
            initialized[assignments.pop || raise] = false while assignments.size > scopes.fetch(-1)
            else_control
          when :end
            boundary = scopes.pop || 0
            initialized[assignments.pop || raise] = false while assignments.size > boundary
            end_control
          when :i32_load, :i32_load8_s, :i32_load8_u, :i32_load16_s, :i32_load16_u,
               :i32_store, :i32_store8, :i32_store16,
               :i64_load, :i64_load8_s, :i64_load8_u, :i64_load16_s, :i64_load16_u, :i64_load32_s, :i64_load32_u,
               :i64_store, :i64_store8, :i64_store16, :i64_store32,
               :f32_load, :f64_load, :f32_store, :f64_store
            opcode = MEMORY_OPCODES.fetch(code)
            offset = integer_operand(operands[1])
            store_type = Opcode::EXTENDED_STORE_TYPES[opcode]
            type = store_type || Opcode::EXTENDED_LOAD_TYPES[opcode] || :i32
            @function.uses_i64 = true if type == :i64
            @function.uses_float = true if FloatBits.float_type?(type)
            writing = store_type || code == :i32_store || code == :i32_store8 || code == :i32_store16
            if operands[2]
              memory = integer_operand(operands[2])
              descriptor = IndexedAccess.new(memory, offset, MEMORY_WIDTHS.fetch(code), code.to_s.end_with?("_s"), type)
              offset = @function.indexed_accesses.size
              @function.indexed_accesses << descriptor
              opcode = writing ? Opcode::INDEXED_STORE : Opcode::INDEXED_LOAD
            end
            if writing
              value = pop_typed(type)
              address = pop_typed(:i32)
              emit([opcode, value, address, offset]) if @reachable
            else
              address = pop_typed(:i32)
              dst = register(type)
              emit([opcode, dst, address, offset]) if @reachable
              @stack << dst
            end
          when :atomic
            translate_atomic(operands)
          when :data_drop
            index = integer_operand(operands[0])
            fail_translation("invalid data index #{index}") unless index.between?(0, @source.data_segments - 1)
            @function.uses_store = true
            emit([Opcode::DATA_DROP, index]) if @reachable
          when :memory_init, :memory_copy, :memory_fill
            length, source, destination = pop_typed(:i32), pop_typed(:i32), pop_typed(:i32)
            next unless @reachable
            data_index = code == :memory_init ? integer_operand(operands[0]) : -1
            memory = integer_operand(operands[code == :memory_init ? 1 : 0])
            other = code == :memory_copy ? integer_operand(operands[1]) : 0
            site = MemorySite.new([destination, source, length], memory_index: memory, source_memory_index: other, data_index: data_index)
            id = @function.memory_sites.size
            @function.memory_sites << site
            opcode = case code
                     when :memory_init then Opcode::MEMORY_INIT
                     when :memory_copy then Opcode::MEMORY_COPY
                     else Opcode::MEMORY_FILL
                     end
            emit([opcode, id])
          when :memory_size, :memory_grow
            source = code == :memory_grow ? pop_typed(:i32) : -1
            dst = register
            memory = integer_operand(operands[0])
            words = code == :memory_grow ? [Opcode::MEMORY_GROW, dst, source] : [Opcode::MEMORY_SIZE, dst]
            unless memory.zero?
              words << 0 if code == :memory_size
              words << memory
            end
            emit(words) if @reachable
            @stack << dst
          when :global_get, :global_set
            index = integer_operand(operands[0])
            type = @source.globals.fetch(index).type
            @function.uses_i64 = true if type == :i64
            @function.uses_float = true if FloatBits.float_type?(type)
            if code == :global_get
              dst = register(type)
              opcode = case type
                       when :i64 then Opcode::I64_GLOBAL_GET
                       when :f32 then Opcode::F32_GLOBAL_GET
                       when :f64 then Opcode::F64_GLOBAL_GET
                       else FunctionEntry.exception_ref?(type) ? Opcode::EXN_GLOBAL_GET : Opcode::GLOBAL_GET
                       end
              emit([opcode, dst, index]) if @reachable
              @stack << dst
            else
              source = pop_typed(type)
              opcode = case type
                       when :i64 then Opcode::I64_GLOBAL_SET
                       when :f32 then Opcode::F32_GLOBAL_SET
                       when :f64 then Opcode::F64_GLOBAL_SET
                       else FunctionEntry.exception_ref?(type) ? Opcode::EXN_GLOBAL_SET : Opcode::GLOBAL_SET
                       end
              emit([opcode, index, source]) if @reachable
            end
          when :local_get, :local_set, :local_tee
            local = integer_operand(operands[0])
            fail_translation("invalid local index #{local}") unless local >= 0 && local < @function.parameter_count + @function.local_count
            if code == :local_get
              fail_translation("uninitialized local #{local}") unless initialized.fetch(local)
              @stack << local
            else
              assignments << local unless initialized.fetch(local)
              initialized[local] = true
              source = pop_typed(type_of(local))
              if @reachable
                preserve_local(local)
                copy_value(local, source) unless local == source
              end
              @stack << local if code == :local_tee
            end
          when :table_get
            table = integer_operand(operands[0])
            element = @source.table_types[table]
            fail_translation("unknown table #{table}") unless element
            source = pop_typed(:i32)
            dst = register(element)
            emit([Opcode::TABLE_GET, dst, source, table]) if @reachable
            @stack << dst
          when :table_set, :table_size, :table_grow, :table_fill, :table_copy, :table_init, :elem_drop
            table_instruction(code, operands)
          when :ref_as_non_null, :br_on_null, :br_on_non_null
            source = pop_value
            type = type_of(source)
            fail_translation("expected reference") unless type == :unknown || FunctionEntry.reference?(type)
            refined = register(FunctionEntry.non_nullable(type))
            if code == :ref_as_non_null
              emit([Opcode::REF_AS_NON_NULL, refined, source]) if @reachable
              @stack << refined
            else
              target = label(integer_operand(operands[0]))
              non_null_branch = code == :br_on_non_null
              fail_translation("expected reference branch result") if non_null_branch && label_types(target).empty?
              @stack << refined if non_null_branch
              sources = top_values(label_types(target))
              @stack.pop if non_null_branch
              if @reachable
                condition = register
                emit([Opcode::REF_IS_NULL, condition, source])
                skip = emit([non_null_branch ? Opcode::BR_IF : Opcode::BR_IF_ZERO, condition, -1])
                emit([Opcode::REF_AS_NON_NULL, refined, source]) if non_null_branch
                branch(target, sources)
                patch(skip, @function.instructions.size)
                emit([Opcode::REF_AS_NON_NULL, refined, source]) unless non_null_branch
              end
              payload = non_null_branch ? label_types(target).take(sources.size - 1) : label_types(target)
              payload.reverse_each { |t| pop_typed(t) }
              payload.each_with_index do |t, i|
                value = register(t)
                copy_value(value, sources.fetch(i)) if @reachable
                @stack << value
              end
              @stack << refined unless non_null_branch
            end
          when :ref_is_null
            source = pop_value
            type = type_of(source)
            unless type == :unknown || FunctionEntry.reference?(type)
              fail_translation("ref.is_null requires a reference")
            end
            dst = register
            emit([Opcode::REF_IS_NULL, dst, source]) if @reachable
            @stack << dst
          when :ref_null
            heap = integer_operand(operands[0])
            type = BinaryLoader.reference_type(0x63, heap, @source.block_types)
            @stack << @function.allocate_constant(0, type: type)
          when :ref_func
            target = integer_operand(operands[0])
            key = @source.function_types[target]
            fail_translation("undeclared function reference") unless key && @source.declared_functions.include?(target)
            @stack << @function.allocate_constant(target + 1, type: "ref:#{key}".to_sym)
          when :i32_const, :i64_const
            immediate = integer_operand(operands[0])
            if code == :i64_const
              @function.uses_i64 = true
              @stack << constant(I64Arithmetic.normalize(immediate), :i64)
            else
              @stack << constant(immediate & 0xffffffff)
            end
          when :f32_const, :f64_const
            operand = operands[0]
            type = code == :f32_const ? :f32 : :f64
            unless operand.is_a?(FloatImmediate) && operand.type == type
              fail_translation("invalid float immediate")
            end
            @stack << constant(operand.bits, type)
          when :br, :br_if
            target = label(integer_operand(operands[0]))
            condition = code == :br_if ? pop_typed(:i32) : -1
            types = label_types(target)
            sources = top_values(types)
            unless @reachable
              if code == :br
                mark_unreachable
              else
                types.size.times { pop_value }
                @stack.concat(target.kind == :loop ? target.parameters : target.result_registers)
              end
              next
            end
            if code == :br_if && (types.size > 0 || @handler_depth != target.handler_depth)
              skip = emit([Opcode::BR_IF_ZERO, condition, -1])
              branch(target, sources)
              patch(skip, @function.instructions.size)
              types.each_with_index do |type, i|
                source = sources.fetch(i)
                next if type_of(source) == type
                widened = register(type)
                copy_value(widened, source)
                @stack[@stack.size - types.size + i] = widened
              end
            else
              branch(target, sources, condition)
            end
            mark_unreachable if code == :br
          when :br_table
            depths = operands[0]
            fail_translation("expected branch table") unless depths.is_a?(Wardite::OperandVector)
            targets = vector_entries(depths).map { |depth| label(depth) }
            default = label(integer_operand(operands[1]))
            types = label_types(default)
            selector = pop_typed(:i32)
            sources = top_values(types)
            targets.each do |target|
              signature = label_types(target)
              fail_translation("inconsistent br_table label arity") unless signature.size == types.size
              top_values(signature)
            end
            unless @reachable
              mark_unreachable
              next
            end
            # Reuse the usual branch path for each distinct label, including
            # parallel result copies, loop parameters and handler trimming.
            if targets.size >= 4
              words = [Opcode::BR_TABLE, selector]
              emit(words)
              entries = {} #: Hash[Integer, Integer]
              targets << default
              targets.each do |target|
                key = target.object_id
                unless entries.key?(key)
                  entries[key] = @function.instructions.size
                  branch(target, sources)
                end
                words << entries.fetch(key)
              end
              mark_unreachable
              next
            end
            # Fold repeated power-of-two prefixes before expanding comparisons.
            # Keep the original length check because out-of-range indices take the default.
            period = 1
            while period * 2 <= targets.size
              if targets.each_with_index.all? { |target, i| target.equal?(targets.fetch(i % period)) }
                in_range = register
                emit([Opcode::I32_LTU, in_range, selector, constant(targets.size)])
                skip = emit([Opcode::BR_IF, in_range, -1])
                branch(default, sources)
                patch(skip, @function.instructions.size)
                reduced = register
                emit([Opcode::I32_AND, reduced, selector, constant(period - 1)])
                selector = reduced
                targets = targets.take(period)
                break
              end
              period *= 2
            end
            targets.each_with_index do |target, i|
              next if target.equal?(default)
              comparison = register
              emit([Opcode::I32_EQ, comparison, selector, constant(i)])
              skip = emit([Opcode::BR_IF_ZERO, comparison, -1])
              branch(target, sources)
              patch(skip, @function.instructions.size)
            end
            branch(default, sources)
            mark_unreachable
          when :select, :select_t
            condition, right, left = pop_typed(:i32), pop_value, pop_value
            if code == :select_t
              signature = operands[0]
              fail_translation("select requires one result type") unless operands.size == 1 && signature.is_a?(Wardite::Block)
              type = signature.result_types.fetch(0)
              unless (left < 0 || FunctionEntry.assignable?(type_of(left), type)) && (right < 0 || FunctionEntry.assignable?(type_of(right), type))
                fail_translation("select operand type mismatch")
              end
            else
              type = right < 0 ? type_of(left) : type_of(right)
              unless (FunctionEntry.numeric_type?(type) || type == :unknown) && (left < 0 || type_of(left) == type)
                fail_translation("select requires matching numeric operands")
              end
            end
            dst = type == :unknown ? -1 : register(type)
            @stack << dst
            next unless @reachable
            copy_value(dst, right)
            skip = emit([Opcode::BR_IF_ZERO, condition, -1])
            copy_value(dst, left)
            patch(skip, @function.instructions.size)
          when :call, :return_call
            index = integer_operand(operands[0])
            fail_translation("invalid call target #{index}") if index < 0
            callee = @entries[index]
            fail_translation("invalid call target #{index}") unless callee
            FunctionEntry.check_signature(callee.parameter_types, callee.result_types, "function #{index}")
            tail = code == :return_call
            check_tail_results(callee.result_types) if tail
            @function.uses_dynamic_calls = true if callee.kind == :host
            arguments = callee.parameter_types.reverse.map { |type| pop_typed(type) }.reverse
            dst = callee.result_types.empty? ? -1 : register(callee.result_types.fetch(0))
            @stack << dst if dst >= 0
            unless @reachable
              append_call_results(callee.result_types) if callee.result_types.size > 1
              mark_unreachable if tail
              next
            end
            if tail
              @function.uses_eh = true
              emit([Opcode::EH_TRIM, 0])
            end
            if callee.kind == :host
              id = @function.dynamic_sites.size
              @function.dynamic_sites << DynamicCallSite.new(callee.host_index, arguments, callee.parameter_types, callee.result_types)
              emit([Opcode::CALL_HOST, dst, id, 0])
            else
              emit([Opcode::CALL, dst, index] + arguments)
            end
            append_call_results(callee.result_types) if callee.result_types.size > 1
            if tail
              emit_return(@stack.last(callee.result_types.size))
              mark_unreachable
            end
          when :call_indirect, :return_call_indirect, :call_ref, :return_call_ref
            type_index = integer_operand(operands[0])
            by_ref = code == :call_ref || code == :return_call_ref
            table_index = by_ref ? -1 : integer_operand(operands[1])
            unless by_ref
              table_type = @source.table_types[table_index]
              fail_translation("call_indirect requires funcref table #{table_index}") unless table_type && FunctionEntry.function_ref?(table_type)
            end
            type = @source.types[type_index] if type_index >= 0
            fail_translation("invalid indirect call type index #{type_index}") unless type && @source.type_keys.fetch(type_index).start_with?("f")
            FunctionEntry.check_signature(type.callsig, type.retsig, "type #{type_index}")
            @function.uses_dynamic_calls = true
            tail = code == :return_call_indirect || code == :return_call_ref
            check_tail_results(type.retsig) if tail
            selector = pop_typed(by_ref ? "nullable:#{@source.type_keys.fetch(type_index)}".to_sym : :i32)
            arguments = type.callsig.reverse.map { |param| pop_typed(param) }.reverse
            dst = type.retsig.empty? ? -1 : register(type.retsig.fetch(0))
            @stack << dst if dst >= 0
            unless @reachable
              append_call_results(type.retsig) if type.retsig.size > 1
              mark_unreachable if tail
              next
            end
            if tail
              @function.uses_eh = true
              emit([Opcode::EH_TRIM, 0])
            end
            id = @function.dynamic_sites.size
            @function.dynamic_sites << DynamicCallSite.new(-1, arguments, type.callsig, type.retsig, table_index: table_index, type_index: type_index)
            emit([Opcode::CALL_INDIRECT, dst, id, selector])
            append_call_results(type.retsig) if type.retsig.size > 1
            if tail
              emit_return(@stack.last(type.retsig.size))
              mark_unreachable
            end
          when :throw
            tag_index = integer_operand(operands[0])
            tag = tag_at(tag_index)
            @function.uses_eh = true
            payload = tag.parameter_types.reverse.map { |type| pop_typed(type) }.reverse
            if @reachable
              id = @function.throw_sites.size
              @function.throw_sites << ThrowSite.new(tag_index, payload)
              emit([Opcode::THROW, id])
            end
            mark_unreachable
          when :throw_ref
            @function.uses_eh = true
            reference = pop_typed(:exnref)
            emit([Opcode::THROW_REF, reference]) if @reachable
            mark_unreachable
          when :return
            sources = top_values(@function.result_types)
            emit_return(sources) if @reachable
            mark_unreachable
          when :unreachable
            emit([Opcode::TRAP]) if @reachable
            mark_unreachable
          when :drop
            pop_value
          when :nop
          else
            opcode = I64_ALU[code] || FLOAT_ALU[code]
            raise UnsupportedFeature, context("unsupported instruction #{code}") unless opcode
            types = Opcode.extended_alu_types(opcode) || raise(TranslationError, context("missing ALU signature"))
            if opcode >= Opcode::F32_EQ
              @function.uses_float = true
            else
              @function.uses_i64 = true
            end
            sources = types.drop(1).reverse.map { |type| pop_typed(type) }.reverse
            dst = register(types.fetch(0))
            emit([opcode, dst] + sources) if @reachable
            @stack << dst
          end
        end
        FunctionEntry.check_signature(wasm.callsig, wasm.retsig, "function #{index}") if wasm.retsig.size > 1
        fail_translation("missing function end") unless @controls.empty?
        body.release_translation_body(@inspection_types ||= @source.block_types) if compact
        @function
      end

      private

      # @rbs operands: Array[Wardite::operandItem]
      # @rbs return: void
      def translate_atomic(operands)
        operation = integer_operand(operands[0])
        alignment = integer_operand(operands[1])
        offset = integer_operand(operands[2])
        memory = integer_operand(operands[3])
        site = AtomicSite.new(operation, memory, offset, [])
        unless operation == AtomicSite::FENCE
          check_memory_index(memory)
          fail_translation("invalid atomic alignment") unless alignment == site.alignment
          fail_translation("invalid memory offset") unless offset.between?(0, 0xffffffff)
        end
        parameters = site.parameters
        results = site.results
        @function.uses_store = true
        @function.uses_i64 = true if parameters.include?(:i64) || results.include?(:i64)
        parameters.reverse_each { |type| site.sources << pop_typed(type) }
        site.sources.reverse!
        dst = results.empty? ? -1 : register(results.fetch(0))
        if @reachable
          id = @function.atomic_sites.size
          @function.atomic_sites << site
          emit([Opcode::ATOMIC, dst, id])
        end
        @stack << dst if dst >= 0
      end

      # Validate even dead instructions before deciding whether to emit MIR.
      # @rbs code: Symbol
      # @rbs operands: Array[Wardite::operandItem]
      # @rbs return: void
      def validate_store_instruction(code, operands)
        @function.uses_store = true
        if code == :global_get || code == :global_set
          index = integer_operand(operands[0])
          global = index >= 0 ? @source.globals[index] : nil
          fail_translation("invalid global index #{index}") unless global
          case global.type
          when :i32
            fail_translation("global initializer type mismatch") unless global.value.is_a?(Wardite::I32)
          when :i64
            fail_translation("global initializer type mismatch") unless global.value.is_a?(Wardite::I64)
          when :f32
            fail_translation("global initializer type mismatch") unless global.value.is_a?(Wardite::F32)
          when :f64
            fail_translation("global initializer type mismatch") unless global.value.is_a?(Wardite::F64)
          else
            fail_translation("global initializer type mismatch") unless global.valid_value?
          end
          fail_translation("global.set on immutable global #{index}") if code == :global_set && !global.mutable
          return
        end
        fail_translation("memory instruction requires memory 0") unless @source.has_memory
        alignment = MEMORY_WIDTHS[code]
        if alignment
          check_memory_index(integer_operand(operands[2])) if operands[2]
          hint = integer_operand(operands[0])
          offset = integer_operand(operands[1])
          fail_translation("invalid memory alignment") unless hint >= 0 && hint <= alignment
          fail_translation("invalid memory offset") unless offset >= 0 && offset <= 0xffffffff
        elsif code == :memory_init
          data_index = integer_operand(operands[0])
          count = @source.data_segments
          fail_translation("invalid data index #{data_index}") unless data_index >= 0 && data_index < count
          check_memory_index(integer_operand(operands[1]))
        elsif code == :memory_copy
          check_memory_index(integer_operand(operands[0]))
          check_memory_index(integer_operand(operands[1]))
        else
          check_memory_index(integer_operand(operands[0]))
        end
      end

      # @rbs index: Integer
      # @rbs return: void
      def check_memory_index(index)
        fail_translation("unknown memory #{index}") unless index.between?(0, @source.memory_count - 1)
      end

      # @rbs value: Wardite::operandItem?
      # @rbs return: Integer
      def integer_operand(value)
        fail_translation("expected integer operand") unless value.is_a?(Integer)
        value
      end

      # @rbs code: Symbol
      # @rbs operands: Array[Wardite::operandItem]
      # @rbs return: void
      def table_instruction(code, operands)
        first = integer_operand(operands[0])
        table = code == :table_init ? integer_operand(operands[1]) : first
        element = @source.table_types[table]
        fail_translation("unknown table #{table}") unless element || code == :elem_drop
        source = -1
        types = [] #: Array[Symbol]
        opcode = case code
        when :elem_drop, :table_init
          source = first
          segment = @source.element_types[source]
          fail_translation("unknown elem segment") unless segment
          if code == :elem_drop
            table = -1
            Opcode::ELEM_DROP
          else
            fail_translation("table.init type mismatch") unless element && FunctionEntry.assignable?(segment, element)
            types = [:i32, :i32, :i32]
            Opcode::TABLE_INIT
          end
        when :table_copy
          source = integer_operand(operands[1])
          other = @source.table_types[source]
          fail_translation("table.copy type mismatch") unless element && other && FunctionEntry.assignable?(other, element)
          types = [:i32, :i32, :i32]
          Opcode::TABLE_COPY
        when :table_fill
          types = [:i32, element || :unknown, :i32]
          Opcode::TABLE_FILL
        when :table_grow
          types = [element || :unknown, :i32]
          Opcode::TABLE_GROW
        when :table_set
          types = [:i32, element || :unknown]
          Opcode::TABLE_SET
        else Opcode::TABLE_SIZE
        end
        sources = types.reverse.map { |type| pop_typed(type) }.reverse
        dst = opcode == Opcode::TABLE_GROW || opcode == Opcode::TABLE_SIZE ? register : -1
        if @reachable
          index = @function.table_sites.size
          @function.table_sites << TableSite.new(table, source, sources)
          emit([opcode, dst, index])
        end
        @stack << dst if dst >= 0
      end

      # @rbs type: Symbol
      # @rbs return: Integer
      def register(type = :i32)
        @function.allocate_register(0, type: type)
      end

      # @rbs value: Integer
      # @rbs return: Integer
      # @rbs type: Symbol
      def constant(value, type = :i32)
        constants = case type
                    when :i64 then @i64_constants ||= {} #: Hash[Integer, Integer]
                    when :f32 then @f32_constants ||= {} #: Hash[Integer, Integer]
                    when :f64 then @f64_constants ||= {} #: Hash[Integer, Integer]
                    else @constants
                    end
        # Keep the lookup on the original integer-keyed table in Spinel.
        bits = Integer(value)
        cached = constants[bits]
        return cached if cached
        slot = @function.allocate_constant(bits, type: type)
        constants[bits] = slot
        slot
      end

      # @rbs kind: Symbol
      # @rbs types: Array[Symbol]
      # @rbs return: Wardite::Efflorescence::Translator::Control
      def new_control(kind, types)
        Control.new(kind, @stack, @function.instructions.size, types, types.map { |type| register(type) }, @handler_depth, @reachable)
      end

      # @rbs instruction: Array[Integer]
      # @rbs return: Integer
      def emit(instruction)
        position = @function.instructions.size
        @function.instructions << Instruction.new(instruction)
        position
      end

      # @rbs pc: Integer
      # @rbs target: Integer
      # @rbs return: void
      def patch(pc, target)
        instruction = @function.instructions.fetch(pc)
        instruction[instruction.size - 1] = target
      end

      # @rbs return: Integer
      def pop_value
        control = @controls.last || raise(TranslationError, "missing control")
        if @stack.size == control.entry_stack.size
          return -1 if control.polymorphic
          fail_translation("operand stack underflow")
        end
        @stack.pop || raise(TranslationError, "missing operand")
      end

      # @rbs types: Array[Symbol]
      # @rbs return: void
      def check_tail_results(types)
        expected = @function.result_types
        unless types.size == expected.size && types.each_with_index.all? { |t, i| FunctionEntry.assignable?(t, expected.fetch(i)) }
          fail_translation("tail call result type mismatch")
        end
      end

      # @rbs register: Integer
      # @rbs return: Symbol
      def type_of(register)
        register < 0 ? :unknown : @function.register_types.fetch(register)
      end

      # @rbs type: Symbol
      # @rbs return: Integer
      def pop_typed(type)
        value = pop_value
        fail_translation("expected #{type}, got #{type_of(value)}") unless value < 0 || FunctionEntry.assignable?(type_of(value), type)
        value
      end

      # @rbs destination: Integer
      # @rbs source: Integer
      # @rbs return: void
      def copy_value(destination, source)
        fail_translation("copy type mismatch") unless FunctionEntry.assignable?(type_of(source), type_of(destination))
        emit([FunctionEntry.exception_ref?(type_of(source)) ? Opcode::COPY_REF : Opcode::COPY, destination, source])
      end

      # @rbs destinations: Array[Integer]
      # @rbs sources: Array[Integer]
      # @rbs return: void
      def parallel_copy(destinations, sources)
        if sources.size > 1
          sources = sources.map do |source|
            temp = register(type_of(source))
            copy_value(temp, source)
            temp
          end
        end
        destinations.each_with_index { |dst, i| copy_value(dst, sources.fetch(i)) }
      end

      # @rbs local: Integer
      # @rbs return: void
      def preserve_local(local)
        return unless @stack.include?(local)
        snapshot = register(type_of(local))
        copy_value(snapshot, local)
        @stack.map! { |source| source == local ? snapshot : source }
      end

      # @rbs return: void
      def snapshot_locals
        @stack.dup.each { |source| preserve_local(source) if source < @function.parameter_count + @function.local_count }
      end

      # @rbs depth: Integer
      # @rbs return: Wardite::Efflorescence::Translator::Control
      def label(depth)
        fail_translation("invalid branch depth #{depth}") unless depth >= 0 && depth < @controls.size
        @controls.fetch(@controls.size - 1 - depth)
      end

      # @rbs target: Wardite::Efflorescence::Translator::Control
      # @rbs return: Array[Symbol]
      def label_types(target)
        target.kind == :loop ? target.parameters.map { |slot| type_of(slot) } : target.result_types
      end

      # @rbs types: Array[Symbol]
      # @rbs return: Array[Integer]
      def top_values(types)
        return [] if types.empty?

        control = @controls.last || raise(TranslationError, "missing control")
        available = @stack.size - control.entry_stack.size
        if available < types.size
          fail_translation("operand stack underflow") unless control.polymorphic
          values = Array.new(types.size - available, -1) + @stack.last(available)
        else
          values = @stack.last(types.size)
        end
        values.each_with_index do |value, i|
          fail_translation("branch result type mismatch") if value >= 0 && !FunctionEntry.assignable?(type_of(value), types.fetch(i))
        end
        values
      end

      # @rbs target: Wardite::Efflorescence::Translator::Control
      # @rbs sources: Array[Integer]
      # @rbs condition: Integer
      # @rbs return: void
      def branch(target, sources, condition = -1)
        parallel_copy(target.kind == :loop ? target.parameters : target.result_registers, sources)
        emit([Opcode::EH_TRIM, target.handler_depth]) if @handler_depth != target.handler_depth
        pc = target.kind == :loop ? target.start_pc : -1
        position = emit(condition < 0 ? [Opcode::BR, pc] : [Opcode::BR_IF, condition, pc])
        unless target.kind == :loop
          target.patches << position
          target.has_branch = true
        end
      end

      # @rbs index: Integer
      # @rbs return: Wardite::Efflorescence::Tag
      def tag_at(index)
        fail_translation("invalid tag index #{index}") if index < 0
        @source.tags[index] || raise(TranslationError, context("invalid tag index #{index}"))
      end

      # Give Spinel a concrete receiver for entries on a mixed operand.
      # @rbs vector: Wardite::OperandVector
      # @rbs return: Array[Integer]
      def vector_entries(vector)
        vector.entries
      end

      # Catch labels resolve before pushing the try_table's own label.
      # @rbs clauses: Array[Integer]
      # @rbs return: Wardite::Efflorescence::HandlerDescriptor
      def make_handler(clauses)
        targets = [] #: Array[Wardite::Efflorescence::CatchTarget]
        clauses.each_slice(3) do |clause|
          kind, tag_index, depth = clause.fetch(0), clause.fetch(1), clause.fetch(2)
          target = label(depth)
          types = kind <= 1 ? tag_at(tag_index).parameter_types.dup : [] #: Array[Symbol]
          reference = kind == 1 || kind == 3
          types << :non_null_exn if reference
          fail_translation("catch payload/label type mismatch") unless types.size == label_types(target).size && types.each_with_index.all? { |type, i| FunctionEntry.assignable?(type, label_types(target).fetch(i)) }
          destinations = (target.kind == :loop ? target.parameters : target.result_registers).dup #: Array[Integer]
          ref = reference ? (destinations.pop || raise(TranslationError, "missing reference result")) : -1
          entry = CatchTarget.new(tag_index, destinations, ref, target.kind == :loop ? target.start_pc : -1, target.handler_depth)
          if target.kind != :loop
            target.catch_patches << entry
            target.has_branch = true if @reachable
          end
          targets << entry
        end
        HandlerDescriptor.new(targets)
      end

      # @rbs control: Wardite::Efflorescence::Translator::Control
      # @rbs return: void
      def finish_arm(control)
        height = @stack.size - control.entry_stack.size
        fail_translation("incorrect stack height at end") if height > control.result_types.size
        sources = top_values(control.result_types)
        parallel_copy(control.result_registers, sources) if @reachable && !sources.empty?
      end

      # @rbs return: void
      def else_control
        control = @controls.last || raise(TranslationError, "unexpected else")
        fail_translation("unexpected else") unless control.kind == :if && !control.else_seen
        finish_arm(control)
        control.then_reachable = @reachable
        control.patches << emit([Opcode::BR, -1]) if @reachable
        patch(control.false_patch, @function.instructions.size) if control.false_patch >= 0
        control.else_seen = true
        control.polymorphic = false
        @stack = control.entry_stack + control.parameters
        @reachable = control.entry_reachable
      end

      # @rbs return: void
      def end_control
        control = @controls.last || raise(TranslationError, "unexpected end")
        else_control if control.kind == :if && !control.else_seen && !control.parameters.empty?
        finish_arm(control)
        if control.kind == :try_table
          @handler_depth = control.handler_depth
          emit([Opcode::EH_TRIM, @handler_depth]) if @reachable
        end
        if control.kind == :if && !control.else_seen
          fail_translation("result-bearing if requires else") unless control.result_types.empty?
          patch(control.false_patch, @function.instructions.size) if control.false_patch >= 0
          @reachable ||= control.entry_reachable
        end
        @controls.pop
        pc = @function.instructions.size
        control.patches.each { |position| patch(position, pc) }
        control.catch_patches.each { |entry| entry.target_pc = pc }
        @stack = control.entry_stack.dup + control.result_registers
        @reachable = @reachable || control.has_branch || control.then_reachable
        if control.kind == :function
          emit_return(control.result_registers)
        end
      end

      # @rbs types: Array[Symbol]
      # @rbs return: void
      def append_call_results(types)
        types.each_with_index do |type, i|
          next if i == 0
          slot = register(type)
          emit([Opcode::RESULT_GET, slot, i]) if @reachable
          @stack << slot
        end
      end

      # @rbs sources: Array[Integer]
      # @rbs return: void
      def emit_return(sources)
        sources.each_with_index { |source, i| emit([Opcode::RESULT_SET, i, source]) if i > 0 }
        emit([Opcode::RETURN, sources.fetch(0, -1)])
      end

      # @rbs return: void
      def mark_unreachable
        control = @controls.last || raise(TranslationError, "missing control")
        control.polymorphic = true
        @stack = control.entry_stack.dup
        @reachable = false
      end

      # @rbs message: String
      # @rbs return: String
      def context(message)
        "Efflorescence: function #{@function.index}, Wasm PC #{@wasm_pc}: #{message}"
      end

      # @rbs message: String
      # @rbs return: bot
      def fail_translation(message)
        raise TranslationError, context(message)
      end
    end
  end
end
