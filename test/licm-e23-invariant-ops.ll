; E23: add, mul, shl, icmp and GEP whose operands are all loop-invariant are
; reported as "would hoist". custom-licm only analyses: the IR is not changed.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm' -disable-output %s 2>&1 | %FileCheck %s --implicit-check-not='would hoist'

; CHECK-LABEL: licm: function @invariant_ops
; CHECK-NEXT: licm:   loop %loop (depth 1), preheader %entry
; CHECK-NEXT: licm:     would hoist: %a1 = add i32 %a, %b
; CHECK-NEXT: licm:     would hoist: %m1 = mul i32 %a, 7
; CHECK-NEXT: licm:     would hoist: %s1 = shl i32 %b, 3
; CHECK-NEXT: licm:     would hoist: %c1 = icmp slt i32 %a, %b
; CHECK-NEXT: licm:     would hoist: %g1 = getelementptr i32, ptr %p, i32 %a
; CHECK-NEXT: licm: @invariant_ops: 1 loops, 0 skipped, 5 would hoist
define void @invariant_ops(ptr %p, i32 %a, i32 %b, i32 %n) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %a1 = add i32 %a, %b
  %m1 = mul i32 %a, 7
  %s1 = shl i32 %b, 3
  %c1 = icmp slt i32 %a, %b
  %g1 = getelementptr i32, ptr %p, i32 %a
  store i32 %a1, ptr %g1
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}

; Kept in the loop: not invariant, or not safe to move. Only the add of two
; constants-and-arguments is reported. A divisor that may be zero (E22), a load,
; an opaque call and a store are never in the set, and neither is anything that
; depends on one of them.
; CHECK-LABEL: licm: function @not_hoistable
; CHECK-NEXT: licm:   loop %loop (depth 1), preheader %entry
; CHECK-NEXT: licm:     would hoist: %ok = add i32 %a, 1
; CHECK-NEXT: licm:     would hoist: %safediv = sdiv i32 %a, 7
; CHECK-NEXT: licm: @not_hoistable: 1 loops, 0 skipped, 2 would hoist
declare i32 @opaque(i32)
define void @not_hoistable(ptr %p, i32 %a, i32 %d, i32 %n) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %ok = add i32 %a, 1
  %safediv = sdiv i32 %a, 7
  %baddiv = sdiv i32 %a, %d
  %baddiv2 = udiv i32 %a, %d
  %ld = load i32, ptr %p
  %dep = add i32 %ld, 1
  %call = call i32 @opaque(i32 %a)
  %depcall = add i32 %call, 1
  store i32 %ok, ptr %p
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret void
}
