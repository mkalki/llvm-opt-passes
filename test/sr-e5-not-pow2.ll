; E5 (negative): 0, 3 and -8 are not powers of two when read as unsigned bits
; (-8 on i32 is 0xFFFFFFF8). None of these multiplies may change.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o - | %FileCheck %s --implicit-check-not=shl

; CHECK-LABEL: define i32 @mul_zero(
; CHECK-NEXT:    %r = mul i32 %x, 0
define i32 @mul_zero(i32 %x) {
  %r = mul i32 %x, 0
  ret i32 %r
}

; CHECK-LABEL: define i32 @mul_three(
; CHECK-NEXT:    %r = mul i32 %x, 3
define i32 @mul_three(i32 %x) {
  %r = mul i32 %x, 3
  ret i32 %r
}

; CHECK-LABEL: define i32 @mul_minus_eight(
; CHECK-NEXT:    %r = mul i32 %x, -8
define i32 @mul_minus_eight(i32 %x) {
  %r = mul i32 %x, -8
  ret i32 %r
}

; A variable operand is not a constant at all.
; CHECK-LABEL: define i32 @mul_var(
; CHECK-NEXT:    %r = mul i32 %x, %y
define i32 @mul_var(i32 %x, i32 %y) {
  %r = mul i32 %x, %y
  ret i32 %r
}
