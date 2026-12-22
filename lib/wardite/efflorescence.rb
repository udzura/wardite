# frozen_string_literal: true

require_relative "efflorescence/i64_arithmetic"
require_relative "efflorescence/float_arithmetic"
require_relative "efflorescence/atomic"
require_relative "efflorescence/ir"
require_relative "efflorescence/store_access"
require_relative "efflorescence/translator"
require_relative "efflorescence/byte_sequences"
require_relative "efflorescence/optimizer"
require_relative "efflorescence/temporary_slots"
require_relative "efflorescence/simplification"
require_relative "efflorescence/loop_invariants"
require_relative "efflorescence/register_validation"
require_relative "efflorescence/inspection"
require_relative "efflorescence/task"
require_relative "efflorescence/vm"
require_relative "efflorescence/translation_source"
require_relative "efflorescence/function_preparer"

# Spinel initializes the cache tables at startup, after Opcode is defined.
if RUBY_ENGINE == "spinel"
  require_relative "efflorescence/spinel_integer"
  require_relative "efflorescence/spinel_jit"
  require_relative "efflorescence/mir_cache"
  require_relative "efflorescence/snapshot"
end
