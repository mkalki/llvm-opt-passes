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
  **Alternative:** always pass it. Rejected: it would break against an RTTI build. apt LLVM 18.1.3 on Ubuntu
  24.04 has RTTI on and exceptions off (see "Correction 2026-12-26" in Step 11).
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

## Step 4: custom-dce
- **Decision:** worklist in a `SmallSetVector`, seeded with every instruction, popped from the back; operands of an
  erased instruction are re-inserted. **Alternative:** one backward sweep per block. Rejected: a definition placed
  after its user in block layout is visited first and never revisited. **Trade-off:** a set plus a vector.
- **Decision:** copy the instruction operands into a `SmallVector` before `eraseFromParent`. **Alternative:** read
  `I->operands()` after the erase. Rejected: use-after-free.
- **Decision:** the dead rule is a shared function `isTriviallyDeadForDCE`: no uses, not a terminator, not an EH pad,
  not a `DbgInfoIntrinsic`, no `mayHaveSideEffects()`. **Alternative:** call LLVM's `isInstructionTriviallyDead`
  directly. Rejected: the task is to write and explain our own rule; LLVM's is used as the reference.
- **Decision:** cross-check as a read-only pass `custom-dce-crosscheck` (prints both verdicts per instruction) plus a
  lit test that diffs `custom-dce` output against `-passes=dce`. **Alternative:** a standalone C++ tool.
  Rejected: needs an LLVM link setup the project avoids. **Trade-off:** a debugging pass ships in the plugin.
- **Decision:** dead phi cycles are left alone and `dce-e19-phi-cycle.ll` asserts they stay. **Alternative:**
  mark-and-sweep now. Rejected: out of scope (S2). **Trade-off:** the test must be flipped when S2 is built.
- **Decision:** unlike LLVM's `dce`, no debug-info salvaging; a removed value named by `dbg.value` becomes `undef`.
- **Decision:** return `all()` if nothing was erased, else preserve CFG analyses only (no terminator is erased).

## Step 5: differential test harness
- **Decision:** baseline and custom builds start from the same `ssa.ll` (clang -O0 -disable-O0-optnone, mem2reg,
  loop-simplify); the custom build adds only `custom-strength-red,custom-dce,verify`. **Alternative:** compare with
  `clang -O2`. Rejected: -O2 differs for many reasons, so a mismatch would not point at our passes.
  **Trade-off:** the baseline is unoptimized, so this proves our passes are safe, not that they are useful.
- **Decision:** the pipeline is an environment variable (`PIPELINE`), default `custom-strength-red,custom-dce`.
  **Alternative:** hard-code it. Rejected: Prompt 8 switches to `custom-opt`, and a bad pipeline is how I test
  that the harness can fail. **Trade-off:** one more knob to document.
- **Decision:** the script keeps going after a failing program and exits 1 at the end with the list of failures.
  **Alternative:** stop at the first failure. Rejected: one run shows every broken program.
- **Decision:** a baseline that crashes, times out or prints nothing is reported as an invalid test, not a pass.
  **Alternative:** compare the two failures. Rejected: two identical crashes would "pass" (E33).
- **Decision:** each line says whether the IR changed. **Alternative:** silence. Rejected: a pass that does
  nothing makes every comparison pass trivially.
- **Decision:** programs use unsigned arithmetic and small signed values, and are built with `-Wall -Wextra -Werror`.
  **Alternative:** rely on review alone. Rejected: UB makes the comparison meaningless. UBSan/ASan was also run once
  by hand (not part of the script).
## Step 6: LICM analysis only
- **Decision:** the fixed point is over instructions that are both safe to hoist by kind and have all operands
  available (outside the loop and dominating the preheader terminator, or already in the set). **Alternative:**
  compute pure invariance, then filter by safety. Rejected: a user of a load that must stay would be reported as
  hoistable. **Trade-off:** the set is the "movable set", not the textbook "invariant set".
- **Decision:** visit loops with `reverse(LI.getLoopsInPreorder())`. **Alternative:** recursion over sub-loops.
  Rejected: more code for the same order. **Trade-off:** sibling loops come out in reverse source order.
- **Decision:** each loop looks at all its blocks including inner-loop blocks, so an inner instruction invariant in
  the outer loop is listed for both (E28). **Alternative:** skip inner blocks like LLVM's licm. Rejected here:
  nothing is moved, so the outer pass would never see them. **Trade-off:** duplicated lines in the output.
- **Decision:** `isSafeToSpeculativelyExecute(&I)` with no context instruction. **Alternative:** pass the preheader
  terminator and the DominatorTree. Rejected: it can accept more, using facts true only near that point.
- **Decision:** keep the repeat-until-no-change loop although one sweep passes every test (LoopInfo block order is
  reverse postorder today). **Trade-off:** one extra sweep per loop; no dependence on undocumented order.
- **Decision:** the pass returns `all()`; it changes nothing.
## Step 6: LICM analysis only
- **Decision:** the fixed point is over instructions that are both safe to hoist by kind and have all operands
  available (outside the loop and dominating the preheader terminator, or already in the set). **Alternative:**
  compute pure invariance, then filter by safety. Rejected: a user of a load that must stay would be reported as
  hoistable. **Trade-off:** the set is the "movable set", not the textbook "invariant set".
- **Decision:** visit loops with `reverse(LI.getLoopsInPreorder())`. **Alternative:** recursion over sub-loops.
  Rejected: more code for the same order. **Trade-off:** sibling loops come out in reverse source order.
- **Decision:** each loop looks at all its blocks including inner-loop blocks, so an inner instruction invariant in
  the outer loop is listed for both (E28). **Alternative:** skip inner blocks like LLVM's licm. Rejected here:
  nothing is moved, so the outer pass would never see them. **Trade-off:** duplicated lines in the output.
- **Decision:** `isSafeToSpeculativelyExecute(&I)` with no context instruction. **Alternative:** pass the preheader
  terminator and the DominatorTree. Rejected: it can accept more, using facts true only near that point.
- **Decision:** keep the repeat-until-no-change loop although one sweep passes every test (LoopInfo block order is
  reverse postorder today). **Trade-off:** one extra sweep per loop; no dependence on undocumented order.
- **Decision:** the pass returns `all()`; it changes nothing.
## Step 7: LICM hoisting
- **Decision:** two phases per loop. Phase 1 is the unchanged Step 6 fixed point; phase 2 calls
  `moveBefore(preheader terminator)` on each instruction of the set, in set order. **Alternative:** move each
  instruction as soon as it qualifies. Rejected: it mutates a block while iterating it, and the result would
  depend on block visiting order. **Trade-off:** none worth measuring; the set already exists.
- **Decision:** set order is the move order. An instruction enters the set only after all its in-loop operands,
  so moving in that order keeps every definition above its users in the preheader. **Alternative:** sort by
  dominance afterwards. Rejected: extra code for an order we already have.
- **Decision:** keep scanning inner-loop blocks from the outer loop (Step 6). With real moves this is what makes
  E28 work: the inner preheader is a block of the outer loop, so an instruction moved there is found again and
  moves on to the outer preheader. **Trade-off:** an instruction invariant at depth d moves d times.
- **Decision:** return `all()` only if no loop in the function moved anything, else `preserveSet<CFGAnalyses>()`.
  `moveBefore` changes no block and no edge, so DominatorTree and LoopInfo stay valid. **Alternative:** `none()`.
  Rejected: forces both to be recomputed for nothing. `licm-e38-preserved.ll` checks that ScalarEvolution is
  invalidated and DominatorTree/LoopInfo are not, and that nothing is invalidated when nothing moved.
- **Decision:** debug locations of hoisted instructions are kept as they are. **Alternative:** LLVM's
  `updateLocationAfterHoist()`. Rejected for now: one more API with no test input that has debug info.
  **Trade-off:** a debugger may show a hoisted line as belonging to the loop.
- **Decision:** `licm-analysis-only.ll` renamed to `licm-e38-preserved.ll`. Its assertion "IR identical" is false by
  design now; its two functions are kept, a third (loop with nothing to move) is added.
- **Decision:** E40 is checked by `scripts/licm-vs-llvm.sh`: loop-simplify each input once, run `-passes=licm`
  on it, then run `custom-licm` on LLVM's output; anything we still hoist is a hoist LLVM did not do.
  **Alternative:** diff the two outputs. Rejected: LLVM's licm also deletes dead instructions, promotes stores
  and sinks, so the outputs differ for reasons unrelated to hoisting. **Trade-off:** an instruction LLVM deleted
  or sank is not compared at all.
- **Decision:** zero-trip safety comes only from `isSafeToSpeculativelyExecute`. **Alternative:** also accept an
  instruction that is guaranteed to execute once the loop is entered (what LLVM does). Rejected: more analysis.
  **Trade-off:** `sdiv %a, %d` in the loop header stays; LLVM hoists it (`licm-e22-zero-trip.ll`, `@div_in_header`).
## Step 8: combined pipeline custom-opt
- **Decision:** `custom-opt` is one more name in the existing parsing callback; it calls `FPM.addPass` three times
  (strength-red, licm, dce, in that order). **Alternative:** a new `CustomOptPass` class that runs the three and
  merges their `PreservedAnalyses`. Rejected: the `FunctionPassManager` already does that, and `-debug-pass-manager`
  and `-verify-each` then see the three passes separately. **Trade-off:** `custom-opt` is only a name, not a type.
- **Decision:** order strength-red, licm, dce (the order the task and PRD specify). **Alternative:** dce first.
  **Trade-off, measured:** on `opt-e41-pipeline.ll` the orders sr,licm,dce / dce,licm,sr / dce,sr,licm give
  byte-identical output (checked with md5sum, ModuleID line removed). So the order is NOT needed for correctness
  or for the final IR on these inputs: none of our passes creates dead code. The only visible effect is wasted
  work: with DCE last, LICM hoists the unused `%unused` and DCE deletes it afterwards (`licm: hoist: %unused`);
  DCE first would avoid that move. The 3 tests that fail under a reversed registration fail because they pin the
  order (`-debug-pass-manager` order check, per-pass labels), not because the output differs. An earlier version
  of this entry claimed the reverse order would leave `%unused` alive; that was wrong and is corrected here.
- **Decision:** no pass was changed. Each already returned `all()` when nothing changed and
  `preserveSet<CFGAnalyses>()` otherwise. **Alternative:** `none()` for the pipeline. Rejected: no pass touches the
  CFG, so DominatorTree and LoopInfo stay valid; `none()` would recompute them for nothing.
- **Decision:** E38 is tested per pass and for `custom-opt` with `-debug-pass-manager`, on a function where the pass
  changes something (ScalarEvolution must be invalidated, DominatorTree/LoopInfo must not) and on two where it
  changes nothing (nothing may be invalidated). **Alternative:** read the C++ and trust it. Rejected: making
  `custom-dce` return `all()` after erasing something is only caught by running it (the mutation failed
  `opt-e38-preserved-each.ll`). **Trade-off:** the test depends on the text of `-debug-pass-manager` output.
- **Decision:** idempotence (E41) is checked three ways: `custom-opt,custom-opt` equals `custom-opt`; the saved
  output run through a fresh `opt` is unchanged (`diff -I '^; ModuleID'`, the header line holds the file name);
  both with `-verify-each`. **Alternative:** only the first. Rejected: a second pipeline in one `opt` process
  could reuse stale cached analyses and hide a bug that a fresh process shows.
- **Decision:** `scripts/difftest.sh` default pipeline is `loop-simplify,custom-opt` with `-verify-each`.
  **Alternative:** drop the shared `loop-simplify` from the preparation step. Rejected: the baseline must start
  from the same IR; so the extra `loop-simplify` is a no-op there, kept because the task asks for it and it
  makes the pipeline self-contained. **Trade-off:** it cannot show a missing-preheader bug on these programs.
- **Known leftover:** the Step 6 section above appears twice in this file (copy error from an earlier step).
  Left as is, not part of this step.

## Step 8b: robustness runs (llvm-stress, sanitizers, Alive2)
- **Decision:** `scripts/stress.sh` runs a fixed list of 50 seeds (1 to 40, then 100 to 123456) at `--size=200`,
  overridable with `SEEDS`/`SIZE`. **Alternative:** random seeds each run. Rejected: a failure could not be
  reproduced. **Trade-off:** the same 50 programs every time; new bugs need new seeds.
- **Decision:** per seed: the generated input must verify (else the seed is reported as FAIL, not skipped), then
  `custom-opt -verify-each`, `-passes=verify` on the output in a fresh `opt`, a second `custom-opt` in a fresh
  `opt`, and `diff -I '^; ModuleID'` of the two outputs. Every seed runs; the script exits 1 at the end with the
  failed seed list. **Alternative:** stop at the first failure. Rejected: one run shows all broken seeds.
- **Decision:** the "IR changed" note compares the output against the input as re-printed by `opt`
  (`in.norm.ll`). **Alternative:** compare against the llvm-stress file. Rejected: llvm-stress prints IR
  differently from `opt`, so every seed looked "changed". That mistake also made me report strength-red as
  firing on 50 of 50 seeds; the corrected count is 0 of 50.
- **Decision:** sanitizers instrument only the plugin, and the runtime is put into the uninstrumented `opt-18`
  with `LD_PRELOAD` (ASan first, then UBSan standalone), via a wrapper script passed as `lit --param opt=`.
  **Alternative:** rebuild LLVM/`opt` with ASan. Rejected: hours of build for checks in LLVM's code, not ours.
  **Trade-off:** a bug inside LLVM triggered by our pass is only seen if our code touches the bad memory.
- **Decision:** `-fno-sanitize-recover=undefined` plus `UBSAN_OPTIONS=halt_on_error=1`, so a UBSan report
  fails the test. `ASAN_OPTIONS=detect_leaks=0`, because the uninstrumented `opt` does not free everything at
  exit. `-fno-sanitize=vptr`: reason not established (corrected 2026-12-26, see Step 11; the reason first
  written here was false).
- **Decision:** both sanitizers were shown to fire before the clean run was trusted: a use-after-erase planted in
  a copy of `SimpleDCE.cpp` and a signed overflow planted in a copy of `NopPass.cpp` (in `/tmp`, not the repo).
- **Decision:** Alive2 not attempted. Alive2's README says translation validation needs LLVM built with RTTI and
  exceptions; apt LLVM 18.1.3 on Ubuntu 24.04 has RTTI on and exceptions off (corrected 2026-12-26, see Step 11),
  so it means building LLVM from source (8 cores, 3.8 GB RAM here) and installing `re2c` (no sudo).
  **Trade-off:** the strength-reduction rewrites are not formally proven; they are covered by lit tests and the
  difftest programs with top-bit values.

## Step 9: benchmarks
- **Decision:** three self-written kernels modelled on PolyBench (`gemm`, `atax`, `stencil2d` modelled on
  jacobi-2d), in `uint32_t` with fixed sizes, each printing `checksum: N` as its last line (E34).
  **Alternative:** download PolyBench/C. Rejected: the task asks for self-written kernels; PolyBench uses
  `double` (our strength reduction is integer-only) and needs its own harness. **Trade-off:** the kernels are not the
  real PolyBench code, and the numbers cannot be compared with published PolyBench results.
- **Decision:** unsigned arithmetic only, `-Wall -Wextra -Werror` (E33). The stencil divides by 4 and `init`
  uses `% 8`/`% 16`/`% 32`/`% 64`, so `custom-strength-red` has `udiv`/`urem` by 2^k to rewrite. This was chosen
  on purpose; it makes strength reduction fire but says nothing about how often real code has these patterns.
- **Decision:** all three pipelines use the same backend command, `llc-18 -O2 --relocation-model=pic`, then
  `clang-18` to link. **Alternative:** `clang-18 x.ll -o bin`, the command in ARCHITECTURE.md. Rejected for
  benchmarks: `clang` on a `.ll` file uses `-O0` code generation, so baseline/custom would be compared with a
  weaker backend than `o2`. **Trade-off:** the backend's own optimizations (machine LICM, LSR) can redo or undo
  what our IR passes did, which hides IR-level differences. `--relocation-model=pic` is needed because `llc`
  defaults to static code and Ubuntu's linker builds PIE (the first run failed to link with `R_X86_64_32`).
- **Decision:** static count = instruction lines inside `define` bodies, by text scan in `bench/count_ir.py`.
  **Alternative:** a counting pass in the plugin. Rejected: a script is enough and adds no C++.
  **Trade-off:** depends on `opt` printing one instruction per line.
- **Decision:** dynamic count = cachegrind `I refs` with `--cache-sim=no`. Time = wall time of the whole process
  with `date +%s%N`, median of 5. **Trade-off:** time includes `init` and process start-up; on WSL2 it is noisy.
- **Decision:** `bench/run.sh` overwrites `bench/results.md` with exactly what it printed, and exits 1 on a
  build failure or a checksum mismatch. **Alternative:** hand-copy the table. Rejected: numbers could drift.

## Step 10: CI
- **Decision:** one job `build-and-test` on `ubuntu-24.04`, triggered by `on: [push, pull_request]`: apt install, `lit`, configure, build, `lit -v test`, `scripts/difftest.sh`. **Alternative:** a job per stage. Rejected: each job would repeat the apt install and the plugin build. **Trade-off:** one failing stage hides the later ones.
- **Decision:** `lit` is installed in a venv (added to `GITHUB_PATH`). **Alternative:** `pip install lit` as TASKS.md says. Rejected: Ubuntu 24.04's system Python refuses it (PEP 668). This is from the PEP, not from a failure seen on a runner.
- **Decision:** a step looks for `FileCheck-18` on `PATH`, falls back to `/usr/lib/llvm-18/bin/FileCheck`, fails if neither is executable, and `lit` always gets `--param filecheck=<path>`. **Alternative:** put `/usr/lib/llvm-18/bin` on `PATH`. Rejected: it also puts a second `opt` and `clang` ahead of the `-18` names. `test/lit.cfg.py` is not changed. **Trade-off:** TASKS.md says to decide after the first run; this decides in advance, so the first run must still be read to see which branch ran (the step prints `FileCheck: <path>`).
- **Decision:** no ASan/UBSan job. `scripts/asan.sh` passes locally (36 tests at the time; 39 after Step 11), but TASKS.md forbids a CI job not seen passing, and the `LD_PRELOAD` setup is the fragile part. **Trade-off:** sanitizers stay a local check until a CI run shows them green.
- **Decision:** no benchmarks, no `perf`, no cachegrind in CI (timing is noise on shared runners). `valgrind` is installed only because TASKS.md lists it.

## Step 11: README and license
- **Decision:** README follows the structure the owner pasted in chat for this prompt, not README_FORMAT.md. **Alternative:** keep README_FORMAT.md. Rejected: the owner asked for the new layout explicitly. **Trade-off:** README_FORMAT.md and README.md now disagree; README_FORMAT.md was not edited.
- **Decision:** MIT license, copyright holder is the git user name mkalki. **Alternative:** a real name. Rejected: none is recorded in the repo.
- **Decision:** E35 is reported as not covered, not fixed. **Trade-off:** adding the test is a separate prompt.
  (Superseded by the follow-up below, which adds it.)

### Step 11 follow-up (2026-12-26): close uncovered edge cases, gemm bisect
- **Decision (E1):** `CMakeLists.txt` saves the given `LLVM_DIR` before `find_package`, fails with the path if it
  is not a directory containing `LLVMConfig.cmake`, and fails if `find_package` ended up with a different
  directory (compared after `REALPATH`, so `/usr/lib/llvm-18/cmake`, a symlink, still works). An unset `LLVM_DIR`
  keeps its old message. **Why:** with an empty directory as `LLVM_DIR`, CMake printed
  `Found LLVM 18.1.3 in /usr/lib/llvm-18/cmake` and succeeded; `find_package` had searched the system and
  overwritten the cache entry. **Alternative:** `find_package(LLVM REQUIRED CONFIG PATHS ${LLVM_DIR}
  NO_DEFAULT_PATH)`. Rejected: the explicit check gives one clear message with the path. **Trade-off:** the
  "changed by find_package" branch is not triggered by any check (the first check already rejects every
  directory without a config file that I could construct).
- **Decision (E1/E2 test):** `scripts/cmake-checks.sh` configures in `mktemp -d` directories: no `LLVM_DIR`, an
  empty directory, a fake `LLVMConfig.cmake` that says 17.0.0, and the real LLVM (checks `-fno-rtti` appears
  in `build.ninja` exactly when `llvm-config-18 --has-rtti` says `NO`). **Alternative:** lit tests. Rejected:
  lit runs after a build and needs the plugin; configure checks do not. **Trade-off:** E2's load error is not
  reproduced (needs an LLVM without RTTI). CMake wraps long messages, so the check matches a one-line prefix.
- **Decision (E30, E35, E32):** three lit files, `sr-e30-idempotent.ll`, `sr-e35-i8-top-bit.ll`,
  `opt-e32-optnone.ll`. The second-run checks compare in the same `opt` process and across a fresh `opt`
  (`diff -I '^; ModuleID'`). `custom-dce` already had its second-run check in `dce-e20-erase-order.ll`, so none was
  added. E39 was already covered: `opt-e41-pipeline.ll` RUN lines pass `-verify-each`. My first E32 check line
  was wrong (the real text is `Skipping pass custom::StrengthReductionPass on skipped due to optnone attribute`);
  the test was fixed, not the pass.
- **Finding (gemm +40,000):** bisected with the same input and backend for each variant. `custom-strength-red`
  alone: +0; `custom-licm` alone: +40,000; `custom-dce` alone: -14 with byte-identical binary. Callgrind
  per-instruction counts show one extra instruction at `0x12e2` executed 40,000 times: a 14-byte alignment NOP
  before the inner loop header, needed because the register choice after LICM (`%r8d` for a loop counter)
  makes two instructions one byte longer each. The hoist responsible was not isolated.
- **Finding (start-up noise):** the same binary run as `baseline.bin` and `dce.bin` gave 57500610 and 57500624
  I refs. So cachegrind totals move by tens with the file name.
- **Finding (stencil2d +14):** the `bench/run.sh` binaries `build/bench/stencil2d/baseline.bin` and `custom.bin` are
  byte-identical (md5 `547386e5df6a7b9ba20be02c04ca6fff`). Rerun in place: 79375041 and 79375050. With the files
  swapped, the counts stayed with the names (79375041 and 79375050). So the +14 is a start-up effect of the name
  `custom.bin`, not code. The size (9 now, 14 in the table) differs between runs; why was not examined.
- **Decision (README):** the bisect is labelled as a separate run from `bench/results.md`, and the gemm wall-time
  gap (20.1 against 13.9 ms) is called unexplained noise: the NOP is 0.07% of the instructions.
- **Alive2 source:** Alive2's README was read on 2026-12-26
  (`raw.githubusercontent.com/AliveToolkit/alive2/master/README.md`): "translation validation requires a build of
  LLVM with RTTI and exceptions turned on". It describes the current Alive2, built against LLVM main, not a
  version matched to LLVM 18.
- **Correction 2026-12-26 (RTTI):** Step 1, Step 8b, AGENTS.md, ARCHITECTURE.md, EDGE_CASES.md E2 and README.md
  said apt LLVM 18 is built without RTTI ("apt packages have no RTTI"; for Alive2, "apt LLVM 18 has neither"
  RTTI nor exceptions). On this machine `llvm-config-18 --has-rtti` prints `YES`, `LLVMConfig.cmake` has
  `set(LLVM_ENABLE_RTTI ON)` (line 282) and `set(LLVM_ENABLE_EH OFF)` (line 275), and `build.ninja` has no
  `-fno-rtti`. Correct text: apt LLVM 18.1.3 on Ubuntu 24.04 has RTTI on and exceptions off. The conditional
  `-fno-rtti` rule is kept; it simply does not fire here.
- **Correction 2026-12-26 (vptr):** Step 8b said `-fno-sanitize=vptr` is needed "because the plugin is built
  with `-fno-rtti`". It is not built with `-fno-rtti` here. `scripts/asan.sh` with the flag removed (copy in
  `/tmp`, separate build directory) passed 39 of 39, like the real script. So the reason is not established; the
  flag is kept unchanged.
- **Correction 2026-12-26 (README):** the README said o2 has a higher static count than baseline because of
  unrolling and vectorization. The o2 `.ll` files define only `main` (the rest was inlined), so the counts are
  not comparable; that argument was removed. Unrolling was not checked.
