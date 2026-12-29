# frozen_string_literal: true
# rbs_inline: enabled

module Wardite
  module Efflorescence
    module SpinelInteger
      # @rbs!
      #   def self.ffi_source: (String) -> void
      #   def self.ffi_func: (Symbol, Array[Symbol], Symbol) -> void
      #   def self.wardite_i64_add: (Integer, Integer) -> Integer
      #   def self.wardite_i64_sub: (Integer, Integer) -> Integer
      #   def self.wardite_i64_mul: (Integer, Integer) -> Integer
      #   def self.wardite_i64_shl: (Integer, Integer) -> Integer
      #   def self.wardite_i64_shr_u: (Integer, Integer) -> Integer
      #   def self.wardite_integer_run: (Array[Integer], Integer, Array[Integer], Integer, Array[Integer], Array[Integer], Integer, IO::Buffer, Integer, Integer) -> Integer
      #   def self.wardite_byte_lookup: (IO::Buffer, Integer, Integer, Integer) -> Integer

      ffi_source <<~C
        #include <stdint.h>

        int64_t wardite_i64_add(int64_t a, int64_t b) {
          return (int64_t)((uint64_t)a + (uint64_t)b);
        }

        int64_t wardite_i64_sub(int64_t a, int64_t b) {
          return (int64_t)((uint64_t)a - (uint64_t)b);
        }

        int64_t wardite_i64_mul(int64_t a, int64_t b) {
          return (int64_t)((uint64_t)a * (uint64_t)b);
        }

        int64_t wardite_i64_shl(int64_t bits, int64_t count) {
          return (int64_t)((uint64_t)bits << ((uint64_t)count & 63));
        }

        int64_t wardite_i64_shr_u(int64_t bits, int64_t count) {
          return (int64_t)((uint64_t)bits >> ((uint64_t)count & 63));
        }

        // The borrowed view is valid only within this call. The table address
        // wraps in memory32; each byte load can trap separately.
        int wardite_byte_lookup(void *memory, size_t size, uint32_t address, uint32_t table) {
          const uint8_t *bytes = (const uint8_t *)memory;
          if (address >= size) return -1;
          uint32_t byte = bytes[address];
          uint32_t index = table + byte;
          if (index >= size) return -1;
          return (int)((byte << 8) | bytes[index]);
        }

        #include <string.h>

        // A bounded run starting at i32.wrap_i64. Keep original PCs, including
        // both slots in wrap + load/store. Unknown instructions or failed access
        // checks return the PC before that instruction to the normal interpreter.
        int64_t wardite_integer_run(const int64_t *code, size_t words,
                                    const int64_t *targets, size_t count,
                                    const int64_t *slots, const int64_t *again, size_t registers,
                                    void *memory, size_t size, size_t pc) {
        #if defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__ && SIZE_MAX == UINT64_MAX
          enum {
            COPY = 0, I32_ADD = 1, I32_SUB = 2,
            I32_XOR = 4, I32_SHL = 5, I32_SHR_U = 6,
            I32_EQZ = 7, BR = 8, BR_IF = 9,
            I32_ADD_IMM = 13, I32_SUB_IMM = 14, BR_IF_ZERO = 19,
            I32_EQ = 23, I32_NE = 24, I32_AND = 40,
            I32_OR = 41, I32_LOAD = 54, I32_LOAD8_U = 56,
            I32_STORE = 59, I64_EQZ = 69, I32_WRAP_I64 = 70,
            I64_EQ = 71, I64_NE = 72, I64_EXTEND_I32_U = 88,
            I64_AND = 89, I64_OR = 90, I64_XOR = 91,
            I64_SHL = 92, I64_SHR_U = 94, I64_ADD = 97,
            I64_SUB = 98, I64_MUL = 99, I64_LOAD = 104,
            I64_LOAD8_U = 106, I64_LOAD32_U = 110, I64_STORE = 111,
            BR_IF_I64_EQ = 195, BR_TABLE = 221, BR_IF_I32_EQ = 222,
            BR_IF_I32_NE = 223, BR_IF_I64_NE = 224,
          };
          // Spinel 77dfbc2 borrows the storage of an Array[Integer] directly
          // (as for qsort). Do not write to a conversion buffer for boxed arrays.
          // The frame owns these mutable, non-null integer slots for this call.
          if (!slots || slots != again || !code || !memory || !size) return pc;
          int64_t *r = (int64_t *)slots;
          unsigned char *bytes = memory;
        #define UNARY() do { if (b >= registers) return pc; x = r[b]; } while (0)
        #define BINARY() do { UNARY(); if (c >= registers) return pc; y = r[c]; } while (0)
          for (int left = 256; left > 0 && pc < words && words - pc >= 4; --left) {
            const int64_t *op = code + pc;
            size_t a = op[1], b = op[2], c = op[3];
            if (op[0] == BR) { pc = a; continue; }
            if (a >= registers) return pc;
            uint64_t x, y;
            switch (op[0]) {
              case BR_TABLE: {
                size_t i = (uint32_t)r[a];
                if (!targets || b >= count || c >= count - b) return pc;
                pc = targets[b + (i < c ? i : c)];
                continue;
              }
              case BR_IF_ZERO: pc = r[a] == 0 ? b : pc + 4; continue;
              case BR_IF: pc = r[a] != 0 ? b : pc + 4; continue;
              case BR_IF_I64_EQ: case BR_IF_I32_EQ:
                if (c >= registers) return pc;
                pc = r[a] == r[c] ? b : pc + 4;
                continue;
              case BR_IF_I64_NE: case BR_IF_I32_NE:
                if (c >= registers) return pc;
                pc = r[a] != r[c] ? b : pc + 4;
                continue;
              case I32_WRAP_I64: UNARY(); r[a] = (uint32_t)x; break;
              case COPY: case I64_EXTEND_I32_U: UNARY(); r[a] = x; break;
              case I32_EQZ: case I64_EQZ: UNARY(); r[a] = x == 0; break;
              case I32_ADD_IMM: UNARY(); r[a] = (uint32_t)(x + c); break;
              case I32_SUB_IMM: UNARY(); r[a] = (uint32_t)(x - c); break;
              case I32_LOAD8_U: case I64_LOAD8_U:
                UNARY();
                if (c >= size || x >= size - c) return pc;
                r[a] = bytes[c + x];
                break;
              case I32_LOAD: case I64_LOAD32_U: case I64_LOAD:
              case I32_STORE: case I64_STORE: {
                UNARY();
                size_t width = (op[0] == I64_LOAD || op[0] == I64_STORE) ? 8 : 4;
                if (c > size || x > size - c || width > size - c - x) return pc;
                if (op[0] == I32_STORE || op[0] == I64_STORE) {
                  memcpy(bytes + c + x, r + a, width);
                } else {
                  uint64_t value = 0;
                  memcpy(&value, bytes + c + x, width);
                  r[a] = value;
                }
                break;
              }
              case I32_EQ: case I64_EQ: BINARY(); r[a] = x == y; break;
              case I32_NE: case I64_NE: BINARY(); r[a] = x != y; break;
              case I32_SHL: BINARY(); r[a] = (uint32_t)x << (y & 31); break;
              case I32_SHR_U: BINARY(); r[a] = (uint32_t)x >> (y & 31); break;
              case I32_ADD: BINARY(); r[a] = (uint32_t)(x + y); break;
              case I32_SUB: BINARY(); r[a] = (uint32_t)(x - y); break;
              case I32_AND: case I64_AND: BINARY(); r[a] = x & y; break;
              case I32_OR: case I64_OR: BINARY(); r[a] = x | y; break;
              case I32_XOR: case I64_XOR: BINARY(); r[a] = x ^ y; break;
              case I64_SHL: BINARY(); r[a] = x << (y & 63); break;
              case I64_SHR_U: BINARY(); r[a] = x >> (y & 63); break;
              case I64_ADD: BINARY(); r[a] = x + y; break;
              case I64_SUB: BINARY(); r[a] = x - y; break;
              case I64_MUL: BINARY(); r[a] = x * y; break;
              default: return pc;
            }
            pc += 4;
          }
        #undef BINARY
        #undef UNARY
        #endif
          return pc;
        }
      C
      ffi_func :wardite_integer_run, [:int_array, :size_t, :int_array, :size_t,
        :int_array, :int_array, :size_t, :buffer_inout, :size_t, :size_t], :int64
      ffi_func :wardite_i64_add, [:int64, :int64], :int64
      ffi_func :wardite_i64_sub, [:int64, :int64], :int64
      ffi_func :wardite_i64_mul, [:int64, :int64], :int64
      ffi_func :wardite_i64_shl, [:int64, :int64], :int64
      ffi_func :wardite_i64_shr_u, [:int64, :int64], :int64
      ffi_func :wardite_byte_lookup, [:buffer_in, :size_t, :uint32, :uint32], :int
    end
  end
end
