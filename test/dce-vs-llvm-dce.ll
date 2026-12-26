; Cross-check on results: custom-dce must produce exactly the IR that LLVM's
; own "dce" pass produces. Both use the same idea (worklist, no uses, no side
; effects), so any difference is a bug in one of them.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-dce' -S %s -o %t.ours
; RUN: %opt -passes='dce' -S %s -o %t.llvm
; RUN: diff %t.ours %t.llvm
; The test would be vacuous if nothing were removed, so check that something was.
; RUN: %FileCheck %s --input-file=%t.ours --implicit-check-not='%a = add' --implicit-check-not='%b = mul' --implicit-check-not='%l = load' --implicit-check-not='%c = add'

declare void @opaque()

; CHECK-LABEL: define i32 @mixed(
; CHECK:         store i32 1, ptr %p
; CHECK-NEXT:    %v = load volatile i32, ptr %p
; CHECK-NEXT:    call void @opaque()
; CHECK-NEXT:    ret i32 %x
define i32 @mixed(i32 %x, ptr %p) {
  %a = add i32 %x, 1
  %b = mul i32 %a, 2
  store i32 1, ptr %p
  %l = load i32, ptr %p
  %v = load volatile i32, ptr %p
  call void @opaque()
  %c = add i32 %b, %l
  ret i32 %x
}

; A dead cycle stays in BOTH outputs, so the diff is empty even there.
; CHECK-LABEL: define i32 @cycle(
; CHECK:         phi i32
define i32 @cycle(i32 %x, i1 %c) {
entry:
  br label %loop
loop:
  %n = phi i32 [ 0, %entry ], [ %m, %loop ]
  %m = add i32 %n, 1
  br i1 %c, label %loop, label %exit
exit:
  ret i32 %x
}
