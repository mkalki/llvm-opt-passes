#ifndef CUSTOM_OPT_PASSES_H
#define CUSTOM_OPT_PASSES_H

#include "llvm/IR/PassManager.h"

namespace custom {

// custom-nop: prints each function name to stderr, changes nothing.
// Used to prove the plugin loads and runs.
struct NopPass : llvm::PassInfoMixin<NopPass> {
  llvm::PreservedAnalyses run(llvm::Function &F, llvm::FunctionAnalysisManager &AM);
};

// custom-strength-red: rewrites "mul x, 2^k" (k >= 1, scalar integer) to "shl x, k".
struct StrengthReductionPass : llvm::PassInfoMixin<StrengthReductionPass> {
  llvm::PreservedAnalyses run(llvm::Function &F, llvm::FunctionAnalysisManager &AM);
};

} // namespace custom

#endif
