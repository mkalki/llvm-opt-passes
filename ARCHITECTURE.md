# Architecture

DESIGN.md records the decisions already made and tested. If this file ever disagrees with DESIGN.md, DESIGN.md wins.

## What "out-of-tree" means
The passes compile into `libCustomOptPass.so` (built to `build/lib/libCustomOptPass.so`). `opt` loads it at run
time with `-load-pass-plugin`, so LLVM itself is never rebuilt. The plugin links no LLVM libraries and resolves
LLVM symbols against the running `opt` binary. That is why it only works with an `opt` of the same major
version (18); CMake checks this.

## Layout
```
CMakeLists.txt
lib/Plugin.cpp            registration (llvmGetPassPluginInfo)
lib/NopPass.cpp           custom-nop
lib/StrengthReduction.cpp custom-strength-red
lib/SimpleDCE.cpp         custom-dce and the read-only custom-dce-crosscheck
lib/SimpleLICM.cpp        custom-licm
lib/Passes.h              declarations of the pass classes
test/lit.cfg.py  test/*.ll  test/difftest/*.c
bench/kernels/*.c  bench/run.sh  bench/count_ir.py  bench/results.md
scripts/difftest.sh       differential tests (baseline vs optimized output)
scripts/licm-vs-llvm.sh   our LICM hoists vs LLVM's licm (E40)
scripts/stress.sh         llvm-stress runs (optional, Prompt 8b, E42)
scripts/asan.sh           lit suite with the plugin built under ASan + UBSan (E43)
scripts/cmake-checks.sh   CMake configure checks (E1, E2 decision)
.github/workflows/ci.yml
DESIGN.md  LEARNING_LOG.md  README.md
```

## Pipeline used for experiments
```
C source
  -> clang-18 -O0 -Xclang -disable-O0-optnone -S -emit-llvm      (IR with alloca/load/store)
  -> opt-18 -passes=mem2reg                                      (SSA registers and phis)
  -> opt-18 -passes=loop-simplify                                (guarantees loop preheaders)
  -> opt-18 -load-pass-plugin=... -passes=custom-opt -verify-each (our passes, each output verified)
  -> clang-18 out.ll -o binary                                   (LLVM backend)
```
- `-disable-O0-optnone`: clang -O0 marks functions `optnone`, and `opt` skips optnone functions.
- `mem2reg`: promotes stack slots to SSA values so def-use chains are visible without alias analysis.
- `loop-simplify`: gives each natural loop a dedicated preheader and a single backedge.
- `-verify-each`: runs the verifier after every pass, so a bad intermediate state is caught at the pass that
  caused it.
- Backend: `scripts/difftest.sh` uses `clang-18 out.ll -o binary` as shown. `bench/run.sh` uses
  `llc-18 -O2 --relocation-model=pic` and then `clang-18` to link, because `clang` on a `.ll` file generates code
  at `-O0` and the benchmark compares against `clang -O2` (DESIGN.md Step 9).

## Registration skeleton (LLVM 18, new pass manager)
```cpp
extern "C" LLVM_ATTRIBUTE_WEAK ::llvm::PassPluginLibraryInfo llvmGetPassPluginInfo() {
  return {LLVM_PLUGIN_API_VERSION, "CustomOptPass", LLVM_VERSION_STRING,
    [](PassBuilder &PB) {
      PB.registerPipelineParsingCallback(
        [](StringRef Name, FunctionPassManager &FPM, ArrayRef<PassBuilder::PipelineElement>) {
          if (Name == "custom-nop") { FPM.addPass(NopPass()); return true; }
          // ... one branch per pass; custom-opt adds three passes in order
          return false;   // unknown name: let LLVM report it (E3)
        });
    }};
}
```
Registered names: `custom-nop`, `custom-strength-red`, `custom-dce`, `custom-dce-crosscheck`, `custom-licm`,
`custom-opt` (strength-red, licm, dce, in that order).

CMake finds LLVM with `-DLLVM_DIR=$(llvm-config-18 --cmakedir)` and compiles the plugin with `-fno-rtti` only
when LLVM itself was built without RTTI (CMake decides from `LLVM_ENABLE_RTTI`). apt LLVM 18.1.3 on Ubuntu 24.04
has RTTI on and exceptions off, so the flag is not added there. A wrong `LLVM_DIR` (no `LLVMConfig.cmake` in it)
stops the configure with an error instead of falling back to a system LLVM (E1, `scripts/cmake-checks.sh`).

## Preserved analyses (all passes)
All three passes change instructions only, never the CFG (LICM moves instructions within an unchanged CFG).
Every pass therefore returns:
- `PreservedAnalyses::all()` if it changed nothing;
- otherwise `PreservedAnalyses PA; PA.preserveSet<CFGAnalyses>();`, which keeps DominatorTree and LoopInfo valid.

`PreservedAnalyses::none()` is not used unless DESIGN.md records a reason. Tests check both outcomes (E38).

## Pass designs
### custom-strength-red
Scan the function, collect candidates into a vector, then mutate in a second loop (never erase while iterating
a basic block). A candidate stores the instruction, its opcode and the INDEX of the variable operand. The
operand is re-read at rewrite time, because in `(x*2)*4` an earlier rewrite erases the first `mul` and a stored
`Value *` would dangle (see DESIGN.md Step 2).

Rules:
- `mul` by a constant unsigned power of two with k >= 1 becomes `shl x, k`. The constant may be on either side
  (multiplication is commutative).
- `udiv` by 2^k becomes `lshr x, k`; `urem` by 2^k becomes `and x, 2^k - 1`. Only a constant RIGHT operand
  matches (division is not commutative). The mask is built with `APInt::getLowBitsSet`, which is correct for
  any width.
- `sdiv` and `srem` are never rewritten: an arithmetic shift rounds toward minus infinity, `sdiv` rounds toward
  zero, so they differ for negative values (for example `-7 / 2` is `-3` but `-7 >> 1` is `-4`).
- k = 0 (`x*1`, `udiv x, 1`, `urem x, 1`) is left alone, which also means `i1` is never changed.
- Vectors (including splats) and floating point are skipped. Matching uses `dyn_cast<ConstantInt>` and
  `APInt::isPowerOf2`, not `PatternMatch`, so every check is visible.
- `mul i8 %x, -128` is the constant 0x80, a power of two as an unsigned value, so it becomes `shl i8 %x, 7`
  (E35).

The new instruction is built by `IRBuilder` placed before the old one, then `replaceAllUsesWith`, then
`eraseFromParent`. Flags such as `nsw`/`nuw` are dropped, which is always safe (the result can only become less
poisonous).

### custom-dce
Worklist (`SmallSetVector`) seeded with every instruction, popped from the back. An instruction is dead when
`isTriviallyDeadForDCE` says so: no uses, not a terminator, not an EH pad (`landingpad` and friends), not a
`DbgInfoIntrinsic`, and `!mayHaveSideEffects()`. If dead, copy its instruction operands into a `SmallVector`,
erase it, then re-insert those operands into the worklist. Copy the operands BEFORE erasing.

Known limitations (tested as current behaviour):
- A dead cycle (a phi feeding itself through an add) keeps itself alive because each member has a use. Handling
  it needs an "aggressive" mark-and-sweep (stretch goal S2, E19).
- No debug-info salvaging: a removed value named by `llvm.dbg.value` becomes `undef`, unlike LLVM's `dce` (E37).

The read-only pass `custom-dce-crosscheck` prints our verdict and LLVM's `isInstructionTriviallyDead` verdict for
every instruction; a lit test also diffs `custom-dce` output against `-passes=dce`.

### custom-licm
Needs `LoopAnalysis` and `DominatorTreeAnalysis` from the `FunctionAnalysisManager`.
1. Get `LoopInfo`; visit loops innermost first.
2. `L->getLoopPreheader()`; if null, skip the loop and log why (E21).
3. Iterate to a fixed point: an instruction is invariant if every operand is a constant, an argument, defined
   outside the loop, or an instruction already marked invariant in this loop. PHIs are never invariant here.
4. Hoist only if safe: `isSafeToSpeculativelyExecute(&I)`, `!I.mayReadFromMemory()`, `!I.mayHaveSideEffects()`,
   not a PHI, not a terminator.
5. `I.moveBefore(Preheader->getTerminator())`, in dependency order.

Why loads are excluded: a load is "side-effect free" but its value can change when a store in the loop writes
the same address. Hoisting it needs alias analysis, which this project does not use. For the same reason, even a
load from a never-written location stays (E26).
Why `isSafeToSpeculativelyExecute`: the preheader runs even when the loop runs zero times, so hoisting
`sdiv %x, %inv` could introduce a divide-by-zero trap that the original program never executed (E22).
Preserved analyses: `all()` if nothing moved, otherwise `preserveSet<CFGAnalyses>()`. Instructions move within an
unchanged CFG, so DominatorTree and LoopInfo stay valid. In the analysis-only step (Prompt 6) the pass changes
nothing and returns `all()`.

## Test strategy
1. lit + FileCheck: exact IR expectations per pass, positive and negative. Negative tests use
   `FileCheck --implicit-check-not` (see DESIGN.md Step 2).
2. Idempotence tests: each pass twice equals once, and `custom-opt` twice equals once (E41).
3. Differential tests: same C program, baseline pipeline vs custom pipeline, identical stdout and exit code.
   Programs avoid undefined behaviour (E33).
4. `opt -passes=verify` on every output, and `-verify-each` on the combined pipeline (E39).
5. Cross-check against LLVM: our DCE removes nothing that LLVM's `dce` keeps, and on loop-simplified input our
   LICM hoists a subset of what LLVM's `licm` hoists. Any difference is investigated, not assumed to be a bug on
   one side (E40).
6. Preserved analyses: tests check `all()` vs `preserveSet<CFGAnalyses>()` (E38), for example with
   `require<domtree>` and `-debug-pass-manager` to see that the dominator tree is not recomputed after a
   changing run.
7. Robustness (optional, Prompt 8b): `llvm-stress` IR through `custom-opt -verify-each` with an idempotence
   check (E42); the lit suite once under ASan/UBSan, with the sanitizer runtime loaded into `opt` itself; Alive2
   (`alive-tv`) on the strength-reduction rewrites (E43).

## Measurement strategy
- Static: instruction count of the `.ll` function bodies (script).
- Dynamic: `valgrind --tool=cachegrind` instruction count (deterministic).
- Time: median of 5 runs. `perf stat` only where hardware counters exist (usually not in WSL2).
- Benchmark kernels print a checksum so the optimizer cannot delete the work, and the checksums of all three
  pipelines must match (E34).
- Expect little or no change from strength reduction after the backend (the x86 backend already lowers
  `mul` by a power of two to a shift). Report what you measure.