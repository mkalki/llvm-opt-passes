# PRD: Out-of-Tree LLVM Optimization Passes

## Goal
Three small, correct LLVM 18 passes shipped as a plugin, to show how an optimizer reads, analyses and
rewrites SSA IR, and how such changes are tested and measured honestly.

## Passes and names (loaded with `-load-pass-plugin`)
| Pass name | What it does |
|---|---|
| `custom-strength-red` | `mul x, 2^k` -> `shl x, k`; `udiv x, 2^k` -> `lshr x, k`; `urem x, 2^k` -> `and x, 2^k - 1` (k >= 1) |
| `custom-dce` | Removes instructions that are trivially dead, using a worklist |
| `custom-licm` | Hoists loop-invariant, safe-to-speculate, non-memory-reading instructions into the preheader |
| `custom-opt` | Runs strength-red, then licm, then dce |
| `custom-nop` | Prints function names only (used to prove the plugin loads) |

## Requirements
- R1: The plugin builds with CMake and loads into `opt-18` via `-load-pass-plugin`.
- R2: `custom-strength-red` rewrites `mul`, `udiv` and `urem` by a constant unsigned power of two with k >= 1,
  on scalar integer types of any width. `x*1`, `i1`, vectors, `sdiv` and `srem` are left untouched, as are
  non-constant and non-power-of-two operands.
- R3: `custom-dce` removes an instruction only if it has no uses, is not a terminator, and has no side effects
  (see EDGE_CASES.md). Removing an instruction re-queues its operands.
- R4: `custom-licm` hoists an instruction only if ALL of these hold: it is in the loop, all operands are
  loop-invariant, `isSafeToSpeculativelyExecute` is true, it does not read memory, it is not a PHI or
  terminator. It skips loops without a preheader. On loop-simplified input, the set we hoist is a subset of
  what LLVM's `licm` hoists; any difference is investigated.
- R5: Every pass leaves the module valid (`opt -passes=verify` succeeds) and is idempotent (running it twice
  gives the same IR as once). The combined pipeline is also run with `-verify-each`.
- R6: Each pass returns `PreservedAnalyses::all()` if it changed nothing, otherwise
  `PreservedAnalyses` with `preserveSet<CFGAnalyses>()`. All three passes change instructions only, never the
  CFG (LICM moves instructions within an unchanged CFG), so DominatorTree and LoopInfo stay valid. Tests check this.
- R7: Each pass has lit/FileCheck tests, including negative tests that prove it does NOT transform unsafe cases.
- R8: A differential test harness compiles every C program in `test/difftest/` through the baseline and
  optimized pipelines, runs both, and requires identical stdout and exit code. Benchmark kernels in
  `bench/kernels/` get a checksum comparison.
- R9: Benchmarks report static IR instruction count, dynamic instruction count (cachegrind) and median time
  over 5 runs, all measured, with machine details.
- R10: CI builds the plugin and runs `lit` and `scripts/difftest.sh` on every push.

## Non-goals
Alias-analysis-based load hoisting, loop passes in the `LoopPassManager`, the legacy pass manager,
upstreaming to LLVM, vector or floating-point strength reduction, beating `-O2`.

Known limitations (documented, tested as current behaviour, not hidden):
- Dead phi cycles are not removed by `custom-dce` (needs mark-and-sweep; stretch goal S2).
- `sdiv`/`srem` by a power of two are not rewritten (needs a sign-corrected shift sequence; stretch goal S3).
- `custom-dce` does not salvage debug info: a removed value named by `dbg.value` becomes `undef`.
- `urem x, 1` and `x*1` are not folded; instcombine does that.

## Done when
`lit` passes locally and in CI, the differential tests pass on every program in `test/difftest/`, the
benchmark checksums match, and the README results come from real runs.