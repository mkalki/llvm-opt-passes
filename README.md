# ⚙️ llvm-opt-passes

Out-of-tree LLVM 18 optimization passes (new pass manager), built as a plugin and loaded into `opt`: strength reduction, dead code elimination and loop-invariant code
motion, tested with lit/FileCheck and differential testing and measured on benchmark kernels. It exists to show how an optimizer reads, rewrites and legally transforms SSA IR.

**Status:** Prompt 1 of 12 — the plugin builds and loads into `opt-18`; `custom-nop` works and its lit test passes. No optimization pass exists yet.
**Legend:** ✅ done and verified · 🚧 planned (prompt number shown) · ⚠️ known limitation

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
- 🚧 Prompt 1: build a plugin that loads into `opt-18` without rebuilding LLVM
- 🚧 Prompts 2, 3: strength reduction (`mul`, `udiv`, `urem` by powers of two)
- 🚧 Prompt 4: dead code elimination with a worklist
- 🚧 Prompts 6, 7: loop-invariant code motion with explicit safety rules
- 🚧 Prompts 5, 8: prove correctness with FileCheck, idempotence, verification and differential tests
- 🚧 Prompt 9: measure the effect honestly on PolyBench kernels and integer kernels

## 🏗️ Architecture
🚧 Planned design, confirmed as each prompt passes. Details in [ARCHITECTURE.md](ARCHITECTURE.md).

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
| Benchmarks | PolyBench/C (downloaded, not committed), own integer kernels | LICM and strength-reduction effects |
| Measurement | valgrind cachegrind, `time` | Deterministic dynamic instruction counts |
| CI | GitHub Actions | Build, lit, differential tests |

## ✨ Key Features
### 1. **Plugin**
- 🚧 Prompt 1: `custom-nop` proves the plugin loads in `opt-18`

### 2. **Strength Reduction** (`custom-strength-red`)
- 🚧 Prompt 2: `mul x, 2^k` → `shl x, k`
- 🚧 Prompt 3: `udiv x, 2^k` → `lshr`, `urem x, 2^k` → `and`; `sdiv` and `srem` deliberately untouched

### 3. **Dead Code Elimination** (`custom-dce`)
- 🚧 Prompt 4: worklist removal of instructions that are unused and side-effect free

### 4. **Loop-Invariant Code Motion** (`custom-licm`)
- 🚧 Prompt 6: invariance analysis (prints what it would hoist)
- 🚧 Prompt 7: hoisting into the preheader, only for safe, non-memory-reading instructions

### 5. **Combined Pipeline** (`custom-opt`)
- 🚧 Prompt 8: strength reduction, then LICM, then DCE; correct `PreservedAnalyses`

### 6. **Correctness Checks**
- 🚧 Prompts 2-8: lit/FileCheck tests, including negative tests
- 🚧 Prompt 5: differential tests (baseline vs optimized output)
- 🚧 Prompt 8: idempotence and IR verification tests

### 7. **Benchmarks**
- 🚧 Prompt 9: static instruction count, cachegrind instruction count, median time

## 🔧 System Design
🚧 Flow diagrams with real IR are added as each pass is built and verified.

| Flow | Added in |
|---|---|
| Strength reduction: collect candidates, then rewrite | Prompt 2 |
| DCE worklist: pop, check dead, queue operands, erase | Prompt 4 |
| LICM decision tree: invariant? speculatable? reads memory? | Prompts 6, 7 |
| Pass order in `custom-opt` | Prompt 8 |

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
✅ Run on Linux or WSL2 Ubuntu 24.04. Verified by `lit -v test` (1 test passes).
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
🚧 Examples with real before and after IR are added from Prompt 2 onward.

## 🧪 Testing
🚧 Planned: lit/FileCheck per behaviour with `CHECK-NOT` negative tests, idempotence (run twice equals once), `opt -passes=verify` on every output, differential tests on C programs,
cross-checks against LLVM's own `dce` and `licm`.

## 📈 Benchmarks and Results
_No measurements yet._ Results appear here only from `bench/results.md`, with machine, LLVM version and commands.

Expectation to verify, not a result: LICM may reduce dynamic instruction counts on loop-heavy kernels; strength reduction may show no change after the backend; `clang -O2` will be far ahead.

## 🔄 CI
🚧 Prompt 10: GitHub Actions on `ubuntu-24.04` builds the plugin, runs `lit` and `scripts/difftest.sh`. No timing benchmarks in CI.

## 📁 Project Structure
✅ Exists now: `CMakeLists.txt`, `lib/Plugin.cpp`, `lib/Passes.h`, `lib/NopPass.cpp`, `test/lit.cfg.py`, `test/custom-nop.ll`, `DESIGN.md`, `LEARNING_LOG.md`.
🚧 Planned (later prompts): the rest of the layout below.
```
llvm-opt-passes/
├── CMakeLists.txt
├── lib/ (Plugin.cpp, Passes.h, NopPass.cpp, StrengthReduction.cpp, SimpleDCE.cpp, SimpleLICM.cpp)
├── test/ (lit.cfg.py, *.ll, difftest/)
├── bench/ (kernels/, run.sh, count_ir.py, results.md)
├── scripts/difftest.sh
└── .github/workflows/ci.yml
```

## 🎯 Interview Talking Points
### 1. **Why run `mem2reg` first?**
`clang -O0` keeps locals in `alloca` slots. `mem2reg` promotes them to SSA values and phis, so def-use chains are visible without alias analysis.

### 2. **Why is `sdiv x, 2` not rewritten to `ashr x, 1`?**
Signed division rounds toward zero (-7 / 2 = -3) but an arithmetic shift rounds toward negative infinity (-7 >> 1 = -4). 🚧 Demonstrated with a test in Prompt 3.

### 3. **Why does LICM never hoist loads or divisions?**
A load can change if a store in the loop writes the same address, which needs alias analysis. A division can trap, and the preheader runs even if the loop body never would.
🚧 Negative tests in Prompt 7.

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
| **Prompt** | **What was added** | **Verified by** |
|---|---|---|
| 0 | Documents and plan only | n/a |
| 1 | CMake plugin build, `custom-nop`, lit config, one lit test | `lit -v test` |