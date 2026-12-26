; E10 (negative): vector multiplies are skipped, even by a splat power of two.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o - | %FileCheck %s --implicit-check-not=shl

; CHECK-LABEL: define <4 x i32> @vec_splat(
; CHECK-NEXT:    %r = mul <4 x i32> %x, <i32 8, i32 8, i32 8, i32 8>
define <4 x i32> @vec_splat(<4 x i32> %x) {
  %r = mul <4 x i32> %x, <i32 8, i32 8, i32 8, i32 8>
  ret <4 x i32> %r
}

; CHECK-LABEL: define <2 x i64> @vec_mixed(
; CHECK-NEXT:    %r = mul <2 x i64> %x, <i64 2, i64 4>
define <2 x i64> @vec_mixed(<2 x i64> %x) {
  %r = mul <2 x i64> %x, <i64 2, i64 4>
  ret <2 x i64> %r
}
