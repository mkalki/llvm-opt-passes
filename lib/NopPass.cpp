#include "Passes.h"
#include "llvm/IR/Function.h"
#include "llvm/Support/raw_ostream.h"

using namespace llvm;

PreservedAnalyses custom::NopPass::run(Function &F, FunctionAnalysisManager &) {
  // F.getName() returns a StringRef with the function's name (no '@').
  // errs() is LLVM's stderr stream; stdout stays reserved for the printed IR.
  errs() << "custom-nop: " << F.getName() << "\n";
  // We changed nothing, so every cached analysis is still valid.
  return PreservedAnalyses::all();
}
