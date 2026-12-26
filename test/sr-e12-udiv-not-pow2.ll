; E12 (negative): udiv/urem by 0, 1, 3, -8 or a variable, constant on the left,
; and vector operands are untouched. (udiv x, 0 is immediate UB; it must stay
; so the optimizer neither hides nor invents behaviour.)
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o - | %FileCheck %s --implicit-check-not=lshr --implicit-check-not=" and " --implicit-check-not=shl

; CHECK-LABEL: define i32 @udiv_zero(
; CHECK-NEXT:    %r = udiv i32 %x, 0
define i32 @udiv_zero(i32 %x) {
  %r = udiv i32 %x, 0
  ret i32 %r
}

; CHECK-LABEL: define i32 @urem_zero(
; CHECK-NEXT:    %r = urem i32 %x, 0
define i32 @urem_zero(i32 %x) {
  %r = urem i32 %x, 0
  ret i32 %r
}

; Power of two but k = 0: left alone, like mul by 1 (E4).
; CHECK-LABEL: define i32 @udiv_one(
; CHECK-NEXT:    %r = udiv i32 %x, 1
define i32 @udiv_one(i32 %x) {
  %r = udiv i32 %x, 1
  ret i32 %r
}

; CHECK-LABEL: define i32 @urem_one(
; CHECK-NEXT:    %r = urem i32 %x, 1
define i32 @urem_one(i32 %x) {
  %r = urem i32 %x, 1
  ret i32 %r
}

; CHECK-LABEL: define i32 @udiv_three(
; CHECK-NEXT:    %r = udiv i32 %x, 3
define i32 @udiv_three(i32 %x) {
  %r = udiv i32 %x, 3
  ret i32 %r
}

; -8 is 0xFFFFFFF8 as unsigned bits: not a power of two.
; CHECK-LABEL: define i32 @urem_minus8(
; CHECK-NEXT:    %r = urem i32 %x, -8
define i32 @urem_minus8(i32 %x) {
  %r = urem i32 %x, -8
  ret i32 %r
}

; CHECK-LABEL: define i32 @udiv_var(
; CHECK-NEXT:    %r = udiv i32 %x, %y
define i32 @udiv_var(i32 %x, i32 %y) {
  %r = udiv i32 %x, %y
  ret i32 %r
}

; Constant dividend: "8 / x" is not a shift of x.
; CHECK-LABEL: define i32 @udiv_const_left(
; CHECK-NEXT:    %r = udiv i32 8, %x
define i32 @udiv_const_left(i32 %x) {
  %r = udiv i32 8, %x
  ret i32 %r
}

; CHECK-LABEL: define i32 @urem_const_left(
; CHECK-NEXT:    %r = urem i32 8, %x
define i32 @urem_const_left(i32 %x) {
  %r = urem i32 8, %x
  ret i32 %r
}

; CHECK-LABEL: define <4 x i32> @udiv_vector(
; CHECK-NEXT:    %r = udiv <4 x i32> %x, <i32 8, i32 8, i32 8, i32 8>
define <4 x i32> @udiv_vector(<4 x i32> %x) {
  %r = udiv <4 x i32> %x, <i32 8, i32 8, i32 8, i32 8>
  ret <4 x i32> %r
}
