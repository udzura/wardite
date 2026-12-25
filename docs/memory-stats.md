# Runtime memory statistics

`instance.runtime.memory_stats` returns a fresh hash with symbol keys and
integer values on CRuby and Spinel. For example, run this from the project root.

```ruby
require "wardite"

vm = Wardite.new(path: "test/add.wasm", enable_wasi: false).runtime
p vm.memory_stats
vm.call_unboxed("add", [100, 200])
p vm.memory_stats
```

| Key | Meaning |
| --- | --- |
| `linear_memory_bytes` | Current guest-visible size of each distinct memory, including imports, counted once per instance. |
| `prepared_functions` | Defined functions with executable bytecode. |
| `pending_functions` | Defined functions still awaiting preparation or cache restoration. Both counts exclude imports. |
| `mir_bytecode_bytes` | Executable MIR words. |
| `mir_instruction_bytes` | Retained instructions in the execution IR, packed or expanded. |
| `mir_metadata_bytes` | Occupied array slots for signatures, registers, constants, jumps, call sites, handlers and other side tables, including nested operand arrays. |

MIR sizes use eight bytes per occupied slot. Each instruction includes one
length or array reference in addition to its operands. These logical sizes
exclude object headers, spare capacity, scalar fields on site objects, call
frames, separate inspection copies and allocator overhead. Measure the host
process separately for its physical footprint. Imported memories can also
appear in another instance's statistics.

Sample between calls. The query walks the execution IR and its side tables
without preparing functions, unpacking instructions or enabling profiling.
It adds no counters to instruction dispatch.

## Serialized MIR

| Key | Meaning |
| --- | --- |
| `mir_cache_entry_bytes` | Size of the single MIR2 entry successfully read or published by this runtime, including its header. |
| `mir_cache_buffer_bytes` | Serialized strings retained for decoding. A lazy MIR2 hit keeps the payload. WMIR keeps the directory and, while held by the reader, the most recently decoded record. |
| `wmir_mapped_bytes` | Length of the read-only WMIR mapping, including the header, directory, function records and embedded Wasm. |
| `wmir_record_bytes` | Portion of that mapping containing serialized function records. |

Missing sources report zero. A cold MIR2 write and an eager MIR2 load both
leave zero decoder bytes. The entry size reflects the last successful I/O.
Sampling never reopens the file, scans a cache directory or reads mapped
records. Use OS tools for page residency. Keep file sizes, mapped ranges
and in-memory copies separate when comparing snapshots.

## Native code

`jit_code_bytes` counts retained machine code for compiled functions, byte
loops and hot lookup loops. It is zero on CRuby, with JIT disabled, or
before any code has been generated. Repeated calls reuse the same bytes.
Temporary executable mappings are released after execution and excluded
from this count. Sampling never compiles code or maps an executable page.
