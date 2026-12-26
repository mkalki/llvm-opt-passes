# llvm-opt-passes

An out-of-tree LLVM 18 plugin (C++17, new pass manager) with three integer optimization passes, strength reduction, dead code elimination and loop-invariant code motion, that loads into `opt-18` without rebuilding LLVM and is checked by FileCheck tests, differential tests, `llvm-stress` and ASan/UBSan.

**Description.** The project exists to show how an optimizer reads, rewrites and legally transforms SSA IR. Every transformation has a positive test and, where an unsafe case exists, a negative test. The passes are not meant to beat `clang -O2`, and the measurements below show that they do not.

**Status (checked against the code in this repo):**

| Feature | State | Proof |
|---|---|---|
| Plugin loads into `opt-18` (`custom-nop`) | ✅ | `lit -v test`: 36 passed |
| `custom-strength-red` (`mul`, `udiv`, `urem` by 2^k) | ✅ | `lit -v test`: 36 passed |
| `custom-dce` (worklist) | ✅ | `lit -v test`: 36 passed |
| `custom-licm` (hoist into preheader) | ✅ | `lit -v test`: 36 passed; `scripts/licm-vs-llvm.sh`: 47 hoists, 0 not done by LLVM |
| `custom-opt` (strength-red, licm, dce) | ✅ | `lit -v test`; `scripts/difftest.sh`: 6 passed |
| Differential tests (6 C programs) | ✅ | `scripts/difftest.sh`: 6 passed, 0 failed |
| `llvm-stress` robustness (50 fixed seeds) | ✅ | `scripts/stress.sh`: 50 passed, 0 failed |
| Lit suite under ASan + UBSan | ✅ | `scripts/asan.sh`: 36 passed |
| Benchmarks (3 kernels) | ✅ | `bench/run.sh`, `bench/results.md`: all checksums match |
| CI (build, lit, difftest) | ✅ | GitHub Actions run 51963986990, commit `961d15d`: Success |
| Alive2 proof of the rewrites | ⚠️ not done | needs an LLVM built with RTTI and exceptions |
| Idempotence test of `custom-strength-red` on its own | 🚧 not written | only `custom-opt` twice is tested (`opt-e41-pipeline.ll`) |
| Sanitizer job in CI | 🚧 not done | sanitizers are a local check |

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
llc-18 / clang-18                                  (backend: machine code)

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

CMake stops with an error if `LLVM_DIR` is not set or the LLVM major version is not 18. It adds `-fno-rtti` only when LLVM itself was built without RTTI, as the apt packages are.

## Usage

```bash
clang-18 -O0 -Xclang -disable-O0-optnone -S -emit-llvm in.c -o in.ll
opt-18 -passes=mem2reg,loop-simplify in.ll -S -o in_ssa.ll
opt-18 -load-pass-plugin=build/lib/libCustomOptPass.so -passes='custom-opt' in_ssa.ll -S -o out.ll
```

Pass names: `custom-nop`, `custom-strength-red`, `custom-dce`, `custom-dce-crosscheck` (read-only, prints our verdict beside LLVM's `isInstructionTriviallyDead`), `custom-licm` (prints each move to stderr), `custom-opt`. Add `-verify-each` to check the IR after every pass.

## Verification & Testing

```bash
lit -v test                  # 36 lit/FileCheck tests
scripts/difftest.sh          # 6 C programs: baseline vs optimized, same stdout and exit code
scripts/licm-vs-llvm.sh      # our hoists vs LLVM's own licm
scripts/stress.sh            # 50 fixed llvm-stress seeds through custom-opt -verify-each
scripts/asan.sh              # lit suite with the plugin built with ASan + UBSan
bash bench/run.sh            # benchmarks, rewrites bench/results.md
```

Results of the last run of these commands (this consistency pass, Ubuntu 24.04 / WSL2, build in a fresh directory):

| Command | Result |
|---|---|
| `lit -v test` | `Passed: 36 (100.00%)` |
| `scripts/difftest.sh` | `difftest: 6 passed, 0 failed (pipeline: loop-simplify,custom-opt)` |
| `scripts/licm-vs-llvm.sh` | `total: ours 47 hoists, 0 not done by LLVM's licm` |
| `scripts/stress.sh` | `stress: 50 passed, 0 failed (pipeline: custom-opt, size: 200)` |
| `scripts/asan.sh` (lit under the ASan wrapper) | `Passed: 36 (100.00%)` |

* **Unit Tests:** one lit file per edge case. Every strength-reduction and LICM test also runs `verify` on its output. Negative tests use `FileCheck --implicit-check-not`, so the forbidden text may not appear anywhere in the output. Every `licm-e2*` test also checks that a second run changes nothing.
* **Differential tests:** `test/difftest/*.c` (`arith_pow2`, `arrays`, `dead_code`, `loops`, `nested`, `widths`) go through `clang -O0`, `mem2reg`, `loop-simplify`, then either straight to the backend or through `loop-simplify,custom-opt` first. Programs use unsigned arithmetic for anything that can wrap and are built with `-Wall -Wextra -Werror`. Override with `PIPELINE=...`, `PLUGIN=...`, `OPT=...`, `CLANG=...`, `WORK=...`.
* **Sanitizers & Tools:** only the plugin is instrumented. The ASan and UBSan runtimes are preloaded into the uninstrumented `opt-18` by a wrapper script. A planted use-after-erase and a planted signed overflow were both reported (DESIGN.md, Step 8b). TSan and Valgrind were not run on the passes; Valgrind is used only for cachegrind in the benchmarks. Alive2 was not run.
* **What these tests do not prove:** that the rewrites are correct for all inputs (no formal proof); that the `custom-opt` output is optimal; that the passes are safe on code with debug info, EH beyond `landingpad` handling in the tests, or on non-x86 targets.

### Edge-case coverage (EDGE_CASES.md)

"Test" means a lit file under `test/` unless a script is named. "Not covered" means no test or script exercises it.

| Case | What | Test or script |
|---|---|---|
| E1 | Wrong LLVM version / missing `LLVM_DIR` | Not covered by a test. `CMakeLists.txt` has the two `FATAL_ERROR` checks; never run with a bad `LLVM_DIR` |
| E2 | RTTI mismatch | Not covered by a dedicated test. `CMakeLists.txt` adds `-fno-rtti` when `LLVM_ENABLE_RTTI` is off; every lit test loads the plugin, which would fail on a mismatch |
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
| E30 | Output verifies, second run changes nothing | second-run check inside `licm-e21` to `licm-e29`; `dce-e20-erase-order.ll`. Not written for `custom-strength-red` alone |
| E31 | `custom-opt` with nothing to do returns `all()` | `opt-e31-nothing-to-do.ll` |
| E32 | `optnone` functions are skipped by `opt` | Not covered by a test. `scripts/difftest.sh` and `bench/run.sh` pass `-disable-O0-optnone`, and no `.ll` test contains `optnone` |
| E33 | No UB in differential programs | Guard only: `-Wall -Wextra -Werror` in `scripts/difftest.sh` and `bench/run.sh`. No test proves absence of UB |
| E34 | Benchmark checksums | `bench/run.sh` (exits 1 on a mismatch) |
| E35 | `mul i8 x, -128` becomes `shl i8 x, 7` | Not covered. No test file contains it; `sr-e8-int-min.ll` covers only i32 2^31 |
| E36 | k = 0 untouched for every opcode | `sr-e4-mul-one.ll` (mul), `sr-e12-udiv-not-pow2.ll` (udiv, urem), `sr-e7-widths.ll` (i1) |
| E37 | Debug value becomes `undef` (limitation) | `dce-e18-debug-intrinsics.ll` |
| E38 | Preserved analyses | `licm-e38-preserved.ll`, `opt-e38-preserved-each.ll` |
| E39 | `custom-opt` with `-verify-each` | `opt-e41-pipeline.ll`; also `scripts/difftest.sh`, `scripts/stress.sh` |
| E40 | LICM hoists nothing LLVM's `licm` refuses | `scripts/licm-vs-llvm.sh` (script, not lit). DCE equivalent: `dce-vs-llvm-dce.ll`, `dce-crosscheck.ll` |
| E41 | `custom-opt` twice equals once | `opt-e41-pipeline.ll`, `opt-e31-nothing-to-do.ll` |
| E42 | `llvm-stress` through `custom-opt -verify-each` | `scripts/stress.sh` |
| E43 | Lit under ASan/UBSan; optionally Alive2 | `scripts/asan.sh` covers ASan/UBSan. Alive2 not done |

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

Change in dynamic instructions (cachegrind `I refs`) against the baseline, computed from the table above:

| Kernel | Baseline | custom | Delta | o2 | Delta |
| :--- | ---: | ---: | ---: | ---: | ---: |
| atax | 45206867 | 45206867 | 0 | 17082818 | **-62.2%** |
| gemm | 57502475 | 57542475 | +40,000 (+0.07%) | 24124655 | **-58.0%** |
| stencil2d | 79377473 | 79377487 | +14 (+0.00002%) | 23266996 | **-70.7%** |

Wall times are 10 to 20 ms runs on WSL2 including process start-up and `init`. They do not follow the instruction counts (gemm `custom` is slower than baseline while executing almost the same instructions), so only the cachegrind counts are used below.

### Why `custom-opt` shows little change after the backend

* **What the passes did (checked by running `custom-opt` on each kernel's baseline IR):** LICM hoisted address computations (`kernel_gemm`: 14 hoists, `kernel_atax`: 8, `kernel_stencil`: 28), and strength reduction turned `mul`/`udiv`/`urem` into `shl`/`lshr`/`and` (counts of `mul`, `udiv`, `urem` in the IR, before → after: gemm 9 → 5, atax 5 → 3, stencil2d 7 → 3). So the IR did change. The static instruction count did not, because a hoist moves an instruction and a rewrite swaps one instruction for another.
* **Why strength reduction cannot show up:** the x86 backend already turns multiplication, unsigned division and unsigned remainder by a power of two into shifts and masks. Check: `llc-18 -O2` on `mul i32 %x, 4`, then `udiv ... 8`, then `urem ... 16`, with none of our passes, prints only `movl`, `shrl`, `andl $15`, `retq`. No `mul` or `div` instruction remains. Our rewrite produces the code the backend would have produced anyway.
* **Why LICM shows little:** the hoisted values are address computations (GEPs and `zext`) that the backend can also keep out of the loop. This is the likely reason for the flat counts. I did not inspect the machine code to confirm it. DESIGN.md Step 9 lists this as a trade-off of using the same `llc -O2` for all three pipelines.
* **Unexplained:** gemm runs exactly 40,000 more instructions with `custom`, and stencil2d 14 more. The cause has not been investigated, so none is claimed.

### Why `-O2` is far ahead

`clang -O2` runs the full optimizer on the source IR: it removes the `alloca`/load/store traffic and the `-O0` structure, and it unrolls and vectorizes. In this run, the `-O2` IR of all three kernels contains `<N x i32>` vector types and `llvm.loop.isvectorized` metadata (checked with `grep` on the `-O2` output), and its static instruction count is higher than baseline for atax (205 vs 115) and stencil2d (353 vs 175) while its dynamic count is 2.4 to 3.4 times lower (gemm 2.38×, atax 2.65×, stencil2d 3.41×). That pattern (more code, fewer executed instructions) is what unrolling and vectorization produce. Our passes do none of this: they have no vectorizer, no unroller, no inlining, no load hoisting and no scalar replacement. The gap is expected: beating `-O2` is a non-goal in PRD.md.

## Repository Structure

```text
├── CMakeLists.txt          # plugin build (CustomOptPass shared library)
├── lib/                    # Plugin.cpp, Passes.h, NopPass.cpp, StrengthReduction.cpp, SimpleDCE.cpp, SimpleLICM.cpp
├── test/                   # lit.cfg.py, 36 lit/FileCheck tests (*.ll), difftest/*.c
├── bench/                  # kernels/, run.sh, count_ir.py, results.md
├── scripts/                # difftest.sh, licm-vs-llvm.sh, stress.sh, asan.sh
├── .github/workflows/      # ci.yml
├── DESIGN.md               # decisions, rejected alternatives, trade-offs (wins over other docs)
├── ARCHITECTURE.md  PRD.md  EDGE_CASES.md  LEARNING_LOG.md
└── LICENSE                 # MIT
```

### CI

`.github/workflows/ci.yml` runs on every push and pull request on `ubuntu-24.04`: apt install, `lit` in a venv, configure, build, `lit -v test`, `scripts/difftest.sh`. GitHub Actions run 51963986990 on commit `961d15d` finished with Success in 58 s (read from the run page). There are no benchmarks and no sanitizer job in CI.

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
| 8 | `custom-opt`; difftest runs `loop-simplify,custom-opt` | `lit -v test` (36), `scripts/difftest.sh` |
| 8b | `scripts/stress.sh`, `scripts/asan.sh` | both scripts |
| 9 | benchmark kernels, `bench/run.sh`, `bench/results.md` | `bench/run.sh` |
| 10 | `.github/workflows/ci.yml` | GitHub Actions run 51963986990 |
| 11 | README consistency pass, `LICENSE` | commands in the table above |

## References & Further Reading

* [LLVM Writing an LLVM Pass (new pass manager)](https://llvm.org/docs/WritingAnLLVMNewPMPass.html)
* [LLVM Passes and `opt` options](https://llvm.org/docs/Passes.html)
* [LLVM Language Reference](https://llvm.org/docs/LangRef.html)
* [LLVM FileCheck](https://llvm.org/docs/CommandGuide/FileCheck.html) and [lit](https://llvm.org/docs/CommandGuide/lit.html)
* [Alive2](https://github.com/AliveToolkit/alive2) (not used here, see Status)

## Author & License

* **Author:** mkalki ([GitHub](https://github.com/mkalki))
* **License:** Distributed under the MIT License. See [`LICENSE`](LICENSE) for details.
