// custom-strength-red: mul x, 2^k  ->  shl x, k   (k >= 1, scalar integers only)
//
// Two phases, because erasing an instruction while iterating its basic block
// invalidates the iterator:
//   1. collect: scan every instruction, remember the multiplies to rewrite
//   2. mutate:  rewrite each remembered multiply
#include "Passes.h"
#include "llvm/ADT/SmallVector.h"
#include "llvm/IR/Constants.h"
#include "llvm/IR/IRBuilder.h"
#include "llvm/IR/InstrTypes.h"
#include "llvm/IR/Instructions.h"
#include "llvm/Support/Casting.h"

#include <optional>

using namespace llvm;

namespace {

// One multiply to rewrite.
// We store the INDEX of the variable operand, not a Value* to it. In the chain
// b = (x*2)*4 the variable operand of the second mul is the first mul. Rewriting
// the first mul erases it, and replaceAllUsesWith updates b's operand to the new
// shl. A stored Value* would still point at the erased mul (dangling pointer);
// re-reading the operand at rewrite time gets the updated value.
struct MulCandidate {
  BinaryOperator *Mul;
  unsigned VarOperandIdx; // 0 or 1: which operand is "x"
  unsigned ShiftAmount;   // k, with 2^k == the constant operand
};

// Returns k if V is an integer constant equal to 2^k with k >= 1, else nullopt.
std::optional<unsigned> powerOfTwoShift(Value *V) {
  // dyn_cast returns nullptr when V is not a ConstantInt (e.g. a variable,
  // or a vector constant like <4 x i32> splat (i32 8)).
  auto *C = dyn_cast<ConstantInt>(V);
  if (!C)
    return std::nullopt;
  // getValue() returns the constant as an APInt (arbitrary-width integer).
  // isPowerOf2() reads the bits as UNSIGNED: 0, 3 and -8 (0xFFFFFFF8) fail,
  // 0x80000000 on i32 (2^31) passes.
  const APInt &Val = C->getValue();
  if (!Val.isPowerOf2())
    return std::nullopt;
  // logBase2() returns k for 2^k. k == 0 means "mul by 1": left alone (E4).
  unsigned K = Val.logBase2();
  if (K == 0)
    return std::nullopt;
  return K;
}

// Returns a candidate if I is "mul x, 2^k" or "mul 2^k, x" on a scalar integer.
std::optional<MulCandidate> matchMul(Instruction &I) {
  // BinaryOperator covers add, mul, shl, ...; fmul is a different opcode.
  auto *BO = dyn_cast<BinaryOperator>(&I);
  if (!BO || BO->getOpcode() != Instruction::Mul)
    return std::nullopt;
  // isIntegerTy() is false for vector types such as <4 x i32> (E10).
  if (!BO->getType()->isIntegerTy())
    return std::nullopt;
  // Constant on the right is the common form; check it first.
  if (auto K = powerOfTwoShift(BO->getOperand(1)))
    return MulCandidate{BO, 0, *K};
  // mul is commutative, so a constant on the left works the same way (E6).
  if (auto K = powerOfTwoShift(BO->getOperand(0)))
    return MulCandidate{BO, 1, *K};
  return std::nullopt;
}

void rewriteMul(const MulCandidate &C) {
  BinaryOperator *Mul = C.Mul;
  // Read the operand NOW (see the comment on MulCandidate).
  Value *X = Mul->getOperand(C.VarOperandIdx);
  // IRBuilder constructed with an instruction inserts new code just before it.
  IRBuilder<> Builder(Mul);
  // The shift amount must have the same type as x (i8 shifts by an i8, E7).
  Value *Amount = ConstantInt::get(Mul->getType(), C.ShiftAmount);
  // CreateShl(LHS, RHS) builds "shl LHS, RHS" with no nuw/nsw flags, so flags
  // from the original mul are dropped (E9). Dropping flags is always safe:
  // it can only make the result less poisonous.
  Value *Shl = Builder.CreateShl(X, Amount);
  // takeName moves the name "%r" from the mul to the shl, so the output IR
  // (and our FileCheck tests) keep readable names.
  Shl->takeName(Mul);
  // Every user of the mul now uses the shl instead.
  Mul->replaceAllUsesWith(Shl);
  // The mul has no uses left; remove it from its block and free it.
  Mul->eraseFromParent();
}

} // namespace

PreservedAnalyses custom::StrengthReductionPass::run(Function &F,
                                                    FunctionAnalysisManager &) {
  // Phase 1: collect. No IR is changed inside these loops.
  SmallVector<MulCandidate, 8> Candidates;
  for (BasicBlock &BB : F)
    for (Instruction &I : BB)
      if (auto C = matchMul(I))
        Candidates.push_back(*C);

  if (Candidates.empty())
    return PreservedAnalyses::all(); // nothing changed

  // Phase 2: mutate. Erasing one mul does not affect the other candidates:
  // each is a different instruction, and we iterate our own vector.
  for (const MulCandidate &C : Candidates)
    rewriteMul(C);

  // We replaced instructions but added or removed no blocks or branches, so
  // analyses that only depend on the CFG (dominator tree, loop info) stay valid.
  PreservedAnalyses PA;
  PA.preserveSet<CFGAnalyses>();
  return PA;
}
