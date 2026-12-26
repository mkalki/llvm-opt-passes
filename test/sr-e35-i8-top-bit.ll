; E35: on i8 the constant -128 is the bits 0x80, which is 2^7 read as unsigned, so
; `mul i8 %x, -128` becomes `shl i8 %x, 7` (correct modulo 2^8). Contrast: -8 is
; 0xF8, not a power of two, so `mul i8 %x, -8` stays (E5). The second run must
; change nothing (E30).
;
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o %t.once.ll
; RUN: %FileCheck %s --input-file=%t.once.ll --implicit-check-not='mul i8 %x, -128' --implicit-check-not='mul i8 -128' --implicit-check-not='shl i8 %x, 3'
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %t.once.ll -o %t.twice.ll
; (-I ignores the ModuleID comment, which holds the input file name and so differs.)
; RUN: diff -I '^; ModuleID' %t.once.ll %t.twice.ll
;
; CHECK-LABEL: define i8 @top_bit(
; CHECK-NEXT:    %r = shl i8 %x, 7
; CHECK-NEXT:    ret i8 %r
define i8 @top_bit(i8 %x) {
  %r = mul i8 %x, -128
  ret i8 %r
}

; CHECK-LABEL: define i8 @minus_eight(
; CHECK-NEXT:    %r = mul i8 %x, -8
; CHECK-NEXT:    ret i8 %r
define i8 @minus_eight(i8 %x) {
  %r = mul i8 %x, -8
  ret i8 %r
}

; The constant on the left is the same constant (E6).
; CHECK-LABEL: define i8 @top_bit_left(
; CHECK-NEXT:    %r = shl i8 %x, 7
; CHECK-NEXT:    ret i8 %r
define i8 @top_bit_left(i8 %x) {
  %r = mul i8 -128, %x
  ret i8 %r
}
