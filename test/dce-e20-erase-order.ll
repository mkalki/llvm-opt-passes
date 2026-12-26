; E20: erasing while processing. The pass copies an instruction's operands
; before eraseFromParent and never holds a pointer to an erased instruction.
; These inputs stress that: the same operand used twice, one operand shared by
; many dead users, a long chain whose definitions are queued many times, and
; a user placed before its operand's block in the function's block order.
; Passing proves no crash and a valid result, and the verifier would reject
; any dangling use.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-dce,verify' -S %s -o - | %FileCheck %s --implicit-check-not='= add' --implicit-check-not='= mul'
; Running twice must give the same IR as running once.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-dce' -S %s -o %t.once
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-dce,custom-dce' -S %s -o %t.twice
; RUN: diff %t.once %t.twice

; Same operand twice: %sq = mul %a, %a. The operand list holds %a two times.
; CHECK-LABEL: define i32 @same_operand_twice(
; CHECK-NEXT:    ret i32 %x
define i32 @same_operand_twice(i32 %x) {
  %a = add i32 %x, 1
  %sq = mul i32 %a, %a
  ret i32 %x
}

; Eight chained instructions, all dead: each pop re-queues the one before it.
; CHECK-LABEL: define i32 @long_chain(
; CHECK-NEXT:    ret i32 %x
define i32 @long_chain(i32 %x) {
  %t1 = add i32 %x, 1
  %t2 = add i32 %t1, 1
  %t3 = add i32 %t2, 1
  %t4 = add i32 %t3, 1
  %t5 = add i32 %t4, 1
  %t6 = add i32 %t5, 1
  %t7 = add i32 %t6, 1
  %t8 = add i32 %t7, 1
  ret i32 %x
}

; Block order differs from dominance order: %use_block comes first in the
; function but is dominated by %def_block (reachable via entry -> def -> use).
; CHECK-LABEL: define i32 @block_order(
; CHECK:       entry:
; CHECK-NEXT:    br label %def_block
; CHECK:       use_block:
; CHECK-NEXT:    ret i32 %x
; CHECK:       def_block:
; CHECK-NEXT:    br label %use_block
define i32 @block_order(i32 %x) {
entry:
  br label %def_block
use_block:
  %u = mul i32 %d, 2
  ret i32 %x
def_block:
  %d = add i32 %x, 1
  br label %use_block
}
