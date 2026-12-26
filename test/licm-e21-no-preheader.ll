; E21: a loop without a preheader is skipped and the reason is printed. Nothing
; is reported for it, even though %inv would otherwise be hoistable.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm' -disable-output %s 2>&1 | %FileCheck %s --implicit-check-not='would hoist'

; Two blocks outside the loop branch to the header: no single entry block.
; CHECK-LABEL: licm: function @two_outside_preds
; CHECK-NEXT: licm:   loop %header (depth 1): skipped, no preheader
; CHECK-NEXT: licm: @two_outside_preds: 1 loops, 1 skipped, 0 would hoist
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
; is not in loop-simplify form). A hoisted instruction placed there would also
; run on the path that skips the loop, so this is not a preheader either.
; CHECK-LABEL: licm: function @guarded_loop
; CHECK-NEXT: licm:   loop %header (depth 1): skipped, no preheader
; CHECK-NEXT: licm: @guarded_loop: 1 loops, 1 skipped, 0 would hoist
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

; An inner loop without a preheader is skipped, the outer loop (which has one)
; is still analysed. %both is invariant in the outer loop.
; CHECK-LABEL: licm: function @inner_skipped_outer_analysed
; CHECK-NEXT: licm:   loop %inner (depth 2): skipped, no preheader
; CHECK-NEXT: licm:   loop %outer (depth 1), preheader %entry
; CHECK-NEXT: licm:     would hoist: %both = mul i32 %a, %a
; CHECK-NEXT: licm: @inner_skipped_outer_analysed: 2 loops, 1 skipped, 1 would hoist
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
