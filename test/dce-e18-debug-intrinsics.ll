; E18: llvm.dbg.* calls have no uses but are kept. %slot and %dead are only
; mentioned inside dbg intrinsics as metadata, which is not a use, so both ARE
; removed, and LLVM rewrites the metadata operand to undef. (LLVM's own dce
; would first try to salvage the value; ours does not. See the report.)
; RUN: %opt -load-pass-plugin=%plugin -passes='custom-dce,verify' -S %s -o - | %FileCheck %s

; CHECK-LABEL: define i32 @f(
; CHECK-NEXT:    call void @llvm.dbg.declare(metadata ptr undef
; CHECK-NEXT:    call void @llvm.dbg.value(metadata i32 %x
; CHECK-NEXT:    call void @llvm.dbg.value(metadata i32 undef
; CHECK-NEXT:    ret i32 %x
define i32 @f(i32 %x) !dbg !6 {
  %slot = alloca i32, align 4
  call void @llvm.dbg.declare(metadata ptr %slot, metadata !9, metadata !DIExpression()), !dbg !10
  call void @llvm.dbg.value(metadata i32 %x, metadata !9, metadata !DIExpression()), !dbg !10
  %dead = add i32 %x, 1
  call void @llvm.dbg.value(metadata i32 %dead, metadata !9, metadata !DIExpression()), !dbg !10
  ret i32 %x, !dbg !10
}

declare void @llvm.dbg.declare(metadata, metadata, metadata)
declare void @llvm.dbg.value(metadata, metadata, metadata)

!llvm.dbg.cu = !{!0}
!llvm.module.flags = !{!3}
!0 = distinct !DICompileUnit(language: DW_LANG_C99, file: !1, producer: "test", isOptimized: false, runtimeVersion: 0, emissionKind: FullDebug)
!1 = !DIFile(filename: "t.c", directory: "/")
!3 = !{i32 2, !"Debug Info Version", i32 3}
!6 = distinct !DISubprogram(name: "f", scope: !1, file: !1, line: 1, type: !7, scopeLine: 1, spFlags: DISPFlagDefinition, unit: !0)
!7 = !DISubroutineType(types: !8)
!8 = !{!11, !11}
!9 = !DILocalVariable(name: "x", arg: 1, scope: !6, file: !1, line: 1, type: !11)
!10 = !DILocation(line: 1, scope: !6)
!11 = !DIBasicType(name: "int", size: 32, encoding: DW_ATE_signed)
