// custom-dce: worklist dead code elimination.
//
//   worklist = every instruction in the function
//   while worklist is not empty:
//     I = pop
//     if I is not dead: continue
//     ops = I's operands that are instructions      <- copied BEFORE the erase
//     erase I
//     push ops                                      <- they may have just become dead
//
// Known limitation (E19): a dead cycle, e.g. a phi that feeds an add that feeds
// the phi, is never removed. Each member has a use (the other member), so none
// is ever "dead". Removing cycles needs mark-and-sweep ("aggressive" DCE).
//
// custom-dce-crosscheck (same file) changes nothing. For every instruction it
// prints our verdict next to LLVM's isInstructionTriviallyDead, so a test can
// see where the two agree and where they differ.
#include "Passes.h"
#include "llvm/ADT/SetVector.h"
#include "llvm/ADT/SmallVector.h"
#include "llvm/IR/Instruction.h"
#include "llvm/IR/IntrinsicInst.h"
#include "llvm/Support/Casting.h"
#include "llvm/Support/raw_ostream.h"
#include "llvm/Transforms/Utils/Local.h"
using namespace llvm;

// Our rule (R3): no uses, not a terminator, no side effects, and two things
// that "no side effects" does not cover: debug intrinsics and EH pads.
bool custom::isTriviallyDeadForDCE(const Instruction &I) {
  // use_empty() is true when nothing uses the value this instruction produces.
  // Void instructions (store, most calls) never have uses, so this alone is
  // not enough to delete them.
  if (!I.use_empty())
    return false;
  // A terminator ends its block. Erasing it would leave the block malformed (E17).
  if (I.isTerminator())
    return false;
  // isEHPad() is true for landingpad, cleanuppad, catchpad and catchswitch.
  // They must stay at the start of their block for exception handling (E17).
  if (I.isEHPad())
    return false;
  // llvm.dbg.* calls have no uses and are not "side effects" in a useful sense,
  // but deleting them would silently drop debug info (E18).
  if (isa<DbgInfoIntrinsic>(&I))
    return false;
  // mayHaveSideEffects() is true if the instruction may write memory (store,
  // volatile or atomic access, call to a function that may write), may throw,
  // or may not return. Such an instruction must stay even with no uses (E16).
  return !I.mayHaveSideEffects();
}

PreservedAnalyses custom::DCEPass::run(Function &F, FunctionAnalysisManager &) {
  // SmallSetVector: a vector (so we can pop) plus a set (so an instruction is
  // never queued twice). Nothing is erased while this seeding loop runs.
  SmallSetVector<Instruction *, 32> Worklist;
  for (BasicBlock &BB : F)
    for (Instruction &I : BB)
      Worklist.insert(&I);

  bool Changed = false;
  while (!Worklist.empty()) {
    // pop_back_val removes the LAST element and returns it. Seeding in program
    // order means we see the last instruction first, which is usually the
    // user, so chains collapse from the end without much re-queueing.
    // A popped pointer is no longer in the worklist, and only popped
    // instructions are erased, so the worklist never holds a dangling pointer.
    Instruction *I = Worklist.pop_back_val();
    if (!custom::isTriviallyDeadForDCE(*I))
      continue;

    // E20: copy the operands first. After eraseFromParent the instruction is
    // freed, and reading its operand list would be a use-after-free.
    SmallVector<Instruction *, 4> Operands;
    for (Value *Op : I->operands())
      if (auto *OpInst = dyn_cast<Instruction>(Op)) // skips constants, arguments, blocks
        Operands.push_back(OpInst);

    // Unlinks I from its block, drops its uses of its operands, and frees it.
    I->eraseFromParent();
    Changed = true;

    // Each operand lost a user. It may be dead now, so look at it again.
    for (Instruction *OpInst : Operands)
      Worklist.insert(OpInst);
  }

  if (!Changed)
    return PreservedAnalyses::all();
  // Only non-terminator instructions were erased: no block or edge changed, so
  // CFG-only analyses (dominator tree, loop info) stay valid.
  PreservedAnalyses PA;
  PA.preserveSet<CFGAnalyses>();
  return PA;
}

PreservedAnalyses custom::DCECrossCheckPass::run(Function &F,
                                                 FunctionAnalysisManager &) {
  unsigned Total = 0, Disagree = 0;
  for (BasicBlock &BB : F)
    for (Instruction &I : BB) {
      bool Ours = custom::isTriviallyDeadForDCE(I);
      // LLVM's own predicate (llvm/Transforms/Utils/Local.h). Returns true if
      // I has no uses and can be deleted. The second argument (TargetLibraryInfo)
      // is optional; without it, library calls like printf are not recognised.
      bool Theirs = isInstructionTriviallyDead(&I);
      ++Total;
      if (Ours != Theirs)
        ++Disagree;
      errs() << "crosscheck: " << (Ours == Theirs ? "agree   " : "DISAGREE")
             << " ours=" << (Ours ? "dead" : "keep")
             << " llvm=" << (Theirs ? "dead" : "keep") << " |" << I << "\n";
    }
  errs() << "crosscheck: " << F.getName() << ": " << Total << " instructions, "
         << Disagree << " disagreements\n";
  return PreservedAnalyses::all(); // read-only
}
