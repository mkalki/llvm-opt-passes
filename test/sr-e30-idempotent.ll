; E30 for custom-strength-red alone: a second run changes nothing. The input has
; a mul, a udiv and a urem that all get rewritten, and one of each that must stay,
; so the second run has both rewritten and untouched instructions to look at.
;
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o %t.once.ll
; RUN: %FileCheck %s --input-file=%t.once.ll
; Two passes in one opt process equal one pass.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,custom-strength-red,verify' -S %s -o %t.twice.ll
; RUN: diff %t.once.ll %t.twice.ll
; The saved output through a fresh opt process is unchanged. (-I ignores the
; ModuleID comment, which holds the input file name and so differs.)
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %t.once.ll -o %t.again.ll
; RUN: diff -I '^; ModuleID' %t.once.ll %t.again.ll
;
; CHECK-LABEL: define i32 @rewritten(
; CHECK-NEXT:    %m = shl i32 %x, 3
; CHECK-NEXT:    %d = lshr i32 %x, 4
; CHECK-NEXT:    %r = and i32 %x, 31
; CHECK-NEXT:    %s1 = add i32 %m, %d
; CHECK-NEXT:    %s2 = add i32 %s1, %r
; CHECK-NEXT:    ret i32 %s2
define i32 @rewritten(i32 %x) {
  %m = mul i32 %x, 8
  %d = udiv i32 %x, 16
  %r = urem i32 %x, 32
  %s1 = add i32 %m, %d
  %s2 = add i32 %s1, %r
  ret i32 %s2
}

; Not powers of two, a signed division and a division by one: all stay.
; CHECK-LABEL: define i32 @untouched(
; CHECK-NEXT:    %m = mul i32 %x, 3
; CHECK-NEXT:    %d = udiv i32 %x, 5
; CHECK-NEXT:    %r = urem i32 %x, 1
; CHECK-NEXT:    %q = sdiv i32 %x, 8
; CHECK-NEXT:    %s1 = add i32 %m, %d
; CHECK-NEXT:    %s2 = add i32 %s1, %r
; CHECK-NEXT:    %s3 = add i32 %s2, %q
; CHECK-NEXT:    ret i32 %s3
define i32 @untouched(i32 %x) {
  %m = mul i32 %x, 3
  %d = udiv i32 %x, 5
  %r = urem i32 %x, 1
  %q = sdiv i32 %x, 8
  %s1 = add i32 %m, %d
  %s2 = add i32 %s1, %r
  %s3 = add i32 %s2, %q
  ret i32 %s3
}
