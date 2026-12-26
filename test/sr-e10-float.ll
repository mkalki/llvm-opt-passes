; E10 (negative): floating-point multiplies (fmul) are skipped.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o - | %FileCheck %s --implicit-check-not=shl

; CHECK-LABEL: define float @fmul_f32(
; CHECK-NEXT:    %r = fmul float %x, 8.000000e+00
define float @fmul_f32(float %x) {
  %r = fmul float %x, 8.0
  ret float %r
}

; CHECK-LABEL: define double @fmul_f64(
; CHECK-NEXT:    %r = fmul double %x, 2.000000e+00
define double @fmul_f64(double %x) {
  %r = fmul double %x, 2.0
  ret double %r
}
