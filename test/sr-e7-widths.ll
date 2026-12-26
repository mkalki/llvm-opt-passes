; E7: every integer width works and the shift amount has the operand's type.
; i1 has no power of two above 1 (its only nonzero value is 1), so it is untouched.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o - | %FileCheck %s

; CHECK-LABEL: define i1 @w1(
; CHECK-NEXT:    %r = mul i1 %x, true
define i1 @w1(i1 %x) {
  %r = mul i1 %x, true
  ret i1 %r
}

; CHECK-LABEL: define i8 @w8(
; CHECK-NEXT:    %r = shl i8 %x, 2
define i8 @w8(i8 %x) {
  %r = mul i8 %x, 4
  ret i8 %r
}

; CHECK-LABEL: define i16 @w16(
; CHECK-NEXT:    %r = shl i16 %x, 10
define i16 @w16(i16 %x) {
  %r = mul i16 %x, 1024
  ret i16 %r
}

; CHECK-LABEL: define i32 @w32(
; CHECK-NEXT:    %r = shl i32 %x, 3
define i32 @w32(i32 %x) {
  %r = mul i32 %x, 8
  ret i32 %r
}

; CHECK-LABEL: define i64 @w64(
; CHECK-NEXT:    %r = shl i64 %x, 40
define i64 @w64(i64 %x) {
  %r = mul i64 %x, 1099511627776
  ret i64 %r
}

; 2^100 = 1267650600228229401496703205376
; CHECK-LABEL: define i128 @w128(
; CHECK-NEXT:    %r = shl i128 %x, 100
define i128 @w128(i128 %x) {
  %r = mul i128 %x, 1267650600228229401496703205376
  ret i128 %r
}
