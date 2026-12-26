#include "Passes.h"
#include "llvm/Passes/PassBuilder.h"
#include "llvm/Passes/PassPlugin.h"
#include "llvm/Support/Compiler.h"

using namespace llvm;

// Called by opt after dlopen() of the plugin (-load-pass-plugin).
// The lambda registers a callback that opt consults while parsing -passes=...
extern "C" LLVM_ATTRIBUTE_WEAK ::llvm::PassPluginLibraryInfo llvmGetPassPluginInfo() {
  return {LLVM_PLUGIN_API_VERSION, "CustomOptPass", LLVM_VERSION_STRING,
          [](PassBuilder &PB) {
            PB.registerPipelineParsingCallback(
                [](StringRef Name, FunctionPassManager &FPM,
                   ArrayRef<PassBuilder::PipelineElement>) {
                  if (Name == "custom-nop") {
                    FPM.addPass(custom::NopPass());
                    return true; // name handled
                  }
                  if (Name == "custom-strength-red") {
                    FPM.addPass(custom::StrengthReductionPass());
                    return true;
                  }
                  if (Name == "custom-dce") {
                    FPM.addPass(custom::DCEPass());
                    return true;
                  }
                  if (Name == "custom-dce-crosscheck") {
                    FPM.addPass(custom::DCECrossCheckPass());
                    return true;
                  }
                  if (Name == "custom-licm") {
                    FPM.addPass(custom::LICMPass());
                    return true;
                  }
                  if (Name == "custom-opt") {
                    // The combined pipeline. The order is deliberate:
                    //  1. strength reduction first: it rewrites instructions in place;
                    //  2. LICM second, moving invariant instructions into preheaders;
                    //  3. DCE last, as the task specifies. The final IR does not depend on
                    //     this order on our tests (see DESIGN.md Step 8); the only cost is
                    //     that LICM may hoist an instruction DCE then deletes.
                    // addPass() just appends to this FunctionPassManager; each pass
                    // keeps its own PreservedAnalyses, and the manager combines them.
                    FPM.addPass(custom::StrengthReductionPass());
                    FPM.addPass(custom::LICMPass());
                    FPM.addPass(custom::DCEPass());
                    return true;
                  }
                  return false; // E3: unknown name, let opt report it
                });
          }};
}
