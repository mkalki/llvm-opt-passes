; The analysis changes nothing: the printed IR is identical to the input, and
; the pass returns PreservedAnalyses::all(), so no analysis is invalidated.
; Without a loop the pass prints a header and a summary only.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm' -S %s -o %t.out 2>%t.err
; RUN: %opt -S %s -o %t.in
; RUN: diff %t.in %t.out
; RUN: %FileCheck %s --check-prefix=NOLOOP --input-file=%t.err --implicit-check-not='would hoist'
; Invalidation messages appear only when a pass does not preserve an analysis.
; RUN: %opt -load-pass-plugin=%plugin -passes='require<domtree>,custom-licm' -debug-pass-manager -disable-output %s 2>&1 | %FileCheck %s --check-prefix=PRESERVED --implicit-check-not='Invalidating analysis'
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,verify' -disable-output %s

; NOLOOP: licm: function @has_loop
; NOLOOP: licm:   loop %loop (depth 1), preheader %entry
; NOLOOP: licm:     would hoist: %inv = add i32 %a, 1
; NOLOOP: licm: @has_loop: 1 loops, 0 skipped, 1 would hoist
; NOLOOP: licm: function @no_loop
; NOLOOP-NEXT: licm: @no_loop: 0 loops, 0 skipped, 0 would hoist

; PRESERVED: Running analysis: DominatorTreeAnalysis on has_loop
; PRESERVED: Running pass: custom::LICMPass on has_loop
; PRESERVED-NOT: Running analysis: DominatorTreeAnalysis on has_loop
; PRESERVED: Running pass: custom::LICMPass on no_loop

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

define i32 @no_loop(i32 %x) {
  %y = add i32 %x, 1
  ret i32 %y
}
