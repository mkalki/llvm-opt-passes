# Learning Log

## Prompt 1: environment and skeleton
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
