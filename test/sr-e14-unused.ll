; E14: a multiply whose result is unused is still rewritten and the IR stays
; valid (removing it is DCE's job, not this pass's).
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o - | %FileCheck %s

; CHECK-LABEL: define void @unused(
; CHECK-NEXT:    %r = shl i32 %x, 2
; CHECK-NEXT:    ret void
define void @unused(i32 %x) {
  %r = mul i32 %x, 4
  ret void
}
