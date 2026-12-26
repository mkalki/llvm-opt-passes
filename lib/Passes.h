#ifndef CUSTOM_OPT_PASSES_H
#define CUSTOM_OPT_PASSES_H

#include "llvm/IR/Instruction.h"
#include "llvm/IR/PassManager.h"

namespace custom {

// custom-nop: prints each function name to stderr, changes nothing.
// Used to prove the plugin loads and runs.
struct NopPass : llvm::PassInfoMixin<NopPass> {
  llvm::PreservedAnalyses run(llvm::Function &F, llvm::FunctionAnalysisManager &AM);
};

// custom-strength-red (k >= 1, scalar integer, constant 2^k):
//   mul x, 2^k -> shl x, k;  udiv x, 2^k -> lshr x, k;  urem x, 2^k -> and x, 2^k - 1.
// sdiv and srem are never rewritten.
struct StrengthReductionPass : llvm::PassInfoMixin<StrengthReductionPass> {
  llvm::PreservedAnalyses run(llvm::Function &F, llvm::FunctionAnalysisManager &AM);
};

// Our dead-instruction rule, shared by custom-dce and the cross-check pass.
bool isTriviallyDeadForDCE(const llvm::Instruction &I);

// custom-dce: worklist removal of instructions that are unused and side-effect
// free. Known limitation: dead phi cycles stay (see SimpleDCE.cpp).
struct DCEPass : llvm::PassInfoMixin<DCEPass> {
  llvm::PreservedAnalyses run(llvm::Function &F, llvm::FunctionAnalysisManager &AM);
};

// custom-dce-crosscheck: read-only. Prints, per instruction, our verdict and
// LLVM's isInstructionTriviallyDead verdict to stderr.
struct DCECrossCheckPass : llvm::PassInfoMixin<DCECrossCheckPass> {
  llvm::PreservedAnalyses run(llvm::Function &F, llvm::FunctionAnalysisManager &AM);
};

// custom-licm: moves loop-invariant instructions that are safe to speculate and
// do not read memory into each loop's preheader, innermost loop first, and
// prints each move to stderr. Returns all() if nothing moved, otherwise
// preserves the CFG analyses only.
struct LICMPass : llvm::PassInfoMixin<LICMPass> {
  llvm::PreservedAnalyses run(llvm::Function &F, llvm::FunctionAnalysisManager &AM);
};
} // namespace custom

#endif
