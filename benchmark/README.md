# Wardite i32 benchmark

Run `ruby benchmark/compare.rb` to compare **Wardite on Spinel, Wasmtime and
iwasm** on the same workload. On Apple Silicon macOS the script also measures
Wardite with its MIR JIT enabled. CRuby/YJIT runners can be enabled in the script.
See [Run](#run) for the complete
matrix and options. The scripts below provide additional optimization-specific
comparisons.

The [stack VM removal report](../docs/stack-vm-removal.md) compares native build time, binary size, startup and execution on the default engine.

## Comparing the CRuby interpreter, YJIT and ZJIT

Use one CRuby build with both JITs (tested on Ruby 4.1.0), plus `wasm-tools`,
`wasmtime` and `hyperfine` on PATH. Run this from the repository root.

```sh
RUNS=9 WARMUPS=2 ruby benchmark/measure_cruby_jits.rb
```

The script rotates the order of the interpreter, `--yjit` and `--zjit` across
trials. It stops if either JIT is unavailable or any result differs from
Wasmtime. The six exports cover i32 arithmetic inline and through a call,
an array scan, i64 arithmetic, float conversion and the CI arithmetic loop.

- **CLI** includes startup, loading, compilation, execution and output. Each
  mode runs two warmup processes per export, then nine fresh processes timed
  individually by Hyperfine.
- **Warm VM** starts a new worker per sample, prepares all functions and runs
  two warmups in that VM. Only the next `call_unboxed` is timed.

Use a positive multiple of three for `RUNS` and a positive `WARMUPS` for both
phases. WASI, MIR file caching and snapshots are off. This comparison runs
only on CRuby. Each run saves the Wasm inputs,
Hyperfine JSON and `results.json` with raw samples in execution order, medians,
median absolute deviations and ranges under `build/benchmark/cruby-jits/`.

### Ruby 4.1.0 on Apple M3 Pro

[All 324 measurements](results/cruby-4.1-2027-01-01.csv) were taken at
`89de2cf` on macOS 27.3.1 arm64 with Ruby revision `149c31e378`,
wasm-tools 1.236.0, Wasmtime 49.0.0 and Hyperfine 2.0.0. AC power and
low power mode off were confirmed before and after the run. The table shows
median wall time in milliseconds for nine samples after two warmups.

| Export | CLI plain | CLI YJIT | CLI ZJIT | Warm plain | Warm YJIT | Warm ZJIT |
|---|---:|---:|---:|---:|---:|---:|
| `inline_mix` | 109.35 | 146.39 | 137.41 | 71.76 | 71.24 | 71.92 |
| `call_mix` | 110.81 | 147.55 | 140.00 | 71.58 | 70.88 | 72.11 |
| `array_scan` | 259.41 | 258.75 | 248.91 | 220.11 | 170.15 | 177.06 |
| `alu` | 73.81 | 110.57 | 101.03 | 33.16 | 25.20 | 26.29 |
| `float_convert` | 89.69 | 108.95 | 98.72 | 50.72 | 24.88 | 24.24 |
| `detailed_arithmetic_loop` | 400.86 | 353.87 | 343.58 | 361.26 | 270.20 | 271.42 |

The interpreter had the lowest CLI median for four of the six exports.
Both JITs roughly halved warm float conversion time. Warm `inline_mix` and
`call_mix` stayed within about 1% of the interpreter. These are small compute
workloads from a single machine. Startup and compilation costs overlap with
execution in the CLI measurements.

## MIR generation before caching

[MIR生成性能調査（日本語）](../docs/efflorescence-mir-generation-performance.md)
separates Wasm decoding, translation, optimization, register validation, and
lowering on CRuby and Spinel. It includes a reproducible timer-instrumented
source-copy build, raw measurements, allocation profiling, and i32 scaling
fixtures. See the report for commands and measurement boundaries.

## M2 memory and global validation

```sh
bundle exec ruby -Ilib benchmark/validate_m2.rb
RUNS=7 WARMUPS=2 ROUNDS=1000 bundle exec ruby benchmark/measure_m2.rb
```

The measurement script builds a Spinel worker and runs CRuby and Spinel, checking
independent checksums for array scans, overlapping copy/fill, global updates and
repeated passive-segment initialization. Load/translation and execution times
are separate; samples alternate runtime order. `M2_SPINEL_WORKER=/path/to/worker`
reuses an existing worker. [Results, constraints and i32 before/after comparison](../docs/efflorescence-m2.md).

## Investigate generated C guards

```sh
VARIANTS=baseline,while_loop,c_root_elision,while_c_root_elision \
  CLI=1 RUNS=7 WARMUPS=2 GUARDS_DIR=build/benchmark/generated-guards/final \
  ruby benchmark/investigate_generated_guards.rb 5000000 123
```

This fixes native compilation at `-O2` and compares copied sources and generated
C under `build/`. It reconstructs the old `loop do` baseline alongside the
`while true` variants; the production flat VM now uses `while true`.
It isolates `loop do` versus `while true`, and a narrowly checked removal of
duplicate fetch-receiver GC roots. Bounds/overflow checks and the collector stay
enabled. Every checksum and the separate MIR counters are verified.
`PROFILE=1` adds debug symbols and a dSYM; omit `VARIANTS` to include the slower
guarded-index experiments. Results go to `GUARDS_DIR/results.json`.
[Investigation, safety conditions, GC stress validation and profiles (日本語)](../docs/efflorescence-generated-c-guards.md).

The production while loop works with the unmodified Spinel revision pinned in
CI. The separately recorded fetch-root compiler patch is an optional local
experiment; select that compiler explicitly with `SPINEL=/path/to/bin/spinel`.
For the C root-removal ablation, use an unmodified compiler. With the patched
compiler, select `VARIANTS=baseline,while_loop`, since fetch roots are already
removed by the compiler and the C-editing variants intentionally refuse a no-op.

## Small-function inlining

```sh
INLINE_ABLATION=1 SPINELFLAGS=-O2 RUNS=7 WARMUPS=2 ruby benchmark/compare_call_types.rb 5000000 123
```

This compares `--mir-disable inline` with default execution using **the same
compiled CLI and worker binaries**. Checksums are checked against an independent
reference, and separate counters verify that the leaf calls disappear. Results,
phase timings, MIR sizes and source/binary hashes are saved to
`build/benchmark/inlining/results.json`. Set `RUNTIMES=CRuby,YJIT` for Ruby runs.
[Implementation, limits and recorded results (日本語)](../docs/efflorescence-inlining.md).

Default `ruby benchmark/compare.rb` also includes inlining. To measure the actual
CALL mechanism, `compare_call_types.rb` without `INLINE_ABLATION=1` and
`investigate_calls.rb` explicitly disable inlining on versions that support it.
This keeps the historical MIR-counter equality check for commit comparisons.

## Investigate internal call costs

To reproduce the zero/two/three-argument CALL experiment (not adopted):

```sh
CALL_ARITIES=1 CALL_ARITY_EXPERIMENT=1 BASELINE_REF=8eb02af SPINELFLAGS=-O2 RUNS=7 WARMUPS=2 \
  ruby benchmark/compare_call_types.rb 5000000 123
```

The prototype is replayed only in a copied library under `build/`, with a patch
check and source fingerprints. Production argument transfer remains unchanged:
the best prototype still measured about 1.3% slower for one and three arguments.
This uses `i32_call_arities.wat`, disables inlining on both versions and checks
equal MIR counters as well as independent checksums. It measures worker phases
and CLI processes for every arity; four arguments exercise the generic fallback.
Results and source/binary hashes go to `build/benchmark/call-arities/results.json`.
`8eb02af` is the default baseline for `CALL_ARITIES=1` and must exist locally.
Use `RUNTIMES=CRuby,YJIT` to compare Ruby execution.
Omit `CALL_ARITY_EXPERIMENT=1` to compare the production source at each commit.
[Implementation, experiments and measurements (日本語)](../docs/efflorescence-call-arities.md).

To compare operand decoding at a fixed `-O2` against `5924537`:

```sh
BASELINE_REF=5924537 SPINELFLAGS=-O2 RUNS=7 WARMUPS=2 ruby benchmark/compare_call_types.rb 5000000 123
```

RETURN/BR skip unused b/c words; COPY, EQZ and conditional branches skip c.
The four-word layout and MIR counts are unchanged. Spinel `call_identity`
execution fell by 8.3%, `call_mix` by 4.4%, and CLI `call_mix` by 6.4%.
[Implementation, tests, exploratory variants and all samples (日本語)](../docs/efflorescence-operand-decoding.md).

The subsequent argument-transfer / pool-index comparison uses `83a4b9c`:

```sh
BASELINE_REF=83a4b9c RUNS=7 WARMUPS=2 ruby benchmark/compare_call_types.rb 5000000 123
```

Spinel execution fell by 9.8% for `call_identity`, 9.5% for `call_add_one`,
and 5.4% for `call_mix`; full CLI `call_mix` time fell by 7.7%.
[Design, unsuccessful experiments, profiler results and samples (日本語)](../docs/efflorescence-call-transfer.md).
`PROFILE_DIR` can select a separate output directory for `build_call_profile.rb`.

To compare the CALL/RETURN type-preservation change against the independently
built previous commit (`fa4b14e`, required locally):

```sh
RUNS=7 WARMUPS=2 ruby benchmark/compare_call_types.rb 5000000 123
RUNTIMES=CRuby,YJIT RUNS=3 WARMUPS=1 ruby benchmark/compare_call_types.rb 100000 123
```

`BASELINE_REF` chooses another baseline. Each version gets a separate source
snapshot, CLI and phase worker. Cached binaries are reused only after checking
source/compiler/flag fingerprints and binary SHA256. Every measured checksum
and each version's MIR metrics are verified; counters run outside timing.
Spinel `call_mix` execution fell from 590.542 to 499.544 ms (15.4%), and CLI
process time from 634.154 to 519.719 ms (18.0%).
[Design, generated C, validation and all samples (日本語)](../docs/efflorescence-call-types.md).

```sh
RUNS=7 WARMUPS=2 ruby benchmark/investigate_calls.rb 1000000 123
ruby benchmark/build_call_profile.rb
```

The first script compares empty/identity/add/mix loops and matching inline
controls with five frame strategies on Spinel. `locals_only` is the production
engine; `full_reset` restores the old reset loop in a copied library, keeping
the constructor and load-time validation identical. Experimental changes are made
only in copied libraries under `build/benchmark/call-cost/`. Every timed result
is checked against an independent reference. MIR counters and native allocation
reports are collected in separate, untimed processes.

The second script saves generated C, obtains runtime/link settings from Spinel's
`--print-build`, and compiles with `-O2 -g -fno-omit-frame-pointer`. On macOS it
also retains the object file and creates a dSYM for Instruments.

[Investigation, results and profiling commands (日本語)](../docs/efflorescence-call-investigation.md).
The fixture-specific `metadata_only` experiment is not a supported engine mode.

For the production selective-initialization comparison (five million rounds):

```sh
VARIANTS=full_reset,locals_only EXPORTS=inline_mix,call_mix \
  RUNS=7 WARMUPS=2 ruby benchmark/investigate_calls.rb 5000000 123
```

Spinel `call_mix` execution averaged 727.817 → 603.672 ms (17.1% less time),
with matching checksums and unchanged MIR dispatch counts.
[Selective initialization: design, validation and samples (日本語)](../docs/efflorescence-register-initialization.md).

## Phase 2 optimization comparison

The Phase 2 sample below predates the integer-literal dispatch follow-up; see
[the isolated dispatch comparison](#integer-literal-dispatch) for that change.

```sh
ruby benchmark/compare_optimizations.rb 100000 123
# Also measure each feature independently disabled:
ABLATIONS=1 RUNS=3 WARMUPS=1 ruby benchmark/compare_optimizations.rb 100000 123
```

Requires Ruby, Spinel/C toolchain, make and wasm-tools. The script builds the CLI
and phase worker, verifies every measured CLI/worker pair against the independent
reference, collects detailed counters in separate untimed runs, and measures
CRuby, available YJIT and Spinel. Defaults: five samples after two warmups.
`unoptimized` disables all Phase 2 features in the current code, while
`optimized` enables all of them. Each-feature-off measurements keep the other
features enabled; their effects interact (e.g. disabling immediates also prevents
immediate shift/XOR fusion), so speedups are not additive.

The report `build/benchmark/optimizations.json` contains raw samples, phase and
whole-process means, CRuby execution allocations and per-opcode counters.
Time measurement does not enable MIR counters. Both phase and CLI measurements
include the same Ruby-facing boxed return boundary. Spinel allocations are `n/a`.
The load phase instantiates Efflorescence and translates semantic MIR. The
next phase prepares all function bodies before timing execution. Phase timing
uses a separate executable, whose Spinel inference can differ from the CLI.
`SPINEL` and `SPINELFLAGS` choose the compiler/flags (default `-O2`).

For an independently built Phase 1 baseline (requires commit `67fbfae` locally):

```sh
mkdir -p build/phase1 build/benchmark
git archive 67fbfae | tar -x -C build/phase1
make -C build/phase1 spinel
spinel -I build/phase1/lib --strict-require -O2 build/phase1/benchmark/engine_phases.rb -o build/benchmark/phase1-engine-phases
PHASE1_ROOT=build/phase1 PHASE1_BIN=build/phase1/build/wardite PHASE1_WORKER=build/benchmark/phase1-engine-phases ruby benchmark/compare_optimizations.rb 100000 123
```

The native baseline defaults to `build/benchmark/phase1-wardite` when
`PHASE1_BIN` is omitted. The archived CRuby source runs independently, rather
than using the current engine's disabled-pass mode as a substitute for Phase 1.
[Implementation and metric definitions](../docs/efflorescence-phase2.md)
([日本語](../docs/efflorescence-phase2-ja.md)).

### Phase 2 sample (2026-11-04)

macOS arm64, CRuby 4.0.9 (`3e93b23afc`), Spinel `2026.10.25+1967`
(`6e7fc1355`, Apple clang 21.0.0), `-O2` and default integer overflow checks.
100,000 rounds, seed 123, five samples after two warmups. The Phase 1 baseline
is the archived source and independent native executables from `67fbfae`.
All 18 CLI/worker pairs matched checksum `3870791521` before timing, and every
timed sample was checked again. Timings are milliseconds, not speedup factors.

Whole CLI process time:

| Runtime | Phase 1 inline | Phase 2 inline | Phase 1 call | Phase 2 call |
| --- | ---: | ---: | ---: | ---: |
| CRuby | 414.82 | 317.33 | 668.59 | 575.44 |
| CRuby + YJIT | 215.49 | 159.61 | 336.77 | 235.56 |
| Spinel | 62.58 | 17.83 | 86.63 | 30.71 |

Execution phase only (separate worker binaries):

| Runtime | Phase 1 inline | Phase 2 inline | Phase 1 call | Phase 2 call |
| --- | ---: | ---: | ---: | ---: |
| CRuby | 393.16 | 253.94 | 609.77 | 500.60 |
| CRuby + YJIT | 153.46 | 65.38 | 231.06 | 141.26 |
| Spinel | 30.98 | 12.25 | 49.03 | 23.33 |

Current-code unoptimized execution was also measured: Spinel 33.07/56.26 ms,
CRuby 375.25/667.11 ms, YJIT 126.85/241.11 ms (inline/call). This is distinct
from the independently compiled Phase 1 baseline. Phase 2 MIR construction
averaged 0.58/0.61 ms on CRuby, 23.25/23.30 ms with YJIT, and 0.17/0.18 ms
on Spinel. This cost matters for short workloads.

CRuby's `call_mix` execution allocations fell from 200,074 in current-code
unoptimized mode to 79 with all features enabled. These counts include API
setup and one boxed return, and exclude module loading/translation. They do
not imply the same total allocation count on Spinel; instrumented MIR separately
confirmed Frame allocations falling from 100,001 to 2 on both runtimes.

An exploratory each-feature-off run (three CLI samples after one warmup) gave
the following Spinel process times. These use the same CLI boundary as above;
they are diagnostic observations, not independent additive speedups:

| Disabled feature | inline | call |
| --- | ---: | ---: |
| None | 16.43 | 30.18 |
| COPY reduction | 19.95 | 34.55 |
| Immediates | 17.52 | 31.82 |
| Branch fusion | 16.51 | 31.75 |
| Superinstructions | 17.81 | 32.10 |
| Flat code | 40.05 | 60.38 |
| Frame reuse | 15.75 | 33.61 |

Flat code had the clearest Spinel benefit. Frame reuse primarily helped call
workloads. Some CRuby/YJIT variants were within noise or faster with an
individual feature disabled; feature defaults prioritize Spinel while retaining
the individual controls. Accumulators and basic-block dispatch are deferred.
Raw local reports are `build/benchmark/optimizations.json` (five-sample run)
and `build/benchmark/optimizations-experiment.json` (exploratory run).

### Integer-literal dispatch

```sh
ruby benchmark/compare_dispatch.rb 100000 123
RUNTIMES=Spinel ruby benchmark/compare_dispatch.rb 1000000 123
```

The script compares `when Opcode::NAME` with `when <integer literal>` while
keeping all Phase 2 features enabled in both variants. It creates a temporary
constant-label baseline from the current source's annotated dispatch labels,
builds both CLI and worker with the same Spinel/flags, and verifies every
CLI/worker pair against the independent reference. Paired samples alternate
order; all timed invocations are checked again. Defaults are five samples after
two warmups. `RUNTIMES` can select `Spinel`, `CRuby`, and/or available `YJIT`,
comma-separated. Raw samples are saved to `build/benchmark/dispatch.json`.

On 2026-11-04, with the same CRuby/Spinel toolchain and `-O2` as above,
100,000 rounds and seed 123, five measured processes after two warmups gave
these execution-phase means (milliseconds):

| Runtime | Constant inline | Literal inline | Constant call | Literal call |
| --- | ---: | ---: | ---: | ---: |
| CRuby | 254.08 | 119.21 | 492.31 | 303.84 |
| CRuby + YJIT | 65.93 | 58.71 | 140.36 | 129.40 |
| Spinel | 10.11 | 9.13 | 25.93 | 21.21 |

The short Spinel constant-label call samples had a 6.53 ms standard deviation,
so a longer Spinel-only run used **1,000,000 rounds**, seed 123. All calls
returned `1259766978`. Five samples after two warmups gave:

| Spinel export | Constant execution | Literal execution | Time reduction |
| --- | ---: | ---: | ---: |
| `inline_mix` | 100.43 ± 0.49 ms | 90.68 ± 0.28 ms | 9.7% |
| `call_mix` | 229.76 ± 0.30 ms | 209.93 ± 0.94 ms | 8.6% |

Uncertainty is the sample standard deviation, not a confidence interval.
Whole CLI process times in that longer run were 104.94 → 97.33 ms for inline
and 248.37 → 221.64 ms for call. Thus this change gives a further measured
Spinel improvement beyond the other Phase 2 optimizations; the short call run's
larger apparent gain should not be treated as the stable speedup.
Local raw reports are `build/benchmark/dispatch-100k.json` and
`build/benchmark/dispatch-million.json` (also the latest `dispatch.json`).

## Historical stack VM comparison

The comparison driver and both engines are available at commit `0c806bc`.

### Phase 1 sample (2026-11-03)

macOS arm64, CRuby 4.0.9 (`3e93b23afc`), Spinel `2026.10.25+1967`
(`6e7fc1355`, Apple clang 21.0.0), `-O2`, default overflow checks, 100,000
rounds, seed 123. Five measured processes per command after two warmups.
All eight acceptance input cases passed on all six engine/runtime combinations
before measurement. Every measured invocation returned unsigned checksum
`3870791521`, printed by the CLI as `I32(-424175775)`.

Mean whole CLI process time, in milliseconds:

| Runtime | Stack inline | Efflorescence inline | Stack call | Efflorescence call |
| --- | ---: | ---: | ---: | ---: |
| CRuby | 1032.56 | 409.63 | 1218.78 | 656.89 |
| CRuby + YJIT | 488.49 | 198.24 | 627.45 | 285.86 |
| Spinel | 341.05 | 59.10 | 405.80 | 83.69 |

Mean execution phase only, in milliseconds, from the separate phase runner:

| Runtime | Stack inline | Efflorescence inline | Stack call | Efflorescence call |
| --- | ---: | ---: | ---: | ---: |
| CRuby | 968.36 | 348.32 | 1157.74 | 598.88 |
| CRuby + YJIT | 423.70 | 119.66 | 550.27 | 208.93 |
| Spinel | 318.36 | 30.08 | 370.79 | 48.55 |

Efflorescence MIR construction averaged 0.12 ms on CRuby, 14.54 ms with YJIT
(including JIT work in that phase), and 0.03 ms on Spinel. Loading averaged
0.11–0.38 ms without YJIT, and 3.3–3.4 ms with it. These are observations for
this machine and input; rerun before comparing with older samples below.

The original `compare.rb` below remains available for comparisons with external
Wasm runtimes.

`i32_mix.wat` provides two exports with the same `(rounds: i32, seed: i32) -> i32`
signature and checksum:

- `inline_mix`: dependent integer operations directly inside a loop. Exercises
  opcode dispatch, local variables, arithmetic, shifts, XOR, and branches.
- `call_mix`: the same calculation through an internal Wasm function on each
  iteration. Adds argument passing and call-frame creation/return.

The calculation mixes a changing 32-bit value using XOR, shifts, multiplication,
and addition. Every iteration contributes to the returned checksum. Work size
and seed are runtime arguments. There are no imports, WASI calls, or I/O inside
Wasm, and no growing memory allocation by the guest program. The stack VM
allocates value objects and, for `call_mix`, frames during interpretation;
Efflorescence keeps i32 values unboxed and reuses call frames.

## Run

Requirements: Ruby, Spinel and its C toolchain, `make`, `wasm-tools`,
`wasmtime`, `iwasm` (WAMR with interpreter support), and `hyperfine` on PATH.
No Bundler dependencies are needed for the comparison script.
Run from the repository root:

```sh
ruby benchmark/compare.rb
# Adjust work size and seed:
ruby benchmark/compare.rb 200000 42
# Reuse an existing build/wardite for 50 million rounds:
ruby benchmark/compare.rb --skip-build 50000000
# Use the installed wardite from PATH:
ruby benchmark/compare.rb --wardite wardite 50000000
# Adjust sample counts (default: 5 samples after 2 warmups):
RUNS=3 WARMUPS=1 ruby benchmark/compare.rb 100000 123
```

By default, the script compiles the WAT and the Spinel CLI. With `--skip-build`
it compiles the WAT and reuses the existing `build/wardite` executable. After
editing Wardite, omit the flag to benchmark the updated code.
`--wardite COMMAND` also skips the build. It accepts an executable name from
`PATH` or a path relative to the current directory or absolute. If an installed
release returns the expected checksum but emits no MIR JIT trace, the script
skips its JIT timing and reports the other measurements.
The script computes an independent Ruby
reference, and checks all enabled command results before timing. On Apple Silicon
macOS it measures **10 commands** across both exports. The two Spinel runners
use the same binary with `WARDITE_MIR_JIT=0` and `WARDITE_MIR_JIT=1`.
The untimed JIT check verifies that each export compiled and ran without falling
back to the interpreter. Tracing is disabled during timing. Other platforms run
the original **8 commands**. Uncomment the CRuby/YJIT runner definitions in
`compare.rb` to add four commands.
YJIT support is required only when its runner is enabled.

| Engine | Execution configurations |
| --- | --- |
| Wardite (`Wardite::Efflorescence::VM`) | Spinel with MIR JIT off, Spinel with MIR JIT on (Apple Silicon macOS), optional CRuby with and without YJIT |
| iwasm / WAMR | Explicit interpreter mode (`--interp`) |
| Wasmtime (Pulley) | `--target pulley64 -C cache=n` |
| Wasmtime | Native compilation, `-C cache=n` |

A mismatch,
unavailable enabled YJIT or a missing required runtime stops the run.
Defaults: 100,000 rounds,
seed 123456789, two warmup processes, and five measured processes per command.
The expected checksum with these defaults is `I32(261279018)`.
Wardite and Wasmtime display a signed decimal i32; iwasm displays the same
unsigned bits as hexadecimal. Verification accounts for both representations,
including values with the high bit set.

Results are written to `build/benchmark/results.json` (overwritten each run).
The Spinel compiler build and reference/result checks are outside the timed commands.
Hyperfine runs commands without a shell. Wasmtime runs with `-C cache=n`, so
each process compiles the module rather than reusing a compiled-module cache.

For a single invocation after building:

```sh
ruby -Ilib exe/wardite --no-wasi --invoke inline_mix -- build/benchmark/i32_mix.wasm 100000 123456789
ruby -Ilib exe/wardite --new-engine --no-wasi --invoke inline_mix -- build/benchmark/i32_mix.wasm 100000 123456789
ruby --yjit -Ilib exe/wardite --no-wasi --invoke inline_mix -- build/benchmark/i32_mix.wasm 100000 123456789
ruby --yjit -Ilib exe/wardite --new-engine --no-wasi --invoke inline_mix -- build/benchmark/i32_mix.wasm 100000 123456789
WARDITE_MIR_JIT=0 ./build/wardite --no-wasi --invoke inline_mix -- build/benchmark/i32_mix.wasm 100000 123456789
WARDITE_MIR_JIT=1 ./build/wardite --no-wasi --invoke inline_mix -- build/benchmark/i32_mix.wasm 100000 123456789
iwasm --interp -f inline_mix build/benchmark/i32_mix.wasm 100000 123456789
wasmtime run --target pulley64 -C cache=n --invoke inline_mix build/benchmark/i32_mix.wasm 100000 123456789
wasmtime run -C cache=n --invoke inline_mix build/benchmark/i32_mix.wasm 100000 123456789
```

## Interpret results

These are **whole CLI process wall times**: Ruby/native startup, module loading,
execution, and printing the checksum. Wasmtime also compiles the Wasm module
in each timed process; its compiled-module cache is explicitly disabled. They measure the cost of running this
program through each runtime's CLI, rather than execution-loop throughput alone.
Hyperfine warmups start separate processes. Wardite's MIR JIT compilation
cost is included in every timed JIT process.
Increase rounds to reduce the share spent on startup/loading, and keep the same
rounds and seed across comparisons. Zero rounds return the seed without mixing
and can be used to inspect startup/loading overhead.

Compare runtimes **within the same export**. Compare the two exports within a
runtime to examine the additional cost of Wasm calls. An optimizing compiler
such as Wasmtime may inline the helper, so its two exports need not retain the
same call overhead that an interpreter does. This workload covers i32
execution and calls; it does not measure memory instructions, floating point,
WASI, or arbitrary real-world programs.

Zero/one rounds and high-bit seeds can be checked with the same script. Each
checksum is validated across all enabled Wardite, iwasm and Wasmtime configurations.

### Full engine comparison (2026-11-04)

Verified with the default input (100,000 rounds, seed 123456789), five measured
processes after two warmups. All 18 preflight results matched the independent
reference checksum `261279018`, and every measured process exited successfully.
Zero rounds and one round with seed `4294967295` were also checked on all nine
configurations. Toolchain: macOS arm64, CRuby 4.0.9, Spinel `2026.10.25+1967`
(`6e7fc1355`, `-O2`, default overflow checks), Wasmtime 49.0.0, iwasm 2.4.5,
Hyperfine 1.19.0.

Whole process time, mean ± sample standard deviation in milliseconds:

| Engine / runtime | `inline_mix` | `call_mix` |
| --- | ---: | ---: |
| Old VM / CRuby | 1039.26 ± 6.84 | 1230.13 ± 7.00 |
| New VM / CRuby | 181.23 ± 3.26 | 377.69 ± 31.42 |
| Old VM / CRuby + YJIT | 493.67 ± 5.19 | 621.38 ± 3.00 |
| New VM / CRuby + YJIT | 145.85 ± 0.60 | 215.39 ± 1.60 |
| Old VM / Spinel | 341.02 ± 4.73 | 401.50 ± 0.78 |
| New VM / Spinel | 12.95 ± 0.26 | 25.71 ± 0.28 |
| iwasm (WAMR interpreter) | 5.13 ± 0.22 | 5.59 ± 0.26 |
| Wasmtime (Pulley) | 8.11 ± 0.28 | 9.32 ± 0.14 |
| Wasmtime | 6.31 ± 0.08 | 6.63 ± 0.24 |

Raw samples are in `build/benchmark/results.json`. These include startup and
loading, plus compilation for Wasmtime and MIR translation for Efflorescence;
they are not execution-loop-only measurements.

### Sample run (2026-11-03)

macOS arm64, CRuby 4.0.8, Spinel `2026.10.25+1967` (`6e7fc1355`, Apple clang
21.0.0), `-O2 --int-overflow=promote`, Wasmtime 49.0.0 (`-C cache=n`),
100,000 rounds, seed 123456789. Mean wall
time ± standard deviation over five runs (two warmup processes):

| Export | CRuby | CRuby + YJIT | Spinel | Wasmtime |
| --- | ---: | ---: | ---: | ---: |
| `inline_mix` | 682.2 ± 7.1 ms | 275.0 ± 11.2 ms | 167.1 ± 2.2 ms | 4.7 ± 0.2 ms |
| `call_mix` | 811.1 ± 6.7 ms | 357.5 ± 3.2 ms | 204.7 ± 1.4 ms | 5.3 ± 0.3 ms |

All eight commands returned `I32(261279018)`. These numbers describe this machine and
CLI workload, and should be remeasured when the runtime or compiler changes.
