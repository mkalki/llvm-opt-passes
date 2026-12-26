; E31: custom-opt on functions with nothing to reduce, hoist or remove.
;  - the IR is unchanged (compared with opt's own printing of the input);
;  - no analysis is invalidated, i.e. every pass returned all() and so did the
;    pipeline as a whole (an analysis that was never cached is not invalidated, so
;    the cache is filled first with require<...>);
;  - the output verifies and a second run changes nothing.
; @no_loop has no loop; @loop_only has a loop whose body has nothing to move or reduce
; (an add of the induction variable, a `mul` by 3, a `sdiv` by 2 and a `mul` by 1: all left alone).
;
; RUN: %opt -S %s -o %t.in.ll
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-opt' -verify-each -S %s -o %t.out.ll
; RUN: diff %t.in.ll %t.out.ll
; RUN: %opt -passes=verify -disable-output %t.out.ll
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-opt,custom-opt' -verify-each -S %s -o %t.twice.ll
; RUN: diff %t.out.ll %t.twice.ll
; RUN: %opt -load-pass-plugin=%plugin -passes='require<domtree>,require<loops>,require<scalar-evolution>,custom-opt' -debug-pass-manager -disable-output %s 2>&1 | %FileCheck %s --implicit-check-not='Invalidating analysis'
; CHECK: Running pass: custom::StrengthReductionPass on no_loop
; CHECK: Running pass: custom::LICMPass on no_loop
; CHECK: Running pass: custom::DCEPass on no_loop
; CHECK: Running pass: custom::StrengthReductionPass on loop_only
; CHECK: Running pass: custom::LICMPass on loop_only
; CHECK: Running pass: custom::DCEPass on loop_only

define i32 @no_loop(i32 %x) {
  %y = add i32 %x, 1
  ret i32 %y
}

define i32 @loop_only(i32 %n) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %s = phi i32 [ 0, %entry ], [ %s.next, %loop ]
  %a = mul i32 %i, 3
  %b = sdiv i32 %s, 2
  %c = mul i32 %a, 1
  %t = add i32 %b, %c
  %s.next = add i32 %t, %i
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i32 %s.next
}
