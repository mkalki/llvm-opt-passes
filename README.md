# llvm-opt-passes

An out-of-tree LLVM 18 plugin (C++17, new pass manager) with three integer optimization passes, strength reduction, dead code elimination and loop-invariant code motion, that loads into `opt-18` without rebuilding LLVM and is checked by FileCheck tests, differential tests, `llvm-stress` and ASan/UBSan.

**Description.** The project exists to show how an optimizer reads, rewrites and legally transforms SSA IR. Every transformation has a positive test and, where an unsafe case exists, a negative test. The passes are not meant to beat `clang -O2`, and the measurements below show that they do not.

**Quick start** (Ubuntu 24.04 with the packages in [Prerequisites](#prerequisites--environment)):

```bash
cmake -G Ninja -S . -B build -DLLVM_DIR=$(llvm-config-18 --cmakedir) && ninja -C build
lit -v test
opt-18 -load-pass-plugin=build/lib/libCustomOptPass.so -passes='custom-opt' in_ssa.ll -S -o out.ll   # in_ssa.ll: see Usage
```

**Status (checked 2026-12-26 against the code in this repo):**

| Feature | State | Proof |
|---|---|---|
| Plugin loads into `opt-18` (`custom-nop`) | ✅ | `lit -v test`: 39 passed |
| CMake refuses a missing or wrong `LLVM_DIR` and a non-18 LLVM | ✅ | `scripts/cmake-checks.sh`: 4 passed, 0 failed |
| `custom-strength-red` (`mul`, `udiv`, `urem` by 2^k) | ✅ | `lit -v test`: 39 passed |
| `custom-dce` (worklist) | ✅ | `lit -v test`: 39 passed |
| `custom-licm` (hoist into preheader) | ✅ | `lit -v test`: 39 passed; `scripts/licm-vs-llvm.sh`: 47 hoists, 0 not done by LLVM |
| `custom-opt` (strength-red, licm, dce) | ✅ | `lit -v test`; `scripts/difftest.sh`: 6 passed |
| Differential tests (6 C programs) | ✅ | `scripts/difftest.sh`: 6 passed, 0 failed |
| `llvm-stress` robustness (50 fixed seeds) | ✅ | `scripts/stress.sh`: 50 passed, 0 failed |
| Lit suite under ASan + UBSan | ✅ | `scripts/asan.sh`: 39 passed |
| Benchmarks (3 kernels) | ✅ | `bench/run.sh`, `bench/results.md`: all checksums match |
| CI (build, lit, difftest) | ✅ | GitHub Actions [run 51980277636](https://github.com/mkalki/llvm-opt-passes/actions/runs/51980277636) on commit `3db3854`: success, 39 lit tests passed, 6 difftest programs passed |
| Alive2 proof of the rewrites | ⚠️ not attempted | needs Alive2 built against an LLVM with RTTI and exceptions; apt LLVM 18.1.3 has `set(LLVM_ENABLE_EH OFF)` |
| Sanitizer job in CI | 🚧 planned | sanitizers are a local check |

**Legend:** ✅ done and verified · 🚧 planned · ⚠️ known limitation

## Architecture & Design

The passes are compiled into one shared library. `opt` loads it at run time and the plugin resolves LLVM symbols against the running `opt`, so it works only with an `opt` of the same major version (18).

```text
C source
  | clang-18 -O0 -Xclang -disable-O0-optnone      (IR with alloca/load/store)
  v
opt-18 -passes=mem2reg                             (SSA values and phis)
  v
opt-18 -passes=loop-simplify                       (every loop gets a preheader)
  v
opt-18 -load-pass-plugin=libCustomOptPass.so       (our passes)
  v
backend: scripts/difftest.sh  clang-18 out.ll -o bin
         bench/run.sh         llc-18 -O2 --relocation-model=pic, then clang-18 to link
                              (clang on a .ll generates code at -O0; DESIGN.md Step 9)

opt ---loads---> libCustomOptPass.so ---registers---> custom-nop
                                                      custom-strength-red
                                                      custom-dce  (+ custom-dce-crosscheck)
                                                      custom-licm
                                                      custom-opt  = strength-red, licm, dce
```

* **Core Data Structures:** each pass collects first and mutates second, so no basic block is changed while it is iterated. Strength reduction keeps a `SmallVector` of candidates (instruction, opcode, index of the variable operand). DCE uses a `SmallSetVector` worklist. LICM keeps a per-loop set of instructions that may move, found by a fixed point.
* **Concurrency / Synchronization:** none. These are function passes run by `opt`'s pass manager on one thread.
* **Key Invariants:**
  * Every output passes `opt -passes=verify`; the combined pipeline runs with `-verify-each`.
  * A pass returns `PreservedAnalyses::all()` when it changed nothing, otherwise `preserveSet<CFGAnalyses>()`. No pass changes the CFG.
  * `custom-opt` run twice gives the same IR as run once.
  * LICM moves an instruction only if it is not a PHI or terminator, reads no memory, has no side effects, `isSafeToSpeculativelyExecute` is true, and every operand is a constant, an argument, defined outside the loop, or already moved. Loops without a preheader are skipped.
* **Trade-offs & Limitations:**
  * ⚠️ `sdiv`/`srem` by a power of two are not rewritten: a shift rounds toward negative infinity, `sdiv` toward zero (`-7 / 2 = -3`, `-7 >> 1 = -4`). `sr-e11-signed-untouched.ll` records this.
  * ⚠️ `custom-dce` does not remove dead phi cycles (needs mark and sweep). `dce-e19-phi-cycle.ll` records this. LLVM's `dce` keeps them too, `adce` removes them.
  * ⚠️ `custom-dce` does not salvage debug info: a removed value named by `llvm.dbg.value` becomes `undef` (`dce-e18-debug-intrinsics.ll`).
  * ⚠️ No alias analysis, so loads are never hoisted, not even from a location nothing writes.
  * ⚠️ LICM is more conservative than LLVM's: `sdiv %a, %d` in a loop header stays, LLVM hoists it (`licm-e22-zero-trip.ll`, `@div_in_header`).
  * ⚠️ Strength reduction is integer, scalar, constant power of two only. `x*1`, `udiv x, 1`, `urem x, 1` and `i1` are left alone. Vectors and floating point are skipped.
  * ⚠️ The passes only run when named in `-passes=`; they are not added to `-O2`.
  * ⚠️ LLVM 18 and x86-64 only. Built and tested on Ubuntu 24.04 under WSL2.
  * ⚠️ Hoisted instructions keep their debug locations (no `updateLocationAfterHoist`).
  * Design decisions and the alternatives rejected are in [DESIGN.md](DESIGN.md); the plan is in [ARCHITECTURE.md](ARCHITECTURE.md).

How `custom-strength-red` rewrites (real run, `-passes=custom-strength-red` on a chain):

```text
before                         after
%a = mul i32 %x, 2             %a = shl i32 %x, 1
%b = mul i32 %a, 4             %b = shl i32 %a, 2
ret i32 %b                     ret i32 %b
```

## Prerequisites & Environment

Versions below are the ones the results in this file were produced with.

* **OS:** Ubuntu 24.04 under WSL2, kernel `6.18.33.2-microsoft-standard-WSL2`
* **Compiler:** clang/LLVM 18.1.3 (Ubuntu packages)
* **Build System:** CMake 3.16 or newer (the minimum in `CMakeLists.txt`) and Ninja
* **Dependencies:** `llvm-18`, `llvm-18-dev`, `llvm-18-tools`, `clang-18`, `lit`, `FileCheck-18`, `valgrind` (benchmarks only)
* **Hardware used for results:** 11th Gen Intel Core i5-11300H @ 3.10GHz, 8 logical CPUs, 3805 MB RAM

```bash
sudo apt install llvm-18 llvm-18-dev llvm-18-tools clang-18 cmake ninja-build valgrind python3-pip
pip install lit   # Ubuntu 24.04 system Python: use --break-system-packages, a venv, or pipx
```

## Build & Installation

```bash
git clone https://github.com/mkalki/llvm-opt-passes.git
cd llvm-opt-passes
cmake -G Ninja -S . -B build -DLLVM_DIR=$(llvm-config-18 --cmakedir)
ninja -C build        # output: build/lib/libCustomOptPass.so
```

CMake stops with an error if `LLVM_DIR` is not set, if it is not a directory containing `LLVMConfig.cmake`, or if the LLVM major version is not 18 (`scripts/cmake-checks.sh`). A stale `LLVM_DIR` in an old `CMakeCache.txt` needs a fresh build directory. CMake adds `-fno-rtti` only when LLVM itself was built without RTTI. apt LLVM 18.1.3 on Ubuntu 24.04 has RTTI on and exceptions off (`llvm-config-18 --has-rtti` prints `YES`), so the flag is not added there.

## Usage

```bash
clang-18 -O0 -Xclang -disable-O0-optnone -S -emit-llvm in.c -o in.ll
opt-18 -passes=mem2reg,loop-simplify in.ll -S -o in_ssa.ll
opt-18 -load-pass-plugin=build/lib/libCustomOptPass.so -passes='custom-opt' in_ssa.ll -S -o out.ll
```

Pass names: `custom-nop`, `custom-strength-red`, `custom-dce`, `custom-dce-crosscheck` (read-only, prints our verdict beside LLVM's `isInstructionTriviallyDead`), `custom-licm` (prints each move to stderr), `custom-opt`. Add `-verify-each` to check the IR after every pass.

## Verification & Testing

```bash
lit -v test                  # 39 lit/FileCheck tests
scripts/cmake-checks.sh      # CMake configure checks (E1, E2 decision), in temp directories
scripts/difftest.sh          # 6 C programs: baseline vs optimized, same stdout and exit code
scripts/licm-vs-llvm.sh      # our hoists vs LLVM's own licm
scripts/stress.sh            # 50 fixed llvm-stress seeds through custom-opt -verify-each
scripts/asan.sh              # lit suite with the plugin built with ASan + UBSan
bash bench/run.sh            # benchmarks, rewrites bench/results.md
```

Results of the last run of these commands (2026-12-26, Ubuntu 24.04 / WSL2, `build/` configured from scratch):

| Command | Result |
|---|---|
| `lit -v test` | `Passed: 39 (100.00%)` |
| `scripts/cmake-checks.sh` | `cmake-checks: 4 passed, 0 failed` |
| `scripts/difftest.sh` | `difftest: 6 passed, 0 failed (pipeline: loop-simplify,custom-opt)` |
| `scripts/licm-vs-llvm.sh` | `total: ours 47 hoists, 0 not done by LLVM's licm` |
| `scripts/stress.sh` | `stress: 50 passed, 0 failed (pipeline: custom-opt, size: 200)` |
| `scripts/asan.sh` | `Passed: 39 (100.00%)` |
| CI, [run 51980277636](https://github.com/mkalki/llvm-opt-passes/actions/runs/51980277636) on `3db3854` (log lines) | `FileCheck: /usr/bin/FileCheck-18`, `Total Discovered Tests: 39`, `Passed: 39 (100.00%)`, `difftest: 6 passed, 0 failed (pipeline: loop-simplify,custom-opt)` |

* **Unit Tests:** one lit file per edge case. Every strength-reduction and LICM test also runs `verify` on its output. Negative tests use `FileCheck --implicit-check-not`, so the forbidden text may not appear anywhere in the output. Every `licm-e2*` test also checks that a second run changes nothing.
* **Differential tests:** `test/difftest/*.c` (`arith_pow2`, `arrays`, `dead_code`, `loops`, `nested`, `widths`) go through `clang -O0`, `mem2reg`, `loop-simplify`, then either straight to the backend or through `loop-simplify,custom-opt` first. Programs use unsigned arithmetic for anything that can wrap and are built with `-Wall -Wextra -Werror`. Override with `PIPELINE=...`, `PLUGIN=...`, `OPT=...`, `CLANG=...`, `WORK=...`.
* **Sanitizers & Tools:** only the plugin is instrumented. The ASan and UBSan runtimes are preloaded into the uninstrumented `opt-18` by a wrapper script. A planted use-after-erase and a planted signed overflow were both reported (DESIGN.md, Step 8b). `scripts/asan.sh` builds with `-fno-sanitize=vptr`; the reason for that flag is not established (the suite also passed 39 of 39 without it, DESIGN.md Step 11). TSan and Valgrind were not run on the passes; Valgrind is used only for cachegrind in the benchmarks. Alive2 was not attempted: its README (read 2026-12-26 at `raw.githubusercontent.com/AliveToolkit/alive2/master/README.md`) says "Alive2's `opt` and `clang` translation validation requires a build of LLVM with RTTI and exceptions turned on", and apt LLVM 18.1.3 has `set(LLVM_ENABLE_EH OFF)` in `LLVMConfig.cmake`. Building Alive2 was not tried.
* **What these tests do not prove:** that the rewrites are correct for all inputs (no formal proof); that the `custom-opt` output is optimal; that the passes are safe on code with debug info, EH beyond `landingpad` handling in the tests, or on non-x86 targets.

### Edge-case coverage (EDGE_CASES.md)

"Test" means a lit file under `test/` unless a script is named. "Not covered" means no test or script exercises it.

| Case | What | Test or script |
|---|---|---|
| E1 | Missing or wrong `LLVM_DIR`, wrong LLVM version | `scripts/cmake-checks.sh` (no `LLVM_DIR`; an empty directory; a fake LLVM 17 config). The "find_package changed LLVM_DIR" branch in `CMakeLists.txt` is not triggered by any check |
| E2 | RTTI mismatch | Partly. `scripts/cmake-checks.sh` checks the decision: `-fno-rtti` is on the compile line only if `llvm-config-18 --has-rtti` says `NO`. The load error itself is not covered: reproducing it needs an LLVM built without RTTI, and the apt LLVM here has RTTI on |
| E3 | Unknown pass name is an error | `custom-nop.ll` |
| E4 | `mul x, 1` untouched | `sr-e4-mul-one.ll` |
| E5 | `mul` by 0, 3, -8, variable untouched | `sr-e5-not-pow2.ll` |
| E6 | Constant on the left | `sr-e6-const-left.ll` |
| E7 | Widths i1 to i128 | `sr-e7-widths.ll` (i8 to i128 rewritten, i1 untouched) |
| E8 | `mul i32 x, 0x80000000` | `sr-e8-int-min.ll` |
| E9 | `nsw`/`nuw` dropped | `sr-e9-flags.ll` |
| E10 | Vector and `fmul` skipped | `sr-e10-vector.ll`, `sr-e10-float.ll` |
| E11 | `udiv`/`urem` rewritten, `sdiv`/`srem` not | `sr-e11-udiv-urem.ll`, `sr-e11-signed-untouched.ll` |
| E12 | `udiv`/`urem` by 0, 1, 3, -8, variable, constant on the left | `sr-e12-udiv-not-pow2.ll` |
| E13 | Several muls and a chain | `sr-e13-multi-chain.ll` |
| E14 | Unused `mul` | `sr-e14-unused.ll` |
| E15 | Dead chain removed | `dce-e15-chain.ll`, `dce-e15-partial.ll` |
| E16 | Side effects kept | `dce-e16-side-effects.ll` |
| E17 | Terminators and `landingpad` kept | `dce-e17-terminators.ll` |
| E18 | `llvm.dbg.*` kept | `dce-e18-debug-intrinsics.ll` |
| E19 | Dead phi cycle (limitation) | `dce-e19-phi-cycle.ll` |
| E20 | Erase order | `dce-e20-erase-order.ll` |
| E21 | Loop without preheader | `licm-e21-no-preheader.ll` |
| E22 | Zero-trip loop, divisions | `licm-e22-zero-trip.ll` |
| E23 | Invariant `add`/`mul`/`shl`/`icmp`/GEP | `licm-e23-invariant-ops.ll` |
| E24 | Dependency chain | `licm-e24-chain.ll` |
| E25 | Induction variable | `licm-e25-induction-var.ll` |
| E26 | Loads stay | `licm-e26-loads.ll` |
| E27 | Calls | `licm-e27-calls.ll` |
| E28 | Nested loops | `licm-e28-nested.ll` |
| E29 | Multiple exits | `licm-e29-multi-exit.ll` |
| E30 | Output verifies, second run changes nothing | `sr-e30-idempotent.ll` (`custom-strength-red`: mul, udiv, urem; same process and fresh `opt`), `sr-e35-i8-top-bit.ll`, `dce-e20-erase-order.ll` (`custom-dce`), second-run check inside `licm-e21` to `licm-e29` |
| E31 | `custom-opt` with nothing to do returns `all()` | `opt-e31-nothing-to-do.ll` |
| E32 | `optnone` functions are skipped by `opt` | `opt-e32-optnone.ll` (`@skipped` keeps its `mul`, `@normal` gets `shl`; `-debug-pass-manager` prints `Skipping pass ... due to optnone attribute`). `scripts/difftest.sh` and `bench/run.sh` pass `-disable-O0-optnone` |
| E33 | No UB in differential programs | Guard only: `-Wall -Wextra -Werror` in `scripts/difftest.sh` and `bench/run.sh`. No test proves absence of UB |
| E34 | Benchmark checksums | `bench/run.sh` (exits 1 on a mismatch) |
| E35 | `mul i8 x, -128` becomes `shl i8 x, 7` | `sr-e35-i8-top-bit.ll` (also with the constant on the left; `mul i8 x, -8` stays) |
| E36 | k = 0 untouched for every opcode | `sr-e4-mul-one.ll` (mul), `sr-e12-udiv-not-pow2.ll` (udiv, urem), `sr-e7-widths.ll` (i1) |
| E37 | Debug value becomes `undef` (limitation) | `dce-e18-debug-intrinsics.ll` |
| E38 | Preserved analyses | `licm-e38-preserved.ll`, `opt-e38-preserved-each.ll` |
| E39 | `custom-opt` with `-verify-each` | `opt-e41-pipeline.ll` (RUN lines 13, 15 and 19 pass `-verify-each`), `opt-e31-nothing-to-do.ll`; also `scripts/difftest.sh`, `scripts/stress.sh` |
| E40 | LICM hoists nothing LLVM's `licm` refuses | `scripts/licm-vs-llvm.sh` (script, not lit). DCE equivalent: `dce-vs-llvm-dce.ll`, `dce-crosscheck.ll` |
| E41 | `custom-opt` twice equals once | `opt-e41-pipeline.ll`, `opt-e31-nothing-to-do.ll` |
| E42 | `llvm-stress` through `custom-opt -verify-each` | `scripts/stress.sh` |
| E43 | Lit under ASan/UBSan; optionally Alive2 | `scripts/asan.sh` covers ASan/UBSan. Alive2 not attempted (see Status) |

## Benchmarks & Performance

Copied from `bench/results.md` (one run of `bash bench/run.sh`, 2026-12-26T14:27Z). Nothing in the table is edited by hand.

* **Test Hardware:** 11th Gen Intel(R) Core(TM) i5-11300H @ 3.10GHz (8 logical CPUs), 3805 MB RAM, Linux 6.18.33.2-microsoft-standard-WSL2
* **Toolchain:** Ubuntu LLVM 18.1.3, Ubuntu clang 18.1.3 (1ubuntu1), valgrind-3.22.0. Command: `bench/run.sh` (RUNS=5)
* **Pipelines:** baseline = `clang -O0 -Xclang -disable-O0-optnone` + `mem2reg,loop-simplify`; custom = baseline + `custom-opt -verify-each`; o2 = `clang -O2`. All three go through `llc-18 -O2 --relocation-model=pic`, then `clang-18` links.
* **Workload:** three self-written kernels in `bench/kernels/`, in unsigned 32-bit integers, modelled on PolyBench: `gemm` (200×200), `atax` (1500×1500), `stencil2d` (400×400, 20 steps). They are not the real PolyBench code, so the numbers cannot be compared with published PolyBench results. Each prints `checksum: N` as its last line.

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

All checksums match for every kernel (baseline = custom = o2).

Note on the static column: `bench/count_ir.py` counts the instructions of every function defined in the `.ll` file. The baseline and custom files define `main`, `init` and the kernel. The `-O2` file defines only `main`, because `-O2` inlined the other two into it (checked with `grep '^define'` on each `-O2` file). So the o2 static counts cover `main` only and cannot be compared with the baseline and custom counts.

Change in dynamic instructions (cachegrind `I refs`) against the baseline, computed from the table above:

| Kernel | Baseline | custom | Delta | o2 | Delta |
| :--- | ---: | ---: | ---: | ---: | ---: |
| atax | 45206867 | 45206867 | 0 | 17082818 | **-62.2%** |
| gemm | 57502475 | 57542475 | +40,000 (+0.07%) | 24124655 | **-58.0%** |
| stencil2d | 79377473 | 79377487 | +14 (+0.00002%, start-up noise, see below) | 23266996 | **-70.7%** |

Wall times are 10 to 20 ms runs on WSL2 including process start-up and `init`. They do not follow the instruction counts (gemm `custom` is slower than baseline while executing almost the same instructions), so only the cachegrind counts are used below.

### Why `custom-opt` shows little change after the backend

* **What the passes did (checked by running `custom-opt` on each kernel's baseline IR):** LICM hoisted address computations (`kernel_gemm`: 14 hoists, `kernel_atax`: 8, `kernel_stencil`: 28), and strength reduction turned `mul`/`udiv`/`urem` into `shl`/`lshr`/`and` (counts of `mul`, `udiv`, `urem` in the IR, before → after: gemm 9 → 5, atax 5 → 3, stencil2d 7 → 3). So the IR did change. The static instruction count did not, because a hoist moves an instruction and a rewrite swaps one instruction for another.
* **Why strength reduction cannot show up:** the x86 backend already turns multiplication, unsigned division and unsigned remainder by a power of two into shifts and masks. Check: `llc-18 -O2` on `mul i32 %x, 4`, then `udiv ... 8`, then `urem ... 16`, with none of our passes, prints only `movl`, `shrl`, `andl $15`, `retq`. No `mul` or `div` instruction remains. Our rewrite produces the code the backend would have produced anyway.
* **Why LICM shows little:** the hoisted values are address computations (GEPs and `zext`). For gemm the assembly is the same apart from register choice and load order, so `llc` produces equivalent loops from either IR: `llc-18 -O2 -S` of `kernel_gemm` has 44 assembly lines in both the baseline and the custom build, with the same instructions in the same blocks; only register names differ, and the `A`/`B` base addresses are loaded in the other order. gemm only; atax and stencil2d were not checked this way. DESIGN.md Step 9 lists this as a trade-off of using the same `llc -O2` for all three pipelines.
* **gemm +40,000, bisected (2026-12-26, gemm only, the same `mem2reg,loop-simplify` input and the same `llc-18 -O2 --relocation-model=pic` for every variant):**

  | Variant | cachegrind I refs | Delta vs baseline | `kernel_gemm` Ir |
  | :--- | ---: | ---: | ---: |
  | baseline | 57500564 | 0 | 56,523,213 |
  | + `custom-strength-red` only | 57500564 | 0 | 56,523,213 |
  | + `custom-licm` only | 57540564 | +40,000 | 56,563,213 |
  | + `custom-dce` only (output IR identical to baseline) | 57500550 | -14 | 56,523,213 |
  | + `custom-opt` | 57540564 | +40,000 | 56,563,213 |

  The first stage that adds the instructions is `custom-licm`. Per-instruction counts from `valgrind --tool=callgrind --dump-instr=yes` show that the custom build executes one extra instruction, at `0x12e2`, 40,000 times. `objdump -d` shows what it is: a 14-byte alignment NOP (`data16 ... cs nopw 0x0(%rax,%rax,1)`) placed just before the innermost loop header. After LICM, the register allocator picks `%r8d` instead of `%edi` for the middle loop counter. `inc %r8d` and `cmp $0xc7,%r8d` need a REX prefix byte, so they are one byte longer each, and the block in front of the inner loop now ends at `0x12e2` instead of `0x12e0`. The inner loop header is aligned to 16 bytes (`.p2align 4`), so the assembler fills `0x12e2` to `0x12f0` with that NOP. The NOP is on the fall-through path into the inner loop, so it runs once per entry: 200 × 200 = 40,000 times. In the baseline build the header is already at `0x12e0`, so no NOP is needed. The loop body itself (`0x12e0` to `0x12fa` in baseline, `0x12f0` to `0x130a` in custom) executes 8,000,000 times in both builds. Which of the 14 LICM hoists in `kernel_gemm` changes the register choice was not isolated.
* **stencil2d +14: not code, a file-name effect.** The two stencil2d binaries that `bench/run.sh` built for the table (`build/bench/stencil2d/baseline.bin` and `custom.bin`) are byte-identical: both have md5 `547386e5df6a7b9ba20be02c04ca6fff`. So `custom-opt` changed stencil2d's IR but not its machine code. Run again on 2026-12-26 in that directory, `baseline.bin` gave 79375041 I refs and `custom.bin` 79375050, in two runs. After swapping the files (custom's bytes named `baseline.bin` and the reverse), the counts stayed with the names: 79375041 and 79375050. The extra count belongs to the name `custom.bin`, which means process start-up, not our passes. The difference is 9 in this run and 14 in the table; why the size differs between runs was not examined. The gemm bisect shows the same effect: `custom-dce` produced a byte-identical binary that counted 14 fewer under the name `dce.bin`.
* **The bisect is a separate run.** The bisect table above comes from its own build in `/tmp`, not from `bench/results.md`. Its totals differ from the table by about 1,900 (baseline 57500564 against 57502475) because the directory and file names differ, which changes the start-up count. The +40,000 delta is the same in both. `bench/results.md` was not changed.
* **Wall time is not explained by the NOP.** In the table, gemm `custom` takes 20.1 ms against 13.9 ms for baseline, 45% more. The NOP adds 40,000 instructions to 57.5 million, which is 0.07%. So the NOP does not explain the time gap. The gap is unexplained noise: whole-process runs of 10 to 20 ms on WSL2, median of 5. atax shows the opposite direction (`custom` 18.7 ms, baseline 20.2 ms) with identical instruction counts.

### Why `-O2` is far ahead

`clang -O2` runs the full optimizer pipeline on the source, not three small passes. Two of its transformations were checked on the `-O2` IR of all three kernels with `grep`. It vectorizes: the files contain `<N x i32>` vector types and `llvm.loop.isvectorized` metadata. It also inlines: only `main` is still defined. It also runs many passes this project does not have (instcombine, GVN, loop strength reduction, unrolling and more), but which of them matter for these kernels was not measured. The result is 2.4 to 3.4 times fewer executed instructions than baseline (gemm 2.38×, atax 2.65×, stencil2d 3.41×). Our passes have no vectorizer, no inliner, no unroller and no load hoisting. The gap is expected: beating `-O2` is a non-goal in PRD.md.

## Repository Structure

From `dir /b` of the working copy on 2026-12-26 (`build/` is the generated build directory and is not listed).

```text
├── CMakeLists.txt          # plugin build (CustomOptPass shared library)
├── lib/                    # Plugin.cpp, Passes.h, NopPass.cpp, StrengthReduction.cpp, SimpleDCE.cpp, SimpleLICM.cpp
├── test/                   # lit.cfg.py, 39 lit/FileCheck tests (*.ll), difftest/ (6 C programs)
├── bench/                  # kernels/ (atax.c, gemm.c, stencil2d.c), run.sh, count_ir.py, results.md
├── scripts/                # asan.sh, cmake-checks.sh, difftest.sh, licm-vs-llvm.sh, stress.sh
├── .github/workflows/      # ci.yml
├── DESIGN.md               # decisions, rejected alternatives, trade-offs (wins over other docs)
├── ARCHITECTURE.md  PRD.md  EDGE_CASES.md  LEARNING_LOG.md
├── LICENSE                 # MIT
├── .gitattributes  .gitignore
└── local only, excluded by .gitignore (not in a clone):
    AGENTS.md  TASKS.md  README_FORMAT.md  PROMPTS.md  SKILLS.md  INTERVIEW_QA.md  INTERVIEW_ANSWERS.md
```

### CI

`.github/workflows/ci.yml` runs on every push and pull request on `ubuntu-24.04`: apt install, `lit` in a venv, configure, build, `lit -v test`, `scripts/difftest.sh`.

Latest checked run: [run 51980277636](https://github.com/mkalki/llvm-opt-passes/actions/runs/51980277636) on commit `3db3854`, conclusion success. Its log (`gh run view 51980277636 --log`) shows:
* `FileCheck: /usr/bin/FileCheck-18` from the "Locate tools" step, so `FileCheck-18` is on `PATH` on the runner and the `/usr/lib/llvm-18/bin` fallback was not used.
* `-- Found LLVM 18.1.3 in /usr/lib/llvm-18/lib/cmake/llvm` from the configure step, so the configure line with the new `LLVM_DIR` check succeeded.
* `Total Discovered Tests: 39` and `Passed: 39 (100.00%)` from `lit -v test`.
* `difftest: 6 passed, 0 failed (pipeline: loop-simplify,custom-opt)` from `scripts/difftest.sh`.

An earlier run, 51963986990 on commit `961d15d`, was the first green run. CI does not run `scripts/cmake-checks.sh`, `scripts/stress.sh` or `scripts/asan.sh`, and it runs no benchmarks; those are local checks.

### Build log

| Step | What was added | Verified by |
|---|---|---|
| 1 | CMake plugin build, `custom-nop`, lit config | `lit -v test` |
| 2 | `custom-strength-red` for `mul` | `lit -v test` |
| 3 | `udiv`/`urem` by 2^k; `sdiv`/`srem` untouched | `lit -v test` |
| 4 | `custom-dce`, `custom-dce-crosscheck` | `lit -v test` |
| 5 | `scripts/difftest.sh`, 6 C programs | `scripts/difftest.sh` |
| 6 | `custom-licm` analysis only | `lit -v test` |
| 7 | `custom-licm` hoists; `scripts/licm-vs-llvm.sh` | `lit -v test`, `scripts/licm-vs-llvm.sh` |
| 8 | `custom-opt`; difftest runs `loop-simplify,custom-opt` | `lit -v test` (36 at that step), `scripts/difftest.sh` |
| 8b | `scripts/stress.sh`, `scripts/asan.sh` | both scripts |
| 9 | benchmark kernels, `bench/run.sh`, `bench/results.md` | `bench/run.sh` |
| 10 | `.github/workflows/ci.yml` | earlier run: GitHub Actions run 51963986990 |
| 11 | README consistency pass, `LICENSE`. Follow-up: CMake fails on a wrong `LLVM_DIR`; `scripts/cmake-checks.sh` (E1, E2 decision); lit tests for E30, E32, E35; gemm +40,000 bisected to `custom-licm` (alignment NOP); RTTI and `vptr` text corrected | `lit -v test` (39), `scripts/cmake-checks.sh` (4), `scripts/difftest.sh` (6), `scripts/stress.sh` (50), `scripts/asan.sh` (39); CI green on 3db3854, run 51980277636 |

## References & Further Reading

* [LLVM Writing an LLVM Pass (new pass manager)](https://llvm.org/docs/WritingAnLLVMNewPMPass.html)
* [LLVM Passes and `opt` options](https://llvm.org/docs/Passes.html)
* [LLVM Language Reference](https://llvm.org/docs/LangRef.html)
* [LLVM FileCheck](https://llvm.org/docs/CommandGuide/FileCheck.html) and [lit](https://llvm.org/docs/CommandGuide/lit.html)
* [Alive2](https://github.com/AliveToolkit/alive2) (not used here, see Status)

## Author & License

* **Author:** mkalki ([GitHub](https://github.com/mkalki))
* **License:** Distributed under the MIT License. See [`LICENSE`](LICENSE) for details.
