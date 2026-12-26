// custom-licm, Prompt 6: ANALYSIS ONLY. It never changes the IR.
//
//   LI = LoopInfo, DT = DominatorTree (both from the FunctionAnalysisManager)
//   for each loop L, innermost first:
//     preheader = L->getLoopPreheader()
//     if there is none: print why, skip L                         (E21)
//     set = {}
//     repeat until nothing is added:                              (fixed point)
//       for each instruction I in L:
//         if I may be hoisted by kind (not a PHI or terminator, no memory read,
//            no side effects, safe to speculate)
//         and every operand is "available" in the preheader:
//           add I to set
//     print every instruction in set as "would hoist"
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
bool isAvailable(const Value *Op, const Loop &L, const DominatorTree &DT,
                 const Instruction *PreheaderTerm,
                 const SetVector<const Instruction *> &Set) {
  const auto *OpInst = dyn_cast<Instruction>(Op);
  if (!OpInst)
    return true; // constant, argument, global
  if (L.contains(OpInst))
    return Set.count(OpInst) != 0; // defined in the loop: only if it moves too
  // Defined outside the loop. It must already be computed when the preheader
  // ends. A definition that reaches a use inside the loop dominates the
  // header, so this should always be true; dominates() makes it a checked fact.
  return DT.dominates(OpInst, PreheaderTerm);
}

// Fixed point over the loop's instructions. The result is in dependency order:
// an instruction comes after every instruction it uses, which is the order
// the later hoisting step needs.
SetVector<const Instruction *> findHoistable(const Loop &L, const DominatorTree &DT,
                                             const Instruction *PreheaderTerm) {
  SetVector<const Instruction *> Set;
  bool Added = true;
  while (Added) {
    Added = false;
    // Nothing is modified here, so iterating the blocks is safe. L.blocks()
    // includes the blocks of inner loops, so an instruction of an inner loop
    // that is invariant in the outer loop too is found for the outer loop.
    for (const BasicBlock *BB : L.blocks())
      for (const Instruction &I : *BB) {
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
  unsigned Skipped = 0, WouldHoist = 0;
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

    // getTerminator returns the last instruction of the block; hoisted code
    // would be inserted right before it.
    auto Set = findHoistable(*L, DT, Preheader->getTerminator());
    if (Set.empty())
      errs() << "licm:     nothing to hoist\n";
    for (const Instruction *I : Set)
      errs() << "licm:     would hoist:" << *I << "\n";
    WouldHoist += Set.size();
  }

  errs() << "licm: @" << F.getName() << ": " << Loops.size() << " loops, " << Skipped
         << " skipped, " << WouldHoist << " would hoist\n";
  // Nothing was changed, so every analysis is still valid.
  return PreservedAnalyses::all();
}
