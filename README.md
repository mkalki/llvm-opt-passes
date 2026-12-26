# ⚙️ llvm-opt-passes

Out-of-tree LLVM 18 optimization passes (new pass manager), built as a plugin and loaded into `opt`: strength reduction, dead code elimination and loop-invariant code
motion, tested with lit/FileCheck and differential testing and measured on benchmark kernels. It exists to show how an optimizer reads, rewrites and legally transforms SSA IR.

**Status:** the plugin builds and loads into `opt-18`; `custom-nop` and `custom-strength-red` (`mul` → `shl`, `udiv` → `lshr`, `urem` → `and`, by a power of two; `sdiv`/`srem` untouched) work, verified by `lit -v test` (29 tests pass). `custom-dce` (worklist dead code elimination) works; dead phi cycles are a documented limitation. `scripts/difftest.sh` compares baseline and `custom-strength-red,custom-dce` builds of 6 C programs (6 pass). `custom-licm` hoists loop-invariant instructions that are safe to speculate and do not read memory into the loop preheader (33 lit tests pass in total); `scripts/licm-vs-llvm.sh` finds 0 hoists that LLVM's own `licm` does not do, on 16 inputs. `custom-opt` (strength-red, licm, dce, in that order) is registered; its output verifies with `-verify-each`, running it twice equals running it once, and each pass's `PreservedAnalyses` is checked (36 lit tests pass in total). `scripts/difftest.sh` now runs `loop-simplify,custom-opt` (6 pass). `scripts/stress.sh` runs 50 fixed `llvm-stress` seeds through `custom-opt -verify-each` (50 pass), and `scripts/asan.sh` runs the lit suite under ASan+UBSan (36 pass). Alive2 was not installed. `bench/run.sh` measures 3 integer kernels (gemm, atax, stencil2d) under baseline, `custom-opt` and `clang -O2`; all checksums match, and `custom-opt` changes the cachegrind instruction count by 0, +40,000 and +14 (see `bench/results.md`). `.github/workflows/ci.yml` exists; the first GitHub Actions run (build, `lit -v test`, `scripts/difftest.sh`) is green.
**Legend:** ✅ done and verified · 🚧 planned · ⚠️ known limitation

## 📋 Table of Contents
- [Overview](#-overview)
- [Architecture](#️-architecture)
- [Tech Stack](#️-tech-stack)
- [Key Features](#-key-features)
- [System Design](#-system-design)
- [Getting Started](#-getting-started)
- [Usage](#-usage)
- [Testing](#-testing)
- [Benchmarks and Results](#-benchmarks-and-results)
- [CI](#-ci)
- [Project Structure](#-project-structure)
- [Interview Talking Points](#-interview-talking-points)
- [Limitations](#️-limitations)
- [Future Enhancements](#-future-enhancements)
- [Build Log](#️-build-log)

## 🎯 Overview
### Core Goals
- ✅ Build a plugin that loads into `opt-18` without rebuilding LLVM (verified by `lit -v test`, `custom-nop.ll`)
- ✅ Strength reduction (`mul`, `udiv`, `urem` by powers of two) (verified by `lit -v test`, `sr-e6` to `sr-e14`)
- ✅ Dead code elimination with a worklist (verified by `lit -v test`, `dce-e15` to `dce-e20`, `dce-crosscheck`, `dce-vs-llvm-dce`)
- ✅ Loop-invariant code motion with explicit safety rules (verified by `lit -v test`, `licm-e21` to `licm-e29`, `licm-e38`; `scripts/licm-vs-llvm.sh`)
- 🚧 Prove correctness with FileCheck, idempotence, verification and differential tests
- ✅ Measure the effect honestly on integer kernels modelled on PolyBench (verified by `bench/run.sh`: 3 kernels, all checksums match)

## 🏗️ Architecture
🚧 Planned design, confirmed as each pass is built. Details in [ARCHITECTURE.md](ARCHITECTURE.md).

```
C source
  │ clang-18 -O0 -Xclang -disable-O0-optnone      (IR with alloca/load/store)
  ▼
opt -passes=mem2reg                               (SSA registers and phis)
  ▼
opt -passes=loop-simplify                         (every loop gets a preheader)
  ▼
opt -load-pass-plugin=libCustomOptPass.so         (our passes)
  ▼
clang-18 out.ll                                   (LLVM backend → machine code)
```

```
opt ──loads──► libCustomOptPass.so ──registers──► custom-strength-red
                                                  custom-dce
                                                  custom-licm
                                                  custom-opt (all three, in order)
```

## 🛠️ Tech Stack
| **Category** | **Technology** | **Purpose** |
|---|---|---|
| Language | C++17 | Pass implementations |
| Framework | LLVM 18, new pass manager | IR, analyses, `opt` |
| Build | CMake, Ninja | Plugin as a shared library |
| Front end | clang-18 | C to LLVM IR |
| Testing | lit, FileCheck | Exact IR expectations, positive and negative |
| Differential testing | Shell scripts, clang, diff | Same output before and after the passes |
| Benchmarks | Own integer kernels modelled on PolyBench (gemm, atax, stencil2d) | LICM and strength-reduction effects |
| Measurement | valgrind cachegrind, `date +%s%N` (median of 5) | Deterministic dynamic instruction counts, wall time |
| CI | GitHub Actions | Build, lit, differential tests |

## ✨ Key Features
### 1. **Plugin**
- ✅ `custom-nop` proves the plugin loads in `opt-18` (verified by `lit -v test`, `custom-nop.ll`)

### 2. **Strength Reduction** (`custom-strength-red`)
- ✅ `mul x, 2^k` → `shl x, k` for k ≥ 1, scalar integers i8 to i128, constant on either side (verified by `lit -v test`, `sr-e6`, `sr-e7`, `sr-e8`, `sr-e13`, `sr-e14`)
- ✅ Not rewritten: `mul` by 0, 1, 3, -8 or a variable, vector `mul`, `fmul` (verified by `lit -v test`, `sr-e4`, `sr-e5`, `sr-e10-vector`, `sr-e10-float`)
- ✅ `nsw`/`nuw` flags are dropped on the new `shl` (verified by `lit -v test`, `sr-e9`)
- ✅ `udiv x, 2^k` → `lshr x, k` and `urem x, 2^k` → `and x, 2^k - 1`, including i8 and i128; `exact` is dropped (verified by `lit -v test`, `sr-e11-udiv-urem`)
- ✅ Not rewritten: `sdiv`/`srem` (including `sdiv -7, 2`), `udiv`/`urem` by 0, 1, 3, -8, a variable, a constant dividend, and vector operands (verified by `lit -v test`, `sr-e11-signed-untouched`, `sr-e12-udiv-not-pow2`)

### 3. **Dead Code Elimination** (`custom-dce`)
- ✅ Worklist removal of instructions that are unused and side-effect free; removing an instruction re-queues its operands (verified by `lit -v test`, `dce-e15-chain`, `dce-e15-partial`, `dce-e20-erase-order`)
- ✅ Kept: stores, volatile and atomic accesses, calls that may write or not return, terminators, `landingpad`, `llvm.dbg.*` (verified by `lit -v test`, `dce-e16`, `dce-e17`, `dce-e18`)
- ✅ Output equals LLVM's own `dce` pass on the same IR, and `custom-dce-crosscheck` prints our verdict next to `isInstructionTriviallyDead` for every instruction: 0 disagreements on the test inputs (verified by `lit -v test`, `dce-vs-llvm-dce`, `dce-crosscheck`)
- ⚠️ Dead phi cycles are NOT removed; `dce-e19-phi-cycle.ll` records this (LLVM's `dce` keeps them too, `adce` removes them)

### 4. **Loop-Invariant Code Motion** (`custom-licm`)
- ✅ Hoisting into the preheader, innermost loop first, in dependency order; skips loops without a preheader; each move is printed to stderr (verified by `lit -v test`, `licm-e21`, `licm-e23`, `licm-e24`, `licm-e28`)
- ✅ Moved only if not a PHI or terminator, no memory read, no side effects, and `isSafeToSpeculativelyExecute`. Kept in the loop: division by a value that may be zero or by -1 in a loop that may run zero times, loads (also when a store may overwrite them), opaque and non-speculatable calls, anything using the induction variable (verified by `lit -v test`, `licm-e22`, `licm-e25`, `licm-e26`, `licm-e27`, `licm-e29`)
- ✅ Returns `PreservedAnalyses::all()` if nothing moved, otherwise preserves CFG analyses only: DominatorTree and LoopInfo stay cached (verified by `lit -v test`, `licm-e38-preserved`)
- ✅ Output verifies and a second run changes nothing (verified by `lit -v test`, every `licm-e2*` file)
- ✅ No hoist that LLVM's `licm` refuses: 0 on 16 loop-simplified inputs (verified by `scripts/licm-vs-llvm.sh`)
- ⚠️ More conservative than LLVM: `sdiv %a, %d` in the loop header stays, LLVM hoists it (`licm-e22-zero-trip.ll`, `@div_in_header`)

### 5. **Combined Pipeline** (`custom-opt`)
- ✅ Strength reduction, then LICM, then DCE, registered as `custom-opt` (verified by `lit -v test`, `opt-e41-pipeline.ll` checks the order with `-debug-pass-manager`)
- ✅ `-verify-each` passes on every `custom-opt` run in the tests, `custom-opt` twice equals once (verified by `lit -v test`, `opt-e41-pipeline`)
- ✅ Each pass and `custom-opt` return `all()` when nothing changed and preserve CFG analyses otherwise (verified by `lit -v test`, `opt-e38-preserved-each`, `opt-e31-nothing-to-do`)

### 6. **Correctness Checks**
- ✅ lit/FileCheck tests for strength reduction of `mul`, `udiv` and `urem`, including negative tests (verified by `lit -v test`)
- ✅ Differential tests: 6 C programs, baseline vs `custom-strength-red,custom-dce`, same stdout and exit code (verified by `scripts/difftest.sh`: 6 passed, 0 failed). The harness was also seen failing on a deliberately corrupted optimizer, an unknown pass name and a missing plugin
- 🚧 Idempotence and IR verification tests for every pass
- ✅ 50 fixed `llvm-stress` seeds through `custom-opt -verify-each`: no crash, output verifies, second run changes nothing (verified by `scripts/stress.sh`: 50 passed, 0 failed). ⚠️ The generated IR contains no `mul`/`udiv`/`urem` by a constant power of two, so `custom-strength-red` changes none of the 50 inputs; only LICM and DCE are exercised
- ✅ lit suite under ASan+UBSan, sanitizer runtime preloaded into `opt-18` (verified by `scripts/asan.sh`: 36 passed). A planted use-after-erase and a planted signed overflow were both reported
- ⚠️ Strength-reduction rewrites not proven with Alive2: `alive-tv` needs an LLVM built with RTTI and exceptions, which apt LLVM 18 is not

### 7. **Benchmarks**
- ✅ Static IR instruction count, cachegrind instruction count and median of 5 wall times for baseline, `custom-opt` and `clang -O2`, with a checksum check (verified by `bench/run.sh`: all checksums match)

## 🔧 System Design
### Strength reduction: collect first, then rewrite
```
for each instruction I in F:                 (phase 1: no IR changes)
  I is "mul", "udiv" or "urem"?  type is scalar integer?  ── no ──► skip (sdiv, srem end here)
  operand 1 is ConstantInt 2^k, k >= 1?  ── yes ─► remember (I, x = operand 0, k)
  I is "mul" and operand 0 is ConstantInt 2^k, k >= 1?  ── yes ─► remember (I, x = operand 1, k)
for each remembered (I, x, k):               (phase 2, x re-read from I now)
  mul  ► new = IRBuilder(before I).CreateShl(x, k)
  udiv ► new = IRBuilder(before I).CreateLShr(x, k)
  urem ► new = IRBuilder(before I).CreateAnd(x, 2^k - 1)
  I.replaceAllUsesWith(new);  I.eraseFromParent()
nothing remembered? ► PreservedAnalyses::all()  else ► preserve CFG analyses only
```
Real run (`opt-18 -load-pass-plugin=build/lib/libCustomOptPass.so -passes=custom-strength-red -S chain.ll`):
```
before                              after
%a = mul i32 %x, 2                  %a = shl i32 %x, 1
%b = mul i32 %a, 4                  %b = shl i32 %a, 2
ret i32 %b                          ret i32 %b
```

### LICM: find the movable set, then move it
```
for each loop L, innermost first:
  no preheader? ──► skip, print "skipped, no preheader"
  repeat until nothing is added:                      (phase 1: no IR changes)
    for each I in L (inner-loop blocks included):
      PHI or terminator? reads memory? side effects? not speculatable? ── yes ──► stays
      every operand a constant/argument, defined outside L, or already in set? ── yes ──► add I to set
  for each I in set, in the order added:               (phase 2)
    I.moveBefore(preheader terminator)
nothing moved? ► PreservedAnalyses::all()  else ► preserve CFG analyses only
```
Real run (`opt-18 -load-pass-plugin=build/lib/libCustomOptPass.so -passes='custom-licm,verify' -S test/licm-e22-zero-trip.ll`), `@zero_trip_while`:
```
before (body of a while loop)       after
                                    entry:  %ok    = add i32 %a, 1
                                            %bycst = sdiv i32 %a, 8
body:  %ok    = add i32 %a, 1       body:   %q     = sdiv i32 %a, %d   (stays: %d may be 0)
       %q     = sdiv i32 %a, %d             %neg   = sdiv i32 %a, -1   (stays: INT_MIN / -1)
       %neg   = sdiv i32 %a, -1
       %bycst = sdiv i32 %a, 8
```

🚧 Still to come:

| Flow | Status |
|---|---|
| DCE worklist: pop, check dead, queue operands, erase | ✅ `lib/SimpleDCE.cpp` |
| LICM decision tree: invariant? speculatable? reads memory? | ✅ `lib/SimpleLICM.cpp` |
| Pass order in `custom-opt` | ✅ `lib/Plugin.cpp` |

## 🚀 Getting Started
### Prerequisites
- LLVM 18 dev packages, clang-18, cmake, ninja, `lit`, FileCheck-18, valgrind. On Ubuntu 24.04 (or WSL2):
```
sudo apt install llvm-18 llvm-18-dev llvm-18-tools clang-18 cmake ninja-build valgrind python3-pip
pip install lit   # on Ubuntu 24.04 system Python: pip install --break-system-packages lit, or use pipx
```

### Clone the Repository
```
git clone https://github.com/mkalki/llvm-opt-passes.git
cd llvm-opt-passes
```

### Build and Test
✅ Run on Linux or WSL2 Ubuntu 24.04. Verified by `lit -v test` (36 tests pass).
```
cmake -G Ninja -S . -B build -DLLVM_DIR=$(llvm-config-18 --cmakedir)
ninja -C build
lit -v test
```
`lit` uses `opt-18`, `FileCheck-18` and `build/lib/libCustomOptPass.so` by default. Override with `lit test --param opt=... --param filecheck=... --param plugin=...`.

## 📚 Usage
```
clang-18 -O0 -Xclang -disable-O0-optnone -S -emit-llvm in.c -o in.ll
opt-18 -passes=mem2reg,loop-simplify in.ll -S -o in_ssa.ll
opt-18 -load-pass-plugin=build/lib/libCustomOptPass.so -passes='custom-opt' in_ssa.ll -S -o out.ll
```
🚧 Examples with real before and after IR are added as the passes are built.

## 🧪 Testing
✅ `lit -v test` runs one file per edge case. Every strength-reduction and LICM test also runs `verify` on the output; every `licm-e2*` test also checks that a second run changes nothing.

| Test file | Checks | Kind |
|---|---|---|
| `custom-nop.ll` | plugin loads, names printed, IR unchanged, unknown pass name is an error | positive, negative |
| `sr-e4-mul-one.ll` | `mul x, 1` untouched, no `shl x, 0` | negative |
| `sr-e5-not-pow2.ll` | `mul` by 0, 3, -8, a variable: untouched | negative |
| `sr-e6-const-left.ll` | `mul 16, x` → `shl x, 4` | positive |
| `sr-e7-widths.ll` | i8, i16, i32, i64, i128 rewritten; i1 untouched | positive, negative |
| `sr-e8-int-min.ll` | `mul i32 x, 0x80000000` → `shl x, 31` | positive |
| `sr-e9-flags.ll` | `nsw`/`nuw` dropped | positive |
| `sr-e10-vector.ll`, `sr-e10-float.ll` | vector `mul` and `fmul` untouched | negative |
| `sr-e13-multi-chain.ll` | several muls, a chain, two blocks: all rewritten | positive |
| `sr-e14-unused.ll` | unused `mul` rewritten, IR still valid | positive |
| `sr-e11-udiv-urem.ll` | `udiv` → `lshr`, `urem` → `and` (i8, i32, 2^31, i128, `exact`, a chain) | positive |
| `sr-e11-signed-untouched.ll` | `sdiv -7, 2`, `sdiv`, `srem`, `sdiv exact` untouched | negative |
| `sr-e12-udiv-not-pow2.ll` | `udiv`/`urem` by 0, 1, 3, -8, a variable, a constant dividend, a vector: untouched | negative |
| `dce-e15-chain.ll`, `dce-e15-partial.ll` | dead chains and diamonds removed; live parts, other blocks, nothing-dead case | positive, negative |
| `dce-e16-side-effects.ll` | store, volatile/atomic, opaque calls, fence kept; plain load, pure call, unordered atomic removed | positive, negative |
| `dce-e17-terminators.ll` | terminators and `landingpad` kept | negative |
| `dce-e18-debug-intrinsics.ll` | `llvm.dbg.*` kept; values only named by debug metadata are removed | positive, negative |
| `dce-e19-phi-cycle.ll` | dead phi cycle stays (current behaviour); `dce` also keeps it, `adce` removes it | limitation |
| `dce-e20-erase-order.ll` | repeated operand, long chain, user before definition in block order; second run changes nothing | positive |
| `dce-crosscheck.ll` | our verdict vs `isInstructionTriviallyDead`, per instruction | cross-check |
| `dce-vs-llvm-dce.ll` | `custom-dce` output identical to `-passes=dce` | cross-check |
| `licm-e21-no-preheader.ll` | two outside predecessors, guarded loop: skipped, nothing moved; inner loop without preheader skipped, outer loop still hoists | negative, positive |
| `licm-e22-zero-trip.ll` | while loop: `sdiv`/`srem`/`udiv`/`urem` by `%d` and `sdiv` by -1 stay, `sdiv` by 8 moves; `sdiv` by `%d` in the header stays | positive, negative |
| `licm-e23-invariant-ops.ll` | invariant `add`/`mul`/`shl`/`icmp`/GEP moved; divisor that may be zero, load, opaque call, their users stay | positive, negative |
| `licm-e24-chain.ll` | chain `t1 = a+b; t2 = t1*c` moved in dependency order, also across blocks; chain broken by a load | positive, negative |
| `licm-e25-induction-var.ll` | the loop PHI and everything computed from it stay; a PHI of invariants stays | negative |
| `licm-e26-loads.ll` | load with a store that may (or does) overwrite it stays; dereferenceable load with a store to it stays; load from a never-written constant stays | negative |
| `licm-e27-calls.ll` | opaque call and `memory(none)` non-speculatable call stay; `llvm.smax` moves | positive, negative |
| `licm-e28-nested.ll` | inner preheader first, then outer; inner-only invariant stays in the inner preheader; three-deep nest; sibling loops | positive, negative |
| `licm-e29-multi-exit.ll` | loop with a `break`: `mul` moves, `udiv` by `%d` after the break stays | positive, negative |
| `licm-e38-preserved.ll` | changing run: only ScalarEvolution invalidated, DominatorTree/LoopInfo kept; nothing moved (with or without a loop): nothing invalidated | positive |
| `opt-e38-preserved-each.ll` | same check for `custom-strength-red`, `custom-licm`, `custom-dce` and `custom-opt`, on a function each pass changes and two it does not | positive, negative |
| `opt-e31-nothing-to-do.ll` | `custom-opt` on a no-loop function and a loop with nothing to do: IR identical, nothing invalidated, twice equals once | negative |
| `opt-e41-pipeline.ll` | `custom-opt` with `-verify-each`: pass order, an unused `urem` that ends up deleted, nested-loop hoist to the outer preheader, dead chain removed, load kept; twice equals once, also across a fresh `opt` process | positive, idempotence |

Negative tests use `FileCheck --implicit-check-not`, so the forbidden text may not appear anywhere in the output.

### Differential tests
✅ `scripts/difftest.sh` (verified: 6 passed, 0 failed). For each `test/difftest/*.c`: `clang -O0 -disable-O0-optnone` → `mem2reg,loop-simplify` → either straight to the backend (baseline) or through `-verify-each -passes=loop-simplify,custom-opt,verify` first (custom; default `PIPELINE=loop-simplify,custom-opt`). Both binaries run; stdout and exit code must match. Override with `PIPELINE=...`, `PLUGIN=...`, `OPT=...`, `CLANG=...`, `WORK=...`.

| Program | Exercises |
|---|---|
| `arith_pow2.c` | 32-bit `*`, `/`, `%` by powers of two (including 2^31); signed `/ 8` and `% 8` on negative values (not rewritten) |
| `loops.c` | `for`, `while`, `do/while`; Collatz; a loop-invariant `k * 8u` |
| `nested.c` | 2-deep and 3-deep loops with index arithmetic |
| `arrays.c` | fill, prefix sum, reverse, histogram, bubble sort |
| `dead_code.c` | dead chains, a partly dead function, dead values inside a loop |
| `widths.c` | `uint64_t` ops (i64) and 16-bit values computed in 32 bits |

Programs use unsigned arithmetic for anything that can wrap and are built with `-Wall -Wextra -Werror` (E33). They also ran clean under `-fsanitize=undefined,address` (run by hand, not part of the script).
✅ Also run with `custom-licm` in the pipeline: `PIPELINE=custom-licm` and `PIPELINE=custom-strength-red,custom-licm,custom-dce`, 6 passed, 0 failed each (verified by `scripts/difftest.sh`). ⚠️ The "IR changed" note on each line is always printed: `cmp` also sees the `; ModuleID` line, which always differs. Not fixed yet.

### Cross-check against LLVM's `licm` (E40)
✅ `scripts/licm-vs-llvm.sh` (verified: 47 hoists by `custom-licm`, 0 not done by LLVM's `licm`). Each `test/licm-*.ll` and each `test/difftest/*.c` (after `mem2reg`) is loop-simplified once; `-passes=licm` runs on it, then `custom-licm` runs on LLVM's output. Anything still hoisted there is a hoist LLVM did not do. With the speculation check deliberately removed, the script reports 12 such hoists and exits 1. Instructions that LLVM's `licm` deletes as dead or sinks are not compared.
### Robustness runs (E42, E43)
✅ `scripts/stress.sh` (verified: 50 passed, 0 failed). For each fixed seed: `llvm-stress-18 --seed=N --size=200`, check the input verifies, `custom-opt -verify-each`, `-passes=verify` on the output, a second `custom-opt` in a fresh `opt`, and `diff -I '^; ModuleID'` of the two outputs. A failing seed is reported, never skipped; with `PIPELINE=no-such-pass` the script reports both seeds as FAIL and exits 1. Override with `SEEDS=...`, `SIZE=...`, `PIPELINE=...`, `PLUGIN=...`, `WORK=...`.

✅ `scripts/asan.sh` (verified: 36 passed). Setup that worked on Ubuntu 24.04 / apt LLVM 18.1.3:
```
# plugin only, built with clang++-18 into build/asan:
-fsanitize=address,undefined -fno-sanitize=vptr -fno-sanitize-recover=undefined -fno-omit-frame-pointer -g
# opt-18 itself is not instrumented, so lit runs it through a wrapper (lit --param opt=build/asan/opt-asan.sh):
LD_PRELOAD="<clang resource dir>/lib/linux/libclang_rt.asan-x86_64.so <same dir>/libclang_rt.ubsan_standalone-x86_64.so"
ASAN_OPTIONS=detect_leaks=0:abort_on_error=0:exitcode=23   UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1
```
Without the preload the plugin does not load (`undefined symbol: __asan_option_detect_stack_use_after_return`). `-fno-sanitize=vptr` because the plugin has no RTTI; `detect_leaks=0` because the uninstrumented `opt` does not free everything at exit.

✅ `custom-opt` run twice equals once (verified by `lit -v test`, `opt-e41-pipeline.ll`). 🚧 Planned: the same check as its own test for `custom-strength-red` alone (`custom-dce` and `custom-licm` are checked in `dce-e20` and `licm-e2*`).

## 📈 Benchmarks and Results
Copied from `bench/results.md` (one run of `bash bench/run.sh`, 2026-12-26).

- **Machine:** 11th Gen Intel Core i5-11300H @ 3.10GHz (8 logical CPUs), 3805 MB, WSL2 (Linux 6.18.33.2-microsoft-standard-WSL2)
- **Toolchain:** Ubuntu LLVM 18.1.3, clang 18.1.3, valgrind 3.22.0
- **Pipelines:** baseline = `clang -O0 -Xclang -disable-O0-optnone` + `mem2reg,loop-simplify`; custom = baseline + `custom-opt -verify-each`; o2 = `clang -O2`. All three go through `llc-18 -O2 --relocation-model=pic`.
- **Kernels:** `bench/kernels/` gemm (200×200), atax (1500×1500), stencil2d (400×400, 20 steps), unsigned 32-bit.

| kernel | pipeline | static IR instrs | cachegrind instrs (I refs) | median time of 5 (ms) | checksum |
| :--- | :--- | ---: | ---: | ---: | ---: |
| atax | baseline | 115 | 45206867 | 20.2 | 6932344195051487744 |
| atax | custom | 115 | 45206867 | 18.7 | 6932344195051487744 |
| atax | o2 | 205 | 17082818 | 14.9 | 6932344195051487744 |
| gemm | baseline | 121 | 57502475 | 13.9 | 17464937708718220288 |
| gemm | custom | 121 | 57542475 | 20.1 | 17464937708718220288 |
| gemm | o2 | 130 | 24124655 | 10.6 | 17464937708718220288 |
| stencil2d | baseline | 175 | 79377473 | 14.8 | 5844146723780398550 |
| stencil2d | custom | 175 | 79377487 | 15.7 | 5844146723780398550 |
| stencil2d | o2 | 353 | 23266996 | 13.5 | 5844146723780398550 |

What the table shows: the checksums match for every kernel. `custom-opt` changes the IR (LICM hoists address computations, strength reduction rewrites `udiv`/`urem`/`mul` by 2^k) but not the static count, and after `llc -O2` the cachegrind count is equal (atax) or higher (gemm +40,000, stencil2d +14). `clang -O2` runs 2.4 (gemm) to 3.4 (stencil2d) times fewer instructions than baseline. The wall times are 10 to 20 ms runs on WSL2 and do not follow the instruction counts. ⚠️ Why gemm runs 40,000 more instructions has not been investigated.

## 🔄 CI
✅ `.github/workflows/ci.yml` (verified by GitHub Actions run 51963986990 on commit `961d15d`: green). On every push and pull request it runs on `ubuntu-24.04`: apt install, `lit` in a venv, build, `lit -v test`, `scripts/difftest.sh`. A step finds `FileCheck-18` (on `PATH`, else `/usr/lib/llvm-18/bin/FileCheck`, else the job fails) and passes it with `--param filecheck=`. The same steps were replayed by hand in a fresh clone under WSL2: 36 lit tests and 6 difftest programs pass. No timing benchmarks and no `perf` in CI. The ASan/UBSan job is not in CI.

## 📁 Project Structure
✅ Exists now: `CMakeLists.txt`, `lib/Plugin.cpp`, `lib/Passes.h`, `lib/NopPass.cpp`, `lib/StrengthReduction.cpp`, `lib/SimpleDCE.cpp`, `lib/SimpleLICM.cpp`, `test/lit.cfg.py`, `test/*.ll`, `test/difftest/*.c`, `scripts/difftest.sh`, `scripts/licm-vs-llvm.sh`, `scripts/stress.sh`, `scripts/asan.sh`, `bench/kernels/*.c`, `bench/run.sh`, `bench/count_ir.py`, `bench/results.md`, `.github/workflows/ci.yml`, `DESIGN.md`, `LEARNING_LOG.md`.
🚧 Planned: the rest of the layout below.
```
llvm-opt-passes/
├── CMakeLists.txt
├── lib/ (Plugin.cpp, Passes.h, NopPass.cpp, StrengthReduction.cpp, SimpleDCE.cpp, SimpleLICM.cpp)
├── test/ (lit.cfg.py, *.ll, difftest/)
├── bench/ (kernels/, run.sh, count_ir.py, results.md)
├── scripts/ (difftest.sh, licm-vs-llvm.sh, stress.sh, asan.sh)
└── .github/workflows/ci.yml
```

## 🎯 Interview Talking Points
### 1. **Why run `mem2reg` first?**
`clang -O0` keeps locals in `alloca` slots. `mem2reg` promotes them to SSA values and phis, so def-use chains are visible without alias analysis.

### 2. **Why is `sdiv x, 2` not rewritten to `ashr x, 1`?**
Signed division rounds toward zero (-7 / 2 = -3) but an arithmetic shift rounds toward negative infinity (-7 >> 1 = -4). ✅ `sr-e11-signed-untouched.ll` checks that `sdiv i32 -7, 2` stays (verified by `lit -v test`).

### 3. **Why does LICM never hoist loads or divisions?**
A load can change if a store in the loop writes the same address, which needs alias analysis. A division can trap, and the preheader runs even if the loop body never would. A division by a constant other than 0 and -1 is safe and does move.
✅ `licm-e26-loads.ll` keeps loads, including one that `isSafeToSpeculativelyExecute` alone would allow; `licm-e22-zero-trip.ll` keeps `sdiv`/`srem`/`udiv`/`urem` by `%d` (verified by `lit -v test`).

## ⚠️ Limitations
- ⚠️ Function passes only; no alias analysis, so loads are never hoisted
- ⚠️ Simple DCE does not remove dead phi cycles
- ⚠️ Integer, scalar, constant power-of-two cases only for strength reduction
- ⚠️ LLVM 18 and x86-64 only
- ⚠️ Gains over `clang -O2` are not expected; the project is about correctness and understanding

## 🚀 Future Enhancements
| **ID** | **Scope** |
|---|---|
| S1 | Hoist loads using alias analysis |
| S2 | Aggressive DCE (mark and sweep) to remove dead phi cycles |
| S3 | `sdiv` by a power of two with the correction for negative values |
| S4 | Port LICM to the `LoopPassManager` |
| S5 | More PolyBench kernels |

## 🗒️ Build Log
| **Step** | **What was added** | **Verified by** |
|---|---|---|
| 0 | Documents and plan only | n/a |
| 1 | CMake plugin build, `custom-nop`, lit config, one lit test | `lit -v test` |
| 2 | `custom-strength-red` for `mul` by 2^k → `shl`, 10 edge-case test files | `lit -v test` (11 passed) |
| 3 | `udiv` by 2^k → `lshr`, `urem` by 2^k → `and`; `sdiv`/`srem` untouched; 3 test files (E11, E12) | `lit -v test` (14 passed) |
| 4 | `custom-dce` worklist pass, `custom-dce-crosscheck` (compares with `isInstructionTriviallyDead`), 9 test files (E15 to E20) | `lit -v test` (23 passed) |
| 5 | `scripts/difftest.sh` and 6 C programs in `test/difftest/`; baseline vs `custom-strength-red,custom-dce` | `scripts/difftest.sh` (6 passed) |
| 6 | `custom-licm` analysis only (LoopInfo, DominatorTree, preheader check, fixed-point set, prints to stderr); 6 test files (E21, E23, E24, E25, E28) | `lit -v test` (29 passed) |
| 7 | `custom-licm` hoists into the preheader (`moveBefore`), preserves CFG analyses when it changes; 4 new test files (E22, E26, E27, E29), `licm-analysis-only.ll` → `licm-e38-preserved.ll`; `scripts/licm-vs-llvm.sh` (E40) | `lit -v test` (33 passed), `scripts/licm-vs-llvm.sh` (0 extra hoists) |
| 8 | `custom-opt` = strength-red, licm, dce; 3 test files (E31, E38 for every pass, E39, E41); `scripts/difftest.sh` default is now `loop-simplify,custom-opt` with `-verify-each` | `lit -v test` (36 passed), `scripts/difftest.sh` (6 passed) |
| 8b | `scripts/stress.sh` (50 fixed `llvm-stress` seeds, E42) and `scripts/asan.sh` (lit under ASan+UBSan, E43); Alive2 not installable | `scripts/stress.sh` (50 passed), `scripts/asan.sh` (36 passed) |
| 9 | `bench/kernels/` (gemm, atax, stencil2d), `bench/count_ir.py`, `bench/run.sh` (3 pipelines, static count, cachegrind, median of 5, checksum check), `bench/results.md` | `bench/run.sh` (exit 0, all checksums match) |
| 10 | `.github/workflows/ci.yml` (build, `lit -v test`, `scripts/difftest.sh`; FileCheck lookup step) | steps replayed in a fresh clone: `lit` 36 passed, `scripts/difftest.sh` 6 passed; GitHub Actions run 51963986990 green |
