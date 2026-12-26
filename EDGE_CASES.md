# Edge cases (handle and test the ones that apply to each feature)

## Plugin
- E1: Wrong LLVM version or missing `-DLLVM_DIR`: build fails with a clear message.
- E2: Plugin compiled with RTTI while `opt` has none: load error. Build with `-fno-rtti`.
- E3: Unknown pass name in `-passes=` returns false from the callback (not an abort).

## custom-strength-red
- E4: `mul x, 1` (power of two but shift 0): leave alone or fold; decide and test it. Never emit `shl x, 0` silently without a test.
- E5: `mul x, 0`, `mul x, 3`, `mul x, -8`: not transformed.
- E6: Constant on the left: `mul 16, x` is transformed.
- E7: Type widths i1, i8, i16, i32, i64, i128; shift amount type equals operand type.
- E8: `mul x, 0x80000000` on i32 (2^31) becomes `shl x, 31` and is correct.
- E9: `mul nsw`/`mul nuw` inputs: flags dropped on the result.
- E10: Vector and floating-point multiplies are skipped.
- E11: `udiv x, 8` -> `lshr x, 3`. `urem x, 8` -> `and x, 7`. `sdiv x, 8` and `srem x, 8` are NOT rewritten (rounding toward zero differs from an arithmetic shift for negative values).
- E12: `udiv x, 0`: not a power of two, untouched.
- E13: Multiple multiplications in one block and a chain `((x*2)*4)`: all transformed, none skipped because of iterator invalidation.
- E14: A multiply whose result is unused: still valid (DCE may remove it later).

## custom-dce
- E15: Dead arithmetic chain `a = x+1; b = a*2;` with `b` unused: both removed.
- E16: Instruction with no uses but side effects (store, call to a non-readnone function, volatile load, atomic): kept.
- E17: Terminators and `landingpad` kept.
- E18: Debug intrinsics (`llvm.dbg.*`) are not deleted just because they have no uses.
- E19: Dead phi cycle: documented limitation, with a test that records the current behaviour.
- E20: Erasing while iterating: operands are copied before `eraseFromParent`.

## custom-licm
- E21: Loop with no preheader: skipped and reported.
- E22: Zero-trip loop: hoisted code must not introduce a trap. `sdiv %a, %b` with invariant operands is NOT hoisted.
- E23: Invariant `add`/`mul`/`shl`/`icmp`/`GEP` with invariant operands: hoisted.
- E24: Chain `t1 = a+b; t2 = t1*c` with a, b, c invariant: both hoisted in dependency order (fixed point).
- E25: Instruction using the induction variable (a PHI of the loop): not invariant.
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