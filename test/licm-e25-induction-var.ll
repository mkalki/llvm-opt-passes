; E25: the induction variable is a PHI of the loop. A PHI is never invariant,
; and neither is anything computed from it, directly or through a chain.
; Only %inv, which does not touch the PHI, is reported.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm' -disable-output %s 2>&1 | %FileCheck %s --implicit-check-not='would hoist'

; CHECK-LABEL: licm: function @induction_var
; CHECK-NEXT: licm:   loop %loop (depth 1), preheader %entry
; CHECK-NEXT: licm:     would hoist: %inv = mul i32 %a, 3
; CHECK-NEXT: licm: @induction_var: 1 loops, 0 skipped, 1 would hoist
define void @induction_var(ptr %p, i32 %a, i32 %n) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %inv = mul i32 %a, 3
  %uses_iv = add i32 %i, %a
  %uses_iv2 = mul i32 %uses_iv, %inv
  %g = getelementptr i32, ptr %p, i32 %i
  store i32 %uses_iv2, ptr %g
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

; A second PHI whose incoming values are all invariant is still not reported:
; a PHI selects by incoming edge, so it depends on the loop's control flow.
; Its user is not reported either.
; CHECK-LABEL: licm: function @phi_of_invariants
; CHECK-NEXT: licm:   loop %loop (depth 1), preheader %entry
; CHECK-NEXT: licm:     nothing to hoist
; CHECK-NEXT: licm: @phi_of_invariants: 1 loops, 0 skipped, 0 would hoist
define void @phi_of_invariants(ptr %p, i32 %a, i32 %b, i32 %n) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %latch ]
  %sel = phi i32 [ %a, %entry ], [ %b, %latch ]
  %user = add i32 %sel, 1
  store i32 %user, ptr %p
  br label %latch
latch:
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}
