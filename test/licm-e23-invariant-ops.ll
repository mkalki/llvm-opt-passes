; E23: add, mul, shl, icmp and GEP whose operands are all loop-invariant are
; moved to the preheader, in their original order. Divisions by a value that
; may be zero (E22), a load (E26), an opaque call (E27) and everything that
; depends on one of them stay in the loop.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,verify' -S %s -o %t.ll 2> %t.err
; RUN: %FileCheck %s --check-prefix=LOG --input-file=%t.err --implicit-check-not='hoist:'
; RUN: %FileCheck %s --check-prefix=IR --input-file=%t.ll
; E30: a second run changes nothing.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,custom-licm,verify' -S %s -o %t2.ll 2> /dev/null
; RUN: diff %t.ll %t2.ll

; LOG-LABEL: licm: function @invariant_ops
; LOG-NEXT: licm:   loop %loop (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %a1 = add i32 %a, %b
; LOG-NEXT: licm:     hoist: %m1 = mul i32 %a, 7
; LOG-NEXT: licm:     hoist: %s1 = shl i32 %b, 3
; LOG-NEXT: licm:     hoist: %c1 = icmp slt i32 %a, %b
; LOG-NEXT: licm:     hoist: %g1 = getelementptr i32, ptr %p, i32 %a
; LOG-NEXT: licm: @invariant_ops: 1 loops, 0 skipped, 5 hoisted

; IR-LABEL: define void @invariant_ops(
; IR:       entry:
; IR-NEXT:    %a1 = add i32 %a, %b
; IR-NEXT:    %m1 = mul i32 %a, 7
; IR-NEXT:    %s1 = shl i32 %b, 3
; IR-NEXT:    %c1 = icmp slt i32 %a, %b
; IR-NEXT:    %g1 = getelementptr i32, ptr %p, i32 %a
; IR-NEXT:    br label %loop
; IR:       loop:
; IR-NEXT:    %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
; IR-NEXT:    store i32 %a1, ptr %g1
; IR-NEXT:    %i.next = add i32 %i, 1
; IR-NEXT:    %done = icmp eq i32 %i.next, %n
; IR-NEXT:    br i1 %done, label %exit, label %loop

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

; Only %ok and %safediv (divisor 7, never zero, never -1) move. A divisor that
; may be zero, a load, an opaque call and a store stay, and so does anything
; that uses one of them.
; LOG-LABEL: licm: function @not_hoistable
; LOG-NEXT: licm:   loop %loop (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %ok = add i32 %a, 1
; LOG-NEXT: licm:     hoist: %safediv = sdiv i32 %a, 7
; LOG-NEXT: licm: @not_hoistable: 1 loops, 0 skipped, 2 hoisted

; IR-LABEL: define void @not_hoistable(
; IR:       entry:
; IR-NEXT:    %ok = add i32 %a, 1
; IR-NEXT:    %safediv = sdiv i32 %a, 7
; IR-NEXT:    br label %loop
; IR:       loop:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    %baddiv = sdiv i32 %a, %d
; IR-NEXT:    %baddiv2 = udiv i32 %a, %d
; IR-NEXT:    %ld = load i32, ptr %p
; IR-NEXT:    %dep = add i32 %ld, 1
; IR-NEXT:    %call = call i32 @opaque(i32 %a)
; IR-NEXT:    %depcall = add i32 %call, 1
; IR-NEXT:    store i32 %ok, ptr %p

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
