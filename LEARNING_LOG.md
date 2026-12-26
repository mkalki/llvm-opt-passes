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

## Step 3: udiv and urem by a power of two
- Unsigned divide by 2^k drops the low k bits, which is a LOGICAL shift right: `lshr` fills with zeros. `urem` by 2^k keeps only those low k bits: `and x, 2^k - 1`.
- Signed values break this. -7 is 0xFFFFFFF9. `ashr` by 1 gives 0xFFFFFFFC = -4, but `sdiv -7, 2` is -3 (rounds toward zero). `lshr` gives 2147483644, which is wrong for signed. `srem -7, 2` is -1 but `and -7, 1` is 1. They agree only for non-negative x, or when x is an exact multiple.
- `udiv x, 0` is not a power of two so it is untouched; `udiv`/`urem` by 1 is left alone like `mul` by 1.
- `udiv`/`urem` are NOT commutative: only a constant on the right is rewritten; `udiv 8, x` is not a shift.
- Mutation testing again: removing udiv/urem failed `sr-e11-udiv-urem`; accepting `sdiv` failed `sr-e11-signed-untouched`.
- cmd.exe mangles inline Python, `>` redirects and `^` characters (it dropped the caret from 2^k and created stray files named after code fragments, which I deleted). Write files with the editor tool, run scripts in WSL.

## Step 4: dead code elimination with a worklist
- A value is dead when it has no uses AND the instruction has no side effects. A store has no uses but must stay.
- Removing an instruction removes a use of each operand, so operands can become dead: that is why a worklist (not one
  pass) is needed. Order matters: with the user after its operand in layout, one backward scan is enough; with the
  user BEFORE the definition in block layout it is not. Mutation test: deleting the re-queue step failed only
  `dce-e20-erase-order` (block_order), not the simple chain tests. Straight chains hide that bug.
- Copy operands before `eraseFromParent`; the instruction memory is freed by the erase.
- A phi and an add that feed only each other are each "used", so use-count DCE keeps them. LLVM's `dce` keeps them
  too; `adce` (mark live from roots, sweep the rest) removes them.
- Metadata mentions (`dbg.value(metadata i32 %x)`) are not uses. Erasing %x rewrites the metadata to `undef`.
- Terminators and landingpads have no uses but are structurally required, so they need explicit checks.
- Cross-checking against LLVM: on my test inputs `isInstructionTriviallyDead` agreed with our rule on every
  instruction; that shows agreement on those inputs, not equivalence in general.
- Mutation results: no re-queue -> `dce-e20` fails; no EH-pad check -> `dce-e17`; no debug check -> `dce-e18`;
  no terminator check -> 9 tests fail; no side-effect check -> 3 tests fail.
- Tooling: run WSL scripts from a file; inline quoting through cmd fails. Output capture of the Windows shell was
  unreliable, so I redirected output to a log file and read it.

## Step 5: differential testing
- Idea: a correct optimizer changes how a program runs, never what it prints. So build the same program two ways
  and compare stdout and exit code. The two builds must share every step except our passes.
- A test that passes proves little unless it can fail. I checked that: replacing `lshr` with `ashr` in the output
  made `arith_pow2` and `widths` fail, because the inputs include values with the top bit set (0x80000000,
  0xffffffff). An unknown pass name and a missing plugin also fail the script.
- Test inputs must reach the corners: top-bit values, 0, 1, max. Small numbers would not have caught `ashr`.
- Undefined behaviour makes the comparison meaningless, because the compiler may do anything. So: unsigned
  arithmetic for anything that can wrap, small signed values, constant divisors, every variable initialised.
- In C, `uint8_t`/`uint16_t` arithmetic is done in `int`, which can overflow (UB). That is why `widths.c` copies the
  16-bit value into a `uint32_t` first. It also means clang emits i32 operations, not i8/i16.
- clang at -O0 does not turn `x * 2` into a shift, so before our pass the IR has `mul`; after it, `shl`. The
  script prints "IR changed" so I can see the pass did something.
- Tooling again: WSL output only came back reliably when written to a file; I read the file afterwards.

## Step 6: LICM analysis only
- A pass can be read-only: it asks the analysis manager for `LoopInfo` and the `DominatorTree`, prints, and returns
  `PreservedAnalyses::all()`. `-debug-pass-manager` shows no `Invalidating analysis` line, which is how I know.
- `getLoopsInPreorder()` lists a parent before its children. Reversing the list gives innermost first.
- The preheader is the one outside block that jumps only to the header. Two outside predecessors, or one that also
  branches elsewhere (a guarded loop), gives null, so the loop is skipped and reported.
- The set I compute holds only instructions that can really move (safe kind AND operands available). A pure
  invariance test would accept `add %load, 1` while the load must stay.
- An outer loop sees inner-loop instructions too. If they only use outer-invariant values, they appear in both lists:
  they move to the inner preheader, then again to the outer one.
- I replaced the repeat-until-no-change loop with a single sweep as an experiment and all tests still passed.
  LoopInfo lists blocks in reverse postorder, so one sweep finds every chain. I could not build an input that
  needs a second sweep. I kept the loop so correctness does not depend on that undocumented order.
- Making the pass return `none()` made `licm-analysis-only.ll` fail, so that test can fail.
- Tooling: ninja on /mnt/c takes about a minute per build; output came back only through a file.

## Step 6: LICM analysis only
- A pass can be read-only: it asks the analysis manager for `LoopInfo` and the `DominatorTree`, prints, and returns
  `PreservedAnalyses::all()`. `-debug-pass-manager` shows no `Invalidating analysis` line, which is how I know.
- `getLoopsInPreorder()` lists a parent before its children. Reversing the list gives innermost first.
- The preheader is the one outside block that jumps only to the header. Two outside predecessors, or one that also
  branches elsewhere (a guarded loop), gives null, so the loop is skipped and reported.
- The set I compute holds only instructions that can really move (safe kind AND operands available). A pure
  invariance test would accept `add %load, 1` while the load must stay.
- An outer loop sees inner-loop instructions too. If they only use outer-invariant values, they appear in both lists:
  they move to the inner preheader, then again to the outer one.
- I replaced the repeat-until-no-change loop with a single sweep as an experiment and all tests still passed.
  LoopInfo lists blocks in reverse postorder, so one sweep finds every chain. I could not build an input that
  needs a second sweep. I kept the loop so correctness does not depend on that undocumented order.
- Making the pass return `none()` made `licm-analysis-only.ll` fail, so that test can fail.
- Tooling: ninja on /mnt/c takes about a minute per build; output came back only through a file.

## Step 7: LICM hoisting
- Hoisting is the Step 6 list plus one call: `I->moveBefore(preheader->getTerminator())`. The instruction keeps
  its operands and users, so there is no `replaceAllUsesWith` and nothing is erased.
- Moving in the order the set was built is enough: an instruction only got into the set after its operands did.
- Nested loops work because loops are done innermost first and the inner preheader belongs to the outer loop. In
  `three_deep`, `%x3` moves three times, one level per loop.
- The preheader runs even when the loop body runs zero times. `sdiv %a, %d` in the body of a `while` loop would
  trap in the preheader when `n = 0` and `d = 0`, which the original program never does.
  `isSafeToSpeculativelyExecute` says no to it; with that check removed, 3 tests fail.
- `isSafeToSpeculativelyExecute` alone already refuses most loads (the pointer is not known to be valid). The
  load it accepts is one from a `dereferenceable` pointer. If the loop stores to that pointer, only
  `mayReadFromMemory` stops a wrong hoist. With that check removed, `@deref_overwritten` hoisted the load and its
  add, the running counter bug.
- `-debug-pass-manager` after a run that moved something shows `Invalidating analysis: ScalarEvolutionAnalysis`
  and no recomputation of the dominator tree or loop info. That is what `preserveSet<CFGAnalyses>()` means.
- LLVM's `licm` does more than hoist (it deletes dead code, promotes stores, sinks), so comparing outputs directly
  is useless. Running our pass on LLVM's output and asking "would we still hoist anything?" is a clean question.
  Answer on 16 inputs: 0. With the speculation check removed: 12, all divisions and their users.
- LLVM hoists `sdiv %a, %d` from the loop header, we do not: the header runs whenever the preheader does, which
  LLVM proves and we do not try to.
- Found while checking: `scripts/difftest.sh` prints "IR changed" for every program, because `cmp` sees the
  `; ModuleID` line, which always differs. Not fixed in this step.

## Step 8: combined pipeline
- `custom-opt` is three `addPass` calls. There is no new pass class. `opt` itself combines the three results
  of "what did you preserve".
- I first wrote that order matters because `urem %a, 8` (unused) becomes `and`, gets hoisted, then deleted by DCE,
  and "would survive" in the reverse order. I checked: wrong. Three orders (sr,licm,dce / dce,licm,sr /
  dce,sr,licm) give identical IR on `opt-e41-pipeline.ll`, because none of our passes creates dead code and DCE
  deletes the unused `urem` whenever it runs. What the order changes is wasted work: with DCE last, LICM moves a
  dead instruction before DCE deletes it. The reversed registration fails 3 tests only because they pin the order.
  Lesson: test a claim ("order matters") by running it before writing it down.
- To check what a pass preserved, cache the analyses first (`require<domtree>,require<loops>,require<scalar-evolution>`),
  run the pass, and look for `Invalidating analysis` in `-debug-pass-manager`. A pass that changed IR must
  invalidate ScalarEvolution and must not invalidate DominatorTree or LoopInfo. A pass that changed nothing
  invalidates nothing. Making `custom-dce` return `all()` after erasing made the test fail, so the test can fail.
- `-verify-each` runs the verifier after each pass. All runs of `custom-opt` pass it. I did not make a pass
  produce invalid IR in this step, so I have not seen `-verify-each` fail.
- `diff` of two outputs needs `-I '^; ModuleID'` when the second run reads the first output: the header holds the
  input file name.
- Tooling: the terminal often returned no output; writing to a file in `build/` and reading it worked.

## Step 8b: robustness runs
- `llvm-stress` writes a random but valid function. 50 fixed seeds through `custom-opt -verify-each`: no crash,
  every output verifies, and a second run changes nothing (50 passed, 0 failed).
- A green stress run says little unless I check what it exercised. Per pass, against the opt-re-printed input:
  `custom-licm` and `custom-dce` changed all 50 inputs, `custom-strength-red` changed 0. llvm-stress never
  writes `mul`/`udiv`/`urem` by a constant power of two (0 such lines in the 50 inputs). So this run tests
  LICM and DCE on strange IR (vectors, odd widths, selects, loops with no PHIs) and tests strength reduction not at all.
- My first count said strength-red changed 50 of 50. Wrong: I compared llvm-stress's text with `opt`'s text,
  and they format IR differently. Compare `opt` output with `opt` output.
- DCE deletes `udiv i64 %4, %4` when it is unused. Division by zero in IR is undefined behaviour, not a side
  effect, so deleting it is allowed. LICM must still not hoist it, because hoisting can create the UB.
- Sanitizers with a plugin: only the plugin is built with `-fsanitize=address,undefined`. `opt-18` is not, so
  the ASan runtime must be loaded first with `LD_PRELOAD`. Without it the plugin does not load:
  `undefined symbol: __asan_option_detect_stack_use_after_return`. lit does not pass `LD_PRELOAD` through, so
  `scripts/asan.sh` writes a wrapper script and passes it as `--param opt=`.
- Result: 36 of 36 lit tests pass under ASan+UBSan.
- To show the sanitizers work, I planted a bug in a copy of the tree: read `I->operands()` after
  `eraseFromParent()`. A normal build crashed with a segfault (exit -11) in 10 tests and gave no location. The ASan
  build said `heap-use-after-free` at `SimpleDCE.cpp:76`, freed by `eraseFromParent` at line 75. A signed
  overflow planted in `NopPass.cpp` gave `runtime error: signed integer overflow` and failed `custom-nop.ll`.
  The use-after-free crashed even without ASan here because the freed memory was reused. It is not guaranteed to
  crash every time, and that is when ASan matters.
- Alive2 (`alive-tv`) could not be installed: it needs an LLVM built with RTTI and exceptions (apt's has
  neither), so LLVM would have to be built from source, and `re2c` needs sudo. Not proven with Alive2.


## Step 9: benchmarks
- Three kernels (gemm, atax, stencil2d), each built three ways from the same C file: baseline (`-O0` +
  mem2reg + loop-simplify), custom (baseline + `custom-opt`), and `clang -O2`. All three checksums match for
  every kernel, so `custom-opt` did not change what the programs compute.
- Measured (bench/results.md, i5-11300H, WSL2, LLVM 18.1.3): cachegrind instructions custom vs baseline:
  atax 45,206,867 vs 45,206,867 (equal), gemm 57,542,475 vs 57,502,475 (+40,000), stencil2d 79,377,487 vs
  79,377,473 (+14). `-O2` is 17,082,818 / 24,124,655 / 23,266,996.
- `custom-opt` did change the IR in all three kernels: LICM hoisted row-address `zext`+`getelementptr` pairs
  (8 in `kernel_atax`, 14 in `kernel_gemm`, 28 in `kernel_stencil`) and strength-red rewrote `udiv 4` ->
  `lshr 2`, `urem 2^k` -> `and`, `mul 2` -> `shl 1`. The static count is unchanged because a move or a
  one-for-one rewrite keeps the number of instructions, and DCE found nothing to delete.
- So "the IR changed" and "the machine code runs fewer instructions" are different claims. After `llc -O2`
  the difference is zero or slightly worse. I did not look at the assembly to find out why gemm runs exactly
  40,000 (= 200 x 200, the number of times the innermost loop is entered) more instructions. That is open.
- Wall time does not follow the instruction counts (gemm custom 20.1 ms vs baseline 13.9 ms with 0.07 % more
  instructions). With runs of 10 to 20 ms on WSL2, the median of 5 is mostly noise; cachegrind is the number
  to quote.
- `llc` builds non-PIC code by default; linking it into Ubuntu's default PIE executable fails with
  `relocation R_X86_64_32 against .bss`. Fix: `llc --relocation-model=pic`.

## Step 10: CI
- A workflow file is a list of shell commands that GitHub runs on a clean Ubuntu machine. It catches what my machine hides: a tool installed here but not there, or a file that exists only in my working directory.
- Before pushing I cloned the repository into a new directory (so only committed files exist) and ran the same commands: configure, build, `lit -v test --param filecheck=...`, `scripts/difftest.sh`. Result: 36 lit tests passed, 6 difftest programs passed.
- That replay is not the GitHub run. My WSL machine has `FileCheck-18` on `PATH`; whether the runner has it is unknown until the first run. The workflow prints which `FileCheck` it used.
- Not done: the sanitizer job, because I have not seen it pass on GitHub.
- First GitHub Actions run (51963986990, commit `961d15d`) is green, so every step, including "Locate tools",
  passed on the runner. Still open: the "Locate tools" log line `FileCheck: <path>` says whether `FileCheck-18`
  was on `PATH` or the `/usr/lib/llvm-18/bin` fallback was used. I have not read that line yet.

## Step 11: README consistency pass and MIT license
- Learned: a README claim is only as good as the command that proves it. I re-ran lit, difftest, licm-vs-llvm, stress and the ASan lit run in a fresh build directory and copied the numbers from those runs.
- Learned: strength reduction changes the IR but not the machine code, because the x86 backend already turns mul/udiv/urem by 2^k into shifts and masks. -O2 wins by unrolling and vectorizing, which our passes do not do. (Corrected in the follow-up: vectorizing and inlining were checked, unrolling was not.)
- Found by the check: E1, E2, E32 and E35 have no test. The old README had stale 'planned' markers; they were removed or kept only where the work is really not done.

## Step 11 follow-up: uncovered edge cases, gemm bisect, RTTI correction
- A wrong `LLVM_DIR` used to "work": CMake ignored the empty directory, found the system LLVM 18 by itself and
  overwrote `LLVM_DIR` in the cache. A typo would quietly build against a different LLVM. Now CMake checks the
  directory I gave before `find_package` and stops with the path. `scripts/cmake-checks.sh` proves the three
  failure cases in temp directories.
- I believed apt LLVM had no RTTI because the docs said so. `llvm-config-18 --has-rtti` says `YES`. Lesson: one
  command beats a remembered fact. The `-fno-rtti` rule was right anyway, because it asks LLVM instead of
  assuming. The reason written for `-fno-sanitize=vptr` was built on the wrong fact; without the flag the ASan
  run also passes, so I now say "reason not established".
- `optnone`: `opt` does not even call our pass on such a function. `-debug-pass-manager` prints
  `Skipping pass ... due to optnone attribute`. That is why every script uses `-disable-O0-optnone`.
- `mul i8 %x, -128` is `shl i8 %x, 7`: -128 on i8 is the bit pattern 0x80, a power of two read as unsigned.
- The gemm +40,000 is one NOP executed 40,000 times. How it was found: change one pass at a time (only LICM adds
  it), then count executions per machine instruction with callgrind, then read the bytes with `objdump`. LICM
  changed which register holds a loop counter. `%r8d` needs a prefix byte, two instructions grow by a byte, the
  inner loop start moves off a 16-byte boundary, and the assembler pads with a 14-byte NOP that runs on every
  entry to the inner loop (200 × 200 times). Lesson: instruction counts measure layout too, not only
  optimization.
- The same binary under two file names gives cachegrind totals 14 apart, so small differences mean nothing.
- stencil2d's +14 is exactly that: `custom-opt` changed the IR, but `llc -O2` produced byte-identical binaries.
  Swapping the two files kept the extra count with the name `custom.bin`.
- Wall time does not follow the NOP: gemm custom is 45% slower in the table but runs only 0.07% more
  instructions. Short runs on WSL2 are noise.
