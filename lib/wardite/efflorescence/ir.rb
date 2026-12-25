# frozen_string_literal: true
# rbs_inline: enabled

module Wardite
  module Efflorescence
    class UnsupportedFeature < Wardite::LoadError; end
    class TranslationError < Wardite::LoadError; end

    module Opcode
      COPY = 0
      I32_ADD = 1
      I32_SUB = 2
      I32_MUL = 3
      I32_XOR = 4
      I32_SHL = 5
      I32_SHR_U = 6
      I32_EQZ = 7
      BR = 8
      BR_IF = 9
      CALL = 10
      RETURN = 11
      TRAP = 12
      I32_ADD_IMM = 13
      I32_SUB_IMM = 14
      I32_MUL_IMM = 15
      I32_XOR_IMM = 16
      I32_SHL_IMM = 17
      I32_SHR_U_IMM = 18
      BR_IF_ZERO = 19
      I32_XOR_SHR_U_IMM = 20
      I32_XOR_SHL_IMM = 21
      PROFILE = 22

      I32_EQ = 23
      I32_NE = 24
      I32_LTS = 25
      I32_LTU = 26
      I32_GTS = 27
      I32_GTU = 28
      I32_LES = 29
      I32_LEU = 30
      I32_GES = 31
      I32_GEU = 32
      I32_CLZ = 33
      I32_CTZ = 34
      I32_POPCNT = 35
      I32_DIV_S = 36
      I32_DIV_U = 37
      I32_REM_S = 38
      I32_REM_U = 39
      I32_AND = 40
      I32_OR = 41
      I32_SHR_S = 42
      I32_ROTL = 43
      I32_ROTR = 44
      I32_EXTEND8_S = 45
      I32_EXTEND16_S = 46
      COPY_REF = 47
      EH_ENTER = 48
      EH_TRIM = 49
      THROW = 50
      THROW_REF = 51

      GLOBAL_GET = 52
      GLOBAL_SET = 53
      I32_LOAD = 54
      I32_LOAD8_S = 55
      I32_LOAD8_U = 56
      I32_LOAD16_S = 57
      I32_LOAD16_U = 58
      I32_STORE = 59
      I32_STORE8 = 60
      I32_STORE16 = 61
      MEMORY_SIZE = 62
      MEMORY_GROW = 63
      MEMORY_INIT = 64
      MEMORY_COPY = 65
      MEMORY_FILL = 66
      CALL_HOST = 67
      CALL_INDIRECT = 68

      I64_EQZ = 69
      I32_WRAP_I64 = 70
      I64_EQ = 71
      I64_NE = 72
      I64_LTS = 73
      I64_LTU = 74
      I64_GTS = 75
      I64_GTU = 76
      I64_LES = 77
      I64_LEU = 78
      I64_GES = 79
      I64_GEU = 80
      I64_CLZ = 81
      I64_CTZ = 82
      I64_POPCNT = 83
      I64_EXTEND8_S = 84
      I64_EXTEND16_S = 85
      I64_EXTEND32_S = 86
      I64_EXTEND_I32_S = 87
      I64_EXTEND_I32_U = 88
      I64_AND = 89
      I64_OR = 90
      I64_XOR = 91
      I64_SHL = 92
      I64_SHR_S = 93
      I64_SHR_U = 94
      I64_ROTL = 95
      I64_ROTR = 96

      I64_ADD = 97
      I64_SUB = 98
      I64_MUL = 99
      I64_DIV_S = 100
      I64_DIV_U = 101
      I64_REM_S = 102
      I64_REM_U = 103

      I64_LOAD = 104
      I64_LOAD8_S = 105
      I64_LOAD8_U = 106
      I64_LOAD16_S = 107
      I64_LOAD16_U = 108
      I64_LOAD32_S = 109
      I64_LOAD32_U = 110
      I64_STORE = 111
      I64_STORE8 = 112
      I64_STORE16 = 113
      I64_STORE32 = 114
      I64_GLOBAL_GET = 115
      I64_GLOBAL_SET = 116

      F32_EQ = 117
      F32_NE = 118
      F32_LT = 119
      F32_GT = 120
      F32_LE = 121
      F32_GE = 122
      F32_ABS = 123
      F32_NEG = 124
      F32_CEIL = 125
      F32_FLOOR = 126
      F32_TRUNC = 127
      F32_NEAREST = 128
      F32_SQRT = 129
      F32_ADD = 130
      F32_SUB = 131
      F32_MUL = 132
      F32_DIV = 133
      F32_MIN = 134
      F32_MAX = 135
      F32_COPYSIGN = 136
      F64_EQ = 137
      F64_NE = 138
      F64_LT = 139
      F64_GT = 140
      F64_LE = 141
      F64_GE = 142
      F64_ABS = 143
      F64_NEG = 144
      F64_CEIL = 145
      F64_FLOOR = 146
      F64_TRUNC = 147
      F64_NEAREST = 148
      F64_SQRT = 149
      F64_ADD = 150
      F64_SUB = 151
      F64_MUL = 152
      F64_DIV = 153
      F64_MIN = 154
      F64_MAX = 155
      F64_COPYSIGN = 156

      I32_TRUNC_F32_S = 157
      I32_TRUNC_F32_U = 158
      I32_TRUNC_F64_S = 159
      I32_TRUNC_F64_U = 160
      I64_TRUNC_F32_S = 161
      I64_TRUNC_F32_U = 162
      I64_TRUNC_F64_S = 163
      I64_TRUNC_F64_U = 164
      I32_TRUNC_SAT_F32_S = 165
      I32_TRUNC_SAT_F32_U = 166
      I32_TRUNC_SAT_F64_S = 167
      I32_TRUNC_SAT_F64_U = 168
      I64_TRUNC_SAT_F32_S = 169
      I64_TRUNC_SAT_F32_U = 170
      I64_TRUNC_SAT_F64_S = 171
      I64_TRUNC_SAT_F64_U = 172
      F32_CONVERT_I32_S = 173
      F32_CONVERT_I32_U = 174
      F32_CONVERT_I64_S = 175
      F32_CONVERT_I64_U = 176
      F64_CONVERT_I32_S = 177
      F64_CONVERT_I32_U = 178
      F64_CONVERT_I64_S = 179
      F64_CONVERT_I64_U = 180
      F32_DEMOTE_F64 = 181
      F64_PROMOTE_F32 = 182
      I32_REINTERPRET_F32 = 183
      I64_REINTERPRET_F64 = 184
      F32_REINTERPRET_I32 = 185
      F64_REINTERPRET_I64 = 186

      F32_LOAD = 187
      F64_LOAD = 188
      F32_STORE = 189
      F64_STORE = 190
      F32_GLOBAL_GET = 191
      F64_GLOBAL_GET = 192
      F32_GLOBAL_SET = 193
      F64_GLOBAL_SET = 194

      BR_IF_I64_EQ = 195
      I32_EXTRACT_I64 = 196
      I32_TABLE_STORE8 = 197
      I64_BYTE_LOOKUP = 198
      I32_BYTE_MUL_ADD = 199
      I32_BYTE_ADD_STORE = 200
      I32_DIV_U_STORE8 = 201
      I64_BYTE_LOOKUP_BR_EQ = 202
      RESULT_SET = 203
      RESULT_GET = 204
      REF_IS_NULL = 205
      TABLE_GET = 206
      TABLE_SET = 207
      TABLE_SIZE = 208
      TABLE_GROW = 209
      TABLE_FILL = 210
      TABLE_COPY = 211
      TABLE_INIT = 212
      ELEM_DROP = 213
      REF_AS_NON_NULL = 214
      INDEXED_LOAD = 215
      INDEXED_STORE = 216
      EXN_GLOBAL_GET = 217
      EXN_GLOBAL_SET = 218
      DATA_DROP = 219
      ATOMIC = 220
      BR_TABLE = 221
      BR_IF_I32_EQ = 222
      BR_IF_I32_NE = 223
      BR_IF_I64_NE = 224
      # The remaining three instructions retain their ordinary four-word slots.
      SEQUENCE_HEADS = [I32_ADD, I32_ADD_IMM, I32_ADD_IMM, I32_LOAD8_U, I32_ADD_IMM, I32_ADD_IMM].freeze #: Array[Integer]

      NAMES = %w[COPY I32_ADD I32_SUB I32_MUL I32_XOR I32_SHL I32_SHR_U I32_EQZ
                 BR BR_IF CALL RETURN TRAP I32_ADD_IMM I32_SUB_IMM I32_MUL_IMM
                 I32_XOR_IMM I32_SHL_IMM I32_SHR_U_IMM BR_IF_ZERO
                 I32_XOR_SHR_U_IMM I32_XOR_SHL_IMM PROFILE
                 I32_EQ I32_NE I32_LTS I32_LTU I32_GTS I32_GTU I32_LES I32_LEU I32_GES I32_GEU I32_CLZ I32_CTZ I32_POPCNT I32_DIV_S I32_DIV_U I32_REM_S I32_REM_U I32_AND I32_OR I32_SHR_S I32_ROTL I32_ROTR I32_EXTEND8_S I32_EXTEND16_S COPY_REF EH_ENTER EH_TRIM THROW THROW_REF
                 GLOBAL_GET GLOBAL_SET I32_LOAD I32_LOAD8_S I32_LOAD8_U I32_LOAD16_S I32_LOAD16_U I32_STORE I32_STORE8 I32_STORE16 MEMORY_SIZE MEMORY_GROW MEMORY_INIT MEMORY_COPY MEMORY_FILL CALL_HOST CALL_INDIRECT
                 I64_EQZ I32_WRAP_I64
                 I64_EQ I64_NE I64_LTS I64_LTU I64_GTS I64_GTU I64_LES I64_LEU I64_GES I64_GEU
                 I64_CLZ I64_CTZ I64_POPCNT I64_EXTEND8_S I64_EXTEND16_S I64_EXTEND32_S
                 I64_EXTEND_I32_S I64_EXTEND_I32_U
                 I64_AND I64_OR I64_XOR I64_SHL I64_SHR_S I64_SHR_U I64_ROTL I64_ROTR
                 I64_ADD I64_SUB I64_MUL I64_DIV_S I64_DIV_U I64_REM_S I64_REM_U
                 I64_LOAD I64_LOAD8_S I64_LOAD8_U I64_LOAD16_S I64_LOAD16_U I64_LOAD32_S I64_LOAD32_U
                 I64_STORE I64_STORE8 I64_STORE16 I64_STORE32 I64_GLOBAL_GET I64_GLOBAL_SET
                 F32_EQ F32_NE F32_LT F32_GT F32_LE F32_GE F32_ABS F32_NEG
                 F32_CEIL F32_FLOOR F32_TRUNC F32_NEAREST F32_SQRT F32_ADD F32_SUB F32_MUL
                 F32_DIV F32_MIN F32_MAX F32_COPYSIGN F64_EQ F64_NE F64_LT F64_GT
                 F64_LE F64_GE F64_ABS F64_NEG F64_CEIL F64_FLOOR F64_TRUNC F64_NEAREST
                 F64_SQRT F64_ADD F64_SUB F64_MUL F64_DIV F64_MIN F64_MAX F64_COPYSIGN
                 I32_TRUNC_F32_S I32_TRUNC_F32_U I32_TRUNC_F64_S I32_TRUNC_F64_U
                 I64_TRUNC_F32_S I64_TRUNC_F32_U I64_TRUNC_F64_S I64_TRUNC_F64_U
                 I32_TRUNC_SAT_F32_S I32_TRUNC_SAT_F32_U I32_TRUNC_SAT_F64_S I32_TRUNC_SAT_F64_U
                 I64_TRUNC_SAT_F32_S I64_TRUNC_SAT_F32_U I64_TRUNC_SAT_F64_S I64_TRUNC_SAT_F64_U
                 F32_CONVERT_I32_S F32_CONVERT_I32_U F32_CONVERT_I64_S F32_CONVERT_I64_U
                 F64_CONVERT_I32_S F64_CONVERT_I32_U F64_CONVERT_I64_S F64_CONVERT_I64_U
                 F32_DEMOTE_F64 F64_PROMOTE_F32 I32_REINTERPRET_F32 I64_REINTERPRET_F64
                 F32_REINTERPRET_I32 F64_REINTERPRET_I64
                 F32_LOAD F64_LOAD F32_STORE F64_STORE
                 F32_GLOBAL_GET F64_GLOBAL_GET F32_GLOBAL_SET F64_GLOBAL_SET
                 BR_IF_I64_EQ I32_EXTRACT_I64
                 I32_TABLE_STORE8 I64_BYTE_LOOKUP I32_BYTE_MUL_ADD I32_BYTE_ADD_STORE I32_DIV_U_STORE8 I64_BYTE_LOOKUP_BR_EQ RESULT_SET RESULT_GET REF_IS_NULL TABLE_GET TABLE_SET TABLE_SIZE TABLE_GROW TABLE_FILL TABLE_COPY TABLE_INIT ELEM_DROP REF_AS_NON_NULL INDEXED_LOAD INDEXED_STORE EXN_GLOBAL_GET EXN_GLOBAL_SET DATA_DROP ATOMIC BR_TABLE BR_IF_I32_EQ BR_IF_I32_NE BR_IF_I64_NE].freeze

      # Each signature lists the destination type followed by the source types.
      I64_ALU_TYPES = {
        I32_EXTRACT_I64 => [:i32, :i64],
        I64_EQZ => [:i32, :i64],
        I32_WRAP_I64 => [:i32, :i64],
        I64_EQ => [:i32, :i64, :i64],
        I64_NE => [:i32, :i64, :i64],
        I64_LTS => [:i32, :i64, :i64],
        I64_LTU => [:i32, :i64, :i64],
        I64_GTS => [:i32, :i64, :i64],
        I64_GTU => [:i32, :i64, :i64],
        I64_LES => [:i32, :i64, :i64],
        I64_LEU => [:i32, :i64, :i64],
        I64_GES => [:i32, :i64, :i64],
        I64_GEU => [:i32, :i64, :i64],
        I64_CLZ => [:i64, :i64],
        I64_CTZ => [:i64, :i64],
        I64_POPCNT => [:i64, :i64],
        I64_EXTEND8_S => [:i64, :i64],
        I64_EXTEND16_S => [:i64, :i64],
        I64_EXTEND32_S => [:i64, :i64],
        I64_EXTEND_I32_S => [:i64, :i32],
        I64_EXTEND_I32_U => [:i64, :i32],
        I64_AND => [:i64, :i64, :i64],
        I64_OR => [:i64, :i64, :i64],
        I64_XOR => [:i64, :i64, :i64],
        I64_SHL => [:i64, :i64, :i64],
        I64_SHR_S => [:i64, :i64, :i64],
        I64_SHR_U => [:i64, :i64, :i64],
        I64_ROTL => [:i64, :i64, :i64],
        I64_ROTR => [:i64, :i64, :i64],
        I64_ADD => [:i64, :i64, :i64],
        I64_SUB => [:i64, :i64, :i64],
        I64_MUL => [:i64, :i64, :i64],
        I64_DIV_S => [:i64, :i64, :i64],
        I64_DIV_U => [:i64, :i64, :i64],
        I64_REM_S => [:i64, :i64, :i64],
        I64_REM_U => [:i64, :i64, :i64],
      }.freeze #: Hash[Integer, Array[Symbol]]

      FLOAT_ALU_TYPES = {
        F32_EQ => [:i32, :f32, :f32],
        F32_NE => [:i32, :f32, :f32],
        F32_LT => [:i32, :f32, :f32],
        F32_GT => [:i32, :f32, :f32],
        F32_LE => [:i32, :f32, :f32],
        F32_GE => [:i32, :f32, :f32],
        F32_ABS => [:f32, :f32],
        F32_NEG => [:f32, :f32],
        F32_CEIL => [:f32, :f32],
        F32_FLOOR => [:f32, :f32],
        F32_TRUNC => [:f32, :f32],
        F32_NEAREST => [:f32, :f32],
        F32_SQRT => [:f32, :f32],
        F32_ADD => [:f32, :f32, :f32],
        F32_SUB => [:f32, :f32, :f32],
        F32_MUL => [:f32, :f32, :f32],
        F32_DIV => [:f32, :f32, :f32],
        F32_MIN => [:f32, :f32, :f32],
        F32_MAX => [:f32, :f32, :f32],
        F32_COPYSIGN => [:f32, :f32, :f32],
        F64_EQ => [:i32, :f64, :f64],
        F64_NE => [:i32, :f64, :f64],
        F64_LT => [:i32, :f64, :f64],
        F64_GT => [:i32, :f64, :f64],
        F64_LE => [:i32, :f64, :f64],
        F64_GE => [:i32, :f64, :f64],
        F64_ABS => [:f64, :f64],
        F64_NEG => [:f64, :f64],
        F64_CEIL => [:f64, :f64],
        F64_FLOOR => [:f64, :f64],
        F64_TRUNC => [:f64, :f64],
        F64_NEAREST => [:f64, :f64],
        F64_SQRT => [:f64, :f64],
        F64_ADD => [:f64, :f64, :f64],
        F64_SUB => [:f64, :f64, :f64],
        F64_MUL => [:f64, :f64, :f64],
        F64_DIV => [:f64, :f64, :f64],
        F64_MIN => [:f64, :f64, :f64],
        F64_MAX => [:f64, :f64, :f64],
        F64_COPYSIGN => [:f64, :f64, :f64],
        I32_TRUNC_F32_S => [:i32, :f32],
        I32_TRUNC_F32_U => [:i32, :f32],
        I32_TRUNC_F64_S => [:i32, :f64],
        I32_TRUNC_F64_U => [:i32, :f64],
        I64_TRUNC_F32_S => [:i64, :f32],
        I64_TRUNC_F32_U => [:i64, :f32],
        I64_TRUNC_F64_S => [:i64, :f64],
        I64_TRUNC_F64_U => [:i64, :f64],
        I32_TRUNC_SAT_F32_S => [:i32, :f32],
        I32_TRUNC_SAT_F32_U => [:i32, :f32],
        I32_TRUNC_SAT_F64_S => [:i32, :f64],
        I32_TRUNC_SAT_F64_U => [:i32, :f64],
        I64_TRUNC_SAT_F32_S => [:i64, :f32],
        I64_TRUNC_SAT_F32_U => [:i64, :f32],
        I64_TRUNC_SAT_F64_S => [:i64, :f64],
        I64_TRUNC_SAT_F64_U => [:i64, :f64],
        F32_CONVERT_I32_S => [:f32, :i32],
        F32_CONVERT_I32_U => [:f32, :i32],
        F32_CONVERT_I64_S => [:f32, :i64],
        F32_CONVERT_I64_U => [:f32, :i64],
        F64_CONVERT_I32_S => [:f64, :i32],
        F64_CONVERT_I32_U => [:f64, :i32],
        F64_CONVERT_I64_S => [:f64, :i64],
        F64_CONVERT_I64_U => [:f64, :i64],
        F32_DEMOTE_F64 => [:f32, :f64],
        F64_PROMOTE_F32 => [:f64, :f32],
        I32_REINTERPRET_F32 => [:i32, :f32],
        I64_REINTERPRET_F64 => [:i64, :f64],
        F32_REINTERPRET_I32 => [:f32, :i32],
        F64_REINTERPRET_I64 => [:f64, :i64],
      }.freeze #: Hash[Integer, Array[Symbol]]

      # @rbs opcode: Integer
      # @rbs return: Array[Symbol]?
      def self.extended_alu_types(opcode)
        opcode.between?(F32_EQ, F64_REINTERPRET_I64) ? FLOAT_ALU_TYPES[opcode] : I64_ALU_TYPES[opcode]
      end

      EXTENDED_LOAD_TYPES = {
        I64_LOAD => :i64,
        I64_LOAD8_S => :i64,
        I64_LOAD8_U => :i64,
        I64_LOAD16_S => :i64,
        I64_LOAD16_U => :i64,
        I64_LOAD32_S => :i64,
        I64_LOAD32_U => :i64,
        F32_LOAD => :f32,
        F64_LOAD => :f64,
      }.freeze #: Hash[Integer, Symbol]

      EXTENDED_STORE_TYPES = {
        I64_STORE => :i64,
        I64_STORE8 => :i64,
        I64_STORE16 => :i64,
        I64_STORE32 => :i64,
        F32_STORE => :f32,
        F64_STORE => :f64,
      }.freeze #: Hash[Integer, Symbol]

      EXTENDED_GLOBAL_GET_TYPES = {
        I64_GLOBAL_GET => :i64,
        F32_GLOBAL_GET => :f32,
        F64_GLOBAL_GET => :f64,
        EXN_GLOBAL_GET => :exnref,
      }.freeze #: Hash[Integer, Symbol]

      EXTENDED_GLOBAL_SET_TYPES = {
        I64_GLOBAL_SET => :i64,
        F32_GLOBAL_SET => :f32,
        F64_GLOBAL_SET => :f64,
        EXN_GLOBAL_SET => :exnref,
      }.freeze #: Hash[Integer, Symbol]

      # Semantic register operand positions, excluding frame initialization.
      READ_POSITIONS = NAMES.each_index.map do |opcode|
        opcode = SEQUENCE_HEADS.fetch(opcode - I32_TABLE_STORE8) if opcode.between?(I32_TABLE_STORE8, I64_BYTE_LOOKUP_BR_EQ)
        positions = case opcode
          when INDEXED_LOAD, TABLE_GET, REF_AS_NON_NULL, REF_IS_NULL, RESULT_SET, GLOBAL_SET, I32_LOAD, I32_LOAD8_S, I32_LOAD8_U, I32_LOAD16_S, I32_LOAD16_U, MEMORY_GROW,
               COPY, COPY_REF, I32_EQZ, I32_CLZ, I32_CTZ, I32_POPCNT, I32_EXTEND8_S, I32_EXTEND16_S, I32_ADD_IMM, I32_SUB_IMM, I32_MUL_IMM,
               I32_XOR_IMM, I32_SHL_IMM, I32_SHR_U_IMM, I32_XOR_SHR_U_IMM, I32_XOR_SHL_IMM
            [2]
          when I32_ADD, I32_SUB, I32_MUL, I32_XOR, I32_SHL, I32_SHR_U,
               I32_EQ, I32_NE, I32_LTS, I32_LTU, I32_GTS, I32_GTU, I32_LES, I32_LEU, I32_GES, I32_GEU,
               I32_DIV_S, I32_DIV_U, I32_REM_S, I32_REM_U, I32_AND, I32_OR, I32_SHR_S, I32_ROTL, I32_ROTR
            [2, 3]
          when BR_IF_I64_EQ, BR_IF_I32_EQ, BR_IF_I32_NE, BR_IF_I64_NE
            [1, 3]
          when BR_IF, BR_IF_ZERO, BR_TABLE
            [1]
          when CALL_INDIRECT
            [3]
          when INDEXED_STORE, I32_STORE, I32_STORE8, I32_STORE16
            [1, 2]
          when THROW_REF
            [1]
          when ATOMIC, DATA_DROP, TABLE_SET..ELEM_DROP, RESULT_GET, BR, TRAP, PROFILE, EH_ENTER, EH_TRIM, THROW, GLOBAL_GET, MEMORY_SIZE, MEMORY_INIT, MEMORY_COPY, MEMORY_FILL, CALL_HOST
            [] #: Array[Integer]
          else
            types = extended_alu_types(opcode)
            if types
              types.size == 2 ? [2] : [2, 3]
            elsif EXTENDED_LOAD_TYPES.key?(opcode) || EXTENDED_GLOBAL_SET_TYPES.key?(opcode)
              [2]
            elsif EXTENDED_STORE_TYPES.key?(opcode)
              [1, 2]
            elsif EXTENDED_GLOBAL_GET_TYPES.key?(opcode)
              [] #: Array[Integer]
            end
          end
        positions&.freeze
      end.freeze #: Array[Array[Integer]?]

      # @rbs instruction: Wardite::Efflorescence::Instruction
      # @rbs return: Integer
      def self.read_count(instruction)
        opcode = instruction[0]
        case opcode
        when CALL
          instruction.size > 3 ? instruction.size - 3 : 0
        when RETURN
          instruction[1] < 0 ? 0 : 1
        else
          fixed_read_positions(opcode).size
        end
      end

      # @rbs instruction: Wardite::Efflorescence::Instruction
      # @rbs ordinal: Integer
      # @rbs return: Integer
      def self.read_position(instruction, ordinal)
        opcode = instruction[0]
        raise IndexError, "invalid MIR read ordinal #{ordinal}" if ordinal < 0
        case opcode
        when CALL
          return ordinal + 3 if ordinal < instruction.size - 3
        when RETURN
          return 1 if ordinal == 0 && instruction[1] >= 0
        else
          return fixed_read_positions(opcode).fetch(ordinal)
        end
        raise IndexError, "invalid MIR read ordinal #{ordinal}"
      end

      # @rbs opcode: Integer
      # @rbs return: Array[Integer]
      def self.fixed_read_positions(opcode)
        positions = READ_POSITIONS[opcode] if opcode >= 0
        positions || raise(UnsupportedFeature, "Efflorescence: unknown MIR opcode #{opcode}")
      end
      private_class_method :fixed_read_positions
      private_constant :READ_POSITIONS

      # @rbs op: Integer
      # @rbs return: bool
      def self.pure_integer?(op)
        op.between?(I32_ADD, I32_EQZ) || op.between?(I32_ADD_IMM, I32_SHR_U_IMM) ||
          op.between?(I32_EQ, I32_POPCNT) || op.between?(I32_AND, I32_EXTEND16_S) ||
          op.between?(I64_EQZ, I64_MUL)
      end

      # @rbs instruction: Wardite::Efflorescence::Instruction
      # @rbs return: Array[Integer]
      def self.read_positions(instruction)
        Array.new(read_count(instruction)) { |ordinal| read_position(instruction, ordinal) }
      end

      # @rbs instruction: Wardite::Efflorescence::Instruction
      # @rbs return: Integer
      def self.destination(instruction)
        opcode = instruction[0]
        if opcode == ATOMIC || opcode.between?(I32_TABLE_STORE8, I64_BYTE_LOOKUP_BR_EQ) || opcode == TABLE_SIZE || opcode == TABLE_GROW || opcode == INDEXED_LOAD || opcode == RESULT_GET || opcode == REF_IS_NULL || opcode == REF_AS_NON_NULL || opcode == TABLE_GET || opcode <= I32_EQZ || opcode == CALL || dynamic_call?(opcode) ||
            (opcode >= I32_ADD_IMM && opcode <= I32_SHR_U_IMM) ||
            opcode == I32_XOR_SHR_U_IMM || opcode == I32_XOR_SHL_IMM ||
            (opcode >= I32_EQ && opcode <= COPY_REF) || opcode == GLOBAL_GET ||
            (opcode >= I32_LOAD && opcode <= I32_LOAD16_U) || opcode == MEMORY_SIZE || opcode == MEMORY_GROW ||
            (opcode > CALL_INDIRECT && (extended_alu_types(opcode) || EXTENDED_LOAD_TYPES.key?(opcode) || EXTENDED_GLOBAL_GET_TYPES.key?(opcode)))
          instruction[1]
        else
          -1
        end
      end

      # @rbs opcode: Integer
      # @rbs return: bool
      def self.may_throw?(opcode)
        opcode == CALL || opcode == CALL_HOST || opcode == CALL_INDIRECT || opcode == THROW || opcode == THROW_REF
      end

      # @rbs opcode: Integer
      # @rbs return: bool
      def self.may_trap?(opcode)
        opcode == ATOMIC || opcode == INDEXED_LOAD || opcode == INDEXED_STORE || opcode == TRAP || opcode == REF_AS_NON_NULL || opcode == TABLE_SET || opcode.between?(TABLE_FILL, TABLE_INIT) || opcode == TABLE_GET || opcode == CALL_INDIRECT || opcode == THROW_REF || (opcode >= I32_DIV_S && opcode <= I32_REM_U) ||
          (opcode >= I32_LOAD && opcode <= I32_STORE16) || memory_site?(opcode) ||
          (opcode >= I32_TRUNC_F32_S && opcode <= I64_TRUNC_F64_U) ||
          (opcode > CALL_INDIRECT && (EXTENDED_LOAD_TYPES.key?(opcode) || EXTENDED_STORE_TYPES.key?(opcode) ||
            opcode == I64_DIV_S || opcode == I64_DIV_U || opcode == I64_REM_S || opcode == I64_REM_U))
      end

      # @rbs opcode: Integer
      # @rbs return: bool
      def self.side_effect?(opcode)
        dynamic_call?(opcode) || may_throw?(opcode) || may_trap?(opcode) || reads_store?(opcode) || writes_store?(opcode) ||
          [BR, BR_TABLE, BR_IF, BR_IF_ZERO, BR_IF_I64_EQ, BR_IF_I32_EQ, BR_IF_I32_NE, BR_IF_I64_NE, RETURN, EH_ENTER, EH_TRIM, PROFILE].include?(opcode)
      end

      # @rbs opcode: Integer
      # @rbs return: bool
      def self.dynamic_call?(opcode)
        opcode == CALL_HOST || opcode == CALL_INDIRECT
      end

      # @rbs opcode: Integer
      # @rbs return: bool
      def self.memory_site?(opcode)
        opcode == MEMORY_INIT || opcode == MEMORY_COPY || opcode == MEMORY_FILL
      end

      # @rbs opcode: Integer
      # @rbs return: bool
      def self.reads_store?(opcode)
        opcode == ATOMIC || opcode == INDEXED_LOAD || opcode == TABLE_GET || opcode == TABLE_SIZE || opcode == TABLE_COPY || opcode == GLOBAL_GET || (opcode >= I32_LOAD && opcode <= I32_LOAD16_U) ||
          opcode == MEMORY_SIZE || opcode == MEMORY_GROW || opcode == MEMORY_INIT || opcode == MEMORY_COPY ||
          (opcode > CALL_INDIRECT && (EXTENDED_GLOBAL_GET_TYPES.key?(opcode) || EXTENDED_LOAD_TYPES.key?(opcode)))
      end

      # @rbs opcode: Integer
      # @rbs return: bool
      def self.writes_store?(opcode)
        opcode == ATOMIC || opcode == DATA_DROP || opcode == INDEXED_STORE || opcode == TABLE_SET || opcode.between?(TABLE_GROW, ELEM_DROP) ||
          opcode == GLOBAL_SET || (opcode >= I32_STORE && opcode <= I32_STORE16) ||
          opcode == MEMORY_GROW || memory_site?(opcode) ||
          (opcode > CALL_INDIRECT && (EXTENDED_GLOBAL_SET_TYPES.key?(opcode) || EXTENDED_STORE_TYPES.key?(opcode)))
      end

      # @rbs opcode: Integer
      # @rbs return: bool
      def self.terminal?(opcode)
        case opcode
        when BR, BR_TABLE, RETURN, TRAP, THROW, THROW_REF then true
        else false
        end
      end

      # @rbs instruction: Wardite::Efflorescence::Instruction
      # @rbs return: Integer
      def self.target_position(instruction)
        case instruction[0]
        when BR then 1
        when BR_IF, BR_IF_ZERO, BR_IF_I64_EQ, BR_IF_I32_EQ, BR_IF_I32_NE, BR_IF_I64_NE then 2
        else -1
        end
      end
    end

    class Tag
      attr_reader :parameter_types #: Array[Symbol]

      # @rbs parameter_types: Array[Symbol]
      # @rbs type_key: String?
      def initialize(parameter_types, type_key = nil)
        @type_key = type_key || "0:#{parameter_types.join(',')}>"
        @parameter_types = parameter_types.dup.freeze
      end

      attr_reader :type_key #: String
    end

    class ExceptionValue
      attr_reader :tag #: Wardite::Efflorescence::Tag
      attr_reader :references #: Hash[Integer, Wardite::FunctionReference]
      attr_reader :payload_bits #: Array[Integer]

      # @rbs tag: Wardite::Efflorescence::Tag
      # @rbs payload_bits: Array[Integer]
      # @rbs references: Hash[Integer, Wardite::FunctionReference]
      def initialize(tag, payload_bits, references = {})
        @tag = tag
        @references = references.freeze
        @payload_bits = payload_bits.dup.freeze
        freeze
      end
    end

    class CatchTarget
      attr_reader :tag_index #: Integer
      attr_reader :payload_registers #: Array[Integer]
      attr_reader :reference_register #: Integer
      attr_accessor :target_pc #: Integer
      attr_reader :handler_depth #: Integer

      # @rbs tag_index: Integer
      # @rbs payload_registers: Array[Integer]
      # @rbs reference_register: Integer
      # @rbs pc: Integer
      # @rbs handler_depth: Integer
      def initialize(tag_index, payload_registers, reference_register, pc, handler_depth)
        @tag_index = tag_index
        @payload_registers = payload_registers.dup
        @reference_register = reference_register
        @target_pc = pc
        @handler_depth = handler_depth
      end

      # @rbs register: Integer
      # @rbs return: void
      def replace_reference_register(register)
        @reference_register = register
      end

      # @rbs return: Wardite::Efflorescence::CatchTarget
      def copy
        CatchTarget.new(@tag_index, @payload_registers, @reference_register, @target_pc, @handler_depth)
      end

      # @rbs return: Array[Integer]
      def destinations
        @reference_register < 0 ? @payload_registers.dup : @payload_registers + [@reference_register]
      end
    end

    class HandlerDescriptor
      attr_reader :clauses #: Array[Wardite::Efflorescence::CatchTarget]

      # @rbs clauses: Array[Wardite::Efflorescence::CatchTarget]
      def initialize(clauses)
        @clauses = clauses
      end

      # @rbs return: Wardite::Efflorescence::HandlerDescriptor
      def copy
        HandlerDescriptor.new(@clauses.map { |clause| clause.copy })
      end
    end

    class ThrowSite
      attr_reader :tag_index #: Integer
      attr_reader :payload_registers #: Array[Integer]

      # @rbs tag_index: Integer
      # @rbs payload_registers: Array[Integer]
      def initialize(tag_index, payload_registers)
        @tag_index = tag_index
        @payload_registers = payload_registers.dup
      end

      # @rbs return: Wardite::Efflorescence::ThrowSite
      def copy
        ThrowSite.new(@tag_index, @payload_registers)
      end
    end

    # Bulk operands stay static in the Function. Values remain in Frame registers.
    class TableSite
      attr_reader :table #: Integer
      attr_reader :source #: Integer
      attr_reader :table_operands #: Array[Integer]

      # @rbs table: Integer
      # @rbs source: Integer
      # @rbs table_operands: Array[Integer]
      def initialize(table, source, table_operands)
        @table, @source, @table_operands = table, source, table_operands
      end
    end

    class IndexedAccess
      attr_reader :memory #: Integer
      attr_reader :offset #: Integer
      attr_reader :alignment #: Integer
      attr_reader :signed #: bool
      attr_reader :type #: Symbol

      # @rbs memory: Integer
      # @rbs offset: Integer
      # @rbs alignment: Integer
      # @rbs signed: bool
      # @rbs type: Symbol
      def initialize(memory, offset, alignment, signed, type)
        @memory, @offset, @alignment, @signed, @type = memory, offset, alignment, signed, type
      end
    end

    class MemorySite
      attr_reader :sources #: Array[Integer]
      attr_reader :memory_index #: Integer
      attr_reader :source_memory_index #: Integer
      attr_reader :data_index #: Integer

      # @rbs sources: Array[Integer]
      # @rbs memory_index: Integer
      # @rbs source_memory_index: Integer
      # @rbs data_index: Integer
      def initialize(sources, memory_index: 0, source_memory_index: 0, data_index: -1)
        @sources = sources.dup
        @memory_index = memory_index
        @source_memory_index = source_memory_index
        @data_index = data_index
      end

      # @rbs return: Wardite::Efflorescence::MemorySite
      def copy
        MemorySite.new(@sources, memory_index: @memory_index, source_memory_index: @source_memory_index, data_index: @data_index)
      end
    end

    # A small wrapper keeps operand reads monomorphic even when a compiler
    # represents the outer instruction table as a generic object array.
    class Instruction
      attr_reader :operands #: Array[Integer]

      # @rbs operands: Array[Integer]
      def initialize(operands)
        @operands = operands
      end

      # @rbs index: Integer
      # @rbs return: Integer
      def [](index)
        # Keep generic CFG callbacks from widening native operand/PC reads.
        Integer(@operands.fetch(index))
      end

      # @rbs index: Integer
      # @rbs value: Integer
      # @rbs return: Integer
      def []=(index, value)
        @operands[index] = value
      end

      # @rbs return: Integer
      def size
        @operands.size
      end

      # Fixed register operands shared with MIR2 bytecode validation. Calls
      # and returns also have signature-dependent operands at position one.
      FIXED_REGISTER_MASKS = Opcode::NAMES.each_index.map do |opcode|
        next 0 if opcode == Opcode::CALL || opcode == Opcode::RETURN || opcode == Opcode::ATOMIC

        instruction = Instruction.new([opcode, 0, 0, 0])
        positions = Opcode.read_positions(instruction)
        positions << 1 if Opcode.destination(instruction) >= 0 && !Opcode.dynamic_call?(opcode)
        positions.reduce(0) { |mask, position| mask | (1 << (position - 1)) }
      end.freeze #: Array[Integer]

      # @rbs mapping: Array[Integer]
      # @rbs rename: bool
      # @rbs return: void
      def visit_registers!(mapping, rename)
        opcode = self[0]
        mask = FIXED_REGISTER_MASKS.fetch(opcode)
        if opcode == Opcode::CALL || opcode == Opcode::RETURN || opcode == Opcode::ATOMIC || Opcode.dynamic_call?(opcode)
          mask |= 1 if self[1] >= 0
        end
        visit_register!(1, mapping, rename) if (mask & 1) != 0
        visit_register!(2, mapping, rename) if (mask & 2) != 0
        visit_register!(3, mapping, rename) if (mask & 4) != 0
        if opcode == Opcode::CALL
          i = 3
          while i < size
            visit_register!(i, mapping, rename)
            i += 1
          end
        end
      end

      # @rbs position: Integer
      # @rbs mapping: Array[Integer]
      # @rbs rename: bool
      # @rbs return: void
      def visit_register!(position, mapping, rename)
        slot = self[position]
        if rename
          @operands[position] = mapping.fetch(slot)
        else
          raise TranslationError, "invalid MIR register r#{slot}" unless slot >= 0 && slot < mapping.size
          mapping[slot] = 0
        end
      end
      private :visit_register!

      # @rbs return: Wardite::Efflorescence::Instruction
      def copy
        Instruction.new(@operands.dup)
      end
    end

    # Each instruction holds an integer array. Sources and destinations are slots
    # in initial_registers; constants occupy immutable, preinitialized slots.
    # This is deliberately separate from translation and execution so later
    # function-level optimization passes can consume and produce MIR.
    class Function
      attr_reader :index #: Integer
      attr_reader :pool_index #: Integer
      attr_reader :parameter_types #: Array[Symbol]
      attr_reader :result_types #: Array[Symbol]
      attr_accessor :local_count #: Integer
      attr_accessor :cache_pending #: bool
      attr_reader :calls #: Array[Wardite::Efflorescence::CallSite]
      attr_reader :initial_registers #: Array[Integer]
      attr_reader :register_types #: Array[Symbol]
      attr_accessor :uses_i64 #: bool
      attr_accessor :uses_float #: bool
      attr_accessor :uses_eh #: bool
      attr_accessor :uses_store #: bool
      attr_accessor :uses_dynamic_calls #: bool

      # @rbs index: Integer
      # @rbs parameter_types: Array[Symbol]
      # @rbs result_types: Array[Symbol]
      # @rbs local_count: Integer
      # @rbs local_types: Array[Symbol]?
      # @rbs pool_index: Integer?
      def initialize(index, parameter_types, result_types, local_count, local_types: nil, pool_index: nil)
        @index = index
        @pool_index = pool_index || index
        @parameter_types = parameter_types.dup
        @result_types = result_types.dup
        @local_count = local_count
        @cache_pending = false
        @packed_instructions = nil #: Array[Integer]?
        @instructions = nil #: Array[Instruction]?
        # Spinel keeps this hot call-site table in a native pointer array.
        @calls = []
        @register_types = parameter_types + (local_types || Array.new(local_count, :i32))
        @uses_store = false
        @uses_dynamic_calls = false
        @uses_i64 = @register_types.include?(:i64) || result_types.include?(:i64)
        @uses_float = @register_types.any? { |type| FloatBits.float_type?(type) } || result_types.any? { |type| FloatBits.float_type?(type) }
        @uses_eh = @register_types.include?(:exnref)
        @initial_registers = Array.new(parameter_types.size + local_count, 0)
      end

      # @rbs return: Array[Wardite::Efflorescence::HandlerDescriptor]
      def flat_handlers
        @flat_handlers ||= [] #: Array[Wardite::Efflorescence::HandlerDescriptor]
      end

      # @rbs return: Array[Wardite::Efflorescence::HandlerDescriptor]
      def handlers
        @handlers ||= [] #: Array[Wardite::Efflorescence::HandlerDescriptor]
      end

      # @rbs return: Array[Wardite::Efflorescence::ThrowSite]
      def throw_sites
        @throw_sites ||= [] #: Array[Wardite::Efflorescence::ThrowSite]
      end

      # @rbs return: Array[Wardite::Efflorescence::IndexedAccess]
      def indexed_accesses
        @indexed_accesses ||= [] #: Array[Wardite::Efflorescence::IndexedAccess]
      end

      # @rbs return: Array[AtomicSite]
      def atomic_sites
        @atomic_sites ||= [] #: Array[AtomicSite]
      end

      # @rbs return: Array[TableSite]
      def table_sites
        @table_sites ||= [] #: Array[TableSite]
      end

      # @rbs return: Array[Wardite::Efflorescence::MemorySite]
      def memory_sites
        @memory_sites ||= [] #: Array[Wardite::Efflorescence::MemorySite]
      end

      # @rbs return: Array[Wardite::Efflorescence::DynamicCallSite]
      def dynamic_sites
        @dynamic_sites ||= [] #: Array[Wardite::Efflorescence::DynamicCallSite]
      end

      # Keep exact MIR between passes and after lowering, including variable-
      # length calls and br_table targets. This private buffer is independent
      # of the executable bytecode and the MIR2 format.
      # @rbs return: void
      def pack_instructions!
        source = @instructions
        return unless source && !source.empty?
        words = [] #: Array[Integer]
        source.each do |instruction|
          words << instruction.size
          words.concat(instruction.operands)
        end
        @packed_instructions = words
        @instructions = nil
      end

      # @rbs words: Array[Integer]
      # @rbs return: Array[Instruction]
      def unpack_instructions(words)
        output = [] #: Array[Instruction]
        i = 0
        while i < words.size
          length = words.fetch(i)
          output << Instruction.new(words.slice(i + 1, length) || raise)
          i += length + 1
        end
        output
      end
      private :unpack_instructions

      # @rbs return: Array[Wardite::Efflorescence::Instruction]
      def instructions
        current = @instructions
        return current if current
        words = @packed_instructions
        result = words ? unpack_instructions(words) : [] #: Array[Instruction]
        @packed_instructions = nil
        @instructions = result
      end

      # @rbs return: Array[Integer]
      def constant_registers
        @constant_registers ||= [] #: Array[Integer]
      end

      # Lowered branch tables share one vector of absolute word offsets.
      # @rbs return: Array[Integer]
      def jump_targets
        @jump_targets ||= [] #: Array[Integer]
      end

      # @rbs return: bool
      def has_jump_targets?
        targets = @jump_targets
        !!targets && !targets.empty?
      end

      # @rbs return: Array[Integer]
      def bytecode
        @bytecode ||= [] #: Array[Integer]
      end

      # Read the backing fields directly. The public accessors allocate empty
      # tables or expand packed instructions, even for unprepared functions.
      # @rbs return: Integer
      def bytecode_words
        @bytecode&.size || 0
      end

      # A packed instruction starts with its length. The expanded form has
      # one reference in the outer array instead.
      # @rbs return: Integer
      def instruction_words
        packed = @packed_instructions
        return packed.size if packed
        words = 0
        @instructions&.each { |insn| words += 1 + insn.size }
        words
      end

      # Count occupied array slots, including nested operand vectors. Never
      # follow a call to another function (which may be recursive).
      # @rbs return: Integer
      def metadata_words
        words = @parameter_types.size + @result_types.size + @register_types.size + @initial_registers.size
        words += (@constant_registers&.size || 0) + (@jump_targets&.size || 0) + (@indexed_accesses&.size || 0)
        call_site_count.times { |i| words += 1 + call_site(i).arguments.size }
        @dynamic_sites&.each do |site|
          words += 1 + site.arguments.size + site.parameter_types.size + site.result_types.size
        end
        @atomic_sites&.each { |site| words += 1 + site.sources.size }
        @memory_sites&.each { |site| words += 1 + site.sources.size }
        @table_sites&.each { |site| words += 1 + site.table_operands.size }
        @throw_sites&.each { |site| words += 1 + site.payload_registers.size }
        words + handler_words(@handlers) + handler_words(@flat_handlers)
      end

      # @rbs descriptors: Array[HandlerDescriptor]?
      # @rbs return: Integer
      def handler_words(descriptors)
        words = 0
        descriptors&.each do |handler|
          words += 1
          handler.clauses.each { |clause| words += 1 + clause.payload_registers.size }
        end
        words
      end
      private :handler_words

      # @rbs return: Integer
      def register_count
        @initial_registers.size
      end

      # @rbs return: Integer
      def parameter_count
        @parameter_types.size
      end

      # @rbs index: Integer
      # @rbs return: Integer
      def initial_value(index)
        @initial_registers.fetch(index)
      end

      # @rbs value: Integer
      # @rbs return: Integer
      # @rbs type: Symbol
      def allocate_register(value, type: :i32)
        slot = @initial_registers.size
        @initial_registers << value
        @uses_i64 = true if type == :i64
        @uses_float = true if FloatBits.float_type?(type)
        @uses_eh = true if FunctionEntry.exception_ref?(type)
        @register_types << type
        slot
      end

      # @rbs value: Integer
      # @rbs return: Integer
      # @rbs type: Symbol
      def allocate_constant(value, type: :i32)
        slot = allocate_register(value, type: type)
        constant_registers << slot
        slot
      end

      # @rbs instructions: Array[Wardite::Efflorescence::Instruction]
      # @rbs return: void
      def replace_instructions(instructions)
        @packed_instructions = nil
        @instructions = instructions
      end

      # @rbs code: Array[Integer]
      # @rbs calls: Array[Wardite::Efflorescence::CallSite]
      # @rbs return: void
      def install_code(code, calls)
        @bytecode = code
        @calls = calls
      end

      # Keep the element type at the array boundary. In particular, fetch on
      # an object array makes Spinel fall back to a generic boxed container.
      # @rbs index: Integer
      # @rbs return: Wardite::Efflorescence::CallSite
      def call_site(index)
        @calls[index] || raise(Wardite::EvalError, "invalid MIR call site")
      end

      # @rbs return: Integer
      def call_site_count
        @calls.length
      end

      # @rbs site: Wardite::Efflorescence::CallSite
      # @rbs return: void
      def add_call_site(site)
        @calls.push(site)
        nil
      end

      # @rbs index: Integer
      # @rbs return: Wardite::Efflorescence::MemorySite
      def memory_site(index)
        raise Wardite::EvalError, "invalid MIR memory site" if index < 0
        memory_sites[index] || raise(Wardite::EvalError, "invalid MIR memory site")
      end

      # @rbs index: Integer
      # @rbs return: Wardite::Efflorescence::DynamicCallSite
      def dynamic_site(index)
        raise TranslationError, "invalid MIR dynamic call site" if index < 0
        dynamic_sites[index] || raise(TranslationError, "invalid MIR dynamic call site")
      end

      # All PC consumers (rewrites, profiling, lowering) share this enumeration.
      # @rbs mapping: Array[Integer]
      # @rbs return: void
      def remap_targets!(mapping)
        instructions.each do |instruction|
          position = Opcode.target_position(instruction)
          instruction[position] = mapping.fetch(instruction[position]) if position >= 0
          if instruction[0] == Opcode::BR_TABLE
            (2...instruction.size).each { |i| instruction[i] = mapping.fetch(instruction[i]) }
          end
        end
        remap_handler_targets!(handlers, mapping)
      end

      # @rbs handlers: Array[Wardite::Efflorescence::HandlerDescriptor]
      # @rbs mapping: Array[Integer]
      # @rbs return: void
      def remap_handler_targets!(handlers, mapping)
        handlers.each do |handler|
          handler.clauses.each { |clause| clause.target_pc = mapping.fetch(clause.target_pc) }
        end
      end

      # @rbs return: void
      def lower_handlers
        @flat_handlers = handlers.map { |handler| handler.copy }
        return if flat_handlers.empty?
        mapping = (0..instructions.size).map { |pc| pc * Lowerer::WIDTH }
        remap_handler_targets!(flat_handlers, mapping)
      end

      # Mark references and rename them with the same traversal, including
      # write-only operands and side tables that survive instruction rewrites.
      # @rbs return: void
      def compact_registers!
        fixed = parameter_count + @local_count
        count = register_count
        return if count == fixed

        mapping = Array.new(count, -1)
        instructions.each { |insn| insn.visit_registers!(mapping, false) }
        map_side_registers! do |slot|
          raise TranslationError, "invalid MIR register r#{slot}" unless slot >= 0 && slot < count
          mapping[slot] = 0
          slot
        end
        next_slot = 0
        count.times do |slot|
          if slot < fixed || mapping[slot] >= 0
            mapping[slot] = next_slot
            next_slot += 1
          end
        end
        return if next_slot == count

        replace_register_references!(mapping)
        values = [] #: Array[Integer]
        types = [] #: Array[Symbol]
        mapping.each_with_index do |new_slot, slot|
          next if new_slot < 0
          values << @initial_registers.fetch(slot)
          types << @register_types.fetch(slot)
        end
        @initial_registers = values
        @register_types = types
        @constant_registers = constant_registers.map { |slot| mapping.fetch(slot) }.reject { |slot| slot < 0 }
      end

      # @rbs mapping: Array[Integer]
      # @rbs return: void
      def replace_register_references!(mapping)
        instructions.each { |insn| insn.visit_registers!(mapping, true) }
        map_side_registers! { |slot| mapping.fetch(slot) }
      end

      # @rbs () { (Integer) -> Integer } -> void
      def map_side_registers!
        throw_sites.each { |site| site.payload_registers.map! { |slot| yield(slot) } }
        table_sites.each { |site| site.table_operands.map! { |slot| yield(slot) } }
        @atomic_sites&.each { |site| site.sources.map! { |slot| yield(slot) } }
        memory_sites.each { |site| site.sources.map! { |slot| yield(slot) } }
        dynamic_sites.each { |site| site.arguments.map! { |slot| yield(slot) } }
        handlers.each do |handler|
          handler.clauses.each do |clause|
            clause.payload_registers.map! { |slot| yield(slot) }
            if clause.reference_register >= 0
              clause.replace_reference_register(yield(clause.reference_register))
            end
          end
        end
      end
      private :map_side_registers!

      # @rbs instruction: Wardite::Efflorescence::Instruction
      # @rbs return: Integer
      def read_count(instruction)
        count = Opcode.read_count(instruction)
        side = side_reads(instruction)
        side ? count + side.size : count
      end

      # @rbs instruction: Wardite::Efflorescence::Instruction
      # @rbs ordinal: Integer
      # @rbs return: Integer
      def read_at(instruction, ordinal)
        raise IndexError, "invalid MIR read ordinal #{ordinal}" if ordinal < 0
        side = side_reads(instruction)
        if side
          count = Opcode.read_count(instruction)
          return side.fetch(ordinal - count) if ordinal >= count
        end
        instruction[Opcode.read_position(instruction, ordinal)]
      end

      # @rbs instruction: Wardite::Efflorescence::Instruction
      # @rbs return: Array[Integer]?
      def side_reads(instruction)
        opcode = instruction[0]
        if opcode == Opcode::THROW
          throw_sites.fetch(instruction[1]).payload_registers
        elsif opcode.between?(Opcode::TABLE_SET, Opcode::ELEM_DROP)
          table_sites.fetch(instruction[2]).table_operands
        elsif opcode == Opcode::ATOMIC
          atomic_sites.fetch(instruction[2]).sources
        elsif Opcode.memory_site?(opcode)
          memory_site(instruction[1]).sources
        elsif Opcode.dynamic_call?(opcode)
          dynamic_site(instruction[2]).arguments
        end
      end
      private :side_reads

      # @rbs instruction: Wardite::Efflorescence::Instruction
      # @rbs return: Array[Integer]
      def reads(instruction)
        Array.new(read_count(instruction)) { |ordinal| read_at(instruction, ordinal) }
      end

      # Publish a complete body on the existing CallSite / FramePool target.
      # @rbs body: Wardite::Efflorescence::Function
      # @rbs return: void
      def install_prepared(body)
        replace_instructions(body.instructions)
        # Execution reads bytecode. Rebuild the mutable optimized view only
        # when an inspection client asks for it.
        pack_instructions!
        @register_types = body.register_types
        @initial_registers = body.initial_registers
        @constant_registers = body.constant_registers
        @handlers = body.handlers
        @flat_handlers = body.flat_handlers
        @throw_sites = body.throw_sites
        @indexed_accesses = body.indexed_accesses
        @table_sites = body.table_sites
        @atomic_sites = body.atomic_sites
        @memory_sites = body.memory_sites
        @dynamic_sites = body.dynamic_sites
        @jump_targets = body.jump_targets if body.has_jump_targets?
        @bytecode = body.bytecode
        @calls = body.calls
      end

      # @rbs return: Wardite::Efflorescence::Function
      def copy
        result = Function.new(@index, @parameter_types, @result_types, @local_count, local_types: @register_types[@parameter_types.size, @local_count], pool_index: @pool_index)
        result.uses_i64 = @uses_i64
        result.uses_float = @uses_float
        result.uses_eh = @uses_eh
        result.uses_store = @uses_store
        result.uses_dynamic_calls = @uses_dynamic_calls
        dynamic_sites.each { |site| result.dynamic_sites << site.copy }
        result.indexed_accesses.concat(indexed_accesses)
        table_sites.each { |site| result.table_sites << TableSite.new(site.table, site.source, site.table_operands.dup) }
        @atomic_sites&.each do |site|
          result.atomic_sites << AtomicSite.new(site.operation, site.memory, site.offset, site.sources.dup)
        end
        memory_sites.each { |site| result.memory_sites << site.copy }
        handlers.each { |handler| result.handlers << handler.copy }
        throw_sites.each { |site| result.throw_sites << site.copy }
        count = register_count
        constant = Array.new(count, 0)
        constant_registers.each do |register|
          constant[register] = 1 if register >= 0 && register < count
        end
        index = @parameter_types.size + @local_count
        while index < count
          if constant[index] == 1
            result.allocate_constant(initial_value(index), type: @register_types.fetch(index))
          else
            result.allocate_register(initial_value(index), type: @register_types.fetch(index))
          end
          index += 1
        end
        # Preparation works on a private copy. Leave pending MIR untouched so
        # a failed optimization can retry without retaining two object graphs.
        words = @packed_instructions
        result.replace_instructions(words ? unpack_instructions(words) : instructions.map { |instruction| instruction.copy })
        result
      end
    end

    class CallSite
      attr_reader :callee #: Wardite::Efflorescence::Function
      attr_reader :arguments #: Array[Integer]
      attr_reader :pool_index #: Integer

      # @rbs callee: Wardite::Efflorescence::Function
      # @rbs arguments: Array[Integer]
      def initialize(callee, arguments)
        @callee = callee
        @arguments = arguments
        @pool_index = callee.pool_index
      end

      # Keep the generic argument loop out of the interpreter's live locals.
      # The common single-argument path copies directly from the CALL operand.
      # @rbs target: Array[Integer]
      # @rbs source: Array[Integer]
      # @rbs return: void
      def copy_arguments(target, source)
        argument = 0
        count = @arguments.size
        while argument < count
          target[argument] = source[@arguments.fetch(argument)]
          argument += 1
        end
      end
    end

    class DynamicCallSite
      attr_reader :type_index #: Integer
      attr_reader :host_index #: Integer
      attr_reader :table_index #: Integer
      attr_reader :arguments #: Array[Integer]
      attr_reader :parameter_types #: Array[Symbol]
      attr_reader :result_types #: Array[Symbol]

      # @rbs host_index: Integer
      # @rbs arguments: Array[Integer]
      # @rbs parameter_types: Array[Symbol]
      # @rbs result_types: Array[Symbol]
      # @rbs table_index: Integer
      # @rbs type_index: Integer
      def initialize(host_index, arguments, parameter_types, result_types, table_index: -1, type_index: -1)
        @type_index = type_index
        @host_index = host_index
        @table_index = table_index
        @arguments = [] #: Array[Integer]
        @arguments.replace(arguments)
        @parameter_types = parameter_types.dup
        @result_types = result_types.dup
      end

      # @rbs return: Wardite::Efflorescence::DynamicCallSite
      def copy
        DynamicCallSite.new(@host_index, @arguments, @parameter_types, @result_types, table_index: @table_index, type_index: @type_index)
      end
    end

    # @rbs!
    #   interface _WasiCallable
    #     def call: (Wardite::Store, Array[Integer], Array[Integer]?) -> Integer?
    #   end

    class HostFunction
      attr_reader :external #: Wardite::ExternalFunction
      attr_reader :entry #: Wardite::Efflorescence::FunctionEntry
      attr_reader :callable #: Wardite::_WasmCallable
      attr_reader :typed_abi #: bool
      attr_reader :unboxed_wasi #: Wardite::Efflorescence::_WasiCallable?

      # @rbs external: Wardite::ExternalFunction
      # @rbs entry: Wardite::Efflorescence::FunctionEntry
      # @rbs callable: Wardite::_WasmCallable
      # @rbs unboxed_wasi: Wardite::Efflorescence::_WasiCallable?
      def initialize(external, entry, callable, unboxed_wasi)
        @external = external
        @entry = entry
        @callable = callable
        @typed_abi = entry.parameter_types.any? { |type| type != :i32 } || entry.result_types.any? { |type| type != :i32 }
        @unboxed_wasi = unboxed_wasi
      end

      # @rbs return: Wardite::Efflorescence::HostFunction
      def copy
        HostFunction.new(@external, @entry.copy, @callable, @unboxed_wasi)
      end
    end

    class FunctionEntry
      attr_reader :kind #: Symbol
      attr_reader :parameter_types #: Array[Symbol]
      attr_reader :result_types #: Array[Symbol]
      attr_reader :defined_index #: Integer
      attr_reader :host_index #: Integer

      # @rbs kind: Symbol
      # @rbs parameter_types: Array[Symbol]
      # @rbs result_types: Array[Symbol]
      # @rbs defined_index: Integer
      # @rbs host_index: Integer
      def initialize(kind, parameter_types, result_types, defined_index, host_index)
        @kind = kind
        @parameter_types = parameter_types.dup
        @result_types = result_types.dup
        @defined_index = defined_index
        @host_index = host_index
      end

      # @rbs params: Array[Symbol]
      # @rbs results: Array[Symbol]
      # @rbs label: String
      # @rbs return: void
      def self.check_signature(params, results, label)
        unless (results.size <= 1 || results.all? { |type| numeric_type?(type) }) && params.all? { |type| numeric_type?(type) || (reference?(type) && !exception_ref?(type)) } &&
            results.all? { |type| numeric_type?(type) || reference?(type) }
          raise UnsupportedFeature, "Efflorescence: #{label} has an unsupported parameter or result type"
        end
      end

      # @rbs type: Symbol
      # @rbs return: bool
      def self.function_ref?(type)
        [:funcref, :non_null_func, :nullfuncref, :non_null_nofunc].include?(type) || type.to_s.start_with?("ref:f", "nullable:f")
      end

      # @rbs type: Symbol
      # @rbs return: bool
      def self.exception_ref?(type)
        [:exnref, :non_null_exn, :nullexnref, :non_null_noexn].include?(type)
      end

      NON_NULL = {
        funcref: :non_null_func, externref: :non_null_extern, exnref: :non_null_exn,
        anyref: :non_null_any, nullref: :non_null_none, nullfuncref: :non_null_nofunc,
        nullexternref: :non_null_noextern, nullexnref: :non_null_noexn
      }.freeze

      # @rbs type: Symbol
      # @rbs return: bool
      def self.reference?(type)
        NON_NULL.key?(type) || type.to_s.start_with?("ref:", "nullable:", "non_null_")
      end

      # @rbs type: Symbol
      # @rbs return: Symbol
      def self.non_nullable(type)
        return :non_null_bottom if type == :unknown
        return "ref:#{type.to_s.delete_prefix('nullable:')}".to_sym if type.to_s.start_with?("nullable:")
        NON_NULL.fetch(type, type)
      end

      # @rbs actual: Symbol
      # @rbs expected: Symbol
      # @rbs return: bool
      def self.assignable?(actual, expected)
        return true if actual == expected
        return true if actual == :non_null_bottom && reference?(expected)
        return true if actual == :non_null_nofunc && function_ref?(expected)
        return true if actual == :non_null_noextern && [:externref, :non_null_extern, :nullexternref].include?(expected)
        return true if actual == :non_null_noexn && exception_ref?(expected)
        return true if expected == :anyref && (actual == :non_null_none || actual.to_s.start_with?("ref:s", "nullable:s"))
        nullable = expected != non_nullable(expected)
        return true if actual == :nullfuncref && nullable && function_ref?(expected)
        return true if actual == :nullexternref && expected == :externref
        return true if actual == :nullexnref && expected == :exnref
        return true if actual == :nullref && (expected == :anyref || expected.to_s.start_with?("nullable:s"))
        return true if NON_NULL[expected] == actual
        return true if expected == :non_null_func && actual.to_s.start_with?("ref:f")
        return true if expected == :funcref && function_ref?(actual)
        actual.to_s.start_with?("ref:") && expected.to_s == "nullable:#{actual.to_s.delete_prefix('ref:')}"
      end

      # @rbs type: Symbol
      # @rbs return: bool
      def self.numeric_type?(type)
        type == :i32 || type == :i64 || FloatBits.float_type?(type)
      end

      # @rbs return: Wardite::Efflorescence::FunctionEntry
      def copy
        FunctionEntry.new(@kind, @parameter_types, @result_types, @defined_index, @host_index)
      end
    end

    class IR
      attr_reader :functions #: Array[Wardite::Efflorescence::Function]
      attr_reader :entries #: Array[Wardite::Efflorescence::FunctionEntry]
      attr_reader :hosts #: Array[Wardite::Efflorescence::HostFunction]

      # @rbs functions: Array[Wardite::Efflorescence::Function]
      # @rbs entries: Array[Wardite::Efflorescence::FunctionEntry]?
      # @rbs hosts: Array[Wardite::Efflorescence::HostFunction]
      def initialize(functions, entries: nil, hosts: [])
        @functions = functions
        @hosts = hosts
        @entries = entries || functions.map do |function|
          FunctionEntry.new(:defined, function.parameter_types, function.result_types, function.pool_index, -1)
        end
      end

      # @rbs index: Integer
      # @rbs return: Wardite::Efflorescence::FunctionEntry
      def entry_at(index)
        raise Wardite::EvalError, "invalid MIR function index #{index}" if index < 0
        @entries[index] || raise(Wardite::EvalError, "invalid MIR function index #{index}")
      end

      # @rbs index: Integer
      # @rbs return: Wardite::Efflorescence::Function
      def function_at(index)
        entry = entry_at(index)
        raise Wardite::EvalError, "MIR function #{index} is not defined" unless entry.kind == :defined
        defined_at(entry.defined_index)
      end

      # @rbs index: Integer
      # @rbs return: Wardite::Efflorescence::Function
      def defined_at(index)
        @functions[index] || raise(Wardite::EvalError, "invalid MIR defined index #{index}")
      end

      # @rbs return: Wardite::Efflorescence::IR
      def copy
        IR.new(@functions.map { |function| function.copy }, entries: @entries.map { |entry| entry.copy },
          hosts: @hosts.map { |host| host.copy })
      end
    end

    class Frame
      attr_accessor :caller_slots #: Integer
      attr_reader :instructions #: Array[Integer]
      attr_reader :function #: Wardite::Efflorescence::Function
      attr_reader :pool_index #: Integer
      # Numeric registers hold unsigned 32-bit or signed 64-bit carriers.
      attr_reader :registers #: Array[Integer]
      attr_reader :exception_registers #: Array[Wardite::Efflorescence::ExceptionValue?]
      attr_reader :handlers #: Array[Integer]
      attr_reader :return_register #: Integer
      attr_accessor :pc #: Integer

      # @rbs function: Wardite::Efflorescence::Function
      # @rbs return_register: Integer
      def initialize(function, return_register)
        @instructions = function.bytecode
        @function = function
        @pool_index = function.pool_index
        # Constants are initialized once and never written by verified MIR.
        # Copying the template also avoids zero-filling and then overwriting
        # every slot in a second loop on a newly allocated frame.
        @caller_slots = 0
        @uses_eh = function.uses_eh
        @registers = function.initial_registers.dup
        @exception_registers = function.register_types.any? { |type| FunctionEntry.exception_ref?(type) } ? Array.new(function.register_count, nil) : []
        @handlers = []
        @local_start = function.parameter_count
        @local_end = @local_start + function.local_count
        @return_register = return_register
        @pc = 0
      end

      # @rbs body: SpinelJIT::LoopBody
      # @rbs return: void
      def use_loop_body(body)
        @instructions = body.instructions
      end

      # @rbs return: void
      def clear_references
        @exception_registers.fill(nil)
        @handlers.clear
      end

      # @rbs depth: Integer
      # @rbs return: void
      def trim_handlers(depth)
        @handlers.pop while @handlers.size > depth
      end

      # @rbs return_register: Integer
      # @rbs return: void
      def reset(return_register)
        clear_references if @uses_eh
        # CALL overwrites all parameters; Wasm initializes only non-parameter
        # locals to zero. RegisterValidation proves that every temporary is
        # written before it is read, including across joins and backedges.
        index = @local_start
        while index < @local_end
          @registers[index] = 0
          index += 1
        end
        @return_register = return_register
        @pc = 0
      end
    end

    # An invocation owns its pools. Active recursive frames never enter the
    # free list, and overlapping/reentrant public calls cannot share a frame.
    class FramePool
      attr_reader :created #: Integer

      # @rbs function: Wardite::Efflorescence::Function
      # @rbs reuse: bool
      # @rbs preparer: Wardite::Efflorescence::FunctionPreparer?
      # @rbs jit: SpinelJIT?
      def initialize(function, reuse, preparer = nil, jit = nil)
        @jit = jit
        @function = function
        @reuse = reuse
        @preparer = preparer
        @clear_references = false
        @free = [] #: Array[Wardite::Efflorescence::Frame]
        @created = 0
      end

      # @rbs destination: Integer
      # @rbs return: Wardite::Efflorescence::Frame
      def acquire(destination)
        if @reuse
          frame = @free.pop
          if frame
            frame.reset(destination)
            return frame
          end
        end
        @preparer.prepare(@function) if @preparer && (@function.bytecode.empty? || @function.cache_pending)
        @clear_references = @function.uses_eh
        @created += 1
        frame = Frame.new(@function, destination)
        if @jit
          body = @jit.loop_body(@function)
          frame.use_loop_body(body) if body
        end
        frame
      end

      # @rbs frame: Wardite::Efflorescence::Frame
      # @rbs return: void
      def release(frame)
        frame.clear_references if @clear_references
        @free << frame if @reuse
      end
    end
  end
end
