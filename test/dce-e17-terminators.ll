; E17: terminators and landingpad are kept. Terminators never have uses, so
; only the explicit isTerminator()/isEHPad() checks protect them.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-dce,verify' -S %s -o - | %FileCheck %s

declare i32 @__gxx_personality_v0(...)
declare void @may_throw()

; Every kind of terminator survives in a function with dead code beside it.
; CHECK-LABEL: define i32 @terminators(
; CHECK:         switch i32 %x, label %other [
; CHECK:       a:
; CHECK-NEXT:    %c = icmp eq i32 %x, 5
; CHECK-NEXT:    br i1 %c, label %done, label %trap
; CHECK:       trap:
; CHECK-NEXT:    unreachable
; CHECK:       done:
; CHECK-NEXT:    ret i32 %x
define i32 @terminators(i32 %x) {
entry:
  %dead = add i32 %x, 1
  switch i32 %x, label %other [ i32 0, label %a ]
a:
  %c = icmp eq i32 %x, 5
  br i1 %c, label %done, label %trap
other:
  br label %done
trap:
  unreachable
done:
  ret i32 %x
}

; The landingpad has no uses and is not a terminator, but it must stay.
; The invoke is a terminator. The dead add after the landingpad goes.
; CHECK-LABEL: define void @eh(
; CHECK:         invoke void @may_throw()
; CHECK:       lpad:
; CHECK-NEXT:    %lp = landingpad { ptr, i32 }
; CHECK-NEXT:            cleanup
; CHECK-NEXT:    unreachable
define void @eh() personality ptr @__gxx_personality_v0 {
entry:
  invoke void @may_throw() to label %ok unwind label %lpad
ok:
  ret void
lpad:
  %lp = landingpad { ptr, i32 } cleanup
  %dead = add i32 1, 2
  unreachable
}
