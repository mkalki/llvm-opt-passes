; E27: calls. A call moves only if isSafeToSpeculativelyExecute says it may run
; where it was not meant to (the callee is marked speculatable) and it neither
; reads memory nor has side effects. An opaque call stays.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,verify' -S %s -o %t.ll 2> %t.err
; RUN: %FileCheck %s --check-prefix=LOG --input-file=%t.err --implicit-check-not='hoist:'
; RUN: %FileCheck %s --check-prefix=IR --input-file=%t.ll
; E30: a second run changes nothing.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,custom-licm,verify' -S %s -o %t2.ll 2> /dev/null
; RUN: diff %t.ll %t2.ll

; @opaque: nothing is known, it may write memory, loop forever or exit.
; @nomem: memory(none) (reads and writes nothing), but not speculatable: it may
;   still trap or be undefined for some inputs, so it must not run on a path
;   that did not call it.
; @llvm.smax.i32: an intrinsic declared speculatable and memory(none): moves.
; %after_opaque only uses arguments, so it moves although it comes after the
; opaque call: moving it does not change when the call runs.
; LOG-LABEL: licm: function @calls
; LOG-NEXT: licm:   loop %loop (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %mx = call i32 @llvm.smax.i32(i32 %a, i32 %b)
; LOG-NEXT: licm:     hoist: %after_opaque = add i32 %a, %b
; LOG-NEXT: licm: @calls: 1 loops, 0 skipped, 2 hoisted

; IR-LABEL: define void @calls(
; IR:       entry:
; IR-NEXT:    %mx = call i32 @llvm.smax.i32(i32 %a, i32 %b)
; IR-NEXT:    %after_opaque = add i32 %a, %b
; IR-NEXT:    br label %loop
; IR:       loop:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    %op = call i32 @opaque(i32 %a)
; IR-NEXT:    %nm = call i32 @nomem(i32 %a)
; IR-NEXT:    %dep = add i32 %op, %nm

declare i32 @opaque(i32)
declare i32 @nomem(i32) memory(none)
declare i32 @llvm.smax.i32(i32, i32)

define void @calls(ptr %p, i32 %a, i32 %b, i32 %n) {
entry:
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %mx = call i32 @llvm.smax.i32(i32 %a, i32 %b)
  %op = call i32 @opaque(i32 %a)
  %nm = call i32 @nomem(i32 %a)
  %dep = add i32 %op, %nm
  %after_opaque = add i32 %a, %b
  %s1 = add i32 %dep, %mx
  %s2 = add i32 %s1, %after_opaque
  store i32 %s2, ptr %p
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}
