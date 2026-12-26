# Learning Log

## Step 1: environment and skeleton
- A pass plugin is a shared library. `opt` dlopen()s it and calls `llvmGetPassPluginInfo`, which hands back a
  callback that registers pass names with the `PassBuilder`.
- New pass manager pass = struct deriving `PassInfoMixin<T>` with `run(Function&, FunctionAnalysisManager&)`.
- Returning `PreservedAnalyses::all()` tells LLVM nothing changed, so cached analyses stay valid.
- The plugin links no LLVM libraries; symbols come from the `opt` binary. That is why RTTI settings must match (`-fno-rtti`).
- lit runs each `RUN:` line through a shell; `%opt`, `%plugin`, `%FileCheck` are text substitutions from `lit.cfg.py`.
- Toolchain is installed in WSL2 Ubuntu-24.04 (apt llvm-18, clang-18, ninja, cmake; `pip install lit`). Build
  and run `lit` from inside WSL, not from Windows cmd.
- I guessed the unknown-pass error text wrong; the real `opt-18` message is `unknown pass name 'custom-bogus'`.
  Always take expected strings from a real run.
- `include_directories(SYSTEM ...)` hides warnings from LLVM's own headers so `-Wall -Wextra` only report our code.

## Step 2: strength reduction for mul
- `x * 2^k` equals `x << k` for every bit pattern, overflow included, because both are "multiply, keep the low
  n bits". That is why the rewrite needs no range check, and why `nsw`/`nuw` can simply be dropped.
- `APInt::isPowerOf2()` reads the bits as unsigned. So `-8` (0xFFFFFFF8) is not a power of two, but
  `-2147483648` on i32 (0x80000000) is 2^31 and correctly becomes `shl x, 31`.
- i1 has no power of two above 1: `mul i1 %x, true` is a multiply by 1, so it is left alone.
- Collect first, mutate second: erasing while iterating a block breaks the iterator.
- Store operand INDICES, not operand pointers, when an earlier rewrite can erase the operand. I saw the bug for
  real: storing `x` at collect time gave `%b = shl i32 %b, 2`, the erased mul's memory was reused, and the
  verifier aborted `opt`.
- `IRBuilder<> B(I)` inserts before `I`; `takeName` moves `%r` to the new instruction; `replaceAllUsesWith`
  rewires every user; `eraseFromParent` deletes the old instruction.
- A test that never failed proves little. Breaking the pass on purpose (mutation testing) showed which tests
  catch which bug. Also: check that the mutant actually compiled before trusting the result.
- FileCheck: `CHECK-LABEL` splits the output into blocks per function; `--implicit-check-not` checks the whole
  output, and its pattern must not accidentally match the file name in `source_filename`.
