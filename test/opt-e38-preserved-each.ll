; E38: PreservedAnalyses of each pass, and of custom-opt as a whole.
; Rule: all() when nothing changed; preserveSet<CFGAnalyses>() when something changed.
; Observable effect with -debug-pass-manager:
;   - DominatorTree and LoopInfo are CFG analyses: never invalidated by our passes.
;   - ScalarEvolution is not a CFG analysis: it must be invalidated when a pass changed
;     the function (otherwise the pass wrongly claimed all()), and must NOT be when
;     nothing changed (otherwise the pass wrongly claimed less than all()).
; Functions:
;   @changes   one loop with a `mul` by 8 (strength-red), an invariant add (licm)
;              and a dead add (dce): each pass alone has work to do here.
;   @nothing   one loop, nothing for any pass to do.
;   @no_loop   no loop, nothing for any pass to do.
;
; RUN: %opt -load-pass-plugin=%plugin -passes='require<domtree>,require<loops>,require<scalar-evolution>,custom-strength-red,require<domtree>,require<loops>,require<scalar-evolution>' -debug-pass-manager -disable-output %s 2>&1 | %FileCheck %s --check-prefixes=ALL,SR
; RUN: %opt -load-pass-plugin=%plugin -passes='require<domtree>,require<loops>,require<scalar-evolution>,custom-licm,require<domtree>,require<loops>,require<scalar-evolution>' -debug-pass-manager -disable-output %s 2>&1 | %FileCheck %s --check-prefixes=ALL,LICM
; RUN: %opt -load-pass-plugin=%plugin -passes='require<domtree>,require<loops>,require<scalar-evolution>,custom-dce,require<domtree>,require<loops>,require<scalar-evolution>' -debug-pass-manager -disable-output %s 2>&1 | %FileCheck %s --check-prefixes=ALL,DCE
; The whole pipeline: all three passes run on @changes; the combined result is still
; "CFG preserved", never none().
; RUN: %opt -load-pass-plugin=%plugin -passes='require<domtree>,require<loops>,require<scalar-evolution>,custom-opt,require<domtree>,require<loops>,require<scalar-evolution>' -debug-pass-manager -disable-output %s 2>&1 | %FileCheck %s --check-prefixes=ALL,OPT
; Nothing in the output may mention an invalidation of "all" analyses (what none() causes).
; RUN: %opt -load-pass-plugin=%plugin -passes='require<domtree>,require<loops>,custom-opt' -debug-pass-manager -disable-output %s 2>&1 | %FileCheck %s --check-prefix=NONE --implicit-check-not='Invalidating analysis: DominatorTreeAnalysis' --implicit-check-not='Invalidating analysis: LoopAnalysis'
; NONE: Running pass: custom::DCEPass on changes

; --- @changes: the pass changed the IR ---
; ALL-LABEL: Running pass: RequireAnalysisPass<{{.*}}ScalarEvolutionAnalysis{{.*}}> on changes
; SR:        Running pass: custom::StrengthReductionPass on changes
; LICM:      Running pass: custom::LICMPass on changes
; DCE:       Running pass: custom::DCEPass on changes
; OPT:       Running pass: custom::StrengthReductionPass on changes
; ALL-NOT:   Invalidating analysis: {{DominatorTree|Loop}}Analysis on changes
; ALL:       Invalidating analysis: ScalarEvolutionAnalysis on changes
; OPT:       Running pass: custom::LICMPass on changes
; OPT:       Running pass: custom::DCEPass on changes
; ALL-NOT:   Running analysis: {{DominatorTree|Loop}}Analysis on changes
; ALL:       Running analysis: ScalarEvolutionAnalysis on changes

; --- @nothing and @no_loop: the pass changed nothing, so all() ---
; ALL-LABEL: Running pass: RequireAnalysisPass<{{.*}}ScalarEvolutionAnalysis{{.*}}> on nothing
; SR:        Running pass: custom::StrengthReductionPass on nothing
; LICM:      Running pass: custom::LICMPass on nothing
; DCE:       Running pass: custom::DCEPass on nothing
; OPT:       Running pass: custom::DCEPass on nothing
; ALL-NOT:   Invalidating analysis
; ALL-NOT:   Running analysis
; ALL:       Running pass: RequireAnalysisPass<{{.*}}ScalarEvolutionAnalysis{{.*}}> on nothing

; ALL-LABEL: Running pass: RequireAnalysisPass<{{.*}}ScalarEvolutionAnalysis{{.*}}> on no_loop
; SR:        Running pass: custom::StrengthReductionPass on no_loop
; LICM:      Running pass: custom::LICMPass on no_loop
; DCE:       Running pass: custom::DCEPass on no_loop
; OPT:       Running pass: custom::DCEPass on no_loop
; ALL-NOT:   Invalidating analysis
; ALL-NOT:   Running analysis
; ALL:       Running pass: RequireAnalysisPass<{{.*}}ScalarEvolutionAnalysis{{.*}}> on no_loop

define i32 @changes(i32 %a, i32 %n) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %s = phi i32 [ 0, %entry ], [ %s.next, %loop ]
  %m = mul i32 %i, 8
  %inv = add i32 %a, 7
  %dead = add i32 %s, 99
  %t = add i32 %s, %m
  %s.next = add i32 %t, %inv
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i32 %s.next
}

define i32 @nothing(i32 %n) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %s = phi i32 [ 0, %entry ], [ %s.next, %loop ]
  %s.next = add i32 %s, %i
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i32 %s.next
}

define i32 @no_loop(i32 %x) {
  %y = add i32 %x, 1
  ret i32 %y
}
