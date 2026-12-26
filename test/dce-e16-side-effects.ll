; E16: an instruction with no uses but with side effects is kept. The same file
; shows that a plain load, a pure call and an unordered atomic load ARE removed,
; so "kept" is not just "everything is kept".
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-dce,verify' -S %s -o - | %FileCheck %s

declare void @opaque()
declare i32 @opaque_val(i32)
declare i32 @pure(i32) memory(none) nounwind willreturn
declare i32 @pure_may_not_return(i32) memory(none) nounwind

; CHECK-LABEL: define void @kept(
; CHECK:         store i32 1, ptr %p
; CHECK-NEXT:    store volatile i32 2, ptr %p
; CHECK-NEXT:    %v = load volatile i32, ptr %p
; CHECK-NEXT:    %m = load atomic i32, ptr %p monotonic
; CHECK-NEXT:    %s = load atomic i32, ptr %p seq_cst
; CHECK-NEXT:    %x = atomicrmw add ptr %p, i32 1 seq_cst
; CHECK-NEXT:    %c = cmpxchg ptr %p, i32 1, i32 2 seq_cst seq_cst
; CHECK-NEXT:    call void @opaque()
; CHECK-NEXT:    %r = call i32 @opaque_val(i32 3)
; CHECK-NEXT:    %n = call i32 @pure_may_not_return(i32 4)
; CHECK-NEXT:    fence seq_cst
; CHECK-NEXT:    ret void
define void @kept(ptr %p) {
  store i32 1, ptr %p
  store volatile i32 2, ptr %p
  %v = load volatile i32, ptr %p
  %m = load atomic i32, ptr %p monotonic, align 4
  %s = load atomic i32, ptr %p seq_cst, align 4
  %x = atomicrmw add ptr %p, i32 1 seq_cst
  %c = cmpxchg ptr %p, i32 1, i32 2 seq_cst seq_cst
  call void @opaque()
  %r = call i32 @opaque_val(i32 3)
  %n = call i32 @pure_may_not_return(i32 4)
  fence seq_cst
  ret void
}

; A side-effecting instruction keeps its operands alive: %a feeds a kept call.
; CHECK-LABEL: define void @operand_kept(
; CHECK-NEXT:    %a = add i32 %x, 1
; CHECK-NEXT:    %r = call i32 @opaque_val(i32 %a)
; CHECK-NEXT:    ret void
define void @operand_kept(i32 %x) {
  %a = add i32 %x, 1
  %r = call i32 @opaque_val(i32 %a)
  ret void
}

; Removed: no side effects. A non-volatile load, a readnone+willreturn+nounwind
; call, an unordered atomic load, an alloca.
; CHECK-LABEL: define void @removed(
; CHECK-NEXT:    ret void
define void @removed(ptr %p) {
  %slot = alloca i32
  %l = load i32, ptr %p
  %u = load atomic i32, ptr %p unordered, align 4
  %r = call i32 @pure(i32 1)
  ret void
}
