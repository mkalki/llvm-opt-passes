; E32: `opt` skips a function marked `optnone`, so a pass sees it only if the
; attribute is absent. Here @skipped has optnone (clang -O0 adds it; the other
; tests and the scripts avoid it with -disable-O0-optnone) and @normal does not.
; Both contain `mul i32 %x, 8`. custom-strength-red must change @normal only.
;
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red,verify' -S %s -o - | %FileCheck %s
; The pass manager says why: it prints "Skipping pass ... due to optnone attribute"
; for the optnone function and "Running pass" for the normal one.
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-strength-red' -debug-pass-manager -disable-output %s 2>&1 | %FileCheck %s --check-prefix=PM
;
; CHECK-LABEL: define i32 @skipped(
; CHECK-NEXT:    %r = mul i32 %x, 8
; CHECK-NEXT:    ret i32 %r
define i32 @skipped(i32 %x) optnone noinline {
  %r = mul i32 %x, 8
  ret i32 %r
}

; CHECK-LABEL: define i32 @normal(
; CHECK-NEXT:    %r = shl i32 %x, 3
; CHECK-NEXT:    ret i32 %r
define i32 @normal(i32 %x) {
  %r = mul i32 %x, 8
  ret i32 %r
}

; PM: Skipping pass custom::StrengthReductionPass on skipped due to optnone attribute
; PM: Running pass: custom::StrengthReductionPass on normal
