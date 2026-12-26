; E29: a loop with two exits (the loop test and a `break`). Blocks after the
; break test run only on iterations that did not break, so they may run fewer
; times than the preheader, even zero. Only instructions that are harmless to
; run anyway may move; the division by %d stays.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,verify' -S %s -o %t.ll 2> %t.err
; RUN: %FileCheck %s --check-prefix=LOG --input-file=%t.err --implicit-check-not='hoist:'
; RUN: %FileCheck %s --check-prefix=IR --input-file=%t.ll
; E30: a second run changes nothing.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,custom-licm,verify' -S %s -o %t2.ll 2> /dev/null
; RUN: diff %t.ll %t2.ll

; C shape:
;   for (i = 0; i < n; i++) {
;     v = p[i];
;     if (v < 0) break;
;     p[i] = v + a * 3 + a / d;
;   }
; LOG-LABEL: licm: function @with_break
; LOG-NEXT: licm:   loop %header (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %k = mul i32 %a, 3
; LOG-NEXT: licm: @with_break: 1 loops, 0 skipped, 1 hoisted

; IR-LABEL: define void @with_break(
; IR:       entry:
; IR-NEXT:    %k = mul i32 %a, 3
; IR-NEXT:    br label %header
; IR:       body:
; IR-NEXT:    %g = getelementptr i32, ptr %p, i32 %i
; IR-NEXT:    %v = load i32, ptr %g
; IR-NEXT:    %isneg = icmp slt i32 %v, 0
; IR-NEXT:    br i1 %isneg, label %exit, label %latch
; IR:       latch:
; IR-NEXT:    %q = udiv i32 %a, %d
; IR-NEXT:    %t = add i32 %v, %k

define void @with_break(ptr %p, i32 %a, i32 %d, i32 %n) {
entry:
  br label %header

header:
  %i = phi i32 [ 0, %entry ], [ %i.next, %latch ]
  %cond = icmp slt i32 %i, %n
  br i1 %cond, label %body, label %exit

body:
  %g = getelementptr i32, ptr %p, i32 %i
  %v = load i32, ptr %g
  %isneg = icmp slt i32 %v, 0
  br i1 %isneg, label %exit, label %latch

latch:
  %q = udiv i32 %a, %d
  %k = mul i32 %a, 3
  %t = add i32 %v, %k
  %t2 = add i32 %t, %q
  store i32 %t2, ptr %g
  %i.next = add i32 %i, 1
  br label %header

exit:
  ret void
}
