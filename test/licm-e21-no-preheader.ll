; E21: a loop without a preheader is skipped and the reason is printed.
; Nothing moves out of it, even though %inv would otherwise be hoistable.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,verify' -S %s -o %t.ll 2> %t.err
; RUN: %FileCheck %s --check-prefix=LOG --input-file=%t.err --implicit-check-not='hoist:'
; RUN: %FileCheck %s --check-prefix=IR --input-file=%t.ll
; E30: a second run changes nothing.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,custom-licm,verify' -S %s -o %t2.ll 2> /dev/null
; RUN: diff %t.ll %t2.ll

; Two blocks outside the loop branch to the header: no single entry block.
; LOG-LABEL: licm: function @two_outside_preds
; LOG-NEXT: licm:   loop %header (depth 1): skipped, no preheader
; LOG-NEXT: licm: @two_outside_preds: 1 loops, 1 skipped, 0 hoisted

; IR-LABEL: define void @two_outside_preds(
; IR:       entry:
; IR-NEXT:    br i1 %c, label %header, label %side
; IR:       side:
; IR-NEXT:    br label %header
; IR:       header:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    %inv = add i32 %a, 1

define void @two_outside_preds(ptr %p, i1 %c, i32 %a, i32 %n) {
entry:
  br i1 %c, label %header, label %side

side:
  br label %header

header:
  %i = phi i32 [ 0, %entry ], [ 0, %side ], [ %i.next, %header ]
  %inv = add i32 %a, 1
  store i32 %inv, ptr %p
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %header

exit:
  ret void
}

; One outside predecessor, but it also branches to the exit (a guarded loop that
; is not in loop-simplify form). An instruction placed there would also run on
; the path that skips the loop, so this is not a preheader either.
; LOG-LABEL: licm: function @guarded_loop
; LOG-NEXT: licm:   loop %header (depth 1): skipped, no preheader
; LOG-NEXT: licm: @guarded_loop: 1 loops, 1 skipped, 0 hoisted

; IR-LABEL: define void @guarded_loop(
; IR:       entry:
; IR-NEXT:    %skip = icmp eq i32 %n, 0
; IR-NEXT:    br i1 %skip, label %exit, label %header
; IR:       header:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    %inv = add i32 %a, 1

define void @guarded_loop(ptr %p, i32 %a, i32 %n) {
entry:
  %skip = icmp eq i32 %n, 0
  br i1 %skip, label %exit, label %header

header:
  %i = phi i32 [ 0, %entry ], [ %i.next, %header ]
  %inv = add i32 %a, 1
  store i32 %inv, ptr %p
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %header

exit:
  ret void
}

; An inner loop without a preheader is skipped. The outer loop has one
; (%entry), and %both is invariant in the outer loop, so the outer pass moves
; it straight from the inner loop to %entry. This is legal: %entry runs once,
; before the outer loop, and %both only uses an argument.
; LOG-LABEL: licm: function @inner_skipped_outer_analysed
; LOG-NEXT: licm:   loop %inner (depth 2): skipped, no preheader
; LOG-NEXT: licm:   loop %outer (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %both = mul i32 %a, %a
; LOG-NEXT: licm: @inner_skipped_outer_analysed: 2 loops, 1 skipped, 1 hoisted

; IR-LABEL: define void @inner_skipped_outer_analysed(
; IR:       entry:
; IR-NEXT:    %both = mul i32 %a, %a
; IR-NEXT:    br label %outer
; IR:       inner:
; IR-NEXT:    %j = phi i32
; IR-NEXT:    store i32 %both, ptr %p

define void @inner_skipped_outer_analysed(ptr %p, i1 %c, i32 %a, i32 %n) {
entry:
  br label %outer

outer:
  %i = phi i32 [ 0, %entry ], [ %i.next, %outer.latch ]
  br i1 %c, label %inner, label %mid

mid:
  br label %inner

inner:
  %j = phi i32 [ 0, %outer ], [ 0, %mid ], [ %j.next, %inner ]
  %both = mul i32 %a, %a
  store i32 %both, ptr %p
  %j.next = add i32 %j, 1
  %inner.done = icmp eq i32 %j.next, %n
  br i1 %inner.done, label %outer.latch, label %inner

outer.latch:
  %i.next = add i32 %i, 1
  %outer.done = icmp eq i32 %i.next, %n
  br i1 %outer.done, label %exit, label %outer

exit:
  ret void
}
