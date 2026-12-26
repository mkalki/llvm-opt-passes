# Design Decisions

## Prompt 1: skeleton
- **Decision:** one MODULE library `CustomOptPass`, registered through `registerPipelineParsingCallback`, with
  `custom-nop` as the first pass. Output goes to `build/lib/libCustomOptPass.so`.
  **Alternative:** `registerPipelineStartEPCallback` (runs inside default pipelines). Rejected: we need passes
  selectable by name with `-passes=`.
  **Trade-off:** the passes never run in `-O2` automatically; the user must name them.
- **Decision:** link no LLVM libraries into the plugin. **Alternative:** `target_link_libraries(... LLVM)`.
  Rejected: it can load a second copy of LLVM into `opt` and break at run time.
  **Trade-off:** the plugin only works with an `opt` of the same LLVM version, so CMake checks for major version 18.
- **Decision:** `-fno-rtti` only when LLVM itself was built without RTTI (`LLVM_ENABLE_RTTI` off).
  **Alternative:** always pass it. Rejected: it would break against an RTTI build. apt packages have no RTTI.
- **Decision:** `lit.cfg.py` takes `opt`, `filecheck`, `plugin` as `--param` overrides, defaulting to `opt-18`,
  `FileCheck-18` and `build/lib/libCustomOptPass.so`, and fails if the plugin file is missing.
  **Trade-off:** tests cannot silently pass without the plugin.
- **Decision:** removed `*.ll` from `.gitignore`; test inputs are `.ll` files.
- **Decision:** replaced the old `CMakeLists.txt` (a `minic` project). `src/main.cpp` and `tests/run.sh` belong to
  that project and were left untouched.
