; E22: a loop that may run zero times. The preheader runs even when the body
; never does, so a division by an invariant but unknown divisor must stay in
; the body. Example: n = 0 and d = 0. The original program never divides; if
; %q were hoisted, it would divide by zero in the preheader and trap.
; isSafeToSpeculativelyExecute is what refuses it.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,verify' -S %s -o %t.ll 2> %t.err
; RUN: %FileCheck %s --check-prefix=LOG --input-file=%t.err --implicit-check-not='hoist:'
; RUN: %FileCheck %s --check-prefix=IR --input-file=%t.ll
; E30: a second run changes nothing.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,custom-licm,verify' -S %s -o %t2.ll 2> /dev/null
; RUN: diff %t.ll %t2.ll

; A while loop as clang emits it after mem2reg and loop-simplify: the header
; tests the condition first, the body runs only if it holds.
; Moved: %ok (add) and %bycst (sdiv by 8: never zero, never -1).
; Kept: sdiv, srem, udiv and urem by %d (may be zero), sdiv by -1 (INT_MIN / -1
; overflows, which is undefined behaviour), and %use, which needs %q.
; LOG-LABEL: licm: function @zero_trip_while
; LOG-NEXT: licm:   loop %header (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %ok = add i32 %a, 1
; LOG-NEXT: licm:     hoist: %bycst = sdiv i32 %a, 8
; LOG-NEXT: licm: @zero_trip_while: 1 loops, 0 skipped, 2 hoisted

; IR-LABEL: define void @zero_trip_while(
; IR:       entry:
; IR-NEXT:    %ok = add i32 %a, 1
; IR-NEXT:    %bycst = sdiv i32 %a, 8
; IR-NEXT:    br label %header
; IR:       body:
; IR-NEXT:    %q = sdiv i32 %a, %d
; IR-NEXT:    %r = srem i32 %a, %d
; IR-NEXT:    %uq = udiv i32 %a, %d
; IR-NEXT:    %ur = urem i32 %a, %d
; IR-NEXT:    %neg = sdiv i32 %a, -1
; IR-NEXT:    %use = add i32 %q, %ok

define void @zero_trip_while(ptr %p, i32 %a, i32 %d, i32 %n) {
entry:
  br label %header

header:
  %i = phi i32 [ 0, %entry ], [ %i.next, %body ]
  %cond = icmp slt i32 %i, %n
  br i1 %cond, label %body, label %exit

body:
  %ok = add i32 %a, 1
  %q = sdiv i32 %a, %d
  %r = srem i32 %a, %d
  %uq = udiv i32 %a, %d
  %ur = urem i32 %a, %d
  %neg = sdiv i32 %a, -1
  %bycst = sdiv i32 %a, 8
  %use = add i32 %q, %ok
  %s1 = add i32 %use, %r
  %s2 = add i32 %s1, %uq
  %s3 = add i32 %s2, %ur
  %s4 = add i32 %s3, %neg
  %s5 = add i32 %s4, %bycst
  store i32 %s5, ptr %p
  %i.next = add i32 %i, 1
  br label %header

exit:
  ret void
}

; The same division in the header, which runs whenever the preheader runs.
; Moving it would be safe here, and LLVM's licm does move it (it proves the
; instruction is guaranteed to execute). custom-licm does not use that fact:
; it asks only isSafeToSpeculativelyExecute, so it keeps the division. This is
; a deliberate, conservative difference (see licm-e40-vs-llvm.ll).
; LOG-LABEL: licm: function @div_in_header
; LOG-NEXT: licm:   loop %header (depth 1), preheader %entry
; LOG-NEXT: licm:     nothing to hoist
; LOG-NEXT: licm: @div_in_header: 1 loops, 0 skipped, 0 hoisted

; IR-LABEL: define void @div_in_header(
; IR:       entry:
; IR-NEXT:    br label %header
; IR:       header:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    %q = sdiv i32 %a, %d

define void @div_in_header(ptr %p, i32 %a, i32 %d, i32 %n) {
entry:
  br label %header

header:
  %i = phi i32 [ 0, %entry ], [ %i.next, %header ]
  %q = sdiv i32 %a, %d
  store i32 %q, ptr %p
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %header

exit:
  ret void
}
