; E24: a chain t1 = a+b; t2 = t1*c. The set is found by a fixed point and is
; moved in dependency order, so t1 lands above t2 in the preheader.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,verify' -S %s -o %t.ll 2> %t.err
; RUN: %FileCheck %s --check-prefix=LOG --input-file=%t.err --implicit-check-not='hoist:'
; RUN: %FileCheck %s --check-prefix=IR --input-file=%t.ll
; E30: a second run changes nothing.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,custom-licm,verify' -S %s -o %t2.ll 2> /dev/null
; RUN: diff %t.ll %t2.ll

; LOG-LABEL: licm: function @chain
; LOG-NEXT: licm:   loop %loop (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %t1 = add i32 %a, %b
; LOG-NEXT: licm:     hoist: %t2 = mul i32 %t1, %c
; LOG-NEXT: licm: @chain: 1 loops, 0 skipped, 2 hoisted

; IR-LABEL: define void @chain(
; IR:       entry:
; IR-NEXT:    %t1 = add i32 %a, %b
; IR-NEXT:    %t2 = mul i32 %t1, %c
; IR-NEXT:    br label %loop
; IR:       loop:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    store i32 %t2, ptr %p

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
; order to dominance (header, latch, body, defblock). The move order is
; dependency order, so the preheader reads first, second, third. Note: LoopInfo
; lists a loop's blocks in reverse postorder today, so a single sweep already
; finds this chain. The repeat-until-no-change loop is kept so correctness
; does not rely on that undocumented order.
; LOG-LABEL: licm: function @definition_later_in_walk
; LOG-NEXT: licm:   loop %header (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %first = add i32 %a, %b
; LOG-NEXT: licm:     hoist: %second = mul i32 %first, 3
; LOG-NEXT: licm:     hoist: %third = sub i32 %second, %a
; LOG-NEXT: licm: @definition_later_in_walk: 1 loops, 0 skipped, 3 hoisted

; IR-LABEL: define void @definition_later_in_walk(
; IR:       entry:
; IR-NEXT:    %first = add i32 %a, %b
; IR-NEXT:    %second = mul i32 %first, 3
; IR-NEXT:    %third = sub i32 %second, %a
; IR-NEXT:    br label %header
; IR:       body:
; IR-NEXT:    store i32 %third, ptr %p
; IR-NEXT:    br label %latch
; IR:       defblock:
; IR-NEXT:    br label %body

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
; LOG-LABEL: licm: function @chain_broken_by_load
; LOG-NEXT: licm:   loop %loop (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %indep = add i32 %a, %b
; LOG-NEXT: licm: @chain_broken_by_load: 1 loops, 0 skipped, 1 hoisted

; IR-LABEL: define void @chain_broken_by_load(
; IR:       entry:
; IR-NEXT:    %indep = add i32 %a, %b
; IR-NEXT:    br label %loop
; IR:       loop:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    %ld = load i32, ptr %p
; IR-NEXT:    %user = add i32 %ld, %a
; IR-NEXT:    store i32 %user, ptr %p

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
