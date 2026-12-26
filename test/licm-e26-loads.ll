; E26: loads are never moved. custom-licm has no alias analysis, so it cannot
; tell whether a store in the loop writes the loaded address. mayReadFromMemory
; is true for every load, so the kind check rejects it.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,verify' -S %s -o %t.ll 2> %t.err
; RUN: %FileCheck %s --check-prefix=LOG --input-file=%t.err --implicit-check-not='hoist:'
; RUN: %FileCheck %s --check-prefix=IR --input-file=%t.ll
; E30: a second run changes nothing.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-licm,custom-licm,verify' -S %s -o %t2.ll 2> /dev/null
; RUN: diff %t.ll %t2.ll

; A load from %p and a store to %q. If %p == %q the store changes what the
; next iteration loads, so the load must run every iteration. Hoisting it
; would read the value once and miss every store. Its user stays as well.
; LOG-LABEL: licm: function @store_may_overwrite
; LOG-NEXT: licm:   loop %loop (depth 1), preheader %entry
; LOG-NEXT: licm:     nothing to hoist
; LOG-NEXT: licm: @store_may_overwrite: 1 loops, 0 skipped, 0 hoisted

; IR-LABEL: define void @store_may_overwrite(
; IR:       entry:
; IR-NEXT:    br label %loop
; IR:       loop:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    %v = load i32, ptr %p
; IR-NEXT:    %v1 = add i32 %v, 1
; IR-NEXT:    store i32 %v1, ptr %q

define void @store_may_overwrite(ptr %p, ptr %q, i32 %n) {
entry:
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %v = load i32, ptr %p
  %v1 = add i32 %v, 1
  store i32 %v1, ptr %q
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; Load and store to the same pointer: certainly overwritten.
; LOG-LABEL: licm: function @store_same_address
; LOG-NEXT: licm:   loop %loop (depth 1), preheader %entry
; LOG-NEXT: licm:     nothing to hoist

; IR-LABEL: define void @store_same_address(
; IR:       loop:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    %v = load i32, ptr %p
; IR-NEXT:    %v1 = add i32 %v, %i
; IR-NEXT:    store i32 %v1, ptr %p

define void @store_same_address(ptr %p, i32 %n) {
entry:
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %v = load i32, ptr %p
  %v1 = add i32 %v, %i
  store i32 %v1, ptr %p
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; The case where ONLY mayReadFromMemory protects us. %p is dereferenceable and
; aligned, so isSafeToSpeculativelyExecute says the load cannot trap and would
; allow it. But the loop stores to %p, so each iteration must load the value
; the previous one stored (a running counter). Hoisting would load once and
; store the same value on every iteration. A mutation that drops the
; mayReadFromMemory check moves this load and fails this test.
; LOG-LABEL: licm: function @deref_overwritten
; LOG-NEXT: licm:   loop %loop (depth 1), preheader %entry
; LOG-NEXT: licm:     nothing to hoist

; IR-LABEL: define void @deref_overwritten(
; IR:       entry:
; IR-NEXT:    br label %loop
; IR:       loop:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    %v = load i32, ptr %p, align 4
; IR-NEXT:    %v1 = add i32 %v, 1
; IR-NEXT:    store i32 %v1, ptr %p, align 4

define void @deref_overwritten(ptr align 4 dereferenceable(4) %p, i32 %n) {
entry:
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %v = load i32, ptr %p, align 4
  %v1 = add i32 %v, 1
  store i32 %v1, ptr %p, align 4
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}

; A load from a constant global that nothing writes. Moving it would be
; correct (LLVM's licm does), but custom-licm rejects every load by design: it
; has no alias analysis to prove "never written". The GEP that feeds the store
; is invariant and moves; the load and its user stay.
@table = constant [4 x i32] [i32 1, i32 2, i32 3, i32 4]

; LOG-LABEL: licm: function @never_written
; LOG-NEXT: licm:   loop %loop (depth 1), preheader %entry
; LOG-NEXT: licm:     hoist: %g = getelementptr i32, ptr %out, i32 %k
; LOG-NEXT: licm: @never_written: 1 loops, 0 skipped, 1 hoisted

; IR-LABEL: define void @never_written(
; IR:       entry:
; IR-NEXT:    %g = getelementptr i32, ptr %out, i32 %k
; IR-NEXT:    br label %loop
; IR:       loop:
; IR-NEXT:    %i = phi i32
; IR-NEXT:    %c = load i32, ptr @table
; IR-NEXT:    %c1 = add i32 %c, %i
; IR-NEXT:    store i32 %c1, ptr %g

define void @never_written(ptr %out, i32 %k, i32 %n) {
entry:
  br label %loop

loop:
  %i = phi i32 [ 0, %entry ], [ %i.next, %loop ]
  %c = load i32, ptr @table
  %c1 = add i32 %c, %i
  %g = getelementptr i32, ptr %out, i32 %k
  store i32 %c1, ptr %g
  %i.next = add i32 %i, 1
  %done = icmp eq i32 %i.next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret void
}
