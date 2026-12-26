; E28: nested loops. Loops are visited innermost first, so the inner loop is
; printed before the outer one. An expression that is invariant in the inner
; loop only (it uses the outer induction variable) is reported for the inner
; loop alone. An expression invariant in both is reported for both: it moves to
; the inner preheader first, then again to the outer preheader.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm' -disable-output %s 2>&1 | %FileCheck %s --implicit-check-not='would hoist'

; CHECK-LABEL: licm: function @nested
; CHECK-NEXT: licm:   loop %inner (depth 2), preheader %inner.ph
; CHECK-NEXT: licm:     would hoist: %inner_only = add i32 %j2, %a
; CHECK-NEXT: licm:     would hoist: %both = mul i32 %a, %b
; CHECK-NEXT: licm:     would hoist: %sum = add i32 %inner_only, %both
; CHECK-NEXT: licm:   loop %outer (depth 1), preheader %entry
; CHECK-NEXT: licm:     would hoist: %both = mul i32 %a, %b
; CHECK-NEXT: licm: @nested: 2 loops, 0 skipped, 4 would hoist
define void @nested(ptr %p, i32 %a, i32 %b, i32 %n) {
entry:
  br label %outer
outer:
  %i = phi i32 [ 0, %entry ], [ %i.next, %outer.latch ]
  %j2 = mul i32 %i, 2
  br label %inner.ph
inner.ph:
  br label %inner
inner:
  %j = phi i32 [ 0, %inner.ph ], [ %j.next, %inner ]
  %inner_only = add i32 %j2, %a
  %both = mul i32 %a, %b
  %sum = add i32 %inner_only, %both
  %sum2 = add i32 %sum, %j
  store i32 %sum2, ptr %p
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

; Three levels, and two sibling loops inside one parent. Order is innermost
; first: each child before its parent. The siblings come in reverse order of
; appearance, which is harmless.
; CHECK-LABEL: licm: function @three_deep_and_siblings
; CHECK-NEXT: licm:   loop %l3 (depth 3), preheader %l3.ph
; CHECK-NEXT: licm:     would hoist: %x3 = add i32 %a, 3
; CHECK-NEXT: licm:   loop %l2 (depth 2), preheader %l2.ph
; CHECK-NEXT: licm:     would hoist: %x3 = add i32 %a, 3
; CHECK-NEXT: licm:   loop %l1 (depth 1), preheader %entry
; CHECK-NEXT: licm:     would hoist: %x3 = add i32 %a, 3
; CHECK-NEXT: licm: @three_deep_and_siblings: 3 loops, 0 skipped, 3 would hoist
define void @three_deep_and_siblings(ptr %p, i32 %a, i32 %n) {
entry:
  br label %l1
l1:
  %i1 = phi i32 [ 0, %entry ], [ %i1.next, %l1.latch ]
  br label %l2.ph
l2.ph:
  br label %l2
l2:
  %i2 = phi i32 [ 0, %l2.ph ], [ %i2.next, %l2.latch ]
  br label %l3.ph
l3.ph:
  br label %l3
l3:
  %i3 = phi i32 [ 0, %l3.ph ], [ %i3.next, %l3 ]
  %x3 = add i32 %a, 3
  store i32 %x3, ptr %p
  %i3.next = add i32 %i3, 1
  %d3 = icmp eq i32 %i3.next, %n
  br i1 %d3, label %l2.latch, label %l3
l2.latch:
  %i2.next = add i32 %i2, 1
  %d2 = icmp eq i32 %i2.next, %n
  br i1 %d2, label %l1.latch, label %l2
l1.latch:
  %i1.next = add i32 %i1, 1
  %d1 = icmp eq i32 %i1.next, %n
  br i1 %d1, label %exit, label %l1
exit:
  ret void
}

; Two sibling loops in sequence: each is analysed on its own.
; CHECK-LABEL: licm: function @siblings
; CHECK-NEXT: licm:   loop %second (depth 1), preheader %second.ph
; CHECK-NEXT: licm:     would hoist: %y = mul i32 %a, 5
; CHECK-NEXT: licm:   loop %first (depth 1), preheader %entry
; CHECK-NEXT: licm:     would hoist: %x = add i32 %a, 1
; CHECK-NEXT: licm: @siblings: 2 loops, 0 skipped, 2 would hoist
define void @siblings(ptr %p, i32 %a, i32 %n) {
entry:
  br label %first
first:
  %i = phi i32 [ 0, %entry ], [ %i.next, %first ]
  %x = add i32 %a, 1
  store i32 %x, ptr %p
  %i.next = add i32 %i, 1
  %d = icmp eq i32 %i.next, %n
  br i1 %d, label %second.ph, label %first
second.ph:
  br label %second
second:
  %k = phi i32 [ 0, %second.ph ], [ %k.next, %second ]
  %y = mul i32 %a, 5
  store i32 %y, ptr %p
  %k.next = add i32 %k, 1
  %e = icmp eq i32 %k.next, %n
  br i1 %e, label %exit, label %second
exit:
  ret void
}
