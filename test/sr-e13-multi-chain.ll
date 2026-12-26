; E13: several multiplies in one block and a chain ((x*2)*4) are all rewritten.
; Nothing is skipped because of iterator invalidation, and the chain's second
; shl uses the first shl (not the erased mul).
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o - | %FileCheck %s --implicit-check-not="= mul "

; CHECK-LABEL: define i32 @multi(
; CHECK-NEXT:    %a = shl i32 %x, 1
; CHECK-NEXT:    %b = shl i32 %y, 4
; CHECK-NEXT:    %c = shl i32 %x, 10
; CHECK-NEXT:    %s = add i32 %a, %b
; CHECK-NEXT:    %t = add i32 %s, %c
; CHECK-NEXT:    ret i32 %t
define i32 @multi(i32 %x, i32 %y) {
  %a = mul i32 %x, 2
  %b = mul i32 %y, 16
  %c = mul i32 %x, 1024
  %s = add i32 %a, %b
  %t = add i32 %s, %c
  ret i32 %t
}

; CHECK-LABEL: define i32 @chain(
; CHECK-NEXT:    %a = shl i32 %x, 1
; CHECK-NEXT:    %b = shl i32 %a, 2
; CHECK-NEXT:    ret i32 %b
define i32 @chain(i32 %x) {
  %a = mul i32 %x, 2
  %b = mul i32 %a, 4
  ret i32 %b
}

; Multiplies in different blocks are all found.
; CHECK-LABEL: define i32 @two_blocks(
; CHECK:         %a = shl i32 %x, 3
; CHECK:       next:
; CHECK-NEXT:    %b = shl i32 %a, 5
define i32 @two_blocks(i32 %x) {
entry:
  %a = mul i32 %x, 8
  br label %next
next:
  %b = mul i32 %a, 32
  ret i32 %b
}
