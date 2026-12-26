; E38: preserved analyses. When custom-licm moves something it returns
; preserveSet<CFGAnalyses>(): DominatorTree and LoopInfo stay cached, other
; function analyses (here ScalarEvolution) are invalidated. When it moves
; nothing it returns all(): nothing is invalidated, with or without loops.
; (This file was licm-analysis-only.ll in Prompt 6; the same two functions are
; kept, now checked for the hoisting behaviour.)
;
; -debug-pass-manager prints "Running analysis" when an analysis is computed
; and "Invalidating analysis" when a pass result throws a cached one away.
; RUN: %opt -load-pass-plugin=%plugin -passes='require<domtree>,require<loops>,require<scalar-evolution>,custom-licm,require<domtree>,require<loops>,require<scalar-evolution>,verify' -debug-pass-manager -disable-output %s 2>&1 | %FileCheck %s --check-prefix=PM
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,verify' -S %s -o %t.ll 2> %t.err
; RUN: %FileCheck %s --check-prefix=LOG --input-file=%t.err --implicit-check-not='hoist:'
; RUN: %FileCheck %s --check-prefix=IR --input-file=%t.ll

; Changing run: only ScalarEvolution is invalidated and recomputed.
; PM:      Running pass: custom::LICMPass on has_loop
; PM-NOT:  Invalidating analysis: {{DominatorTree|Loop}}Analysis
; PM:      Invalidating analysis: ScalarEvolutionAnalysis on has_loop
; PM-NOT:  Invalidating analysis: {{DominatorTree|Loop}}Analysis
; PM-NOT:  Running analysis: {{DominatorTree|Loop}}Analysis on has_loop
; PM:      Running analysis: ScalarEvolutionAnalysis on has_loop
; PM-NOT:  Running analysis: {{DominatorTree|Loop}}Analysis on has_loop
; Loop, nothing moved: nothing is invalidated, nothing recomputed.
; PM:      Running pass: custom::LICMPass on loop_no_invariant
; PM-NOT:  Invalidating analysis
; PM-NOT:  Running analysis
; PM:      Running pass: RequireAnalysisPass<{{.*}}ScalarEvolutionAnalysis{{.*}}> on loop_no_invariant
; No loop: same.
; PM:      Running pass: custom::LICMPass on no_loop
; PM-NOT:  Invalidating analysis
; PM-NOT:  Running analysis
; PM:      Running pass: RequireAnalysisPass<{{.*}}ScalarEvolutionAnalysis{{.*}}> on no_loop

; LOG:      licm: function @has_loop
; LOG-NEXT: licm:   loop %loop (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %inv = add i32 %a, 1
; LOG-NEXT: licm: @has_loop: 1 loops, 0 skipped, 1 hoisted
; LOG:      licm: function @loop_no_invariant
; LOG-NEXT: licm:   loop %loop (depth 1), preheader %entry
; LOG-NEXT: licm:     nothing to hoist
; LOG-NEXT: licm: @loop_no_invariant: 1 loops, 0 skipped, 0 hoisted
; LOG:      licm: function @no_loop
; LOG-NEXT: licm: @no_loop: 0 loops, 0 skipped, 0 hoisted

; IR-LABEL: define void @has_loop(
; IR:       entry:
; IR-NEXT:    %inv = add i32 %a, 1
; IR-NEXT:    br label %loop
; IR:       loop:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    store i32 %inv, ptr %p
; IR-LABEL: define void @loop_no_invariant(
; IR:       loop:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    %v = add i32 %i, %a
; IR-LABEL: define i32 @no_loop(
; IR-NEXT:    %y = add i32 %x, 1
; IR-NEXT:    ret i32 %y

define void @has_loop(ptr %p, i32 %a, i32 %n) {
entry:
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %inv = add i32 %a, 1
  store i32 %inv, ptr %p
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

define void @loop_no_invariant(ptr %p, i32 %a, i32 %n) {
entry:
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %v = add i32 %i, %a
  store i32 %v, ptr %p
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

define i32 @no_loop(i32 %x) {
  %y = add i32 %x, 1
  ret i32 %y
}
