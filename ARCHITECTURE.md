# Architecture

## What "out-of-tree" means
The passes compile into `libCustomOptPass.so`. `opt` loads it at run time with `-load-pass-plugin`, so LLVM
itself is never rebuilt. The plugin resolves LLVM symbols against the running `opt` binary.

## Layout
```
CMakeLists.txt
lib/Plugin.cpp            registration (llvmGetPassPluginInfo)
lib/NopPass.cpp           custom-nop
lib/StrengthReduction.cpp custom-strength-red
lib/SimpleDCE.cpp         custom-dce
lib/SimpleLICM.cpp        custom-licm
lib/Passes.h              declarations of the pass classes
test/lit.cfg.py  test/*.ll  test/difftest/*.c
bench/kernels/*.c  bench/run.sh  bench/count_ir.py  bench/results.md
scripts/difftest.sh
.github/workflows/ci.yml
```

## Pipeline used for experiments
```
C source
  -> clang-18 -O0 -Xclang -disable-O0-optnone -S -emit-llvm      (IR with alloca/load/store)
  -> opt-18 -passes=mem2reg                                      (SSA registers and phis)
  -> opt-18 -passes=loop-simplify                                (guarantees loop preheaders)
  -> opt-18 -load-pass-plugin=... -passes=custom-opt             (our passes)
  -> clang-18 out.ll -o binary                                   (LLVM backend)
```
- `-disable-O0-optnone`: clang -O0 marks functions `optnone`, and `opt` skips optnone functions.
- `mem2reg`: promotes stack slots to SSA values so def-use chains are visible without alias analysis.
- `loop-simplify`: gives each natural loop a dedicated preheader and a single backedge.

## Registration skeleton (LLVM 18, new pass manager)
```cpp
extern "C" LLVM_ATTRIBUTE_WEAK ::llvm::PassPluginLibraryInfo llvmGetPassPluginInfo() {
  return {LLVM_PLUGIN_API_VERSION, "CustomOptPass", LLVM_VERSION_STRING,
    [](PassBuilder &PB) {
      PB.registerPipelineParsingCallback(
        [](StringRef Name, FunctionPassManager &FPM, ArrayRef<PassBuilder::PipelineElement>) {
          if (Name == "custom-nop") { FPM.addPass(NopPass()); return true; }
          // ... one branch per pass; custom-opt adds three passes in order
          return false;
        });
    }};
}
```
CMake must find LLVM with `-DLLVM_DIR=$(llvm-config-18 --cmakedir)` and compile the plugin with `-fno-rtti`
when LLVM was built without RTTI (apt packages are).

## Pass designs
### custom-strength-red
Scan the function, collect candidate instructions into a vector, then mutate in a second loop (never erase
while iterating a basic block). For `mul`, if operand 0 is the constant and operand 1 is not, treat operand 0
as the constant (multiplication is commutative). Replace with `shl`/`lshr`/`and` built by `IRBuilder` placed
before the old instruction, `replaceAllUsesWith`, then `eraseFromParent`. Flags such as `nsw`/`nuw` are dropped,
which is always safe (it can only make a result less poisonous).

### custom-dce
Worklist seeded with every instruction. Pop one; if `use_empty()` and not a terminator and
`!mayHaveSideEffects()` (and not a debug intrinsic), copy its instruction operands to the worklist, erase it.
Copy the operands BEFORE erasing. Known limitation: a dead cycle (a phi feeding itself through an add) keeps
itself alive because each member has a use; handling it needs an "aggressive" mark-and-sweep (stretch goal).
Cross-check against LLVM's `isInstructionTriviallyDead` in a test.

### custom-licm
Needs `LoopAnalysis` and `DominatorTreeAnalysis` from the `FunctionAnalysisManager`.
1. Get `LoopInfo`; visit loops innermost first.
2. `L->getLoopPreheader()`; if null, skip the loop and log why.
3. Iterate to a fixed point: an instruction is invariant if every operand is a constant, an argument, defined
   outside the loop, or an instruction already marked invariant in this loop.
4. Hoist only if safe: `isSafeToSpeculativelyExecute(&I)`, `!I.mayReadFromMemory()`, `!I.mayHaveSideEffects()`,
   not a PHI, not a terminator.
5. `I.moveBefore(Preheader->getTerminator())`.

Why loads are excluded: a load is "side-effect free" but its value can change when a store in the loop writes
the same address. Hoisting it needs alias analysis, which this project does not use.
Why `isSafeToSpeculativelyExecute`: the preheader runs even when the loop runs zero times, so hoisting
`sdiv %x, %inv` could introduce a divide-by-zero trap that the original program never executed.
Return `PreservedAnalyses::none()` if anything moved. (A refinement is
`PA.preserveSet<CFGAnalyses>()`, since the CFG is untouched; explain it if you add it.)

## Test strategy
1. lit + FileCheck: exact IR expectations per pass, positive and negative.
2. Idempotence tests: `opt` twice equals `opt` once.
3. Differential tests: same C program, baseline pipeline vs custom pipeline, identical stdout and exit code.
4. `opt -passes=verify` on every output.
5. Cross-check against LLVM: our DCE removes nothing that LLVM's `dce` keeps, and our LICM hoists a subset of what LLVM's `licm` hoists on the same input.

## Measurement strategy
- Static: instruction count of the `.ll` function bodies (script).
- Dynamic: `valgrind --tool=cachegrind` instruction count (deterministic).
- Time: median of 5 runs. `perf stat` only where hardware counters exist (usually not in WSL2).
- Expect little or no change from strength reduction after the backend (the x86 backend already lowers
  `mul` by a power of two to a shift). Report what you measure.