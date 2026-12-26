# Edge cases (handle and test the ones that apply to each feature)

Numbers are stable: the build prompts refer to them. New cases are appended at the end (E35 onward), grouped
by feature in the "Added cases" section.

## Plugin
- E1: Wrong LLVM version or missing `-DLLVM_DIR`: build fails with a clear message (CMake checks for major version 18).
- E2: Plugin compiled with RTTI while `opt` has none: load error. Build with `-fno-rtti` when LLVM itself was built without RTTI; CMake decides from `LLVM_ENABLE_RTTI`. apt LLVM 18.1.3 on Ubuntu 24.04 has RTTI on and exceptions off, so there the flag is not added. (Corrected 2026-12-26: this line used to say apt packages are built without RTTI.)
- E3: Unknown pass name in `-passes=` returns false from the callback (not an abort).

## custom-strength-red
- E4: `mul x, 1` (power of two but shift 0) is left alone. Decided in DESIGN.md Step 2: folding is not strength reduction, and `shl x, 0` is pointless. A test proves the instruction is unchanged and no `shl` appears.
- E5: `mul x, 0`, `mul x, 3`, `mul x, -8`: not transformed.
- E6: Constant on the left: `mul 16, x` is transformed.
- E7: Type widths i1, i8, i16, i32, i64, i128; the shift amount has the same type as the operand. For i1 the only non-zero constant is 1 (k = 0), so i1 is never transformed (see E36).
- E8: `mul x, 0x80000000` on i32 (2^31) becomes `shl x, 31` and is correct.
- E9: `mul nsw`/`mul nuw` inputs: flags dropped on the result.
- E10: Vector (including splat vectors) and floating-point multiplies are skipped.
- E11: `udiv x, 8` -> `lshr x, 3`. `urem x, 8` -> `and x, 7`. `sdiv x, 8` and `srem x, 8` are NOT rewritten (rounding toward zero differs from an arithmetic shift for negative values). Include a test with `sdiv i32 -7, 2` that stays as `sdiv`.
- E12: `udiv x, 0`: not a power of two, untouched. `udiv`/`urem` with the constant on the LEFT (`udiv 8, x`) are also untouched, since division is not commutative.
- E13: Multiple multiplications in one block and a chain `((x*2)*4)`: all transformed, none skipped because of iterator invalidation. The rewrite must re-read the variable operand at rewrite time (see DESIGN.md Step 2).
- E14: A multiply whose result is unused: still valid (DCE may remove it later).

## custom-dce
- E15: Dead arithmetic chain `a = x+1; b = a*2;` with `b` unused: both removed.
- E16: Instruction with no uses but side effects (store, call to a non-readnone function, volatile load, atomic): kept.
- E17: Terminators and `landingpad` kept.
- E18: Debug intrinsics (`llvm.dbg.*`) are not deleted just because they have no uses.
- E19: Dead phi cycle: documented limitation (S2), with a test that records the current behaviour. The test must be flipped when S2 is built.
- E20: Erasing while iterating: operands are copied before `eraseFromParent`.

## custom-licm
- E21: Loop with no preheader: skipped and reported.
- E22: Zero-trip loop: hoisted code must not introduce a trap. `sdiv`/`srem`/`udiv`/`urem` with an invariant, non-constant divisor are NOT hoisted.
- E23: Invariant `add`/`mul`/`shl`/`icmp`/`GEP` with invariant operands: hoisted.
- E24: Chain `t1 = a+b; t2 = t1*c` with a, b, c invariant: both hoisted in dependency order (fixed point).
- E25: Instruction using the induction variable (a PHI of the loop): not invariant. PHIs themselves are never hoisted.
- E26: A load from memory that a store in the loop may overwrite: NOT hoisted (negative test). A load from a never-written location is also not hoisted (no alias analysis, by design).
- E27: Calls: never hoisted unless proven speculatable and non-memory (`isSafeToSpeculativelyExecute` decides); a test with an opaque call stays.
- E28: Nested loops: inner invariants move to the inner preheader first; an expression invariant in both can move again on the outer pass of the loop nest. Test it.
- E29: Multiple exits and `break` inside the loop: nothing unsafe is hoisted.
- E30: Output verifies and a second run changes nothing.

## Pipeline and tests
- E31: `custom-opt` on a function with no loops and nothing to reduce returns `PreservedAnalyses::all()`.
- E32: Functions marked `optnone` are skipped by `opt`; tests must not accidentally run on them.
- E33: Differential test programs must not depend on uninitialized memory or undefined behaviour, or the comparison is meaningless.
- E34: Benchmark programs print a checksum so the optimizer cannot delete the work.

## Added cases
### custom-strength-red
- E35: `mul i8 %x, -128`. The constant is 0x80, an unsigned power of two, so it becomes `shl i8 %x, 7`, which is
  correct modulo 2^8. Test it so the behaviour is deliberate. Contrast with `mul i8 %x, -8` (0xF8), which is NOT
  a power of two and stays (E5).
- E36: k = 0 for every opcode: `mul x, 1`, `udiv x, 1`, `urem x, 1` are left alone (not folded; instcombine does
  that). Because of this, any `i1` operation is untouched.

### custom-dce
- E37: Known limitation: a removed value named by `llvm.dbg.value` becomes `undef` (no debug-info salvaging,
  unlike LLVM's `dce`). Test records the current behaviour.

### Pipeline and tests
- E38: Analyses preserved. Each pass returns `all()` when nothing changed, and `preserveSet<CFGAnalyses>()` when
  something changed (no pass changes the CFG; LICM only moves instructions). A test asserts both, for example
  with `-passes='require<domtree>,custom-licm,...'` plus `-debug-pass-manager` to check that the dominator tree
  is not recomputed after a changing run.
- E39: The combined pipeline `custom-opt` runs with `opt -verify-each`, so an invalid intermediate state is
  caught at the pass that caused it, not only at the end.
- E40: LICM never hoists something LLVM's `licm` refuses. On loop-simplified input, our hoist set is a subset of
  `-passes=licm`'s. Any difference is investigated (it may reveal a bug on either side), not assumed.
- E41: Idempotence of the combined pipeline: `custom-opt` twice equals `custom-opt` once, not only each pass
  alone. (Order matters: strength-red can expose new work for DCE, and LICM can move a now-dead instruction.)

### Robustness (optional, after the combined pipeline works)
- E42: `llvm-stress` generated IR through `custom-opt -verify-each`: no crash, output verifies, and a second
  run changes nothing.
- E43: Lit suite under ASan/UBSan at least once (use-after-erase is the typical DCE bug). Optionally prove the
  strength-reduction rewrites with Alive2 (`alive-tv`).