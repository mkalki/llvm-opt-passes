; Cross-check: our verdict ("is this instruction dead?") against LLVM's
; isInstructionTriviallyDead on the same IR. custom-dce-crosscheck prints one
; line per instruction to stderr and changes nothing.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-dce-crosscheck' -disable-output %s 2>&1 | %FileCheck %s

declare void @opaque()
declare i32 @pure(i32) memory(none) nounwind willreturn
declare i32 @pure_may_not_return(i32) memory(none) nounwind

; Plain cases where both must say "dead" or both "keep".
; CHECK-LABEL: crosscheck: agree    ours=dead llvm=dead | %a = add i32 %x, 1
; CHECK: crosscheck: agree    ours=keep llvm=keep | %b = add i32 %x, 2
define i32 @arith(i32 %x) {
  %a = add i32 %x, 1
  %b = add i32 %x, 2
  ret i32 %b
}
; CHECK: crosscheck: agree    ours=keep llvm=keep | ret i32 %b
; CHECK: crosscheck: arith: 3 instructions, 0 disagreements

; Side effects: every one of these must be "keep" in both.
; CHECK: crosscheck: agree    ours=keep llvm=keep | store i32 1, ptr %p
; CHECK: crosscheck: agree    ours=keep llvm=keep | store volatile i32 2, ptr %p
; CHECK: crosscheck: agree    ours=keep llvm=keep | %v = load volatile i32, ptr %p
; CHECK: crosscheck: agree    ours=keep llvm=keep | %m = load atomic i32, ptr %p monotonic
; CHECK: crosscheck: agree    ours=keep llvm=keep | %r = atomicrmw add ptr %p, i32 1 seq_cst
; CHECK: crosscheck: agree    ours=keep llvm=keep | call void @opaque()
; CHECK: crosscheck: agree    ours=keep llvm=keep | %n = call i32 @pure_may_not_return(i32 4)
; CHECK: crosscheck: agree    ours=keep llvm=keep | fence seq_cst
; No side effects: both say "dead".
; CHECK: crosscheck: agree    ours=dead llvm=dead | %l = load i32, ptr %p
; CHECK: crosscheck: agree    ours=dead llvm=dead | %u = load atomic i32, ptr %p unordered
; CHECK: crosscheck: agree    ours=dead llvm=dead | %q = call i32 @pure(i32 1)
; CHECK: crosscheck: agree    ours=keep llvm=keep | ret void
; CHECK: crosscheck: effects: 12 instructions, 0 disagreements
define void @effects(ptr %p) {
  store i32 1, ptr %p
  store volatile i32 2, ptr %p
  %v = load volatile i32, ptr %p
  %m = load atomic i32, ptr %p monotonic, align 4
  %r = atomicrmw add ptr %p, i32 1 seq_cst
  call void @opaque()
  %n = call i32 @pure_may_not_return(i32 4)
  fence seq_cst
  %l = load i32, ptr %p
  %u = load atomic i32, ptr %p unordered, align 4
  %q = call i32 @pure(i32 1)
  ret void
}

; A dead cycle: both algorithms see "keep", because members have uses.
; CHECK: crosscheck: agree    ours=keep llvm=keep | %i = phi i32
; CHECK: crosscheck: agree    ours=keep llvm=keep | %next = add i32 %i, 1
; CHECK: crosscheck: cycle: 5 instructions, 0 disagreements
define i32 @cycle(i32 %x, i1 %c) {
entry:
  br label %loop
loop:
  %i = phi i32 [ 0, %entry ], [ %next, %loop ]
  %next = add i32 %i, 1
  br i1 %c, label %loop, label %exit
exit:
  ret i32 %x
}
