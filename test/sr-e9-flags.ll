; E9: nsw/nuw on the mul are dropped on the shl. {{$}} anchors the end of the
; line, so a trailing flag or extra text would fail the match.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o - | %FileCheck %s --implicit-check-not=" nsw " --implicit-check-not=" nuw "

; CHECK-LABEL: define i32 @flags_nsw(
; CHECK-NEXT:    %r = shl i32 %x, 3{{$}}
define i32 @flags_nsw(i32 %x) {
  %r = mul nsw i32 %x, 8
  ret i32 %r
}

; CHECK-LABEL: define i32 @flags_nuw(
; CHECK-NEXT:    %r = shl i32 %x, 3{{$}}
define i32 @flags_nuw(i32 %x) {
  %r = mul nuw i32 %x, 8
  ret i32 %r
}

; CHECK-LABEL: define i32 @flags_both(
; CHECK-NEXT:    %r = shl i32 %x, 3{{$}}
define i32 @flags_both(i32 %x) {
  %r = mul nuw nsw i32 %x, 8
  ret i32 %r
}
