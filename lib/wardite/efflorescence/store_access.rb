# frozen_string_literal: true
# rbs_inline: enabled

module Wardite
  module Efflorescence
    # Checked byte operations and global synchronization live off the integer
    # dispatch path. Never retain a Memory#data buffer across a call.
    class StoreAccess
      PAGE_SIZE = 65536
      MAX_PAGES = 65536

      # @rbs start: Integer
      # @rbs length: Integer
      # @rbs size: Integer
      # @rbs return: void
      def self.check_range(start, length, size)
        unless start >= 0 && length >= 0 && start <= size && length <= size - start
          raise Wardite::EvalError, "out of bounds memory access"
        end
      end

      # @rbs @shared_state: Wardite::Efflorescence::SharedMemoryState?

      # @rbs store: Wardite::Store
      # @rbs memory_index: Integer
      def initialize(store, memory_index = 0)
        @memory_index = memory_index
        @store = store
        @shared_state = store.memories[memory_index]&.shared_state
      end

      # @rbs index: Integer
      # @rbs return: Wardite::Global
      def global_at(index)
        @store.globals[index] || raise(Wardite::EvalError, "invalid global index")
      end

      # @rbs index: Integer
      # @rbs return: Integer
      def global_get(index)
        value = global_at(index).value
        raise Wardite::EvalError, "invalid i32 global value" unless value.is_a?(Wardite::I32)
        value.value & 0xffffffff
      end

      # @rbs index: Integer
      # @rbs return: Integer
      def global_get_i64(index)
        value = global_at(index).value
        raise Wardite::EvalError, "invalid i64 global value" unless value.is_a?(Wardite::I64)
        value.value_s
      end

      # @rbs index: Integer
      # @rbs type: Symbol
      # @rbs return: Integer
      def global_get_float(index, type)
        value = global_at(index).value
        if type == :f32 && value.is_a?(Wardite::F32)
          value.raw_bits
        elsif type == :f64 && value.is_a?(Wardite::F64)
          value.raw_bits
        else
          raise Wardite::EvalError, "invalid #{type} global value"
        end
      end

      # @rbs index: Integer
      # @rbs type: Symbol
      # @rbs value: Integer
      # @rbs return: void
      def global_set_float(index, type, value)
        global_at(index).value = type == :f32 ? Wardite::F32.from_bits(value) : Wardite::F64.from_bits(value)
      end

      # Boxing is confined to the shared Store boundary. Existing register
      # snapshots contain independent integers, never a mutable Global object.
      # @rbs index: Integer
      # @rbs value: Integer
      # @rbs return: void
      def global_set(index, value)
        global_at(index).value = Wardite::I32.new(value)
      end

      # @rbs index: Integer
      # @rbs value: Integer
      # @rbs return: void
      def global_set_i64(index, value)
        global_at(index).value = Wardite::I64(value)
      end

      # @rbs index: Integer
      # @rbs type: Symbol
      # @rbs return: Integer
      def global_bits_at(index, type)
        case type
        when :i32 then global_get(index)
        when :i64 then global_get_i64(index)
        else global_get_float(index, type)
        end
      end

      # @rbs index: Integer
      # @rbs type: Symbol
      # @rbs value: Integer
      # @rbs return: void
      def write_global_bits(index, type, value)
        return if value == global_bits_at(index, type)

        case type
        when :i32 then global_set(index, value)
        when :i64 then global_set_i64(index, value)
        else global_set_float(index, type, value)
        end
      end

      # @rbs access: Wardite::Efflorescence::IndexedAccess
      # @rbs address: Integer
      # @rbs return: Integer
      def indexed_load(access, address)
        width = 1 << access.alignment
        if access.type == :i64 || access.type == :f64
          load_i64(address, access.offset, width, access.signed)
        else
          load(address, access.offset, width, access.signed)
        end
      end

      # Return both bytes so the VM can retain the guest-visible input byte.
      # @rbs address: Integer
      # @rbs table: Integer
      # @rbs return: Integer
      def byte_lookup(address, table)
        if RUBY_ENGINE == "spinel" && !@shared_state
          source = memory.buffer
          pair = SpinelInteger.wardite_byte_lookup(source, source.size, address, table)
          raise Wardite::EvalError, "out of bounds memory access" if pair < 0
          return pair
        end
        byte = load8_u(address, 0)
        (byte << 8) | load8_u((table + byte) & 0xffffffff, 0)
      end

      # @rbs address: Integer
      # @rbs offset: Integer
      # @rbs return: Integer
      def load8_u(address, offset)
        memory.read_u8(address + offset)
      end

      # Full-width operations know the buffer type and size at translation
      # time. Reacquire the buffer on each access because memory can grow.
      # @rbs address: Integer
      # @rbs offset: Integer
      # @rbs return: Integer
      def load32(address, offset)
        return load_shared(address, offset, 4, false) if @shared_state
        start = address + offset
        if RUBY_ENGINE == "spinel"
          source = memory.buffer
          StoreAccess.check_range(start, 4, source.size)
          return Integer(source.get_value(:u32, start))
        end
        data = memory.data
        StoreAccess.check_range(start, 4, data.bytesize)
        Integer(data.unpack1("V", offset: start))
      end

      # @rbs address: Integer
      # @rbs offset: Integer
      # @rbs value: Integer
      # @rbs return: void
      def store32(address, offset, value)
        return store_shared(address, offset, 4, value) if @shared_state
        start = address + offset
        if RUBY_ENGINE == "spinel"
          target = memory.buffer
          StoreAccess.check_range(start, 4, target.size)
          target.set_value(:u32, start, value & 0xffffffff)
          return
        end
        data = memory.data
        StoreAccess.check_range(start, 4, data.bytesize)
        data[start, 4] = [value].pack("V")
      end

      # @rbs address: Integer
      # @rbs offset: Integer
      # @rbs return: Integer
      def load64(address, offset)
        return load_i64_shared(address, offset, 8, false) if @shared_state
        start = address + offset
        if RUBY_ENGINE == "spinel"
          source = memory.buffer
          StoreAccess.check_range(start, 8, source.size)
          return Integer(source.get_value(:s64, start))
        end
        data = memory.data
        StoreAccess.check_range(start, 8, data.bytesize)
        Integer(data.unpack1("q<", offset: start))
      end

      # @rbs address: Integer
      # @rbs offset: Integer
      # @rbs value: Integer
      # @rbs return: void
      def store64(address, offset, value)
        return store_shared(address, offset, 8, value) if @shared_state
        start = address + offset
        if RUBY_ENGINE == "spinel"
          target = memory.buffer
          StoreAccess.check_range(start, 8, target.size)
          target.set_value(:s64, start, value)
          return
        end
        data = memory.data
        StoreAccess.check_range(start, 8, data.bytesize)
        data[start, 8] = [value].pack("q<")
      end

      # Keep the mutex exception handler off the ordinary load/store path.
      # @rbs address: Integer
      # @rbs offset: Integer
      # @rbs width: Integer
      # @rbs signed: bool
      # @rbs return: Integer
      def load(address, offset, width, signed)
        return load_shared(address, offset, width, signed) if @shared_state
        load_unlocked(address, offset, width, signed)
      end

      # @rbs address: Integer
      # @rbs offset: Integer
      # @rbs width: Integer
      # @rbs signed: bool
      # @rbs return: Integer
      def load_shared(address, offset, width, signed)
        state = @shared_state || raise(Wardite::EvalError, "missing shared memory state")
        state.lock.synchronize { load_unlocked(address, offset, width, signed) }
      end
      private :load_shared

      # @rbs address: Integer
      # @rbs offset: Integer
      # @rbs width: Integer
      # @rbs signed: bool
      # @rbs return: Integer
      def load_unlocked(address, offset, width, signed)
        start = address + offset
        if RUBY_ENGINE == "spinel"
          source = memory.buffer
          StoreAccess.check_range(start, width, source.size)
          value = case width
          when 1 then Integer(source.get_value(:U8, start))
          when 2 then Integer(source.get_value(:u16, start))
          else Integer(source.get_value(:u32, start))
          end
        else
          data = memory.data
          StoreAccess.check_range(start, width, data.bytesize)
          value = read_word(data, start, width)
        end
        if signed && value >= (1 << (width * 8 - 1))
          value -= 1 << (width * 8)
        end
        value & 0xffffffff
      end
      private :load_unlocked

      # @rbs address: Integer
      # @rbs offset: Integer
      # @rbs width: Integer
      # @rbs signed: bool
      # @rbs return: Integer
      def load_i64(address, offset, width, signed)
        return load_i64_shared(address, offset, width, signed) if @shared_state
        load_i64_unlocked(address, offset, width, signed)
      end

      # @rbs address: Integer
      # @rbs offset: Integer
      # @rbs width: Integer
      # @rbs signed: bool
      # @rbs return: Integer
      def load_i64_shared(address, offset, width, signed)
        state = @shared_state || raise(Wardite::EvalError, "missing shared memory state")
        state.lock.synchronize { load_i64_unlocked(address, offset, width, signed) }
      end
      private :load_i64_shared

      # @rbs address: Integer
      # @rbs offset: Integer
      # @rbs width: Integer
      # @rbs signed: bool
      # @rbs return: Integer
      def load_i64_unlocked(address, offset, width, signed)
        start = address + offset
        if RUBY_ENGINE == "spinel"
          source = memory.buffer
          StoreAccess.check_range(start, width, source.size)
          return Integer(source.get_value(:s64, start)) if width == 8

          value = case width
          when 1 then Integer(source.get_value(:U8, start))
          when 2 then Integer(source.get_value(:u16, start))
          else Integer(source.get_value(:u32, start))
          end
          return signed ? I64Arithmetic.extend(value, width * 8) : value
        end
        data = memory.data
        StoreAccess.check_range(start, width, data.bytesize)
        if width == 8
          I64Arithmetic.join(read_word(data, start, 4), read_word(data, start + 4, 4))
        else
          value = read_word(data, start, width)
          signed ? I64Arithmetic.extend(value, width * 8) : value
        end
      end
      private :load_i64_unlocked

      # Check the whole access before the first write. Effective addresses are
      # wide integers; the static offset never wraps back into memory32.
      # @rbs address: Integer
      # @rbs offset: Integer
      # @rbs width: Integer
      # @rbs value: Integer
      # @rbs return: void
      def store(address, offset, width, value)
        return store_shared(address, offset, width, value) if @shared_state
        store_unlocked(address, offset, width, value)
      end

      # @rbs address: Integer
      # @rbs offset: Integer
      # @rbs width: Integer
      # @rbs value: Integer
      # @rbs return: void
      def store_shared(address, offset, width, value)
        state = @shared_state || raise(Wardite::EvalError, "missing shared memory state")
        state.lock.synchronize { store_unlocked(address, offset, width, value) }
      end
      private :store_shared

      # @rbs address: Integer
      # @rbs offset: Integer
      # @rbs width: Integer
      # @rbs value: Integer
      # @rbs return: void
      def store_unlocked(address, offset, width, value)
        start = address + offset
        if RUBY_ENGINE == "spinel"
          target = memory.buffer
          StoreAccess.check_range(start, width, target.size)
          case width
          when 1 then target.set_value(:U8, start, value & 255)
          when 2 then target.set_value(:u16, start, value & 0xffff)
          when 4 then target.set_value(:u32, start, value & 0xffffffff)
          when 8 then target.set_value(:s64, start, value)
          end
          return
        end
        data = memory.data
        StoreAccess.check_range(start, width, data.bytesize)
        byte = 0
        while byte < width
          data.setbyte(start + byte, (value >> (byte * 8)) & 255)
          byte += 1
        end
      end
      private :store_unlocked

      # @rbs site: AtomicSite
      # @rbs registers: Array[Integer]
      # @rbs return: Integer
      def atomic(site, registers)
        state = @shared_state
        return state.lock.synchronize { atomic_unlocked(site, registers) } if state
        atomic_unlocked(site, registers)
      end

      # @rbs site: AtomicSite
      # @rbs registers: Array[Integer]
      # @rbs return: Integer
      def atomic_unlocked(site, registers)
        width = 1 << site.alignment
        sources = site.sources
        address = registers.fetch(sources.fetch(0)) + site.offset
        raise Wardite::EvalError, "unaligned atomic" unless (address & (width - 1)).zero?
        operation = site.family
        if operation == AtomicSite::STORE
          store_unlocked(address, 0, width, registers.fetch(sources.fetch(1)))
          return 0
        end
        old = load_i64_unlocked(address, 0, width, false)
        return old if operation == AtomicSite::LOAD
        value = registers.fetch(sources.fetch(1))
        state = @shared_state
        if operation == AtomicSite::NOTIFY
          return state ? state.notify(address, value) : 0
        elsif operation == AtomicSite::WAIT32 || operation == AtomicSite::WAIT64
          raise Wardite::EvalError, "expected shared memory" unless state
          return 1 if old != value
          return state.wait(address, registers.fetch(sources.fetch(2)))
        end
        value &= (1 << (8 * width)) - 1 if width < 8
        updated = case operation
        when AtomicSite::ADD then I64Arithmetic.add_i64(old, value)
        when AtomicSite::SUB then I64Arithmetic.subtract_i64(old, value)
        when AtomicSite::AND then old & value
        when AtomicSite::OR then old | value
        when AtomicSite::XOR then old ^ value
        when AtomicSite::XCHG then value
        when AtomicSite::CMPXCHG
          return old unless old == value
          registers.fetch(sources.fetch(2))
        else raise Wardite::EvalError, "invalid atomic operation"
        end
        store_unlocked(address, 0, width, updated)
        old
      end
      private :atomic_unlocked

      # @rbs return: Integer
      def size
        memory.current
      end

      # Only the buffer preparation boundary handles allocation failure. Ruby
      # implementation errors and traps must propagate rather than look like a
      # successful Wasm instruction returning -1.
      # @rbs delta: Integer
      # @rbs return: Integer
      def grow(delta)
        target = memory
        return target.grow(delta) & 0xffffffff if RUBY_ENGINE == "spinel" || @shared_state

        previous = target.current
        declared = target.max
        limit = declared && declared < MAX_PAGES ? declared : MAX_PAGES
        return 0xffffffff if delta < 0 || previous > limit || delta > limit - previous
        return previous if delta == 0
        begin
          data = grown_buffer(target, delta)
        rescue NoMemoryError
          return 0xffffffff
        end
        target.data = data
        target.current = previous + delta
        previous
      end

      # Kept separate so tests can inject allocation failure without requesting
      # gigabytes or depending on the process's available resources.
      # @rbs target: Wardite::Memory
      # @rbs delta: Integer
      # @rbs return: String
      def grown_buffer(target, delta)
        target.data + ("\0".b * (delta * PAGE_SIZE))
      end

      # Resolve table operands off the hot dispatch path. In particular do not
      # widen its b/c integer-word locals with nullable array reads.
      # @rbs opcode: Integer
      # @rbs site: Wardite::Efflorescence::MemorySite
      # @rbs registers: Array[Integer]
      # @rbs return: void
      def bulk(opcode, site, registers)
        destination = registers.fetch(site.sources.fetch(0))
        source = registers.fetch(site.sources.fetch(1))
        length = registers.fetch(site.sources.fetch(2))
        case opcode
        when Opcode::MEMORY_INIT then init(site.data_index, destination, source, length)
        when Opcode::MEMORY_COPY
          origin = @store.memories.fetch(site.source_memory_index)
          if origin.equal?(memory)
            copy(destination, source, length)
          else
            StoreAccess.check_range(source, length, origin.current * PAGE_SIZE)
            StoreAccess.check_range(destination, length, memory.current * PAGE_SIZE)
            memory.write_bytes(destination, origin.read_bytes(source, length))
          end
        when Opcode::MEMORY_FILL then fill(destination, source, length)
        else raise Wardite::EvalError, "invalid bulk memory opcode"
        end
      end

      # @rbs destination: Integer
      # @rbs source: Integer
      # @rbs length: Integer
      # @rbs return: void
      def copy(destination, source, length)
        state = @shared_state
        return state.lock.synchronize { copy_unlocked(destination, source, length) } if state
        copy_unlocked(destination, source, length)
      end

      # @rbs destination: Integer
      # @rbs source: Integer
      # @rbs length: Integer
      # @rbs return: void
      def copy_unlocked(destination, source, length)
        if RUBY_ENGINE == "spinel"
          target = memory.buffer
          StoreAccess.check_range(destination, length, target.size)
          StoreAccess.check_range(source, length, target.size)
          target.copy(target, destination, length, source) if length > 0
          return
        end
        data = memory.data
        StoreAccess.check_range(destination, length, data.bytesize)
        StoreAccess.check_range(source, length, data.bytesize)
        # Walk backward when the destination starts inside the source, so an
        # overlapping copy reads each byte before overwriting it.
        if destination > source
          index = length - 1
          while index >= 0
            data.setbyte(destination + index, data.getbyte(source + index) || raise(Wardite::EvalError, "missing checked memory byte"))
            index -= 1
          end
        else
          index = 0
          while index < length
            data.setbyte(destination + index, data.getbyte(source + index) || raise(Wardite::EvalError, "missing checked memory byte"))
            index += 1
          end
        end
      end
      private :copy_unlocked

      # @rbs destination: Integer
      # @rbs value: Integer
      # @rbs length: Integer
      # @rbs return: void
      def fill(destination, value, length)
        state = @shared_state
        return state.lock.synchronize { fill_unlocked(destination, value, length) } if state
        fill_unlocked(destination, value, length)
      end

      # @rbs destination: Integer
      # @rbs value: Integer
      # @rbs length: Integer
      # @rbs return: void
      def fill_unlocked(destination, value, length)
        if RUBY_ENGINE == "spinel"
          target = memory.buffer
          StoreAccess.check_range(destination, length, target.size)
          target.clear(value & 255, destination, length) if length > 0
          return
        end
        data = memory.data
        StoreAccess.check_range(destination, length, data.bytesize)
        return if length == 0

        byte = value & 255
        if data.encoding == Encoding::BINARY
          chunk_size = length < PAGE_SIZE ? length : PAGE_SIZE
          byte_string = byte.chr(Encoding::BINARY)
          chunk = byte_string * chunk_size
          while length >= chunk_size
            data[destination, chunk_size] = chunk
            destination += chunk_size
            length -= chunk_size
          end
          data[destination, length] = byte_string * length if length > 0
          return
        end

        index = 0
        while index < length
          data.setbyte(destination + index, byte)
          index += 1
        end
      end
      private :fill_unlocked

      # @rbs index: Integer
      # @rbs destination: Integer
      # @rbs source: Integer
      # @rbs length: Integer
      # @rbs return: void
      def init(index, destination, source, length)
        state = @shared_state
        return state.lock.synchronize { init_unlocked(index, destination, source, length) } if state
        init_unlocked(index, destination, source, length)
      end

      # @rbs index: Integer
      # @rbs destination: Integer
      # @rbs source: Integer
      # @rbs length: Integer
      # @rbs return: void
      def init_unlocked(index, destination, source, length)
        segment = @store.data_segments[index] || raise(Wardite::EvalError, "invalid data segment")
        if RUBY_ENGINE == "spinel"
          target = memory.buffer
          StoreAccess.check_range(destination, length, target.size)
          StoreAccess.check_range(source, length, segment.bytesize)
          target.set_string(segment, destination, length, source) if length > 0
          return
        end
        data = memory.data
        StoreAccess.check_range(destination, length, data.bytesize)
        StoreAccess.check_range(source, length, segment.bytesize)
        index = 0
        while index < length
          data.setbyte(destination + index, segment.getbyte(source + index) || raise(Wardite::EvalError, "missing checked segment byte"))
          index += 1
        end
      end
      private :init_unlocked

      # Read up to four checked little-endian bytes as an unsigned limb.
      # @rbs data: String
      # @rbs start: Integer
      # @rbs width: Integer
      # @rbs return: Integer
      def read_word(data, start, width)
        value = 0
        byte = 0
        while byte < width
          part = data.getbyte(start + byte) || raise(Wardite::EvalError, "missing checked memory byte")
          value |= part << (byte * 8)
          byte += 1
        end
        value
      end

      # @rbs return: Wardite::Memory
      def memory
        @store.memories[@memory_index] || raise(Wardite::EvalError, "missing memory 0")
      end
    end
  end
end
