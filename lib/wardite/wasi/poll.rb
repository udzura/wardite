# frozen_string_literal: true
# rbs_inline: enabled

module Wardite
  module Wasi
    # Preview 1 uses 48-byte subscriptions and 32-byte events on wasm32.
    # Copy subscriptions before writing anything, even for overlapping buffers.
    class Poll
      CLOCK = 0
      READ = 1
      WRITE = 2

      class Subscription
        attr_reader :userdata #: String
        attr_reader :type #: Integer
        attr_accessor :index #: Integer
        attr_accessor :deadline #: Float
        attr_accessor :error #: Integer

        # @rbs userdata: String
        # @rbs type: Integer
        def initialize(userdata, type)
          @userdata = userdata
          @type = type
          @index = 0
          @deadline = 0.0
          @error = 0
        end
      end

      # @rbs memory: Wardite::Memory
      # @rbs files: Hash[Integer, IO | File | PreopenedDir]
      def initialize(memory, files)
        @memory = memory
        @files = files
        @readers = [] #: Array[IO]
        @writers = [] #: Array[IO]
        @subscriptions = [] #: Array[Wardite::Wasi::Poll::Subscription]
      end

      # @rbs input: Integer
      # @rbs output: Integer
      # @rbs count: Integer
      # @rbs result: Integer
      # @rbs return: Integer
      def wait(input, output, count, result)
        return EINVAL if count.zero?
        return EFAULT unless @memory.range?(input, count * 48) && @memory.range?(output, count * 32) && @memory.range?(result, 4)
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC).to_f
        first = -1.0
        count.times do |i|
          pos = input + i * 48
          type = @memory.read_u8(pos + 8)
          sub = Subscription.new(@memory.read_bytes(pos, 8), type)
          id = @memory.read_u32(pos + 16)
          if type == CLOCK
            flags = @memory.read_u8(pos + 40) | (@memory.read_u8(pos + 41) << 8)
            return EINVAL if flags > 1 || id > 3
            sub.error = ENOTSUP if id > 1
            # Scale before combining the words to cover all unsigned timeouts.
            seconds = (@memory.read_u32(pos + 28) * 4294967296.0 + @memory.read_u32(pos + 24)) / 1e9
            if flags == 1
              seconds -= id == 0 ? Process.clock_gettime(Process::CLOCK_REALTIME) : now
            end
            sub.deadline = seconds > 0 ? (now + seconds).to_f : now
            first = sub.deadline if first < 0 || sub.deadline < first
          elsif type == READ || type == WRITE
            io = @files[id]
            if io.is_a?(IO) && !io.closed?
              list = type == READ ? @readers : @writers
              sub.index = list.size
              list << io
            else
              sub.error = EBADF
            end
          else
            return EINVAL
          end
          first = now if sub.error != 0
          @subscriptions << sub
        end
        # Bound the host timeout even for a u64::MAX subscription. Recheck
        # the deadline on early or rounded-down returns from select.
        while true
          delay = first < 0 ? 86400.0 : first - Process.clock_gettime(Process::CLOCK_MONOTONIC)
          delay = 0.0 if delay < 0
          delay = 86400.0 if delay > 86400.0
          ready = IO.select(@readers, @writers, nil, delay)
          readers = ready ? ready[0] : [] #: Array[IO]
          writers = ready ? ready[1] : [] #: Array[IO]
          n = emit(output, readers, writers)
          if n > 0
            @memory.write_bytes(result, [n].pack("V"))
            return 0
          end
        end
        0
      end

      private

      # @rbs output: Integer
      # @rbs readers: Array[IO]
      # @rbs writers: Array[IO]
      # @rbs return: Integer
      def emit(output, readers, writers)
        now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        n = 0
        @subscriptions.each do |sub|
          bytes = flags = 0
          if sub.error.zero?
            if sub.type == CLOCK
              next if sub.deadline > now
            else
              io = (sub.type == READ ? @readers : @writers).fetch(sub.index)
              next unless (sub.type == READ ? readers : writers).include?(io)
              if sub.type == READ
                if io.stat.file?
                  bytes = [io.stat.size - io.pos, 0].max
                elsif io.eof?
                  flags = 1 # EVENTRWFLAGS_FD_READWRITE_HANGUP
                else
                  bytes = 1 # conservative lower bound on a readable stream
                end
              end
            end
          end
          event = sub.userdata + [sub.error, sub.type, bytes, flags].pack("vCx5Q<vx6")
          @memory.write_bytes(output + 32 * n, event)
          n += 1
        end
        n
      end
    end
  end
end
