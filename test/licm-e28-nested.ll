; E28: nested loops. Loops are visited innermost first. Everything invariant in
; the inner loop moves to the inner preheader. The inner preheader is a block
; of the outer loop, so the outer pass sees those instructions again: what is
; invariant in the outer loop too moves on to the outer preheader, what uses
; the outer induction variable stays in the inner preheader.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,verify' -S %s -o %t.ll 2> %t.err
; RUN: %FileCheck %s --check-prefix=LOG --input-file=%t.err --implicit-check-not='hoist:'
; RUN: %FileCheck %s --check-prefix=IR --input-file=%t.ll
; E30: a second run changes nothing.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,custom-licm,verify' -S %s -o %t2.ll 2> /dev/null
; RUN: diff %t.ll %t2.ll

; LOG-LABEL: licm: function @nested
; LOG-NEXT: licm:   loop %inner (depth 2), preheader %inner.ph
; LOG-NEXT: licm:     hoist: %inner_only = add i32 %j2, %a
; LOG-NEXT: licm:     hoist: %both = mul i32 %a, %b
; LOG-NEXT: licm:     hoist: %sum = add i32 %inner_only, %both
; LOG-NEXT: licm:   loop %outer (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %both = mul i32 %a, %b
; LOG-NEXT: licm: @nested: 2 loops, 0 skipped, 4 hoisted

; IR-LABEL: define void @nested(
; IR:       entry:
; IR-NEXT:    %both = mul i32 %a, %b
; IR-NEXT:    br label %outer
; IR:       outer:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    %j2 = mul i32 %i, 2
; IR-NEXT:    br label %inner.ph
; IR:       inner.ph:
; IR-NEXT:    %inner_only = add i32 %j2, %a
; IR-NEXT:    %sum = add i32 %inner_only, %both
; IR-NEXT:    br label %inner
; IR:       inner:
; IR-NEXT:    %j = phi i32
; IR-NEXT:    %sum2 = add i32 %sum, %j
; IR-NEXT:    store i32 %sum2, ptr %p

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

; Three levels: %x3 moves one level per loop, from %l3 to %l3.ph (in %l2), to
; %l2.ph (in %l1), to %entry.
; LOG-LABEL: licm: function @three_deep
; LOG-NEXT: licm:   loop %l3 (depth 3), preheader %l3.ph
; LOG-NEXT: licm:     hoist: %x3 = add i32 %a, 3
; LOG-NEXT: licm:   loop %l2 (depth 2), preheader %l2.ph
; LOG-NEXT: licm:     hoist: %x3 = add i32 %a, 3
; LOG-NEXT: licm:   loop %l1 (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %x3 = add i32 %a, 3
; LOG-NEXT: licm: @three_deep: 3 loops, 0 skipped, 3 hoisted

; IR-LABEL: define void @three_deep(
; IR:       entry:
; IR-NEXT:    %x3 = add i32 %a, 3
; IR-NEXT:    br label %l1
; IR:       l2.ph:
; IR-NEXT:    br label %l2
; IR:       l3.ph:
; IR-NEXT:    br label %l3
; IR:       l3:
; IR-NEXT:    %i3 = phi i32
; IR-NEXT:    store i32 %x3, ptr %p

define void @three_deep(ptr %p, i32 %a, i32 %n) {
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

; Two sibling loops in sequence: each moves its own invariant to its own
; preheader. Siblings are visited in reverse order of appearance (harmless).
; LOG-LABEL: licm: function @siblings
; LOG-NEXT: licm:   loop %second (depth 1), preheader %second.ph
; LOG-NEXT: licm:     hoist: %y = mul i32 %a, 5
; LOG-NEXT: licm:   loop %first (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %x = add i32 %a, 1
; LOG-NEXT: licm: @siblings: 2 loops, 0 skipped, 2 hoisted

; IR-LABEL: define void @siblings(
; IR:       entry:
; IR-NEXT:    %x = add i32 %a, 1
; IR-NEXT:    br label %first
; IR:       second.ph:
; IR-NEXT:    %y = mul i32 %a, 5
; IR-NEXT:    br label %second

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
