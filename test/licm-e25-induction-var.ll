; E25: the induction variable is a PHI of the loop. A PHI is never moved, and
; neither is anything computed from it, directly or through a chain. Only
; %inv, which does not touch the PHI, moves.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,verify' -S %s -o %t.ll 2> %t.err
; RUN: %FileCheck %s --check-prefix=LOG --input-file=%t.err --implicit-check-not='hoist:'
; RUN: %FileCheck %s --check-prefix=IR --input-file=%t.ll
; E30: a second run changes nothing.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,custom-licm,verify' -S %s -o %t2.ll 2> /dev/null
; RUN: diff %t.ll %t2.ll

; LOG-LABEL: licm: function @induction_var
; LOG-NEXT: licm:   loop %loop (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %inv = mul i32 %a, 3
; LOG-NEXT: licm: @induction_var: 1 loops, 0 skipped, 1 hoisted

; IR-LABEL: define void @induction_var(
; IR:       entry:
; IR-NEXT:    %inv = mul i32 %a, 3
; IR-NEXT:    br label %loop
; IR:       loop:
; IR-NEXT:    %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
; IR-NEXT:    %uses_iv = add i32 %i, %a
; IR-NEXT:    %uses_iv2 = mul i32 %uses_iv, %inv
; IR-NEXT:    %g = getelementptr i32, ptr %p, i32 %i
; IR-NEXT:    store i32 %uses_iv2, ptr %g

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

; A second PHI whose incoming values are all invariant still stays: a PHI
; selects by incoming edge, so it depends on the loop's control flow. Its user
; stays too. Nothing moves, so the IR is unchanged.
; LOG-LABEL: licm: function @phi_of_invariants
; LOG-NEXT: licm:   loop %loop (depth 1), preheader %entry
; LOG-NEXT: licm:     nothing to hoist
; LOG-NEXT: licm: @phi_of_invariants: 1 loops, 0 skipped, 0 hoisted

; IR-LABEL: define void @phi_of_invariants(
; IR:       entry:
; IR-NEXT:    br label %loop
; IR:       loop:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    %sel = phi i32 [ %a, %entry ], [ %b, %latch ]
; IR-NEXT:    %user = add i32 %sel, 1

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
