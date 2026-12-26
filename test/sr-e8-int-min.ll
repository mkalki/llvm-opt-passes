; E8: 0x80000000 is 2^31 as unsigned bits. The IR prints it as -2147483648.
; x * 2^31 mod 2^32 == x << 31, so the rewrite is correct.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o - | %FileCheck %s

; CHECK-LABEL: define i32 @int_min(
; CHECK-NEXT:    %r = shl i32 %x, 31
; CHECK-NEXT:    ret i32 %r
define i32 @int_min(i32 %x) {
  %r = mul i32 %x, -2147483648
  ret i32 %r
}
