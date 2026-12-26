// custom-licm: hoists loop-invariant, safe instructions into the preheader.
//
//   LI = LoopInfo, DT = DominatorTree (both from the FunctionAnalysisManager)
//   for each loop L, innermost first:
//     preheader = L->getLoopPreheader()
//     if there is none: print why, skip L                         (E21)
//     set = {}                                       (phase 1: no IR changes)
//     repeat until nothing is added:                              (fixed point)
//       for each instruction I in L:
//         if I may be hoisted by kind (not a PHI or terminator, no memory read,
//            no side effects, safe to speculate)
//         and every operand is "available" in the preheader:
//           add I to set
//     for each I in set, in the order it was added:  (phase 2: move)
//       print "hoist", move I to just before the preheader's terminator
//   nothing moved in any loop? -> all()  else -> preserve CFG analyses
//
// The set is in dependency order (an instruction is added only after all its
// in-loop operands), so moving in that order keeps every definition above its
// users in the preheader.
//
// Innermost first matters (E28): an instruction moved into an inner loop's
// preheader is now in a block of the outer loop, so the outer loop's own
// sweep can move it again, up to the outer preheader.
//
// An operand is available in the preheader if it is not an instruction
// (constant, argument, global), or an instruction outside L that dominates the
// preheader, or an instruction already in the set.
//
// The set only holds instructions that can really move. A pure "invariant"
// check would also accept `%u = add %t, 1` where `%t` is a load that stays in
// the loop, and `%u` cannot move while `%t` stays.
#include "Passes.h"
#include "llvm/ADT/STLExtras.h"
#include "llvm/ADT/SetVector.h"
#include "llvm/Analysis/LoopInfo.h"
#include "llvm/Analysis/ValueTracking.h"
#include "llvm/IR/Dominators.h"
#include "llvm/IR/Instructions.h"
#include "llvm/Support/raw_ostream.h"
using namespace llvm;

namespace {

// The per-instruction rule (R4), without looking at operands.
bool mayHoistByKind(const Instruction &I) {
  // A PHI picks a value per incoming edge, so it depends on the loop's own
  // control flow. A terminator ends a block and cannot leave it.
  if (isa<PHINode>(I) || I.isTerminator())
    return false;
  // No loads or other memory readers: a store in the loop may change the value
  // (no alias analysis in this project). No stores, throwing or non-returning
  // calls either.
  if (I.mayReadFromMemory() || I.mayHaveSideEffects())
    return false;
  // True if running I where it is NOT supposed to run is harmless. Catches
  // sdiv/udiv/srem/urem by a divisor that may be zero (E22): the preheader runs
  // even when the loop body never does. No context instruction is passed, so
  // the answer does not depend on facts true only inside the loop.
  return isSafeToSpeculativelyExecute(&I);
}

// Is the value Op usable at the end of the preheader, given what we have
// decided to hoist so far?
bool isAvailable(Value *Op, const Loop &L, const DominatorTree &DT,
                 const Instruction *PreheaderTerm,
                 const SetVector<Instruction *> &Set) {
  auto *OpInst = dyn_cast<Instruction>(Op);
  if (!OpInst)
    return true; // constant, argument, global
  if (L.contains(OpInst))
    return Set.count(OpInst) != 0; // defined in the loop: only if it moves too
  // Defined outside the loop. It must already be computed when the preheader
  // ends. A definition that reaches a use inside the loop dominates the
  // header, so this should always be true; dominates() makes it a checked fact.
  return DT.dominates(OpInst, PreheaderTerm);
}

// Phase 1. Fixed point over the loop's instructions. The result is in
// dependency order: an instruction comes after every instruction it uses,
// which is the order phase 2 moves them in.
SetVector<Instruction *> findHoistable(const Loop &L, const DominatorTree &DT,
                                       const Instruction *PreheaderTerm) {
  SetVector<Instruction *> Set;
  bool Added = true;
  while (Added) {
    Added = false;
    // Nothing is modified here, so iterating the blocks is safe. L.blocks()
    // includes the blocks of inner loops (and their preheaders), so an
    // instruction already moved to an inner preheader is seen again here.
    for (BasicBlock *BB : L.blocks())
      for (Instruction &I : *BB) {
        if (Set.count(&I) || !mayHoistByKind(I))
          continue;
        bool AllAvailable = all_of(I.operands(), [&](const Use &U) {
          return isAvailable(U.get(), L, DT, PreheaderTerm, Set);
        });
        if (AllAvailable) {
          Set.insert(&I);
          Added = true;
        }
      }
  }
  return Set;
}

// "%name" for a named block, "%<number>" for an unnamed one.
void printBlock(const BasicBlock *BB) { BB->printAsOperand(errs(), false); }

} // namespace

PreservedAnalyses custom::LICMPass::run(Function &F, FunctionAnalysisManager &AM) {
  // getResult computes the analysis if it is not cached and returns a reference
  // to the cached result. LoopInfo says which blocks form which loop.
  LoopInfo &LI = AM.getResult<LoopAnalysis>(F);
  // DominatorTree answers "does A dominate B" (every path from entry to B goes
  // through A). Used to check that operands are available in the preheader.
  DominatorTree &DT = AM.getResult<DominatorTreeAnalysis>(F);

  errs() << "licm: function @" << F.getName() << "\n";

  // getLoopsInPreorder lists every loop, a parent before its children.
  // Reversed, every child comes before its parent: innermost first.
  auto Loops = LI.getLoopsInPreorder();
  unsigned Skipped = 0, Hoisted = 0;
  for (Loop *L : reverse(Loops)) {
    errs() << "licm:   loop ";
    printBlock(L->getHeader());
    errs() << " (depth " << L->getLoopDepth() << ")";

    // The preheader is the single block outside the loop that branches only to
    // the header. Null if the header has several outside predecessors, or the
    // one predecessor also branches elsewhere. Hoisting needs a place that runs
    // once before the loop and nowhere else, so without one we skip (E21).
    BasicBlock *Preheader = L->getLoopPreheader();
    if (!Preheader) {
      errs() << ": skipped, no preheader\n";
      ++Skipped;
      continue;
    }
    errs() << ", preheader ";
    printBlock(Preheader);
    errs() << "\n";

    // getTerminator returns the last instruction of the block (the branch to
    // the header); hoisted code is inserted right before it.
    Instruction *PreheaderTerm = Preheader->getTerminator();
    auto Set = findHoistable(*L, DT, PreheaderTerm);
    if (Set.empty())
      errs() << "licm:     nothing to hoist\n";

    // Phase 2. The set is complete, so moving now cannot affect the scan.
    for (Instruction *I : Set) {
      errs() << "licm:     hoist:" << *I << "\n";
      // moveBefore unlinks I from its block and re-inserts it just before
      // PreheaderTerm. I keeps its operands and its users (same Value), so no
      // replaceAllUsesWith is needed. No block or edge changes.
      I->moveBefore(PreheaderTerm);
    }
    Hoisted += Set.size();
  }

  errs() << "licm: @" << F.getName() << ": " << Loops.size() << " loops, " << Skipped
         << " skipped, " << Hoisted << " hoisted\n";
  if (Hoisted == 0)
    return PreservedAnalyses::all(); // nothing moved (E38)
  // Instructions moved between existing blocks; the CFG is unchanged, so
  // DominatorTree and LoopInfo stay valid. Every other analysis is invalidated.
  PreservedAnalyses PA;
  PA.preserveSet<CFGAnalyses>();
  return PA;
}
