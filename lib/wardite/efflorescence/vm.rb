# frozen_string_literal: true
# rbs_inline: enabled

module Wardite
  module Efflorescence
    class VM
      MAX_CALL_FRAMES = 8192

      # Spinel accepts -D WARDITE_MAX_CALLER_SLOTS=... at build time.
      # @type const WARDITE_MAX_CALLER_SLOTS: Integer

      MAX_CALLER_SLOTS = Integer(
        defined?(WARDITE_MAX_CALLER_SLOTS) ? WARDITE_MAX_CALLER_SLOTS : 1024 * 1024
      )
      raise ArgumentError, "WARDITE_MAX_CALLER_SLOTS must be positive" unless MAX_CALLER_SLOTS > 0

      attr_reader :instance #: Wardite::Instance
      # @rbs @preparer: FunctionPreparer?
      attr_reader :metrics #: Wardite::Efflorescence::Metrics
      attr_reader :mir_cache_hit #: bool
      attr_reader :mir_cache #: Wardite::Efflorescence::MIRCache?
      # Records a startup snapshot before the first WASI call outside its allowlist.
      attr_accessor :snapshot #: Wardite::Efflorescence::Snapshot?

      # @rbs @inspection_links: Wardite::Efflorescence::IR?
      # @rbs @semantic_ir: Wardite::Efflorescence::IR?
      # @rbs @optimized_ir: Wardite::Efflorescence::IR?
      # @rbs @global_slots: Array[Integer]?
      # @rbs @memory_accesses: Array[Wardite::Efflorescence::StoreAccess]
      # @rbs @global_bits: Array[Integer]
      # @rbs @jit: SpinelJIT?

      # @rbs instance: Wardite::Instance
      # @rbs mir_cse: bool
      # @rbs enabled_optimizations: Array[Symbol]
      # @rbs disabled_optimizations: Array[Symbol]
      # @rbs profile: bool
      # @rbs mir_cache: Wardite::Efflorescence::MIRCache?
      # @rbs cached_functions: Array[Function]?
      # @rbs source_code: String?
      # @rbs eager_mir: bool
      # @rbs cache_checked: bool
      def initialize(instance, disabled_optimizations: [], enabled_optimizations: [], mir_cse: false, profile: false, mir_cache: nil, cached_functions: nil, cache_checked: false, source_code: nil, eager_mir: false)
        @returned_exception = nil #: ExceptionValue?
        @extra_results = [] #: Array[Integer]
        @table_state_changed = false
        @external_references = [] #: Array[Wardite::ExternalReference]
        @foreign_references = [] #: Array[Wardite::FunctionReference]
        @instance = instance
        @store_access = StoreAccess.new(instance.store)
        @memory_accesses = [] #: Array[Wardite::Efflorescence::StoreAccess]
        instance.store.memories.each_index { |i| @memory_accesses << (i.zero? ? @store_access : StoreAccess.new(instance.store, i)) }
        @global_bits = []
        # The same host global can be imported under multiple names.
        @global_slots = nil
        if instance.import_section.global_imports.size > 1
          first = {} #: Hash[Integer, Integer]
          slots = instance.store.globals.each_with_index.map { |g, i| first[g.object_id] ||= i }
          @global_slots = slots if first.size < slots.size
        end
        @has_globals = !instance.store.globals.empty?
        @function_indices = {} #: Hash[Integer, Integer]
        # Retain the original objects so IDs stay valid even if a host edits
        # Store.funcs. Spinel cannot use an identity Hash for these objects.
        @indirect_functions = [] #: Array[Wardite::WasmFunction | Wardite::ExternalFunction]
        unless instance.store.tables.empty?
          @indirect_functions = instance.store.funcs.dup
          @indirect_functions.each_with_index { |function, index| @function_indices[function.object_id] = index }
        end
        @configuration = Configuration.new(disabled_optimizations, enabled: enabled_optimizations, cse: mir_cse)
        @reuse_frames = @configuration.enabled?(:frames)
        @profiling = profile
        @jit = if RUBY_ENGINE == "spinel" && ENV["WARDITE_MIR_JIT"] == "1" && !profile && !instance.store.memories.any?(&:shared?) && SpinelJIT::Native.wardite_jit_supported != 0
          SpinelJIT.new
        end
        # Experimental Spinel interpreter path. Calls, grow and traps must
        # leave the borrowed memory view before entering ordinary dispatch.
        @integer_runs = RUBY_ENGINE == "spinel" && ENV["WARDITE_MIR_INTEGER_RUNS"] == "1" &&
          !@profiling && !@jit && @reuse_frames && instance.store.memories.size == 1 &&
          !instance.store.memories.fetch(0).shared?
        @metrics = Metrics.new
        @semantic_ir = @optimized_ir = nil
        @mir_cache = mir_cache
        @snapshot = nil
        @live_calls = 0
        @table_pool = nil #: FramePool?
        @can_call_block = false
        @module_source = Translator::ModuleSource.new(instance, source_code)
        lazy = !eager_mir && !mir_cache && !source_code.nil?
        translator = Translator.new(instance, @module_source, pack: lazy)
        linked = translator.link
        @inspection_links = source_code ? linked.copy : nil
        if mir_cache && !profile && !cache_checked
          cached_functions = mir_cache.read_functions(instance)
        end
        @mir_cache_hit = !cached_functions.nil?
        @preparer = nil
        @ir = if cached_functions
          IR.new(cached_functions, entries: linked.entries, hosts: linked.hosts)
        elsif lazy
          translator.translate(linked)
        else
          build_mir(translator.translate(linked), profile, @module_source.code.nil?)
        end
        if cached_functions || lazy
          @preparer = FunctionPreparer.new(@ir, @configuration, @module_source.tags, profile, mir_cache)
        end
        start = instance.start_section
        if start
          raise Wardite::InvalidModule, "unknown function" if start.func_index >= @ir.entries.size
          entry = @ir.entry_at(start.func_index)
          unless entry.parameter_types.empty? && entry.result_types.empty?
            raise Wardite::InvalidModule, "start function must have no parameters or results"
          end
        end
        mir_cache.write_ir(instance, @ir) if mir_cache && !profile && !@mir_cache_hit
      end

      # @rbs index: Integer
      # @rbs return: void
      def run_start(index)
        execute(@ir.entry_at(index), [])
      end

      # Inspecting the executable IR requests every uncached function body.
      # MIR2 consumers can still inspect pending cache slots individually.
      # @rbs return: Wardite::Efflorescence::IR
      def ir
        prepare_all unless @mir_cache_hit
        @ir
      end

      # @rbs return: void
      def prepare_all
        preparer = @preparer
        @ir.functions.each { |function| preparer.prepare(function) } if preparer
      end

      # FunctionSlot installs kwemu blocks with a single numeric entry. No
      # imported functions or globals means only a foreign indirect call can
      # observe the caller's globals. Publish them at that boundary instead.
      # @rbs return: void
      def prepare_table_block
        prepare_all
        return if @has_globals || @profiling || @jit || !@reuse_frames
        return unless @ir.entries.size == 1 && @ir.functions.size == 1
        function = @ir.defined_at(0)
        return unless function.parameter_types == [:i64, :i64, :i64, :i64] && function.result_types == [:i64]
        return unless function.calls.empty? && !function.uses_eh
        @can_call_block = true
      end

      # Use verified register indices directly. Only the idle pool is shared
      # with execute. Suspended and reentrant calls keep independent stacks.
      # @rbs owner: VM
      # @rbs registers: Array[Integer]
      # @rbs args: Array[Integer]
      # @rbs return: Integer?
      def call_table_block(owner, registers, args)
        return nil unless @can_call_block && @live_calls == 0
        pools = new_pools
        pools[0] = @table_pool
        @table_pool = nil
        pool = pool_at(pools, 0)
        frame = pool.acquire(-1)
        frames = [frame]
        @live_calls += 1
        begin
          frame.caller_slots = 0
          out = frame.registers
          out[0] = registers.fetch(args.fetch(0))
          out[1] = registers.fetch(args.fetch(1))
          out[2] = registers.fetch(args.fetch(2))
          out[3] = registers.fetch(args.fetch(3))
          execute_flat(frame, pools, frames, @metrics, owner)
        rescue Wardite::UncaughtWasmException => error
          raise Wardite::LinkedWasmException, error.exception_value
        ensure
          @live_calls -= 1
          # Normal RETURN already popped and released the root.
          frames.each { |active| pool.release(active) }
          @table_pool = pool if pool.created == 1
        end
      end

      # @rbs return: void
      def publish_globals
        write_globals if @has_globals
      end

      # @rbs return: void
      def reload_globals
        read_globals if @has_globals
      end

      # Logical payload sizes for this runtime. Inspecting @ir directly keeps
      # lazy preparation, cache restoration and inspection views untouched.
      MIR_WORD_BYTES = 8

      # @rbs return: Hash[Symbol, Integer]
      def memory_stats
        linear = 0
        seen = {} #: Hash[Integer, bool]
        @instance.store.memories.each do |memory|
          next if seen[memory.object_id]
          seen[memory.object_id] = true
          linear += memory.bytesize
        end

        prepared = 0
        bytecode = 0
        instructions = 0
        metadata = 0
        @ir.functions.each do |function|
          words = function.bytecode_words
          prepared += 1 if words > 0 && !function.cache_pending
          bytecode += words
          instructions += function.instruction_words
          metadata += function.metadata_words
        end
        {
          linear_memory_bytes: linear,
          prepared_functions: prepared,
          pending_functions: @ir.functions.size - prepared,
          mir_bytecode_bytes: bytecode * MIR_WORD_BYTES,
          mir_instruction_bytes: instructions * MIR_WORD_BYTES,
          mir_metadata_bytes: metadata * MIR_WORD_BYTES,
          mir_cache_entry_bytes: @mir_cache&.entry_bytes || 0,
          mir_cache_buffer_bytes: @mir_cache&.buffer_bytes || 0,
          wmir_mapped_bytes: @mir_cache&.wmir_mapped_bytes || 0,
          wmir_record_bytes: @mir_cache&.wmir_record_bytes || 0,
          jit_code_bytes: @jit&.code_bytes || 0
        }
      end

      LINKED_CODE_KEYS = %i[
        prepared_functions pending_functions mir_bytecode_bytes
        mir_instruction_bytes mir_metadata_bytes jit_code_bytes
      ].freeze #: Array[Symbol]

      # Generated modules often import the caller's table and memory. Visit
      # only direct function references and count each foreign instance once.
      # @rbs return: Hash[Symbol, Integer]
      def linked_memory_stats
        totals = {} #: Hash[Symbol, Integer]
        LINKED_CODE_KEYS.each { |key| totals[key] = 0 }
        seen = {} #: Hash[Integer, bool]
        @instance.store.tables.each do |table|
          table.refs.each do |ref|
            next unless ref.is_a?(Wardite::FunctionReference)
            owner = ref.instance
            next if owner.equal?(@instance) || seen[owner.object_id]
            seen[owner.object_id] = true
            stats = owner.runtime.memory_stats
            LINKED_CODE_KEYS.each { |key| totals[key] += stats.fetch(key) }
          end
        end
        totals[:linked_instances] = seen.size
        totals
      end

      # Build both inspection views on first access. Execution keeps its own IR.
      # @rbs return: Wardite::Efflorescence::IR
      def semantic_ir
        restore_inspection_ir unless @semantic_ir
        @semantic_ir || raise(Wardite::EvalError, "missing semantic MIR")
      end

      # @rbs return: Wardite::Efflorescence::IR
      def optimized_ir
        restore_inspection_ir unless @optimized_ir
        @optimized_ir || raise(Wardite::EvalError, "missing optimized MIR")
      end

      # @rbs name: String|Symbol
      # @rbs return: bool
      def callable?(name)
        export = @instance.export_section.exports[name.to_s]
        !!export && export.kind == 0
      end

      # @rbs index: Integer
      # @rbs return: FunctionEntry
      def table_entry(index)
        @ir.entry_at(index)
      end

      # @rbs index: Integer
      # @rbs return: String
      def table_type_key(index)
        @module_source.function_types.fetch(index)
      end

      attr_reader :table_state_changed #: bool

      # Reference handles belong to one VM. Transfer their referents across instances.
      # @rbs type: Symbol
      # @rbs bits: Integer
      # @rbs return: (Wardite::FunctionReference | Wardite::ExternalReference)?
      def exported_reference(type, bits)
        return nil if bits.zero?
        return function_reference(bits) if FunctionEntry.function_ref?(type)
        @external_references.fetch(bits - 1)
      end

      # @rbs source: VM
      # @rbs type: Symbol
      # @rbs bits: Integer
      # @rbs return: Integer
      def transfer_value(source, type, bits)
        return bits if bits.zero? || !FunctionEntry.reference?(type)
        value = source.exported_reference(type, bits)
        value.is_a?(Wardite::FunctionReference) ? reference_bits(value) : external_reference_bits(value)
      end

      # @rbs index: Integer
      # @rbs arguments: Array[Integer]
      # @rbs return: Array[Integer]
      def call_table_function(index, arguments)
        entry = @ir.entry_at(index)
        first = execute(entry, arguments, true)
        values = [] #: Array[Integer]
        if first
          values << first
          (entry.result_types.size - 1).times { |i| values << @extra_results.fetch(i) }
        end
        values
      end

      # @rbs name: String | Symbol
      # @rbs arguments: Array[Object?]
      # @rbs return: Task
      def task(name, arguments)
        Task.new(self, name, arguments)
      end

      # Box the result once, at the Ruby boundary.
      # @rbs name: String|Symbol
      # @rbs arguments: Array[Object?]
      # @rbs return: Wardite::wasmValue | Array[Wardite::wasmValue] | Wardite::FunctionReference | Wardite::ExternalReference | ExceptionValue | nil
      def call(name, arguments)
        entry = export_entry(name)
        result = execute_public(entry, arguments)
        return nil if result.nil?
        type = entry.result_types.fetch(0)
        return result.zero? ? nil : @external_references.fetch(result - 1) if type == :externref || type == :non_null_extern
        return function_reference(result) if FunctionEntry.function_ref?(type)
        return @returned_exception if FunctionEntry.exception_ref?(type)
        return nil if FunctionEntry.reference?(type)
        if entry.result_types.size > 1
          return entry.result_types.map.with_index { |t, i| box_result(t, i == 0 ? result : @extra_results.fetch(i - 1)) }
        end
        box_result(type, result)
      end

      # Integers retain their register representation. Floats cross as Ruby Float.
      # @rbs name: String|Symbol
      # @rbs arguments: Array[Object?]
      # @rbs return: (Integer | Float | Array[Integer | Float] | Wardite::FunctionReference | Wardite::ExternalReference | ExceptionValue)?
      def call_unboxed(name, arguments)
        entry = export_entry(name)
        result = execute_public(entry, arguments)
        return nil if result.nil?
        type = entry.result_types.fetch(0)
        return result.zero? ? nil : @external_references.fetch(result - 1) if type == :externref || type == :non_null_extern
        return function_reference(result) if FunctionEntry.function_ref?(type)
        return @returned_exception if FunctionEntry.exception_ref?(type)
        return nil if FunctionEntry.reference?(type)
        if entry.result_types.size > 1
          return entry.result_types.map.with_index { |t, i| unbox_result(t, i == 0 ? result : @extra_results.fetch(i - 1)) }
        end
        unbox_result(type, result)
      end

      # @rbs return: String
      def dump_mir
        inspection = Inspection.new
        "Semantic MIR (#{inspection.statistics(semantic_ir)})\n#{inspection.disassemble(semantic_ir)}\n" \
          "Optimized MIR (#{inspection.statistics(optimized_ir)})\n#{inspection.disassemble(optimized_ir)}"
      end

      # Continue a public call restored from a startup snapshot. Each frame
      # resumes at its saved pc: the host call for the top, a return for others.
      # @rbs saved: Array[Wardite::Efflorescence::SavedFrame]
      # @rbs return: void
      def resume(saved)
        pools = new_pools
        frames = [] #: Array[Wardite::Efflorescence::Frame]
        saved.each do |state|
          frame = pool_at(pools, state.pool_index).acquire(state.return_register)
          registers = frame.registers
          state.registers.each_with_index { |value, i| registers[i] = value }
          state.handlers.each { |handler| frame.handlers << handler }
          frame.pc = state.pc
          parent = frames.last
          frame.caller_slots = parent ? parent.caller_slots + parent.registers.size : 0
          frames << frame
        end
        run_frames(pools, frames, 0)
        nil
      end

      private

      # @rbs semantic: Wardite::Efflorescence::IR
      # @rbs profile: bool
      # @rbs inspect: bool
      # @rbs return: Wardite::Efflorescence::IR
      def build_mir(semantic, profile, inspect)
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC) if ENV["WARDITE_TRACE"]
        optimizer = Optimizer.new(@configuration)
        optimized = inspect ? optimizer.optimize(semantic) : optimizer.optimize_in_place(semantic)
        optimized.functions.each do |function|
          RegisterValidation.new.validate(function, optimized, tags: @module_source.tags)
          optimizer.fuse_byte_sequences(function)
        end
        ir = profile ? Instrumentation.new.instrument(optimized) : optimized
        Lowerer.new.compile(ir)
        if started
          elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
          $stderr.puts "MIR optimization and lowering: #{elapsed}"
        end
        if inspect
          @semantic_ir = semantic
          @optimized_ir = optimized
        end
        ir
      end

      # @rbs return: void
      def restore_inspection_ir
        @mir_cache&.restore_all
        linked = @inspection_links || IR.new([], entries: @ir.entries, hosts: @ir.hosts).copy
        translator = Translator.new(@instance, @module_source)
        bytes = @module_source.code
        semantic = bytes ? translator.translate_source(linked, bytes) : translator.translate(linked)
        build_mir(semantic, @profiling, true)
      end

      # @rbs name: String|Symbol
      # @rbs return: Wardite::Efflorescence::FunctionEntry
      def export_entry(name)
        export = @instance.export_section.exports[name.to_s]
        raise ::NoMethodError, "function #{name} not found" unless export
        raise ::NoMethodError, "#{name} is not a function" unless export.kind == 0
        @ir.entry_at(export.index)
      end

      # @rbs entry: Wardite::Efflorescence::FunctionEntry
      # @rbs arguments: Array[Object?]
      # @rbs return: Integer?
      def execute_public(entry, arguments)
        unless arguments.size == entry.parameter_types.size
          raise Wardite::ArgumentError, "unmatch arg size"
        end
        values = [] #: Array[Integer]
        arguments.each_with_index do |value, i|
          type = entry.parameter_types.fetch(i)
          if FloatBits.float_type?(type)
            bits = float_argument(type, value)
            raise Wardite::ArgumentError, "type mismatch: #{type}(#{value})" if bits.nil?
            values << bits
          elsif type == :externref || type == :non_null_extern
            raise Wardite::ArgumentError, "expected non-null externref" if type == :non_null_extern && value.nil?
            values << external_reference_bits(value)
          elsif FunctionEntry.function_ref?(type)
            if value.nil? && FunctionEntry.non_nullable(type) != type
              values << 0
            elsif value.is_a?(Wardite::FunctionReference) && FunctionEntry.assignable?("ref:#{value.instance.function_type_key(value.index)}".to_sym, type)
              values << reference_bits(value)
            else
              raise Wardite::ArgumentError, "expected #{type}"
            end
          elsif FunctionEntry.reference?(type)
            raise Wardite::ArgumentError, "expected #{type}" unless value.nil? && FunctionEntry.non_nullable(type) != type
            values << 0
          elsif type == :i32 && value.is_a?(Wardite::I32)
            values << value.value
          elsif type == :i64 && value.is_a?(Wardite::I64)
            values << value.value_s
          elsif value.is_a?(Integer)
            values << (type == :i64 ? I64Arithmetic.normalize(value) : value & 0xffffffff)
          else
            raise Wardite::ArgumentError, "type mismatch: #{type}(#{value})"
          end
        end
        execute(entry, values)
      end

      # @rbs type: Symbol
      # @rbs value: Object?
      # @rbs return: Integer?
      def float_argument(type, value)
        return FloatBits.from_float(type, value) if value.is_a?(Float)
        if type == :f32 && value.is_a?(Wardite::F32)
          value.raw_bits
        elsif type == :f64 && value.is_a?(Wardite::F64)
          value.raw_bits
        end
      end

      # @rbs type: Symbol
      # @rbs bits: Integer
      # @rbs return: Integer | Float
      def unbox_result(type, bits)
        FloatBits.float_type?(type) ? FloatBits.to_float(type, bits) : bits
      end

      # @rbs type: Symbol
      # @rbs bits: Integer
      # @rbs return: Wardite::wasmValue
      def box_result(type, bits)
        case type
        when :i64 then Wardite::I64(bits)
        when :f32 then Wardite::F32.from_bits(bits)
        when :f64 then Wardite::F64.from_bits(bits)
        else Wardite::I32.new(bits)
        end
      end

      # A concrete return type breaks the inference cycle between the current
      # frame and the array it is restored from after every internal RETURN.
      # @rbs return: Wardite::Efflorescence::Frame
      def current_frame(frames)
        frames.last || raise(Wardite::EvalError, "missing MIR caller")
      end

      # @rbs value: Integer
      # @rbs return: Integer
      def signed(value)
        value >= 0x80000000 ? value - 0x100000000 : value
      end

      # Cold/new ALU paths stay outside the established hot-loop operations.
      # @rbs opcode: Integer
      # @rbs left: Integer
      # @rbs right: Integer
      # @rbs return: Integer
      def calculate(opcode, left, right)
        case opcode
        when Opcode::I32_EQ then left == right ? 1 : 0
        when Opcode::I32_NE then left != right ? 1 : 0
        when Opcode::I32_LTS then signed(left) < signed(right) ? 1 : 0
        when Opcode::I32_LTU then left < right ? 1 : 0
        when Opcode::I32_GTS then signed(left) > signed(right) ? 1 : 0
        when Opcode::I32_GTU then left > right ? 1 : 0
        when Opcode::I32_LES then signed(left) <= signed(right) ? 1 : 0
        when Opcode::I32_LEU then left <= right ? 1 : 0
        when Opcode::I32_GES then signed(left) >= signed(right) ? 1 : 0
        when Opcode::I32_GEU then left >= right ? 1 : 0
        when Opcode::I32_CLZ
          count = 32
          while left != 0
            left >>= 1
            count -= 1
          end
          count
        when Opcode::I32_CTZ
          return 32 if left == 0
          count = 0
          while (left & 1) == 0
            left >>= 1
            count += 1
          end
          count
        when Opcode::I32_POPCNT
          count = 0
          while left != 0
            left &= left - 1
            count += 1
          end
          count
        when Opcode::I32_DIV_S, Opcode::I32_REM_S
          raise Wardite::EvalError, "integer divide by zero" if right == 0
          a, b = signed(left), signed(right)
          if opcode == Opcode::I32_DIV_S && a == -2147483648 && b == -1
            raise Wardite::IntegerOverflow, "integer division overflow"
          end
          quotient = a.abs / b.abs
          quotient = -quotient if (a < 0) != (b < 0)
          (opcode == Opcode::I32_DIV_S ? quotient : a - quotient * b) & 0xffffffff
        when Opcode::I32_DIV_U, Opcode::I32_REM_U
          raise Wardite::EvalError, "integer divide by zero" if right == 0
          opcode == Opcode::I32_DIV_U ? left / right : left % right
        when Opcode::I32_AND then left & right
        when Opcode::I32_OR then left | right
        when Opcode::I32_SHR_S then (signed(left) >> (right & 31)) & 0xffffffff
        when Opcode::I32_ROTL, Opcode::I32_ROTR
          shift = right & 31
          shift = (32 - shift) & 31 if opcode == Opcode::I32_ROTR
          ((left << shift) | (left >> ((32 - shift) & 31))) & 0xffffffff
        when Opcode::I32_EXTEND8_S
          value = left & 255
          (value >= 128 ? value - 256 : value) & 0xffffffff
        when Opcode::I32_EXTEND16_S
          value = left & 65535
          (value >= 32768 ? value - 65536 : value) & 0xffffffff
        else
          raise Wardite::EvalError, "invalid i32 opcode"
        end
      end

      # Zero represents null. Positive handles index this instance's functions.
      # Negative handles retain references received from a different instance.
      # @rbs bits: Integer
      # @rbs return: Wardite::FunctionReference?
      def function_reference(bits)
        return nil if bits == 0
        return @foreign_references.fetch(-bits - 1) if bits < 0
        Wardite::FunctionReference.new(@instance, bits - 1)
      end

      # @rbs value: Object?
      # @rbs return: Integer
      def external_reference_bits(value)
        return 0 if value.nil?
        raise Wardite::ArgumentError, "expected externref" unless value.is_a?(Wardite::ExternalReference)
        index = @external_references.index(value)
        return index + 1 if index
        @external_references << value
        @external_references.size
      end

      # @rbs reference: Wardite::FunctionReference
      # @rbs return: Integer
      def reference_bits(reference)
        return reference.index + 1 if reference.instance.equal?(@instance)
        index = @foreign_references.index { |ref| ref.instance.equal?(reference.instance) && ref.index == reference.index }
        return -index - 1 if index
        @foreign_references << reference
        -@foreign_references.size
      end

      # The pending value owns its payload before any frame is released. No
      # Ruby raise/rescue is used to unwind the explicit Wasm call stack.
      # @rbs value: Wardite::Efflorescence::ExceptionValue
      # @rbs frames: Array[Wardite::Efflorescence::Frame]
      # @rbs pools: Array[Wardite::Efflorescence::FramePool?]
      # @rbs return: Wardite::Efflorescence::Frame
      def propagate(value, frames, pools)
        until frames.empty?
          frame = current_frame(frames)
          until frame.handlers.empty?
            id = frame.handlers.pop || raise(Wardite::EvalError, "missing handler")
            descriptors = frame.function.flat_handlers
            descriptors.fetch(id).clauses.each do |clause|
              if clause.tag_index < 0 || @instance.tags.fetch(clause.tag_index).equal?(value.tag)
                frame.trim_handlers(clause.handler_depth)
                clause.payload_registers.each_with_index do |register, i|
                  reference = value.references.fetch(i, nil)
                  frame.registers[register] = reference ? reference_bits(reference) : value.payload_bits.fetch(i)
                end
                frame.exception_registers[clause.reference_register] = value if clause.reference_register >= 0
                frame.pc = Integer(clause.target_pc)
                return frame
              end
            end
          end
          frames.pop
          pool_at(pools, frame.pool_index).release(frame)
        end
        raise Wardite::UncaughtWasmException, value
      end

      # @rbs frame: Wardite::Efflorescence::Frame
      # @rbs id: Integer
      # @rbs return: Wardite::Efflorescence::ExceptionValue
      def exception_at(frame, id)
        site = frame.function.throw_sites.fetch(id)
        payload = site.payload_registers.map { |register| frame.registers[register] }
        tag = @instance.tags.fetch(site.tag_index)
        references = {} #: Hash[Integer, Wardite::FunctionReference]
        tag.parameter_types.each_with_index do |type, i|
          if FunctionEntry.function_ref?(type)
            ref = function_reference(payload.fetch(i))
            references[i] = ref if ref
          end
        end
        ExceptionValue.new(tag, payload, references)
      end

      # @rbs pools: Array[Wardite::Efflorescence::FramePool?]
      # @rbs index: Integer
      # @rbs return: Wardite::Efflorescence::FramePool
      def pool_at(pools, index)
        pool = pools[index]
        return pool if pool
        pool = FramePool.new(@ir.defined_at(index), @reuse_frames, @preparer, @jit)
        pools[index] = pool
        pool
      end

      # Update in place so a suspended execute_flat retains the same array
      # across a host call, including a reentrant call on this VM.
      # @rbs return: void
      def read_globals
        @instance.store.globals.each_with_index do |global, index|
          value = global.value
          @global_bits[index] = case global.type
          when :externref, :non_null_extern then external_reference_bits(value)
          when :funcref then value.is_a?(Wardite::FunctionReference) ? reference_bits(value) : 0
          else
            if FunctionEntry.function_ref?(global.type)
              value.is_a?(Wardite::FunctionReference) ? reference_bits(value) : 0
            else
              FunctionEntry.reference?(global.type) ? 0 : @store_access.global_bits_at(index, global.type)
            end
          end
        end
      end

      # @rbs return: void
      def write_globals
        @instance.store.globals.each_with_index do |global, index|
          bits = @global_bits.fetch(@global_slots&.fetch(index) || index)
          case global.type
          when :externref, :non_null_extern then global.value = bits.zero? ? nil : @external_references.fetch(bits - 1)
          when :funcref then global.value = function_reference(bits)
          else
            if FunctionEntry.function_ref?(global.type)
              global.value = function_reference(bits)
            else
              @store_access.write_global_bits(index, global.type, bits) unless FunctionEntry.reference?(global.type)
            end
          end
        end
      end

      # @rbs host_index: Integer
      # @rbs arguments: Array[Integer]
      # @rbs metrics: Wardite::Efflorescence::Metrics
      # @rbs sources: Array[Integer]?
      # @rbs return: Integer?
      def invoke_host_with_globals(host_index, arguments, metrics, sources)
        write_globals
        begin
          invoke_host(host_index, arguments, metrics, sources)
        ensure
          read_globals
        end
      end

      # @rbs host_index: Integer
      # @rbs arguments: Array[Integer]
      # @rbs metrics: Wardite::Efflorescence::Metrics
      # @rbs sources: Array[Integer]?
      # @rbs return: Integer?
      def invoke_host(host_index, arguments, metrics, sources)
        host = @ir.hosts[host_index] || raise(Wardite::EvalError, "missing MIR host function")
        metrics.host_calls += 1 if @profiling
        if RUBY_ENGINE != "spinel"
          wasi = host.unboxed_wasi
          return wasi.call(@instance.store, arguments, sources) if wasi
        end
        return invoke_typed_host(host, arguments, sources) if host.typed_abi

        boxed = [] #: Array[Wardite::wasmValue]
        if sources
          sources.each { |register| boxed << Wardite::I32.new(arguments[register]) }
        else
          arguments.each { |value| boxed << Wardite::I32.new(value) }
        end
        result = host.callable.call(@instance.store, boxed)
        if host.entry.result_types.empty?
          return nil if result.nil?
        elsif result.is_a?(Integer)
          return result & 0xffffffff
        elsif result.is_a?(Wardite::I32)
          return result.value & 0xffffffff
        end
        raise Wardite::EvalError, "host ABI result mismatch for #{host.external.name}"
      end

      # @rbs host: HostFunction
      # @rbs arguments: Array[Integer]
      # @rbs sources: Array[Integer]?
      # @rbs return: Wardite::wasmFuncReturn
      def boxed_host_result(host, arguments, sources)
        boxed = [] #: Array[Wardite::wasmValue]
        host.entry.parameter_types.each_with_index do |type, i|
          boxed << box_result(type, arguments.fetch(sources ? sources.fetch(i) : i))
        end
        host.callable.call(@instance.store, boxed)
      end

      # @rbs host: Wardite::Efflorescence::HostFunction
      # @rbs arguments: Array[Integer]
      # @rbs sources: Array[Integer]?
      # @rbs return: Integer?
      def invoke_typed_host(host, arguments, sources)
        callable = host.callable #: (Wardite::_WasmCallable & Object)
        if callable.is_a?(Wardite::ExportedFunction) && host.entry.parameter_types.any? { |t| FunctionEntry.reference?(t) }
          linked_args = [] #: Array[Object?]
          host.entry.parameter_types.each_with_index do |t, i|
            bits = arguments.fetch(sources ? sources.fetch(i) : i)
            linked_args << (FunctionEntry.reference?(t) ? exported_reference(t, bits) : box_result(t, bits))
          end
          begin
            result = callable.instance.runtime.call(callable.name, linked_args)
          rescue Wardite::UncaughtWasmException => error
            raise Wardite::LinkedWasmException, error.exception_value
          end
        else
          result = boxed_host_result(host, arguments, sources)
        end
        type = host.entry.result_types[0]
        if type && FunctionEntry.function_ref?(type)
          return reference_bits(result) if result.is_a?(Wardite::FunctionReference)
          return 0 if result.nil? && FunctionEntry.non_nullable(type) != type
        elsif type == :externref || type == :non_null_extern
          return external_reference_bits(result)
        elsif type && FunctionEntry.exception_ref?(type)
          if result.is_a?(ExceptionValue) || (result.nil? && type == :exnref)
            @returned_exception = result
            return 0
          end
        end
        case type
        when nil
          return nil if result.nil?
        when :i64
          return result.value_s if result.is_a?(Wardite::I64)
          return I64Arithmetic.normalize(result) if result.is_a?(Integer)
        when :f32, :f64
          bits = float_argument(type, result)
          return bits unless bits.nil?
        when :i32
          return result.value & 0xffffffff if result.is_a?(Wardite::I32)
          return result & 0xffffffff if result.is_a?(Integer)
        end
        raise Wardite::EvalError, "host ABI result mismatch for #{host.external.name}"
      end

      # Each public or start entry owns its frames, pools and counters. Host
      # calls synchronize globals before a callback can re-enter the VM.
      # @rbs entry: Wardite::Efflorescence::FunctionEntry
      # @rbs arguments: Array[Integer]
      # @rbs table_call: bool
      # @rbs return: Integer?
      def execute(entry, arguments, table_call = false)
        if entry.kind == :host
          read_globals if @has_globals
          metrics = @profiling ? Metrics.new : @metrics
          begin
            return @has_globals ? invoke_host_with_globals(entry.host_index, arguments, metrics, nil) :
              invoke_host(entry.host_index, arguments, metrics, nil)
          ensure
            @metrics = metrics
            write_globals if @has_globals
          end
        end

        jit = @jit
        if jit
          function = @ir.defined_at(entry.defined_index)
          preparer = @preparer
          preparer.prepare(function) if preparer && (function.bytecode.empty? || function.cache_pending)
          result = jit.call(function, arguments)
          return result unless result.nil?
        end
        pools = new_pools
        # Generated blocks are single-function modules called repeatedly
        # through the table. Reuse at most one idle frame per such module.
        # Overlapping calls, profiling and page-backed JIT frames stay local.
        reuse = table_call && @reuse_frames && !@profiling && !@jit && @live_calls == 0 && @ir.functions.size == 1
        if reuse
          pools[0] = @table_pool
          @table_pool = nil
        end
        pool = pool_at(pools, entry.defined_index)
        frame = pool.acquire(-1)
        frame.caller_slots = 0
        arguments.each_with_index { |value, i| frame.registers[i] = value }
        result = run_frames(pools, [frame], 1)
        @table_pool = pool if reuse && pool.created == 1
        entry.result_types.empty? ? nil : result
      end

      # @rbs return: Array[Wardite::Efflorescence::FramePool?]
      def new_pools
        # Assigning an index extends the array with nil slots. In particular,
        # a parked entry does not allocate a pool for every module function.
        [] #: Array[Wardite::Efflorescence::FramePool?]
      end

      # Globals live in @global_bits while frames run. A restored snapshot
      # writes the Store first, so both public calls and resume read it here.
      # @rbs pools: Array[Wardite::Efflorescence::FramePool?]
      # @rbs active_frames: Array[Wardite::Efflorescence::Frame]
      # @rbs root_entries: Integer
      # @rbs return: Integer
      def run_frames(pools, active_frames, root_entries)
        # Host calls may yield to a different Fiber and return out of order.
        # The frame stack belongs to this invocation. Only the lifetime of
        # shared JIT pages and the snapshot exclusion rule span invocations.
        @live_calls += 1
        metrics = @profiling ? Metrics.new : @metrics
        metrics.root_defined_entries = root_entries if @profiling
        read_globals if @has_globals
        execute_flat(current_frame(active_frames), pools, active_frames, metrics)
      ensure
        @live_calls -= 1
        @jit&.release_loop_pages if @live_calls == 0
        active_frames.each { |active| pool_at(pools, active.pool_index).release(active) }
        if @profiling
          created = 0
          pools.each { |pool| created += pool.created if pool }
          metrics.frames_created = created
          @metrics = metrics
        end
        write_globals if @has_globals
      end

      # @rbs frame: Wardite::Efflorescence::Frame
      # @rbs site: Wardite::Efflorescence::DynamicCallSite
      # @rbs host_index: Integer
      # @rbs destination: Integer
      # @rbs metrics: Wardite::Efflorescence::Metrics
      # @rbs frames: Array[Wardite::Efflorescence::Frame]
      # @rbs return: void
      def execute_host_site(frame, site, host_index, destination, metrics, frames)
        registers = frame.registers
        recorder = @snapshot
        if recorder
          host = @ir.hosts[host_index] || raise(Wardite::EvalError, "missing MIR host function")
          if recorder.checkpoint?(host, registers, site.arguments)
            @snapshot = nil
            if @live_calls == 1
              # The snapshot reads globals from the Store.
              write_globals if @has_globals
              recorder.save(@instance, frames)
            end
          end
        end
        result = unless @has_globals
          invoke_host(host_index, registers, metrics, site.arguments)
        else
          invoke_host_with_globals(host_index, registers, metrics, site.arguments)
        end
        if destination >= 0 && result
          # A host may return a boxed integer. Normalize it at the boundary
          # so that Spinel retains integer arrays for every frame.
          registers[destination] = Integer(result)
          if !frame.exception_registers.empty? && FunctionEntry.exception_ref?(frame.function.register_types.fetch(destination))
            frame.exception_registers[destination] = @returned_exception
          end
        end
      end

      # @rbs site: Wardite::Efflorescence::DynamicCallSite
      # @rbs selector: Integer
      # @rbs return: Wardite::Efflorescence::FunctionEntry
      def indirect_entry(site, selector)
        table = @instance.store.tables[site.table_index]
        raise Wardite::EvalError, "call_indirect requires funcref table 0" unless table && FunctionEntry.function_ref?(table.type)
        index = selector & 0xffffffff
        raise Wardite::EvalError, "call_indirect table index out of bounds: #{index}" if index >= table.current
        function = table.refs[index]
        raise Wardite::EvalError, "call_indirect null reference #{index}" if function.nil?
        if function.is_a?(Wardite::FunctionReference)
          target = function.instance.runtime
          key = target.table_type_key(function.index)
          entry = target.table_entry(function.index)
        else
          function_index = @function_indices[function.object_id]
          unless function_index && @indirect_functions[function_index].equal?(function)
            raise Wardite::EvalError, "call_indirect unknown function reference"
          end
          key = @module_source.function_types.fetch(function_index)
          entry = @ir.entry_at(function_index)
        end
        unless key == @module_source.type_keys.fetch(site.type_index) && entry.parameter_types == site.parameter_types && entry.result_types == site.result_types
          raise Wardite::EvalError, "call_indirect function type mismatch"
        end
        entry
      end

      # @rbs frame: Wardite::Efflorescence::Frame
      # @rbs site_id: Integer
      # @rbs destination: Integer
      # @rbs metrics: Wardite::Efflorescence::Metrics
      # @rbs frames: Array[Wardite::Efflorescence::Frame]
      # @rbs pools: Array[Wardite::Efflorescence::FramePool?]
      # @rbs return: Wardite::Efflorescence::Frame?
      def execute_direct_host(frame, site_id, destination, metrics, frames, pools)
        site = frame.function.dynamic_site(site_id)
        execute_host_site(frame, site, site.host_index, destination, metrics, frames)
        nil
      rescue Wardite::LinkedWasmException => error
        propagate(error.exception_value, frames, pools)
      end

      # Format details only on exhaustion. Both call paths count the outgoing
      # frame's registers before acquiring the callee.
      # @rbs frame: Frame
      # @rbs depth: Integer
      # @rbs return: void
      def stack_exhausted!(frame, depth)
        slots = frame.caller_slots + frame.registers.size
        limit = depth >= MAX_CALL_FRAMES ? "MAX_CALL_FRAMES" : "MAX_CALLER_SLOTS"
        raise Wardite::StackExhausted, "call stack exhausted (#{limit}, frames #{depth}/#{MAX_CALL_FRAMES}, caller slots #{slots}/#{MAX_CALLER_SLOTS}, function #{frame.function.index})"
      end

      # Keep table resolution and the additional call locals off the hot path.
      # @rbs frame: Wardite::Efflorescence::Frame
      # @rbs pools: Array[Wardite::Efflorescence::FramePool?]
      # @rbs frames: Array[Wardite::Efflorescence::Frame]
      # @rbs destination: Integer
      # @rbs site_id: Integer
      # @rbs selector: Integer
      # @rbs metrics: Wardite::Efflorescence::Metrics
      # @rbs return: Wardite::Efflorescence::Frame
      # @rbs tail: bool
      # @rbs owner: VM?
      def execute_indirect(frame, pools, frames, destination, site_id, selector, metrics, tail, owner)
        site = frame.function.dynamic_site(site_id)
        registers = frame.registers
        bits = registers.fetch(selector)
        if site.table_index == -1
          raise Wardite::EvalError, "null function reference" if bits.zero?
          ref = @foreign_references.fetch(-bits - 1) if bits < 0
          entry = ref ? ref.instance.runtime.table_entry(ref.index) : @ir.entry_at(bits - 1)
        else
          entry = indirect_entry(site, bits)
          ref = @instance.store.tables.fetch(site.table_index).refs[bits]
        end
        if ref.is_a?(Wardite::FunctionReference) && !ref.instance.equal?(@instance)
          value = if site.table_index >= 0 && !owner && !@profiling && !@jit && @reuse_frames
            ref.instance.runtime.call_table_block(self, registers, site.arguments)
          end
          if value.nil?
            call_foreign_table(ref, site, frame, destination, owner)
          elsif destination >= 0
            registers[destination] = Integer(value)
          end
          frame.pc += Lowerer::WIDTH
          return frame
        end
        if entry.kind == :host
          execute_host_site(frame, site, entry.host_index, destination, metrics, frames)
          frame.pc += Lowerer::WIDTH
          frame
        else
          frame.pc += Lowerer::WIDTH
          stack_exhausted!(frame, frames.size) if !tail && (frames.size >= MAX_CALL_FRAMES || frame.caller_slots + registers.size >= MAX_CALLER_SLOTS)
          next_frame = pool_at(pools, entry.defined_index).acquire(tail ? frame.return_register : destination)
          if tail
            frames.pop
            pool_at(pools, frame.pool_index).release(frame)
          end
          next_frame.caller_slots = frame.caller_slots + (tail ? 0 : registers.size)
          frames << next_frame
          target = next_frame.registers
          site.arguments.each_with_index { |register, i| target[i] = registers[register] }
          metrics.enter_indirect_defined(site.arguments.size) if @profiling
          next_frame
        end
      rescue Wardite::LinkedWasmException => error
        propagate(error.exception_value, frames, pools)
      end

      # @rbs ref: Wardite::FunctionReference
      # @rbs site: DynamicCallSite
      # @rbs frame: Frame
      # @rbs destination: Integer
      # @rbs return: void
      # @rbs owner: VM?
      def call_foreign_table(ref, site, frame, destination, owner)
        arguments = [] #: Array[Integer]
        target = ref.instance.runtime
        site.arguments.each_with_index do |slot, i|
          arguments << target.transfer_value(self, site.parameter_types.fetch(i), frame.registers.fetch(slot))
        end
        (owner || self).publish_globals
        values = target.call_table_function(ref.index, arguments)
        frame.registers[destination] = Integer(transfer_value(target, site.result_types.fetch(0), values.fetch(0))) if destination >= 0
        (values.size - 1).times { |i| @extra_results[i] = Integer(values.fetch(i + 1)) }
      rescue Wardite::UncaughtWasmException => error
        raise Wardite::LinkedWasmException, error.exception_value
      ensure
        (owner || self).reload_globals
      end

      # @rbs table: Wardite::Table
      # @rbs bits: Integer
      # @rbs return: Wardite::tableValue
      def table_value(table, bits)
        return nil if bits.zero?
        return @external_references.fetch(bits - 1) if table.type == :externref || table.type == :non_null_extern
        function_reference(bits)
      end

      # @rbs index: Integer
      # @rbs return: StoreAccess
      def memory_access(index)
        @memory_accesses[index] || raise(IndexError, "invalid memory index")
      end

      # @rbs opcode: Integer
      # @rbs site: TableSite
      # @rbs registers: Array[Integer]
      # @rbs return: Integer
      def execute_table(opcode, site, registers)
        store = @instance.store
        @table_state_changed = true unless opcode == Opcode::TABLE_SIZE
        if opcode == Opcode::ELEM_DROP
          store.elements.fetch(site.source).clear
          return 0
        end
        table = store.tables.fetch(site.table)
        return table.current if opcode == Opcode::TABLE_SIZE
        slots = site.table_operands
        first = registers.fetch(slots.fetch(0))
        second = registers.fetch(slots.fetch(1))
        case opcode
        when Opcode::TABLE_GROW
          return table.grow(second, table_value(table, first))
        when Opcode::TABLE_SET
          table.check_range(first, 1)
          table.set(first, table_value(table, second))
        else
          length = registers.fetch(slots.fetch(2))
          table.check_range(first, length)
          case opcode
          when Opcode::TABLE_FILL
            value = table_value(table, second)
            length.times { |i| table.set(first + i, value) }
          when Opcode::TABLE_INIT
            segment = store.elements.fetch(site.source)
            raise Wardite::EvalError, "out of bounds table access" if second + length > segment.size
            length.times { |i| table.set(first + i, segment.fetch(second + i)) }
          when Opcode::TABLE_COPY
            source = store.tables.fetch(site.source)
            source.check_range(second, length)
            backwards = source.equal?(table) && first > second
            length.times do |i|
              offset = backwards ? length - i - 1 : i
              table.set(first + offset, source.refs[second + offset])
            end
          end
        end
        0
      end

      # Float instructions use the same flat words and integer registers.
      # Their dispatch stays outside the main integer switch.
      # @rbs opcode: Integer
      # @rbs instructions: Array[Integer]
      # @rbs pc: Integer
      # @rbs a: Integer
      # @rbs registers: Array[Integer]
      # @rbs return: void
      def execute_float(opcode, instructions, pc, a, registers)
        b = instructions.fetch(pc + 2)
        if opcode >= Opcode::F32_EQ && opcode <= Opcode::F64_COPYSIGN
          types = Opcode::FLOAT_ALU_TYPES.fetch(opcode)
          right = types.size == 3 ? registers[instructions.fetch(pc + 3)] : 0
          registers[a] = FloatArithmetic.calculate(opcode, registers[b], right)
        elsif opcode >= Opcode::I32_TRUNC_F32_S && opcode <= Opcode::F64_PROMOTE_F32
          registers[a] = FloatArithmetic.convert(opcode, registers[b])
        elsif opcode >= Opcode::I32_REINTERPRET_F32 && opcode <= Opcode::F64_REINTERPRET_I64
          registers[a] = registers[b]
        else
          case opcode
          when Opcode::F32_LOAD
            offset = instructions.fetch(pc + 3)
            registers[a] = @store_access.load32(registers[b], offset)
          when Opcode::F64_LOAD
            offset = instructions.fetch(pc + 3)
            registers[a] = @store_access.load64(registers[b], offset)
          when Opcode::F32_STORE
            offset = instructions.fetch(pc + 3)
            @store_access.store32(registers[b], offset, registers[a])
          when Opcode::F64_STORE
            offset = instructions.fetch(pc + 3)
            @store_access.store64(registers[b], offset, registers[a])
          else
            raise Wardite::EvalError, "Efflorescence: invalid MIR opcode #{opcode}"
          end
        end
      end

      # @rbs frame: Frame
      # @rbs pc: Integer
      # @rbs return: Integer
      def run_byte_loop(frame, pc)
        jit = @jit
        raise Wardite::EvalError, "missing loop JIT" unless jit
        jit.run_loop(frame, pc, @store_access.memory.buffer)
      end

      # @rbs frame: Wardite::Efflorescence::Frame
      # @rbs pools: Array[Wardite::Efflorescence::FramePool?]
      # @rbs active_frames: Array[Wardite::Efflorescence::Frame]
      # @rbs return: Integer
      # @rbs metrics: Wardite::Efflorescence::Metrics
      # @rbs owner: VM?
      def execute_flat(frame, pools, active_frames, metrics, owner = nil)
        frames = active_frames
        registers = frame.registers
        global_bits = @global_bits
        slots = @global_slots
        instructions = frame.instructions
        pc = Integer(frame.pc)
        # Avoid Kernel#loop's StopIteration handler in the native hot loop.
        while true
          opcode = instructions.fetch(pc)
          # Spinel can infer a nullable index even from fetch. Keep register
          # destinations as integers to avoid boxing each array write.
          a = Integer(instructions.fetch(pc + 1))
          # PCs still advance by four words, but short instructions do not
          # read their unused b/c padding. Control transfers skip the increment.
          # Integer literal labels let Spinel emit a C switch. Keep the
          # Opcode comments in sync; the dispatch contract test checks them.
          case opcode
          when 221 # Opcode::BR_TABLE
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            index = registers.fetch(a) & 0xffffffff
            pc = Integer(frame.function.jump_targets.fetch(b + (index < c ? index : c)))
            next
          when 195 # Opcode::BR_IF_I64_EQ
            if registers[a] == registers[instructions.fetch(pc + 3)]
              pc = Integer(instructions.fetch(pc + 2))
              next
            end
          when 222 # Opcode::BR_IF_I32_EQ
            if registers[a] == registers[instructions.fetch(pc + 3)]
              pc = Integer(instructions.fetch(pc + 2))
              next
            end
          when 223 # Opcode::BR_IF_I32_NE
            if registers[a] != registers[instructions.fetch(pc + 3)]
              pc = Integer(instructions.fetch(pc + 2))
              next
            end
          when 224 # Opcode::BR_IF_I64_NE
            if registers[a] != registers[instructions.fetch(pc + 3)]
              pc = Integer(instructions.fetch(pc + 2))
              next
            end
          when 196 # Opcode::I32_EXTRACT_I64
            c = instructions.fetch(pc + 3)
            registers[a] = (registers.fetch(instructions.fetch(pc + 2)) >> (c & 63)) & (c >> 6)
          when 197 # Opcode::I32_TABLE_STORE8
            address = (registers[instructions.fetch(pc + 2)] + registers[instructions.fetch(pc + 3)]) & 0xffffffff
            registers[a] = address
            byte = @store_access.load8_u(address, instructions.fetch(pc + 7))
            registers[Integer(instructions.fetch(pc + 5))] = byte
            @store_access.store(registers[instructions.fetch(pc + 10)], instructions.fetch(pc + 11), 1, byte)
            registers[Integer(instructions.fetch(pc + 13))] = (registers[instructions.fetch(pc + 14)] + instructions.fetch(pc + 15)) & 0xffffffff
            pc += 3 * Lowerer::WIDTH
          when 198 # Opcode::I64_BYTE_LOOKUP
            address = (registers[instructions.fetch(pc + 2)] + instructions.fetch(pc + 3)) & 0xffffffff
            registers[a] = address
            byte = @store_access.load8_u(address, 0)
            registers[Integer(instructions.fetch(pc + 5))] = byte
            table_address = (registers[instructions.fetch(pc + 10)] + byte) & 0xffffffff
            registers[Integer(instructions.fetch(pc + 9))] = table_address
            registers[Integer(instructions.fetch(pc + 13))] = @store_access.load8_u(table_address, 0)
            pc += 3 * Lowerer::WIDTH
          when 202 # Opcode::I64_BYTE_LOOKUP_BR_EQ
            address = (registers[instructions.fetch(pc + 2)] + instructions.fetch(pc + 3)) & 0xffffffff
            table_base = registers.fetch(instructions.fetch(pc + 10))
            pair = @store_access.byte_lookup(address, table_base)
            registers[Integer(instructions.fetch(pc + 5))] = pair >> 8
            decoded = pair & 255
            registers[Integer(instructions.fetch(pc + 13))] = decoded
            if decoded == registers[instructions.fetch(pc + 19)]
              pc = Integer(instructions.fetch(pc + 18))
              next
            end
            pc += 4 * Lowerer::WIDTH
          when 199 # Opcode::I32_BYTE_MUL_ADD
            address = (registers[instructions.fetch(pc + 2)] + instructions.fetch(pc + 3)) & 0xffffffff
            registers[a] = address
            byte = @store_access.load8_u(address, 0)
            registers[Integer(instructions.fetch(pc + 5))] = byte
            # An unsigned byte times an unsigned i32 fits in Spinel's signed word.
            product = (byte * instructions.fetch(pc + 11)) & 0xffffffff
            registers[Integer(instructions.fetch(pc + 9))] = product
            registers[Integer(instructions.fetch(pc + 13))] = (registers[instructions.fetch(pc + 14)] + product) & 0xffffffff
            pc += 3 * Lowerer::WIDTH
          when 200 # Opcode::I32_BYTE_ADD_STORE
            byte = @store_access.load8_u(registers[instructions.fetch(pc + 2)], 0)
            registers[a] = byte
            sum = (byte + registers[instructions.fetch(pc + 7)]) & 0xffffffff
            registers[Integer(instructions.fetch(pc + 5))] = sum
            @store_access.store(registers[instructions.fetch(pc + 10)], 0, 1, sum)
            registers[Integer(instructions.fetch(pc + 13))] = (registers[instructions.fetch(pc + 14)] + instructions.fetch(pc + 15)) & 0xffffffff
            pc += 3 * Lowerer::WIDTH
          when 201 # Opcode::I32_DIV_U_STORE8
            sum = (registers[instructions.fetch(pc + 2)] + instructions.fetch(pc + 3)) & 0xffffffff
            registers[a] = sum
            divisor = registers.fetch(instructions.fetch(pc + 7))
            raise Wardite::EvalError, "integer divide by zero" if divisor == 0
            quotient = sum / divisor
            registers[Integer(instructions.fetch(pc + 5))] = quotient
            @store_access.store(registers[instructions.fetch(pc + 10)], instructions.fetch(pc + 11), 1, quotient)
            registers[Integer(instructions.fetch(pc + 13))] = (registers[instructions.fetch(pc + 14)] + instructions.fetch(pc + 15)) & 0xffffffff
            pc += 3 * Lowerer::WIDTH
          when 0 # Opcode::COPY
            b = instructions.fetch(pc + 2)
            registers[a] = registers[b]
          when 1 # Opcode::I32_ADD
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = (registers[b] + registers[c]) & 0xffffffff
          when 2 # Opcode::I32_SUB
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = (registers[b] - registers[c]) & 0xffffffff
          when 3 # Opcode::I32_MUL
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            # A full unsigned i32 product can overflow Spinel's native signed
            # word. Split into 16-bit limbs; all intermediates fit in 49 bits.
            left = registers[b]
            right = registers[c]
            low = (left & 0xffff) * right
            high = (((left >> 16) * right) & 0xffff) << 16
            registers[a] = (low + high) & 0xffffffff
          when 4 # Opcode::I32_XOR
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = registers[b] ^ registers[c]
          when 5 # Opcode::I32_SHL
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = (registers[b] << (registers[c] & 31)) & 0xffffffff
          when 6 # Opcode::I32_SHR_U
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = registers[b] >> (registers[c] & 31)
          when 7 # Opcode::I32_EQZ
            b = instructions.fetch(pc + 2)
            registers[a] = registers[b] == 0 ? 1 : 0
          when 13 # Opcode::I32_ADD_IMM
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = (registers[b] + c) & 0xffffffff
          when 14 # Opcode::I32_SUB_IMM
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = (registers[b] - c) & 0xffffffff
          when 15 # Opcode::I32_MUL_IMM
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            left = registers[b]
            right = c
            low = (left & 0xffff) * right
            high = (((left >> 16) * right) & 0xffff) << 16
            registers[a] = (low + high) & 0xffffffff
          when 16 # Opcode::I32_XOR_IMM
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = registers[b] ^ c
          when 17 # Opcode::I32_SHL_IMM
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = (registers[b] << (c & 31)) & 0xffffffff
          when 18 # Opcode::I32_SHR_U_IMM
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = registers[b] >> (c & 31)
          when 20 # Opcode::I32_XOR_SHR_U_IMM
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            value = registers[b]
            registers[a] = value ^ (value >> c)
          when 21 # Opcode::I32_XOR_SHL_IMM
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            value = registers[b]
            registers[a] = (value ^ (value << c)) & 0xffffffff
          # Spinel infers nullable operands. Keep branch targets and the loop PC integers.
          when 8 # Opcode::BR
            pc = Integer(a)
            next
          when 9 # Opcode::BR_IF
            b = instructions.fetch(pc + 2)
            if registers[a] != 0
              pc = Integer(b)
              next
            end
          when -1 # SpinelJIT::LOOP_BACKEDGE (runtime dispatch only)
            if registers[a] != 0
              pc = Integer(run_byte_loop(frame, pc))
              next
            end
          when 19 # Opcode::BR_IF_ZERO
            b = instructions.fetch(pc + 2)
            if registers[a] == 0
              pc = Integer(b)
              next
            end
          when 10, -3 # Opcode::CALL
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            frame.pc = pc + Lowerer::WIDTH
            call_site = frame.function.call_site(b)
            pool = pools[call_site.pool_index] || pool_at(pools, call_site.pool_index)
            tail = opcode == Lowerer::TAIL_DIRECT && frame.handlers.empty?
            stack_exhausted!(frame, frames.size) if !tail && (frames.size >= MAX_CALL_FRAMES || frame.caller_slots + registers.size >= MAX_CALLER_SLOTS)
            next_frame = pool.acquire(tail ? frame.return_register : a)
            if c >= 0
              next_frame.registers[0] = registers[c]
            else
              call_site.copy_arguments(next_frame.registers, registers)
            end
            if tail
              frames.pop
              pool_at(pools, frame.pool_index).release(frame)
            end
            next_frame.caller_slots = frame.caller_slots + (tail ? 0 : registers.size)
            frames << next_frame
            frame = next_frame
            registers = frame.registers
            instructions = frame.instructions
            pc = 0
            next
          when 67 # Opcode::CALL_HOST
            frame.pc = pc
            handler_frame = execute_direct_host(frame, instructions.fetch(pc + 2), a, metrics, frames, pools)
            if handler_frame
              frame = handler_frame
              registers = frame.registers
              instructions = frame.instructions
              pc = Integer(frame.pc)
              next
            end
          when 68, -4 # Opcode::CALL_INDIRECT
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            frame.pc = pc
            tail = opcode == Lowerer::TAIL_INDIRECT && frame.handlers.empty?
            frame = execute_indirect(frame, pools, frames, a, b, c, metrics, tail, owner)
            registers = frame.registers
            instructions = frame.instructions
            pc = Integer(frame.pc)
            next
          when 207, 208, 209, 210, 211, 212, 213 # Opcode::TABLE_SET through ELEM_DROP
            site = frame.function.table_sites.fetch(instructions.fetch(pc + 2))
            result = execute_table(opcode, site, registers)
            registers[a] = Integer(result) if a >= 0
          when 206 # Opcode::TABLE_GET
            table = @instance.store.tables.fetch(instructions.fetch(pc + 3))
            index = registers.fetch(instructions.fetch(pc + 2))
            raise Wardite::EvalError, "out of bounds table access" unless index.between?(0, table.current - 1)
            element = table.refs[index]
            reference_value = case element
            when nil then 0
            when Wardite::FunctionReference then reference_bits(element)
            when Wardite::ExternalReference then external_reference_bits(element)
            else @function_indices.fetch(element.object_id) + 1
            end
            registers[a] = Integer(reference_value)
          when 214 # Opcode::REF_AS_NON_NULL
            b = instructions.fetch(pc + 2)
            if FunctionEntry.exception_ref?(frame.function.register_types.fetch(b))
              frame.exception_registers[a] = frame.exception_registers[b] || raise(Wardite::EvalError, "null reference")
            else
              bits = registers.fetch(b)
              raise Wardite::EvalError, "null reference" if bits.zero?
              registers[a] = bits
            end
          when 205 # Opcode::REF_IS_NULL
            b = instructions.fetch(pc + 2)
            if FunctionEntry.exception_ref?(frame.function.register_types.fetch(b))
              registers[a] = frame.exception_registers[b].nil? ? 1 : 0
            else
              registers[a] = registers.fetch(b).zero? ? 1 : 0
            end
          when 203 # Opcode::RESULT_SET
            @extra_results[a - 1] = registers.fetch(instructions.fetch(pc + 2))
          when 204 # Opcode::RESULT_GET
            registers[a] = @extra_results.fetch(instructions.fetch(pc + 2) - 1)
          when 11 # Opcode::RETURN
            # Verified RETURN reads an initialized integer. Keep its native type
            # separate from the nullable array reads used by the ALU cases.
            return_value = a < 0 ? 0 : Integer(registers[a])
            destination = frame.return_register
            returning_exception = a >= 0 && !frame.exception_registers.empty? && FunctionEntry.exception_ref?(frame.function.register_types.fetch(a))
            exception_result = frame.exception_registers[a] if returning_exception
            frames.pop
            pool = pools[frame.pool_index]
            raise Wardite::EvalError, "missing MIR frame pool" unless pool
            pool.release(frame)
            if frames.empty?
              @returned_exception = exception_result
              return return_value
            end
            frame = current_frame(frames)
            registers = frame.registers
            if destination >= 0
              registers[destination] = return_value
              frame.exception_registers[destination] = exception_result if returning_exception
            end
            instructions = frame.instructions
            pc = Integer(frame.pc)
            next
          when 12 # Opcode::TRAP
            raise Wardite::Unreachable, "unreachable op"
          when 23 # Opcode::I32_EQ
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(23, registers[b], registers[c])
          when 24 # Opcode::I32_NE
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(24, registers[b], registers[c])
          when 25 # Opcode::I32_LTS
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(25, registers[b], registers[c])
          when 26 # Opcode::I32_LTU
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(26, registers[b], registers[c])
          when 27 # Opcode::I32_GTS
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(27, registers[b], registers[c])
          when 28 # Opcode::I32_GTU
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(28, registers[b], registers[c])
          when 29 # Opcode::I32_LES
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(29, registers[b], registers[c])
          when 30 # Opcode::I32_LEU
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(30, registers[b], registers[c])
          when 31 # Opcode::I32_GES
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(31, registers[b], registers[c])
          when 32 # Opcode::I32_GEU
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(32, registers[b], registers[c])
          when 33 # Opcode::I32_CLZ
            b = instructions.fetch(pc + 2)
            registers[a] = calculate(33, registers[b], 0)
          when 34 # Opcode::I32_CTZ
            b = instructions.fetch(pc + 2)
            registers[a] = calculate(34, registers[b], 0)
          when 35 # Opcode::I32_POPCNT
            b = instructions.fetch(pc + 2)
            registers[a] = calculate(35, registers[b], 0)
          when 36 # Opcode::I32_DIV_S
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(36, registers[b], registers[c])
          when 37 # Opcode::I32_DIV_U
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(37, registers[b], registers[c])
          when 38 # Opcode::I32_REM_S
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(38, registers[b], registers[c])
          when 39 # Opcode::I32_REM_U
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(39, registers[b], registers[c])
          when 40 # Opcode::I32_AND
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(40, registers[b], registers[c])
          when 41 # Opcode::I32_OR
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(41, registers[b], registers[c])
          when 42 # Opcode::I32_SHR_S
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(42, registers[b], registers[c])
          when 43 # Opcode::I32_ROTL
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(43, registers[b], registers[c])
          when 44 # Opcode::I32_ROTR
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = calculate(44, registers[b], registers[c])
          when 45 # Opcode::I32_EXTEND8_S
            b = instructions.fetch(pc + 2)
            registers[a] = calculate(45, registers[b], 0)
          when 46 # Opcode::I32_EXTEND16_S
            b = instructions.fetch(pc + 2)
            registers[a] = calculate(46, registers[b], 0)
          when 47 # Opcode::COPY_REF
            b = instructions.fetch(pc + 2)
            frame.exception_registers[a] = frame.exception_registers[b]
          when 48 # Opcode::EH_ENTER
            frame.handlers << a
          when 49 # Opcode::EH_TRIM
            frame.trim_handlers(a)
          when 50 # Opcode::THROW
            value_ref = exception_at(frame, a)
            frame = propagate(value_ref, frames, pools)
            registers = frame.registers
            instructions = frame.instructions
            pc = Integer(frame.pc)
            next
          when 51 # Opcode::THROW_REF
            value_ref = frame.exception_registers[a]
            raise Wardite::EvalError, "throw_ref null" unless value_ref
            frame = propagate(value_ref, frames, pools)
            registers = frame.registers
            instructions = frame.instructions
            pc = Integer(frame.pc)
            next
          when 52 # Opcode::GLOBAL_GET
            b = instructions.fetch(pc + 2)
            registers[a] = global_bits[slots ? slots.fetch(b) : b]
          when 53 # Opcode::GLOBAL_SET
            b = instructions.fetch(pc + 2)
            global_bits[slots ? slots.fetch(a) : a] = registers[b]
          when 217 # Opcode::EXN_GLOBAL_GET
            b = instructions.fetch(pc + 2)
            exn = @instance.store.globals.fetch(b).value
            frame.exception_registers[a] = exn.is_a?(ExceptionValue) ? exn : nil
            registers[a] = 0
          when 218 # Opcode::EXN_GLOBAL_SET
            b = instructions.fetch(pc + 2)
            @instance.store.globals.fetch(a).value = frame.exception_registers[b]
          when 54 # Opcode::I32_LOAD
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = @store_access.load32(registers[b], c)
          when 55 # Opcode::I32_LOAD8_S
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = @store_access.load(registers[b], c, 1, true)
          when 56 # Opcode::I32_LOAD8_U
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = @store_access.load8_u(registers[b], c)
          when 57 # Opcode::I32_LOAD16_S
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = @store_access.load(registers[b], c, 2, true)
          when 58 # Opcode::I32_LOAD16_U
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = @store_access.load(registers[b], c, 2, false)
          when 59 # Opcode::I32_STORE
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            @store_access.store32(registers[b], c, registers[a])
          when 60 # Opcode::I32_STORE8
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            @store_access.store(registers[b], c, 1, registers[a])
          when 61 # Opcode::I32_STORE16
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            @store_access.store(registers[b], c, 2, registers[a])
          when 215 # Opcode::INDEXED_LOAD
            access = frame.function.indexed_accesses.fetch(instructions.fetch(pc + 3))
            address = registers.fetch(instructions.fetch(pc + 2))
            registers[a] = Integer(memory_access(Integer(access.memory)).indexed_load(access, address))
          when 216 # Opcode::INDEXED_STORE
            access = frame.function.indexed_accesses.fetch(instructions.fetch(pc + 3))
            address = registers.fetch(instructions.fetch(pc + 2))
            memory_access(Integer(access.memory)).store(address, Integer(access.offset), 1 << access.alignment, registers.fetch(a))
          when 62 # Opcode::MEMORY_SIZE
            # Spinel can box page counts. Keep both writes in the integer register array.
            registers[a] = Integer(memory_access(instructions.fetch(pc + 3)).size)
          when 63 # Opcode::MEMORY_GROW
            b = instructions.fetch(pc + 2)
            registers[a] = Integer(memory_access(instructions.fetch(pc + 3)).grow(registers[b]))
          when 220 # Opcode::ATOMIC
            atomic = frame.function.atomic_sites.fetch(instructions.fetch(pc + 2))
            # All shared accesses already take the memory lock, including
            # ordinary loads/stores. A fence needs no additional ordering.
            unless atomic.operation == AtomicSite::FENCE
              previous = memory_access(Integer(atomic.memory)).atomic(atomic, registers)
              registers[a] = previous if a >= 0
            end
          when 219 # Opcode::DATA_DROP
            @instance.store.data_segments[a] = "".b
          when 64 # Opcode::MEMORY_INIT
            site = frame.function.memory_site(a)
            memory_access(site.memory_index).bulk(64, site, registers)
          when 65 # Opcode::MEMORY_COPY
            site = frame.function.memory_site(a)
            memory_access(site.memory_index).bulk(65, site, registers)
          when 66 # Opcode::MEMORY_FILL
            site = frame.function.memory_site(a)
            memory_access(site.memory_index).bulk(66, site, registers)
          when 69 # Opcode::I64_EQZ
            b = instructions.fetch(pc + 2)
            registers[a] = registers.fetch(b) == 0 ? 1 : 0
          when 70 # Opcode::I32_WRAP_I64
            if RUBY_ENGINE == "spinel" && @integer_runs
              buffer = @store_access.memory.buffer
              targets = frame.function.jump_targets
              resume_pc = SpinelInteger.wardite_integer_run(instructions, instructions.size,
                targets, targets.size, registers, registers, registers.size, buffer, buffer.size, pc)
              if resume_pc != pc
                pc = Integer(resume_pc)
                next
              end
            end
            b = instructions.fetch(pc + 2)
            address = registers.fetch(b) & 0xffffffff
            registers[a] = address
            c = instructions.fetch(pc + 3)
            unless c == 0
              value_slot = Integer(instructions.fetch(pc + 5))
              offset = instructions.fetch(pc + 7)
              if c == Opcode::I64_LOAD
                registers[value_slot] = @store_access.load64(address, offset)
              else
                @store_access.store64(address, offset, registers[value_slot])
              end
              pc += 2 * Lowerer::WIDTH
              next
            end
          when 71 # Opcode::I64_EQ
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = registers.fetch(b) == registers.fetch(c) ? 1 : 0
          when 72 # Opcode::I64_NE
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = registers.fetch(b) != registers.fetch(c) ? 1 : 0
          when 73 # Opcode::I64_LTS
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = registers.fetch(b) < registers.fetch(c) ? 1 : 0
          when 74 # Opcode::I64_LTU
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = (registers.fetch(b) ^ I64Arithmetic::MIN) < (registers.fetch(c) ^ I64Arithmetic::MIN) ? 1 : 0
          when 75 # Opcode::I64_GTS
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = registers.fetch(b) > registers.fetch(c) ? 1 : 0
          when 76 # Opcode::I64_GTU
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = (registers.fetch(b) ^ I64Arithmetic::MIN) > (registers.fetch(c) ^ I64Arithmetic::MIN) ? 1 : 0
          when 77 # Opcode::I64_LES
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = registers.fetch(b) <= registers.fetch(c) ? 1 : 0
          when 78 # Opcode::I64_LEU
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = (registers.fetch(b) ^ I64Arithmetic::MIN) <= (registers.fetch(c) ^ I64Arithmetic::MIN) ? 1 : 0
          when 79 # Opcode::I64_GES
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = registers.fetch(b) >= registers.fetch(c) ? 1 : 0
          when 80 # Opcode::I64_GEU
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = (registers.fetch(b) ^ I64Arithmetic::MIN) >= (registers.fetch(c) ^ I64Arithmetic::MIN) ? 1 : 0
          when 81 # Opcode::I64_CLZ
            b = instructions.fetch(pc + 2)
            registers[a] = I64Arithmetic.calculate(81, registers[b], 0)
          when 82 # Opcode::I64_CTZ
            b = instructions.fetch(pc + 2)
            registers[a] = I64Arithmetic.calculate(82, registers[b], 0)
          when 83 # Opcode::I64_POPCNT
            b = instructions.fetch(pc + 2)
            registers[a] = I64Arithmetic.calculate(83, registers[b], 0)
          when 84 # Opcode::I64_EXTEND8_S
            b = instructions.fetch(pc + 2)
            registers[a] = ((registers.fetch(b) & 0xff) ^ 0x80) - 0x80
          when 85 # Opcode::I64_EXTEND16_S
            b = instructions.fetch(pc + 2)
            registers[a] = ((registers.fetch(b) & 0xffff) ^ 0x8000) - 0x8000
          when 86 # Opcode::I64_EXTEND32_S
            b = instructions.fetch(pc + 2)
            registers[a] = ((registers.fetch(b) & 0xffffffff) ^ 0x80000000) - 0x80000000
          when 87 # Opcode::I64_EXTEND_I32_S
            b = instructions.fetch(pc + 2)
            registers[a] = ((registers.fetch(b) & 0xffffffff) ^ 0x80000000) - 0x80000000
          when 88 # Opcode::I64_EXTEND_I32_U
            b = instructions.fetch(pc + 2)
            registers[a] = registers.fetch(b)
          when 89 # Opcode::I64_AND
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = registers.fetch(b) & registers.fetch(c)
          when 90 # Opcode::I64_OR
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = registers.fetch(b) | registers.fetch(c)
          when 91 # Opcode::I64_XOR
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = registers.fetch(b) ^ registers.fetch(c)
          when 92 # Opcode::I64_SHL
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = I64Arithmetic.flat_shl(Integer(registers.fetch(b)), registers.fetch(c) & 63)
          when 93 # Opcode::I64_SHR_S
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = registers.fetch(b) >> (registers.fetch(c) & 63)
          when 94 # Opcode::I64_SHR_U
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = I64Arithmetic.flat_shr_u(Integer(registers.fetch(b)), registers.fetch(c) & 63)
          when 95 # Opcode::I64_ROTL
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = I64Arithmetic.flat_rotl(Integer(registers.fetch(b)), registers.fetch(c) & 63)
          when 96 # Opcode::I64_ROTR
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = I64Arithmetic.flat_rotl(Integer(registers.fetch(b)), (-(registers.fetch(c) & 63)) & 63)
          when 97 # Opcode::I64_ADD
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = I64Arithmetic.add_i64(registers[b], registers[c])
          when 98 # Opcode::I64_SUB
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = I64Arithmetic.subtract_i64(registers[b], registers[c])
          when 99 # Opcode::I64_MUL
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = I64Arithmetic.multiply_i64(registers[b], registers[c])
          when 100 # Opcode::I64_DIV_S
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = I64Arithmetic.calculate(100, registers[b], registers[c])
          when 101 # Opcode::I64_DIV_U
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = I64Arithmetic.calculate(101, registers[b], registers[c])
          when 102 # Opcode::I64_REM_S
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = I64Arithmetic.calculate(102, registers[b], registers[c])
          when 103 # Opcode::I64_REM_U
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = I64Arithmetic.calculate(103, registers[b], registers[c])
          when 104 # Opcode::I64_LOAD
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = @store_access.load64(registers[b], c)
          when 105 # Opcode::I64_LOAD8_S
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = @store_access.load_i64(registers[b], c, 1, true)
          when 106 # Opcode::I64_LOAD8_U
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = @store_access.load8_u(registers[b], c)
          when 107 # Opcode::I64_LOAD16_S
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = @store_access.load_i64(registers[b], c, 2, true)
          when 108 # Opcode::I64_LOAD16_U
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = @store_access.load_i64(registers[b], c, 2, false)
          when 109 # Opcode::I64_LOAD32_S
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = @store_access.load_i64(registers[b], c, 4, true)
          when 110 # Opcode::I64_LOAD32_U
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            registers[a] = @store_access.load_i64(registers[b], c, 4, false)
          when 111 # Opcode::I64_STORE
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            @store_access.store64(registers[b], c, registers[a])
          when 112 # Opcode::I64_STORE8
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            @store_access.store(registers[b], c, 1, registers[a])
          when 113 # Opcode::I64_STORE16
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            @store_access.store(registers[b], c, 2, registers[a])
          when 114 # Opcode::I64_STORE32
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            @store_access.store32(registers[b], c, registers[a])
          when 115 # Opcode::I64_GLOBAL_GET
            b = instructions.fetch(pc + 2)
            registers[a] = global_bits[slots ? slots.fetch(b) : b]
          when 116 # Opcode::I64_GLOBAL_SET
            b = instructions.fetch(pc + 2)
            global_bits[slots ? slots.fetch(a) : a] = registers[b]
          when 191 # Opcode::F32_GLOBAL_GET
            b = instructions.fetch(pc + 2)
            registers[a] = global_bits[slots ? slots.fetch(b) : b]
          when 192 # Opcode::F64_GLOBAL_GET
            b = instructions.fetch(pc + 2)
            registers[a] = global_bits[slots ? slots.fetch(b) : b]
          when 193 # Opcode::F32_GLOBAL_SET
            b = instructions.fetch(pc + 2)
            global_bits[slots ? slots.fetch(a) : a] = registers[b]
          when 194 # Opcode::F64_GLOBAL_SET
            b = instructions.fetch(pc + 2)
            global_bits[slots ? slots.fetch(a) : a] = registers[b]
          when 22 # Opcode::PROFILE
            b = instructions.fetch(pc + 2)
            c = instructions.fetch(pc + 3)
            metrics.record(a, b, c)
          else
            execute_float(opcode, instructions, pc, a, registers)
          end
          pc += Lowerer::WIDTH
        end
        # Steep treats while as possibly nil; execution always returns or raises.
        raise Wardite::EvalError, "Efflorescence: MIR execution ended without RETURN"
      end
    end
  end
end
