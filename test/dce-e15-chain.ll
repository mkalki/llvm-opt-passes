; E15: a dead arithmetic chain is removed completely. Removing the user (%b)
; makes its operand (%a) dead, which is why the pass re-queues operands.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-dce,verify' -S %s -o - | %FileCheck %s --implicit-check-not='= add' --implicit-check-not='= mul'

; Positive: a = x+1; b = a*2, b unused: both removed.
; CHECK-LABEL: define i32 @chain(
; CHECK-NEXT:    ret i32 %x
define i32 @chain(i32 %x) {
  %a = add i32 %x, 1
  %b = mul i32 %a, 2
  ret i32 %x
}

; Positive: a longer chain, and a diamond where %a has two dead users and
; %d uses the same operand twice. Every instruction ends up removed.
; CHECK-LABEL: define i32 @diamond(
; CHECK-NEXT:    ret i32 %x
define i32 @diamond(i32 %x) {
  %a = sub i32 %x, 3
  %b = xor i32 %a, 1
  %c = or i32 %a, 2
  %d = and i32 %b, %c
  %e = xor i32 %d, %d
  ret i32 %x
}
