; E24: a chain t1 = a+b; t2 = t1*c. The set is found by a fixed point and is
; printed in dependency order, so t1 comes before t2.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm' -disable-output %s 2>&1 | %FileCheck %s --implicit-check-not='would hoist'

; CHECK-LABEL: licm: function @chain
; CHECK-NEXT: licm:   loop %loop (depth 1), preheader %entry
; CHECK-NEXT: licm:     would hoist: %t1 = add i32 %a, %b
; CHECK-NEXT: licm:     would hoist: %t2 = mul i32 %t1, %c
; CHECK-NEXT: licm: @chain: 1 loops, 0 skipped, 2 would hoist
define void @chain(ptr %p, i32 %a, i32 %b, i32 %c, i32 %n) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %t1 = add i32 %a, %b
  %t2 = mul i32 %t1, %c
  store i32 %t2, ptr %p
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

; Definitions spread over several blocks, written in the file in the opposite
; order to dominance (header, latch, body, defblock). The printed order is
; dependency order. Note: LoopInfo lists a loop's blocks in reverse postorder
; today, so a single sweep already finds this chain (a mutation test with one
; sweep still passes). The repeat-until-no-change loop is kept so correctness
; does not rely on that undocumented order.
; CHECK-LABEL: licm: function @definition_later_in_walk
; CHECK-NEXT: licm:   loop %header (depth 1), preheader %entry
; CHECK-NEXT: licm:     would hoist: %first = add i32 %a, %b
; CHECK-NEXT: licm:     would hoist: %second = mul i32 %first, 3
; CHECK-NEXT: licm:     would hoist: %third = sub i32 %second, %a
; CHECK-NEXT: licm: @definition_later_in_walk: 1 loops, 0 skipped, 3 would hoist
define void @definition_later_in_walk(ptr %p, i32 %a, i32 %b, i32 %n) {
entry:
  br label %header
header:
  %i = phi i32 [ 0, %entry ], [ %i.next, %latch ]
  br label %defblock
latch:
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %header
body:
  %second = mul i32 %first, 3
  %third = sub i32 %second, %a
  store i32 %third, ptr %p
  br label %latch
defblock:
  %first = add i32 %a, %b
  br label %body
exit:
  ret void
}

; The chain stops at a load: the load stays, so its user cannot move either,
; but an independent add next to it still can.
; CHECK-LABEL: licm: function @chain_broken_by_load
; CHECK-NEXT: licm:   loop %loop (depth 1), preheader %entry
; CHECK-NEXT: licm:     would hoist: %indep = add i32 %a, %b
; CHECK-NEXT: licm: @chain_broken_by_load: 1 loops, 0 skipped, 1 would hoist
define void @chain_broken_by_load(ptr %p, i32 %a, i32 %b, i32 %n) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %ld = load i32, ptr %p
  %user = add i32 %ld, %a
  %indep = add i32 %a, %b
  store i32 %user, ptr %p
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}
