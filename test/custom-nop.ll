; RUN: %opt -load-pass-plugin=%plugin -passes=custom-nop -S %s -o - 2>%t.err | %FileCheck %s --check-prefix=IR
; RUN: %FileCheck %s --check-prefix=ERR --input-file=%t.err
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-nop,verify' -disable-output %s
; RUN: not %opt -load-pass-plugin=%plugin -passes=custom-bogus -disable-output %s 2>&1 | %FileCheck %s --check-prefix=BAD

; The pass prints names to stderr and leaves the IR as it was.
; IR: define i32 @add_one(i32 %x)
; IR: %r = add i32 %x, 1
; ERR: custom-nop: add_one
; ERR-NEXT: custom-nop: second
; E3: an unknown pass name is a normal error, not a crash.
; BAD: opt-18: unknown pass name 'custom-bogus'

define i32 @add_one(i32 %x) {
  %r = add i32 %x, 1
  ret i32 %r
}

define void @second() {
  ret void
}
