; E15 (negative side): only the dead part of a chain goes. %c is used by the
; return, so it stays and so does %a. %d and %e only feed each other and
; nothing live uses them, so they go.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-dce,verify' -S %s -o - | %FileCheck %s

; CHECK-LABEL: define i32 @partial(
; CHECK-NEXT:    %a = add i32 %x, 1
; CHECK-NEXT:    %c = mul i32 %a, 3
; CHECK-NEXT:    ret i32 %c
define i32 @partial(i32 %x) {
  %a = add i32 %x, 1
  %c = mul i32 %a, 3
  %d = add i32 %a, 5
  %e = shl i32 %d, 1
  ret i32 %c
}

; Dead code in a block other than the one holding its operand's definition.
; CHECK-LABEL: define i32 @two_blocks(
; CHECK:         %a = add i32 %x, 1
; CHECK-NEXT:    br label %next
; CHECK:       next:
; CHECK-NEXT:    ret i32 %a
define i32 @two_blocks(i32 %x) {
  %a = add i32 %x, 1
  %dead0 = mul i32 %a, 9
  br label %next
next:
  %dead1 = add i32 %dead0, %a
  ret i32 %a
}

; Nothing dead: the pass must change nothing and report that (all analyses preserved).
; CHECK-LABEL: define i32 @nothing_dead(
; CHECK-NEXT:    %a = add i32 %x, 1
; CHECK-NEXT:    ret i32 %a
define i32 @nothing_dead(i32 %x) {
  %a = add i32 %x, 1
  ret i32 %a
}
