# Wardite

<img src="assets/wardite.svg" alt="Wardite logo" width="160">

[![Test CRuby and Spinel](https://github.com/udzura/wardite/actions/workflows/runtime-tests.yml/badge.svg)](https://github.com/udzura/wardite/actions/workflows/runtime-tests.yml) [![gem version](https://badge.fury.io/rb/wardite.svg)](https://rubygems.org/gems/wardite)

A pure-ruby webassembly runtime.

- [x] Fully typed by RBS (with the aid of [rbs-inline](https://github.com/soutaro/rbs-inline))
- [ ] WASI (p1) support

## Supported Instructions

ref: https://webassembly.github.io/spec/core/binary/instructions.html

- [x] Control Instructions
- [x] Parametric Instructions
- [x] Variable Instructions
- [ ] Table Instructions
- [x] Memory Instructions (except `data.drop`)
- [x] Numeric Instructions (`0x41 ... 0xC4`)
- [x] Numeric Instructions (`0xFC` Operations)
- [ ] Reference Instructions
- [ ] Vector Instructions
- [x] end `0x0B`

## Installation

Install the gem and add to the application's Gemfile by executing:

    $ bundle add wardite

If bundler is not being used to manage dependencies, install the gem by executing:

    $ gem install wardite

## Usage

- In your ruby code, instanciate Wardite runtime:

```ruby
require "wardite"

path = ARGV[0]
method = ARGV[1]
args = ARGV[2..-1] || []

instance = Wardite::new(path: path)
if method
  instance.runtime.call(method, args)
elsif instance.runtime.callable?("_start")
  instance.runtime.call("_start", [])
end
```

- Wardite bundles `wardite` cli command:

```console
$ wardite examples/test.wasm
#=> Test!
```

### Efflorescence register VM

The CLI and Ruby API use the MIR-based Efflorescence register VM. The
CRuby and Spinel CLIs still accept `--new-engine` for compatibility.

```sh
wardite --no-wasi --invoke add test/add.wasm 100 200
# return value: I32(300)
```

Ruby callers can omit the `engine:` keyword or pass `:efflorescence`. Efflorescence reports unsupported instructions with an explicit
exception. See the [design, supported subset and tests](docs/efflorescence.md)
and [benchmarks](benchmark/README.md).

Efflorescence now includes independent COPY/immediate/branch/fusion passes,
flat integer bytecode and frame reuse. Execution always uses flat bytecode,
including with `--mir-disable all`; there is no `flat` optimization switch.
Use `--mir-enable NAME` and `--mir-disable NAME` to select individual optimizations.
Both options are repeatable and accept `all`. An explicit disable takes precedence.
Use `--mir-dump` to inspect MIR and `--mir-profile` for counters.
See [Phase 2](docs/efflorescence-phase2.md) ([日本語](docs/efflorescence-phase2-ja.md)).
For a per-instance breakdown of linear memory and MIR, call
[`instance.runtime.memory_stats`](docs/memory-stats.md). Sampling preserves lazy loading.

Pass `--mir-enable cse` or set `WARDITE_MIR_CSE=1` to try block-local common subexpression elimination
for integer operations. Use `--mir-disable cse` to turn it off in the same
environment. The experimental pass has its own MIR2 cache key.

For repeated i64 byte-table checks that share a branch target, `exit_copy`
moves constant assignments onto the taken edges. It is enabled by default.
The default `reuse` pass shares same-type temporary registers with disjoint
lifetimes in functions with at least 256 non-local slots. It skips exception
handling and preserves parameters, locals and constants. Use
`--mir-disable reuse` to keep only unused-slot removal, or
`--mir-disable compact` to disable both.
The experimental `fold`, `cfg`, `dce`, and `licm` passes can be enabled
independently with `--mir-enable NAME`. Each combination has its own MIR2 key.
See [ADR 0028](docs/adr/0028-efflorescence-reduce-executed-instructions.md).
[ADR 0029](docs/adr/0029-efflorescence-spinel-interpreter-costs.md) covers byte-table lookup fusion, the Spinel pin, and comparisons with iwasm and Wasmtime.

On CRuby and Spinel, the default is to validate the whole module at load time
and prepare MIR on the first call to each function. For repeated runs, pass
`--mir-cache DIR`: the first run prepares all functions and writes the cache,
and later runs restore only the functions they call. Use a local directory you control. Each run still decodes
the Wasm, links imports, and initializes a fresh instance. `--mir-dump` and
`--mir-profile` build MIR normally. Ruby callers can pass `mir_cache: dir`.
CRuby and Spinel use different cache keys.

To prepare a standalone executable module, compile it once and run the resulting
`.wmir` file with the same Wardite engine:

```sh
build/wardite --compile-wmir ruby.wmir -- ruby.wasm
build/wardite -- ruby.wmir --disable-gems -e 'puts RUBY_DESCRIPTION'
build/wardite --snapshot ./snapshots -- ruby.wmir --disable-gems -e 'puts RUBY_DESCRIPTION'
```

The artifact contains the Wasm and its prepared MIR. Wardite maps the file
read-only, checks its version, runtime, optimization flags and function directory,
and decodes a function's MIR when it is called. The original Wasm path and a MIR
cache directory are unnecessary. Use artifacts from a trusted producer and replace
them by rename so live mappings keep a stable inode. To verify the complete
embedded Wasm and MIR payload before running, pass `--mir-cache-verify sha256`.
The ordinary Wasm cache and its matching artifact share a snapshot identity.
Ruby callers can load an artifact with `Wardite.new(path: "module.wmir")`.
[ADR 0030](docs/adr/0030-spinel-sha256-cache-key.md)

Use `Wardite.new(path: path, custom_sections: ["boot"])` to collect selected
custom sections while decoding a module. `instance.custom_sections.fetch("boot")`
returns an array of binary payloads in file order, empty if absent. Names are
matched exactly. By default no custom payloads are retained. The same option
works with `buffer:`, the MIR cache and WMIR input.

For imports that depend on the module, pass a `host:` callable. It receives
a `Wardite::ModuleInfo` once after decoding, before linking or running the
Wasm start function. It can inspect `custom_sections`, `function_imports`
(module, name, parameters, results), `memory_imports` (module, name, min,
max, shared), `table_imports`, `global_imports` and `tag_imports`. For example, for
a module importing `env.memory` and WASI functions:

```ruby
require "wardite"
require "wardite/wasi"

host = lambda do |info|
  _, _, min, max, shared = info.memory_imports.fetch(0)
  env = Wardite::HashModule.new({})
  env.memories[:memory] = Wardite::Memory.new(min, max, shared: shared)
  argv = ["guest", *info.custom_sections.fetch("cmdline")]
  wasi = Wardite::WasiSnapshotPreview1.new(argv: argv)
  wasi.override(:sched_yield, -> (_store, _args) { Fiber.yield(:ready); 0 })
  { env: env, wasi_snapshot_preview1: wasi }
end
instance = Wardite.new(path: path, custom_sections: ["cmdline"], host: host)
```

Bind overrides before loading and drive yielding calls via `runtime.task`.
The built-in host keeps signature checks for overridden functions. Startup
snapshots require standard WASI callbacks. For each module name, explicit
`import_object:` bindings take priority, followed by `host:` bindings and
then automatic WASI. `enable_wasi: false` disables automatic binding.
Validation and WMIR compilation skip the host callback.

[ADR 0032](docs/adr/0032-bounded-wasm-embedding.md) proposes per-invocation
fuel, memory and table limits, and explicit host permissions for embedded
Wasm. These controls are still under discussion.

On a cold load, native Spinel translates modules with at least 32 defined
functions using up to eight workers, including the calling thread. Smaller
modules and CRuby use one worker by default. Set `WARDITE_MIR_WORKERS=1`
to force serial translation, or choose 2–8 to request parallel translation
even for a small module. `SPINEL_WORKERS` controls the underlying Spinel
scheduler and also sets the default MIR worker count (up to eight).
`WARDITE_TRACE=1` reports semantic MIR translation time on a cache miss.

The default `--mir-cache-verify checksum` checks the payload size and samples
blocks. Use `--mir-cache-verify sha256` or Ruby's `mir_cache_verify: :sha256`
to check the whole payload. Both modes use the same cache file. By default,
each function is restored and structurally checked before its first execution.
Use `--mir-eager` (also spelled `--mir-cache-eager`) or Ruby's
`mir_cache_eager: true` to prepare or restore every function at load time. If a lazy check fails, Wardite stops and reports the
cache path. Delete that file and rerun. Corruption outside the sampled blocks
can go undetected in checksum mode, including changes that leave the MIR
structurally valid.
[MIR2 cache measurements](docs/efflorescence-mir2-cache.md)

For WASI commands, `--snapshot DIR` (with `--mir-cache DIR` or a `.wmir` input) saves
the guest state just before its first WASI call that reads files or writes output,
and later runs with the same Wasm, arguments, environment, preopens and stdio
kinds resume from there. Clock values and random bytes read before that point
are frozen into the snapshot, so every resumed run sees the same values (for Ruby, the same hash
seed). Do not use it where that matters, such as hashing untrusted keys.
[ADR 0012](docs/adr/0012-efflorescence-startup-snapshot.md)

[M1](docs/efflorescence-m1.md) adds the remaining basic i32 operations,
if/else/select/br_table, and new exception handling (try_table/throw/throw_ref).
Tags can carry numeric payloads. Nullable exnref locals and multi-result blocks carry
caught values. Uncaught exceptions expose their tag and payload through
`Wardite::UncaughtWasmException`. EH remains exclusive to Efflorescence.

[M2](docs/efflorescence-m2.md) adds i32 loads/stores, mutable i32 globals and
memory.size/grow/init/copy/fill. All state stays in the shared Store, with
checked byte ranges and instance-local runtime data segments.

Shared memory32 requires a maximum. To run guest threads, create one
`Wardite::Memory.new(min, max, shared: true)` and import it into a separate
instance for each thread. Each VM has its own execution state. The host
manages thread creation and joining. Use the checked memory methods such as
`read_bytes` and `write_bytes` for concurrent access. Raw String and
IO::Buffer views bypass synchronization.

The integer atomic instructions, including wait32, wait64 and notify, use
a lock and wait queue per memory. Ordinary guest accesses and growth use
the same lock. Waits park the calling thread. Shared-memory modules use the
interpreter and cannot use startup snapshots. Regenerate existing WMIR files
after this MIR code version change.

[M3](docs/efflorescence-m3.md) adds i32 function imports, imported reexports,
and typed `call_indirect` through funcref table 0. Host callbacks share the
instance Store and can re-enter the VM. On CRuby, Efflorescence runs built-in
WASI `fd_write` and `proc_exit` with unboxed i32 arguments. Spinel supports
regular host callbacks.

Preview 1 `sched_yield` yields to the host thread scheduler. `poll_oneoff`
waits for realtime or monotonic timers and readable or writable descriptors.
It returns all ready subscriptions with their original userdata. For readable
streams it reports a conservative byte count. CPU clocks return an ENOTSUP
event. The built-in poll blocks the calling thread until an event is ready.

For cooperative scheduling, `runtime.task(name, arguments)` starts a
`call_unboxed` invocation on its first `resume`. An import can use
`Fiber.yield(request)` to return control to the scheduler. Pass the reply
to `task.resume(reply)`. When `task.alive?` becomes false the last return
value is the guest result. Call `task.discard` on every parked task that
will never resume, including on shutdown. This unwinds host and VM cleanup
once. Drive all tasks of an instance on the same thread.

To install generated Wasm, keep one handle per populated function slot.
The following code can run inside a host callback with a guest `store`:

```ruby
memory = store.memories.fetch(0)
table = store.tables.fetch(0)
slot = table.function_slot(index)
block = memory.load_wasm(offset, length, table: table)
slot.replace(block, "f")
# Reuse slot.replace for recompilations.
slot.restore
```

`load_wasm` copies a checked range and supplies only `env.memory` and the
optional `env.table`. It rejects start functions and active segments to
prevent writes during installation. The exported function must match the
original stub's type. The slot retains the installed instance until the
next replacement or restore. A stale handle cannot overwrite another
writer's function. Installing code prevents startup snapshot capture.

[M4](docs/efflorescence-m4.md) adds i64 and integer conversions, including
mixed signatures, memory, globals and exception payloads. For an i64 result,
`runtime.call` returns a `Wardite::I64` and `runtime.call_unboxed` returns a
signed 64-bit Integer. The i32 unboxed result remains unsigned.

[M5](docs/efflorescence-m5.md) adds f32 and f64 arithmetic, conversions, memory,
globals, calls and exception payloads. Float arguments accept Ruby Float or the
matching wrapper. Float results are Ruby Float from `call_unboxed` and
`Wardite::F32` or `Wardite::F64` from `call`.

[M6](docs/efflorescence-m6.md) verifies the 188 opcodes in the M0 legacy coverage
baseline and three additional EH opcodes on CRuby and Spinel. Run
`bundle exec rake parity` with Spinel, wasm-tools and Wasmtime installed.

## Development

Run `bin/setup` to install dependencies and `bin/console` for an interactive prompt.

- `bundle exec rake test` runs Test::Unit on CRuby. Put unit tests in
  `test/cruby/` and end-to-end tests in `test/e2e/`, with names ending in `_test.rb`.
- `spin test` compiles each `test/*.rb` file as a standalone Spinel program.
  Keep helpers in `test/support/`. The package smoke test loads `wardite`,
  runs `test/add.wasm` and checks the output against `test/wardite_smoke.rb.expected`.
- `make spinel-test` builds the native CLI and runs `test/e2e/spinel*_test.rb`
  against it.
- `bundle exec rake check` generates RBS files from annotations and runs `steep check`.

### Choosing a CI run

Run these commands from the checkout with the bundle installed. Native runs
also need Spinel, a C compiler and `wasm-tools`. The full run uses WABT
(`wast2json`) for the official i32 suite.

| Command | What it checks |
| --- | --- |
| `bin/ci quick` | Type checks and CRuby tests |
| `bin/ci native` | Native CLI smoke tests, reusing the CLI when its build inputs match |
| `bin/ci full` | Quick checks, `spin test`, official i32 tests and all native E2E tests supported on this host |
| `bin/ci jit` | [Full JIT regression suite](#experimental-function-jit-on-macos-arm64) on Apple Silicon |

Pull requests run the CRuby checks, `spin test` and the CLI smoke suite.
This includes PRs targeting another feature branch. Mark tests that compile
another program or inspect generated C with `attribute :spinel_compile, true`
and Apple Silicon JIT tests with `attribute :spinel_jit, true`. The smoke
suite runs other tests by default and fails on unexpected compiler calls.

Pushes to main and manual runs always run the full Linux suite. The
[runtime workflow](.github/workflows/runtime-tests.yml) also selects it for
PRs changing the Spinel pin, release build script, package manifest,
specs, worker programs or core loading, IR and VM code. PRs touching only
`README.md`, `LICENSE` or `docs/adr/` run just the CRuby checks.

#### Control local parallelism

`bin/ci full` and `bin/ci jit` run native tests that compile separate
programs in parallel. The default is six processes or the number of
available CPUs, whichever is smaller. Use `--jobs 1` for the serial
runner or reduce the limit to leave resources for other work.

```sh
bin/ci full --jobs 2
bin/ci jit --jobs 4 --report
```

The limit applies to the native test stage. In parallel runs each Spinel
build gets `floor(CPUs / jobs)` C compiler jobs, bounded to 1–16. Tests
that share an executable can set the same group, for example
`attribute :spinel_group, :m4_vectors`, to stay in one process.
Each group must finish every selected test without omissions or failures
before the suite can report success.

#### Report a local result on a PR

After pushing a trusted branch and opening a PR in `udzura/wardite`, run
either command with GitHub CLI authenticated for commit status writes.

```sh
bin/ci full --report   # local/spinel-e2e
bin/ci jit --report    # local/spinel-jit
```

Reporting requires a clean checkout at the PR head and both `spin` and
`spinel` on PATH at the workflow's `SPINEL_REF`. Reported runs rebuild the CLI.
The command posts a pending commit status, then a result for the original
SHA with the platform and elapsed time. Success includes the final suite's
test count. A new push needs a fresh result. No logs are uploaded. These
optional, self-reported statuses appear in the PR merge box. Commands
without `--report` do not post anything to GitHub.

### Official WebAssembly instruction tests

Install Spinel and WABT (`wast2json`), then run:

```sh
bundle exec rake spec                           # basic wg-1.0 instruction suites
SPEC_VERSION=wg-3.0 bundle exec rake spec       # corresponding 37 suites (globals -> global)
SPEC_VERSION=wg-3.0 bundle exec rake 'spec[exceptions]'  # all four official EH scripts
SPEC_VERSION=wg-3.0 bundle exec rake 'spec[exceptions/throw_ref]'
bundle exec rake 'spec[i32]'                    # one official .wast file
bundle exec rake 'spec[i32,64]'                 # execute one WAST command
DETAILED=1 bundle exec rake 'spec[globals,257]' # show the failing WAST form
VERBOSE=1 FILTER_FIELD=div_s bundle exec rake 'spec[i32]'
```

See the [37-suite comparison and exception results](docs/official-core-spec.md) for the measured coverage.

The runner downloads the pinned sources for the selected version into a temporary directory.
The wg-3.0 scripts also require `wasm-tools json-from-wast`.
For an offline run, set `SPEC_CORE_DIR` to the `test/core` directory of a
checkout of the selected version. Each script runs in order on a native Spinel worker using
Efflorescence with JIT disabled. A line number selects the enclosing top-level
command. For an invocation or global read, the worker sets up earlier registrations,
loads its module fresh and executes the selected action. A case that depends on an earlier write may
give a different result in isolation. Use the whole suite to reproduce its
original state. `FILTER_FIELD` runs the whole script and filters the report.

Set `DETAILED=1` to print every failure with its complete, line-numbered WAST
form. Set `DETAILED=2` to include skipped commands and their WAST forms as well.
The runner also accepts these options directly, for example
`ruby spec/runner.rb --detailed --line 257 globals`.

Counts include module setup, actions and assertions. Each suite shows up to
five failures by default. Set `VERBOSE=1` for every command with its source
line, export, arguments, expectation and observation. Floats use hexadecimal
bits so signed zeros and NaN payloads remain visible. A mismatch or worker
failure exits nonzero. Skips count unsupported script commands, including
text-format parser tests and stack-exhaustion assertions. A validation pass
means Wardite rejected the module during validation. The upstream diagnostic
is included for context.

### Native executable with Spinel

To embed Wardite in a Spinel project, add the following to `spin.toml`
and use `require "wardite"` in your Ruby entry point.

```toml
[dependencies]
wardite = { git = "https://github.com/udzura/wardite.git", ref = "v1.5.0" }
```

A `spin.toml` application is also available under [`spinel/`](spinel/README.md),
using `lib/` as a local source dependency and the same CLI as the RubyGem.

With `spinel` and a C compiler on your PATH, build the existing CLI:

```console
$ make spinel
$ build/wardite --no-wasi --invoke add test/add.wasm 100 200
return value: I32(300)
$ make spinel-test
```

The executable enables the shared WASI Preview 1 host by default. Use
`--no-wasi` to disable it. To boot a Ruby 4.0.9 WASI binary, run
`build/wardite -- "$ruby_wasm" --disable-gems -e 'puts 6*7'`.
See the [ruby.wasm verification record](docs/efflorescence-ruby-wasm-phase1.md)
for the build and file-loading commands. Vernier profiling is available in the
CRuby build. In both builds, use `instance.runtime.call("add", [100, 200])`
to invoke an exported function and `instance.exports["memory"]` to look up an
exported memory.

The build leaves inline RBS and Spinel's default integer overflow checks enabled.
Wasm integer operations bound their intermediate values, so
`--int-overflow=promote` is not required.
CI and release builds pin [Spinel `77dfbc208`](https://github.com/matz/spinel/commit/77dfbc2081cee73957a1446cab9279d935549f6a).
See the [build instructions and host memory API](docs/efflorescence-spinel-linear-memory.md).
Override `SPINEL`, `SPINELFLAGS`, `BUILD_DIR`, or `RUBY` when needed.

#### Caller register budget

Wardite allows up to 8,192 active Wasm frames. A non-tail call also traps
when the caller frames together reach 1,048,576 register slots. This limit
does not preallocate memory. Large recursive functions, including Ruby's
Prism compiler during startup, can reach the slot limit long before the
frame limit.

To set the slot limit in a Spinel binary, pass a positive decimal integer
at build time. For example, to restore the previous limit, run

```sh
make spinel SPINELFLAGS="-O2 -D WARDITE_MAX_CALLER_SLOTS=524288"
```

`make spinel-zig` takes the same flags. The resulting binary ignores the
runtime environment variable of that name.
See the [Ruby Wasm and Alpine measurements](docs/efflorescence-caller-slots-ja.md)
for the effect of temporary register reuse on frame size and process memory.

#### Experimental integer dispatch in Spinel

Set `WARDITE_MIR_INTEGER_RUNS=1` before starting the VM to try the
[integer interpreter](lib/wardite/efflorescence/spinel_integer.rb).
It starts at `i32.wrap_i64` and executes up to 256 MIR instructions per
call, including integer arithmetic, branches and checked memory accesses.
The ordinary interpreter handles calls, memory growth and unsupported
operations. The next run borrows the current memory buffer again.

This option defaults to off. It relies on Spinel's direct storage for
mutable integer arrays, tested with `77dfbc2` on Apple Silicon. It requires
one unshared memory, frame reuse and a 64-bit little-endian host. Profiling
and the function JIT disable it. With unspin, enable kwemu separately
with `config.vm.kwemu_jit = true` and set the variable when starting the VM.

#### Experimental function JIT on macOS arm64

Set `WARDITE_MIR_JIT=1` before starting Wardite to try the AArch64 backend.
This example runs the same integer loop with or without the JIT:

```sh
wat2wasm benchmark/i32_mix.wat -o build/i32_mix.wasm
build/wardite --no-wasi --invoke inline_mix build/i32_mix.wasm 1000000 123
WARDITE_MIR_JIT=1 WARDITE_TRACE=1 build/wardite --no-wasi --invoke inline_mix build/i32_mix.wasm 1000000 123
```

On the first public call to a function, Wardite prepares its usual MIR.
The [Ruby emitter](lib/wardite/efflorescence/spinel_jit/aarch64.rb) translates
the whole function and resolves branches once it knows each instruction's
native offset. It accepts i32, i64, f32 and f64 parameters and one numeric
result. It supports i64 arithmetic and bit operations, scalar floating-point
arithmetic and comparisons, and integer/float conversions. Each floating-point
operation rounds at its Wasm width. The trial-division
`count_primes` benchmark uses a 64-bit square and an unsigned comparison.
The first 15 MIR slots live in registers and the remaining slots use an
aligned stack frame, up to 128 slots in total.

If execution reaches an integer zero divisor, signed division overflow, an
invalid or overflowing trapping float-to-integer conversion, an explicit
trap, or a direct call immediately followed by a trap, the interpreter replays the
function from its original arguments. All instructions executed natively
before replay affect only local values. Functions with other calls or memory
operations, calls from inside interpreted Wasm, and MIR profiling use the
interpreter.

The [Spinel adapter](lib/wardite/efflorescence/spinel_jit.rb) caches the machine
code bytes per VM and function. For each call it copies them into writable
pages, switches the pages to read/execute, calls the function, and releases
the mapping on return. The native function reads its arguments from 64-bit
buffer slots and writes its result to the first slot on success. Its return
status is separate from the Wasm result. A bailout leaves the buffer
untouched and keeps the compiled code for the next invocation.
A mapping failure disables the native entry for that function.

Run `ruby benchmark/measure_i64_jit.rb build/wardite` to compare the
`alu` and `division` loops with the JIT off and on. It checks both results
against Wasmtime and reports median whole-process times.

Run `ruby benchmark/measure_float_jit.rb build/wardite /path/to/mandelbrot.wasm`
for the f32 and f64 Mandelbrot exports from wardite-benches and Wardite's
`float_alu` and `float_convert` loops. The Wasm path is optional when
wardite-benches is built in the directory next to this checkout.

On an Apple Silicon Mac, run the full regression suite with:

```sh
bin/test-spinel-jit
```

Use native arm64 Ruby with the bundle installed, Spinel, `wasm-tools`, and
the Xcode Command Line Tools. The script builds the CLI, checks that
integer loops run as native code and that trap and fallback paths work, then
runs `rake test` with `WARDITE_MIR_JIT=1` and the native binary available to
all Spinel E2E tests. Incremental build objects are reused across runs under
`build/spinel-jit-test/objects` by default.

#### Build release executables on macOS

With Zig 0.17.1, Ruby, and the Xcode Command Line Tools installed, run:

```sh
make spinel-zig
```

The first build downloads and builds the same Spinel revision used in CI.
It builds the Spinel runtime and native StringIO code for each target.
On a local Apple Silicon Mac, the macOS arm64 executable is compiled and
linked with Apple Clang. To build just that executable without installing Zig,
run `make spinel-zig ZIG_TARGETS=aarch64-macos`. Linux targets use Zig.
On Intel Macs and in CI (when `CI` or `GITHUB_ACTIONS` is set), all targets use Zig.

| Target | Executable |
| --- | --- |
| macOS arm64 | `build/spinel-zig/aarch64-macos.13.0/wardite` |
| Linux x86_64 | `build/spinel-zig/x86_64-linux-gnu.2.28/wardite` |
| Linux arm64 | `build/spinel-zig/aarch64-linux-gnu.2.28/wardite` |

Linux builds dynamically link the target system's glibc. The default glibc
baseline is 2.28 and the macOS deployment target is 13.0. Set `ZIG_GLIBC`
or `ZIG_MACOS` to change those values. Use `ZIG` to select the compiler,
`ZIG_JOBS` to set parallelism, or `ZIG_TARGETS` to build a subset:

```sh
make spinel-zig ZIG=/opt/homebrew/bin/zig ZIG_TARGETS=x86_64-linux
```

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/udzura/wardite.

## See also

- https://github.com/technohippy/wasmrb
  - Referencial implementation but no support with WASI
  - Wardite aims to support full WASI (preview 1)
- https://github.com/skanehira/chibiwasm
  - Small and consise implementation in Rust
  - Wardite was first built upon [its development tutorial](https://skanehira.github.io/writing-a-wasm-runtime-in-rust/). Thanks!
  - Many of test wat files under [`examples/`](./examples/) are borrowed from chibiwasm project
