; E11 (positive): udiv x, 2^k -> lshr x, k ; urem x, 2^k -> and x, 2^k - 1.
; exact on udiv is dropped. i128 checks the mask for a wide type.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o - | %FileCheck %s --implicit-check-not="= udiv" --implicit-check-not="= urem"

; CHECK-LABEL: define i32 @udiv8(
; CHECK-NEXT:    %r = lshr i32 %x, 3
define i32 @udiv8(i32 %x) {
  %r = udiv i32 %x, 8
  ret i32 %r
}

; CHECK-LABEL: define i32 @urem8(
; CHECK-NEXT:    %r = and i32 %x, 7
define i32 @urem8(i32 %x) {
  %r = urem i32 %x, 8
  ret i32 %r
}

; CHECK-LABEL: define i32 @udiv_exact(
; CHECK-NEXT:    %r = lshr i32 %x, 2
define i32 @udiv_exact(i32 %x) {
  %r = udiv exact i32 %x, 4
  ret i32 %r
}

; 2^31 on i32: shift by 31, mask 0x7FFFFFFF.
; CHECK-LABEL: define i32 @udiv_int_min(
; CHECK-NEXT:    %r = lshr i32 %x, 31
define i32 @udiv_int_min(i32 %x) {
  %r = udiv i32 %x, 2147483648
  ret i32 %r
}

; CHECK-LABEL: define i32 @urem_int_min(
; CHECK-NEXT:    %r = and i32 %x, 2147483647
define i32 @urem_int_min(i32 %x) {
  %r = urem i32 %x, 2147483648
  ret i32 %r
}

; CHECK-LABEL: define i8 @urem_i8(
; CHECK-NEXT:    %r = and i8 %x, 15
define i8 @urem_i8(i8 %x) {
  %r = urem i8 %x, 16
  ret i8 %r
}

; CHECK-LABEL: define i128 @udiv_i128(
; CHECK-NEXT:    %r = lshr i128 %x, 100
define i128 @udiv_i128(i128 %x) {
  %r = udiv i128 %x, 1267650600228229401496703205376
  ret i128 %r
}

; CHECK-LABEL: define i128 @urem_i128(
; CHECK-NEXT:    %r = and i128 %x, 1267650600228229401496703205375
define i128 @urem_i128(i128 %x) {
  %r = urem i128 %x, 1267650600228229401496703205376
  ret i128 %r
}

; Chain: both rewritten, the second must use the first one's new value.
; CHECK-LABEL: define i32 @chain(
; CHECK-NEXT:    %a = lshr i32 %x, 1
; CHECK-NEXT:    %b = and i32 %a, 3
define i32 @chain(i32 %x) {
  %a = udiv i32 %x, 2
  %b = urem i32 %a, 4
  ret i32 %b
}
