; E19: KNOWN LIMITATION, recorded as current behaviour. custom-dce does NOT
; remove a dead cycle. In a cycle every member is used by another member, so no
; member ever has an empty use list. If a later change makes custom-dce handle
; this (mark and sweep), the CHECK lines below must be flipped on purpose.
;
; Part 1: our pass keeps the cycle.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-dce,verify' -S %s -o - | %FileCheck %s --check-prefix=OURS
; Part 2: LLVM's own non-aggressive "dce" has the same limitation.
; RUN: %opt -passes='dce,verify' -S %s -o - | %FileCheck %s --check-prefix=OURS
; Part 3: LLVM's aggressive "adce" removes the cycles. This shows the cycle is
; really dead and that only our algorithm (use-count based) cannot see it.
; RUN: %opt -passes='adce,verify' -S %s -o - | %FileCheck %s --check-prefix=ADCE

; A phi and an add feed each other; nothing else uses them.
; OURS-LABEL: define i32 @cycle(
; OURS:         %i = phi i32 [ 0, %entry ], [ %next, %loop ]
; OURS:         %next = add i32 %i, 1
; ADCE-LABEL: define i32 @cycle(
; ADCE-NOT:     phi
; ADCE-NOT:     add
; ADCE:         ret i32 %x
define i32 @cycle(i32 %x, i1 %c) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %next, %loop ]
  %next = add i32 %i, 1
  br i1 %c, label %loop, label %exit
exit:
  ret i32 %x
}

; The smallest cycle: a phi whose only user is itself.
; OURS-LABEL: define i32 @self_phi(
; OURS:         %p = phi i32 [ 0, %entry ], [ %p, %loop ]
; ADCE-LABEL: define i32 @self_phi(
; ADCE-NOT:     phi
; ADCE:         ret i32 %x
define i32 @self_phi(i32 %x, i1 %c) {
entry:
  br label %loop
loop:
  %p = phi i32 [ 0, %entry ], [ %p, %loop ]
  br i1 %c, label %loop, label %exit
exit:
  ret i32 %x
}

; Partly removable: %tail only reads the cycle, nothing reads %tail. It is
; removed. The cycle itself stays (its members still have users after that).
; OURS-LABEL: define i32 @cycle_with_tail(
; OURS:         %j = phi i32
; OURS:         %jn = add i32 %j, 1
; OURS-NOT:     %tail
; ADCE-LABEL: define i32 @cycle_with_tail(
; ADCE-NOT:     phi
; ADCE:         ret i32 %x
define i32 @cycle_with_tail(i32 %x, i1 %c) {
entry:
  br label %loop
loop:
  %j = phi i32 [ 0, %entry ], [ %jn, %loop ]
  %jn = add i32 %j, 1
  %tail = mul i32 %jn, 7
  br i1 %c, label %loop, label %exit
exit:
  ret i32 %x
}
