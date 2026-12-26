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

// custom-licm (analysis only for now): finds the loop-invariant instructions that
// could be hoisted into each loop preheader and prints them to stderr.
// Never changes the IR, so it returns PreservedAnalyses::all().
struct LICMPass : llvm::PassInfoMixin<LICMPass> {
  llvm::PreservedAnalyses run(llvm::Function &F, llvm::FunctionAnalysisManager &AM);
};
} // namespace custom

#endif
