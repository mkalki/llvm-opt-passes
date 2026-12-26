; E11 (negative): sdiv and srem by a power of two must NOT be rewritten.
; sdiv -7, 2 is -3 (round toward zero); ashr -7, 1 is -4 (round toward -inf).
; srem -7, 2 is -1; and -7, 1 is 1.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o - | %FileCheck %s --implicit-check-not=lshr --implicit-check-not=ashr --implicit-check-not=" and " --implicit-check-not=shl

; The exact case from the task: constant operands, still not rewritten.
; CHECK-LABEL: define i32 @sdiv_minus7_by_2(
; CHECK-NEXT:    %r = sdiv i32 -7, 2
define i32 @sdiv_minus7_by_2() {
  %r = sdiv i32 -7, 2
  ret i32 %r
}

; CHECK-LABEL: define i32 @sdiv8(
; CHECK-NEXT:    %r = sdiv i32 %x, 8
define i32 @sdiv8(i32 %x) {
  %r = sdiv i32 %x, 8
  ret i32 %r
}

; CHECK-LABEL: define i32 @srem8(
; CHECK-NEXT:    %r = srem i32 %x, 8
define i32 @srem8(i32 %x) {
  %r = srem i32 %x, 8
  ret i32 %r
}

; CHECK-LABEL: define i32 @sdiv_exact(
; CHECK-NEXT:    %r = sdiv exact i32 %x, 4
define i32 @sdiv_exact(i32 %x) {
  %r = sdiv exact i32 %x, 4
  ret i32 %r
}
