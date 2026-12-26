; E4: mul x, 1 is 2^0. Decision: leave it alone (the pass needs k >= 1), so we
; never emit "shl x, 0". Folding x*1 to x is a different optimization.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o - | %FileCheck %s --implicit-check-not=shl

; CHECK-LABEL: define i32 @mul_one(
; CHECK-NEXT:    %r = mul i32 %x, 1
; CHECK-NEXT:    ret i32 %r
define i32 @mul_one(i32 %x) {
  %r = mul i32 %x, 1
  ret i32 %r
}
