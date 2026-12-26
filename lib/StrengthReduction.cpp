// custom-strength-red, scalar integers only, k >= 1:
//   mul  x, 2^k  ->  shl  x, k
//   udiv x, 2^k  ->  lshr x, k
//   urem x, 2^k  ->  and  x, 2^k - 1
// sdiv and srem are deliberately NOT touched (rounding differs for negatives).
//
// Two phases, because erasing an instruction while iterating its basic block
// invalidates the iterator:
//   1. collect: scan every instruction, remember the ones to rewrite
//   2. mutate:  rewrite each remembered instruction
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
// One instruction (mul, udiv or urem) to rewrite.
// We store the INDEX of the variable operand, not a Value* to it. In the chain
// b = (x*2)*4 the variable operand of the second mul is the first mul. Rewriting
// the first mul erases it, and replaceAllUsesWith updates b's operand to the new
// shl. A stored Value* would still point at the erased mul (dangling pointer);
// re-reading the operand at rewrite time gets the updated value.
struct Candidate {
  BinaryOperator *Inst;
  unsigned VarOperandIdx;        // 0 or 1: which operand is "x"
  unsigned ShiftAmount;          // k, with 2^k == the constant operand
  Instruction::BinaryOps Opcode; // Mul, UDiv or URem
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
  // logBase2() returns k for 2^k. k == 0 means "by 1": left alone (E4).
  unsigned K = Val.logBase2();
  if (K == 0)
    return std::nullopt;
  return K;
}
// Returns a candidate if I is "mul x, 2^k", "mul 2^k, x", "udiv x, 2^k" or
// "urem x, 2^k" on a scalar integer.
std::optional<Candidate> matchCandidate(Instruction &I) {
  // BinaryOperator covers add, mul, udiv, ...; fmul is a different opcode.
  auto *BO = dyn_cast<BinaryOperator>(&I);
  if (!BO)
    return std::nullopt;
  Instruction::BinaryOps Op = BO->getOpcode();
  if (Op != Instruction::Mul && Op != Instruction::UDiv &&
      Op != Instruction::URem)
    return std::nullopt; // sdiv and srem end here: never rewritten (E11)
  // isIntegerTy() is false for vector types such as <4 x i32> (E10).
  if (!BO->getType()->isIntegerTy())
    return std::nullopt;
  // Constant on the right is the common form; check it first. For udiv/urem
  // it is the only form: "udiv 8, x" is not a shift of x.
  if (auto K = powerOfTwoShift(BO->getOperand(1)))
    return Candidate{BO, 0, *K, Op};
  // mul is commutative, so a constant on the left works the same way (E6).
  if (Op == Instruction::Mul)
    if (auto K = powerOfTwoShift(BO->getOperand(0)))
      return Candidate{BO, 1, *K, Op};
  return std::nullopt;
}
void rewrite(const Candidate &C) {
  BinaryOperator *Old = C.Inst;
  // Read the operand NOW (see the comment on Candidate).
  Value *X = Old->getOperand(C.VarOperandIdx);
  // IRBuilder constructed with an instruction inserts new code just before it.
  IRBuilder<> Builder(Old);
  Value *New;
  if (C.Opcode == Instruction::URem) {
    // getLowBitsSet(width, k) is the APInt 2^k - 1 (k low bits set), e.g. 7
    // for k = 3. "x urem 2^k" is exactly those low bits of x. The APInt
    // overload of ConstantInt::get works for any width, including i128.
    APInt Mask = APInt::getLowBitsSet(Old->getType()->getIntegerBitWidth(),
                                      C.ShiftAmount);
    New = Builder.CreateAnd(X, ConstantInt::get(Old->getContext(), Mask));
  } else {
    // The shift amount must have the same type as x (i8 shifts by an i8, E7).
    Value *Amount = ConstantInt::get(Old->getType(), C.ShiftAmount);
    // CreateShl / CreateLShr build the instruction with no flags, so nsw/nuw
    // (mul) and exact (udiv) are dropped (E9). Dropping flags is always safe:
    // it can only make the result less poisonous.
    // lshr is the LOGICAL shift: it fills with zeros, which matches unsigned
    // division. (ashr fills with the sign bit and would be wrong here.)
    New = C.Opcode == Instruction::Mul ? Builder.CreateShl(X, Amount)
                                       : Builder.CreateLShr(X, Amount);
  }
  // takeName moves the name "%r" from the old instruction to the new one, so
  // the output IR (and our FileCheck tests) keep readable names.
  New->takeName(Old);
  // Every user of the old instruction now uses the new one instead.
  Old->replaceAllUsesWith(New);
  // The old instruction has no uses left; remove it from its block and free it.
  Old->eraseFromParent();
}
} // namespace
PreservedAnalyses custom::StrengthReductionPass::run(Function &F,
                                                    FunctionAnalysisManager &) {
  // Phase 1: collect. No IR is changed inside these loops.
  SmallVector<Candidate, 8> Candidates;
  for (BasicBlock &BB : F)
    for (Instruction &I : BB)
      if (auto C = matchCandidate(I))
        Candidates.push_back(*C);
  if (Candidates.empty())
    return PreservedAnalyses::all(); // nothing changed
  // Phase 2: mutate. Erasing one instruction does not affect the other
  // candidates: each is a different instruction, and we iterate our own vector.
  for (const Candidate &C : Candidates)
    rewrite(C);
  // We replaced instructions but added or removed no blocks or branches, so
  // analyses that only depend on the CFG (dominator tree, loop info) stay valid.
  PreservedAnalyses PA;
  PA.preserveSet<CFGAnalyses>();
  return PA;
}
