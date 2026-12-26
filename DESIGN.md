# Design Decisions

## Step 1: skeleton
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
- **Decision:** replaced the old `CMakeLists.txt` (a `minic` project) and removed the unrelated `src/` and `tests/`.

## Step 2: strength reduction for mul
- **Decision:** two phases, collect candidates into a `SmallVector`, then rewrite.
  **Alternative:** rewrite inside the instruction loop. Rejected: `eraseFromParent` invalidates the iterator.
  **Trade-off:** one extra vector per function; negligible.
- **Decision:** a candidate stores the mul and the INDEX of the variable operand; the operand is re-read at
  rewrite time. **Alternative:** store `Value *X` at collect time. Rejected: in `(x*2)*4` the stored X for the
  second mul is the first mul, which phase 2 erases. A mutation test showed the result: the verifier reported
  `%b = shl i32 %b, 2` ("Only PHI nodes may reference their own value") and `opt` aborted.
- **Decision:** `mul x, 1` (k = 0) is left alone (E4). **Alternative:** fold to `x` or emit `shl x, 0`.
  Rejected: folding is not strength reduction, and `shl x, 0` is pointless. instcombine handles `x*1`.
- **Decision:** match with `dyn_cast<ConstantInt>` + `APInt::isPowerOf2` and require `isIntegerTy()`.
  **Alternative:** `PatternMatch` `m_Power2`. Rejected: it also matches splat vectors (E10) and hides the logic.
  **Trade-off:** more lines, but every check is visible and testable.
- **Decision:** when something changed, return `PreservedAnalyses` with `preserveSet<CFGAnalyses>()`.
  **Alternative:** `PreservedAnalyses::none()`. Rejected as unnecessarily pessimistic: no block or edge changes,
  so dominator tree and loop info stay valid. Unchanged functions return `all()`.
- **Decision:** negative tests use `FileCheck --implicit-check-not=<text>`.
  **Alternative:** a `CHECK-NOT` line at the top. Rejected: with `CHECK-LABEL` blocks, a top-level `CHECK-NOT`
  only covers the text before the first label. Patterns are chosen so they do not match the file path in
  `source_filename` (`"= mul "` instead of `mul`, because the file name contains "multi").

## Step 3: udiv and urem
- **Decision:** extend the single collect/rewrite structure with an opcode field in the candidate (`MulCandidate` renamed `Candidate`). **Alternative:** a second pass or a second scan for udiv/urem. Rejected: duplicates the collect/mutate logic. **Trade-off:** `matchCandidate` and `rewrite` now branch on opcode.
- **Decision:** `udiv`/`urem` match only a constant RIGHT operand. **Alternative:** reuse the mul rule that accepts either side. Rejected: division is not commutative.
- **Decision:** `urem x, 2^k` builds the mask with `APInt::getLowBitsSet(width, k)`. **Alternative:** `ConstantInt::get(Ty, 2^k - 1)` with a 64-bit integer. Rejected: wrong for i128.
- **Decision:** `udiv`/`urem` by 1 (k = 0) are left alone, same as E4. **Trade-off:** `urem x, 1` (always 0) is not folded; instcombine does that.
- **Decision:** `sdiv`/`srem` are rejected by the opcode check. **Alternative:** emit the sign-corrected shift sequence. Rejected: more code, listed as S3.
