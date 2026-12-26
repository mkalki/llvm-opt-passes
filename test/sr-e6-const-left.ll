; E6: the constant on the left is handled too (mul is commutative).
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o - | %FileCheck %s

; CHECK-LABEL: define i32 @const_left(
; CHECK-NEXT:    %r = shl i32 %x, 4
; CHECK-NEXT:    ret i32 %r
define i32 @const_left(i32 %x) {
  %r = mul i32 16, %x
  ret i32 %r
}

; Same constant on the right gives the same result.
; CHECK-LABEL: define i32 @const_right(
; CHECK-NEXT:    %r = shl i32 %x, 4
; CHECK-NEXT:    ret i32 %r
define i32 @const_right(i32 %x) {
  %r = mul i32 %x, 16
  ret i32 %r
}
