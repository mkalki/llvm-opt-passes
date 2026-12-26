; E39 + E41: the combined pipeline custom-opt (strength-red, licm, dce).
;  - E39: runs with -verify-each, so the verifier runs after every pass of the
;    pipeline, and once more at the end with an explicit verify.
;  - E41: custom-opt twice gives the same IR as custom-opt once.
; The input is built so that the three passes have to cooperate:
;   @interplay  `urem %a, 8` is invariant and unused: strength-red makes it an
;               `and`, licm hoists it, dce removes it (it ends up nowhere; any order of
;               the three passes gives this same IR, the order is pinned by the ORDER check).
;               `mul %a, 16` is invariant and used: it becomes a `shl` in the preheader.
;   @nested     an inner-loop invariant that must reach the OUTER preheader.
;   @dead_in_loop  a dead chain in a loop, and a load that must stay.
;
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-opt' -verify-each -S %s -o %t.once.ll
; RUN: %opt -passes=verify -disable-output %t.once.ll
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-opt,custom-opt' -verify-each -S %s -o %t.twice.ll
; RUN: %opt -passes=verify -disable-output %t.twice.ll
; RUN: diff %t.once.ll %t.twice.ll
; Running the saved output through a fresh opt process gives the same file again.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-opt' -verify-each -S %t.once.ll -o %t.again.ll
; (-I ignores the ModuleID comment, which holds the input file name and so differs.)
; RUN: diff -I '^; ModuleID' %t.once.ll %t.again.ll
; RUN: %FileCheck %s --input-file=%t.once.ll
; The pipeline order is the one registered: three passes, in that order, per function.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-opt' -debug-pass-manager -disable-output %s 2>&1 | %FileCheck %s --check-prefix=ORDER
; ORDER:      Running pass: custom::StrengthReductionPass on interplay
; ORDER:      Running pass: custom::LICMPass on interplay
; ORDER:      Running pass: custom::DCEPass on interplay

; CHECK-LABEL: define i32 @interplay(
; CHECK:       entry:
; CHECK-NEXT:    %big = shl i32 %a, 4
; CHECK-NEXT:    br label %loop
; CHECK:       loop:
; CHECK-NEXT:    %i = phi i32
; CHECK-NEXT:    %s = phi i32
; CHECK-NEXT:    %s.next = add i32 %s, %big
; CHECK-NEXT:    %i.next = add i32 %i, 1
; CHECK-NEXT:    %done = icmp eq i32 %i.next, %n
; CHECK-NEXT:    br i1 %done, label %exit, label %loop
; CHECK-NOT:   urem
; CHECK-NOT:   = and
define i32 @interplay(i32 %a, i32 %n) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %s = phi i32 [ 0, %entry ], [ %s.next, %loop ]
  %unused = urem i32 %a, 8
  %big = mul i32 %a, 16
  %s.next = add i32 %s, %big
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i32 %s.next
}

; The inner `shl %a, 3` is invariant in both loops, so it ends in the outer preheader.
; CHECK-LABEL: define i32 @nested(
; CHECK:       entry:
; CHECK-NEXT:    %k = shl i32 %a, 3
; CHECK-NEXT:    br label %outer
; CHECK:       inner:
; CHECK-NEXT:    %j = phi i32
; CHECK-NEXT:    %acc = phi i32
; CHECK-NEXT:    %acc.next = add i32 %acc, %k
; CHECK-NOT:   shl
define i32 @nested(i32 %a, i32 %n) {
entry:
  br label %outer
outer:
  %i = phi i32 [ 0, %entry ], [ %i.next, %outer.latch ]
  %sum = phi i32 [ 0, %entry ], [ %acc.next, %outer.latch ]
  br label %inner
inner:
  %j = phi i32 [ 0, %outer ], [ %j.next, %inner ]
  %acc = phi i32 [ %sum, %outer ], [ %acc.next, %inner ]
  %k = mul i32 %a, 8
  %acc.next = add i32 %acc, %k
  %j.next = add i32 %j, 1
  %jdone = icmp eq i32 %j.next, %n
  br i1 %jdone, label %outer.latch, label %inner
outer.latch:
  %i.next = add i32 %i, 1
  %idone = icmp eq i32 %i.next, %n
  br i1 %idone, label %exit, label %outer
exit:
  ret i32 %acc.next
}

; The dead chain (%d1, %d2) is removed; the load stays (it reads memory), and so
; does its user.
; CHECK-LABEL: define i32 @dead_in_loop(
; CHECK:       loop:
; CHECK-NEXT:    %i = phi i32
; CHECK-NEXT:    %v = load i32, ptr %p
; CHECK-NEXT:    %w = lshr i32 %v, 2
; CHECK-NEXT:    store i32 %w, ptr %p
; CHECK-NEXT:    %i.next = add i32 %i, 1
; CHECK-NOT:   %d1
; CHECK-NOT:   %d2
define i32 @dead_in_loop(ptr %p, i32 %n) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %d1 = mul i32 %i, 4
  %d2 = add i32 %d1, 1
  %v = load i32, ptr %p
  %w = udiv i32 %v, 4
  store i32 %w, ptr %p
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop
exit:
  ret i32 %i.next
}
