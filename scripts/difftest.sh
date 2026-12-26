#!/usr/bin/env bash
# Differential test: for every test/difftest/*.c build a baseline binary and a binary
# optimized by our plugin from the SAME SSA IR, run both, and require identical stdout
# and exit code. Any difference, build failure or crash makes the script exit 1.
#
# Overridable from the environment:
#   PIPELINE  passes run by the custom build (default: loop-simplify,custom-opt)
#   PLUGIN    path to libCustomOptPass.so      CLANG / OPT   tool names
#   WORK      scratch directory for IR and binaries (default: build/difftest)
set -u

ROOT=$(cd "$(dirname "$0")/.." && pwd)
CLANG=${CLANG:-clang-18}
OPT=${OPT:-opt-18}
PLUGIN=${PLUGIN:-$ROOT/build/lib/libCustomOptPass.so}
PIPELINE=${PIPELINE:-loop-simplify,custom-opt}
WORK=${WORK:-$ROOT/build/difftest}

if [ ! -f "$PLUGIN" ]; then
  echo "error: plugin not found: $PLUGIN (run: ninja -C build)" >&2
  exit 2
fi
mkdir -p "$WORK"

pass=0
fail=0
failed_names=""

# Print a failure line, count it, and let the caller `continue` to the next program.
report_fail() { # name reason
  echo "FAIL  $1: $2"
  fail=$((fail + 1))
  failed_names="$failed_names $1"
}

shopt -s nullglob
sources=("$ROOT"/test/difftest/*.c)
if [ ${#sources[@]} -eq 0 ]; then
  echo "error: no programs in test/difftest/*.c" >&2
  exit 2
fi

for src in "${sources[@]}"; do
  name=$(basename "$src" .c)
  d="$WORK/$name"
  mkdir -p "$d"

  # 1. C -> IR with alloca/load/store. -disable-O0-optnone lets opt transform it.
  #    -Werror turns warnings (uninitialised use, etc.) into failures: a cheap UB guard.
  if ! "$CLANG" -O0 -Xclang -disable-O0-optnone -Wall -Wextra -Werror \
      -S -emit-llvm "$src" -o "$d/raw.ll" 2> "$d/clang.err"; then
    report_fail "$name" "clang front end failed (see $d/clang.err)"
    continue
  fi

  # 2. Shared preparation: SSA values (mem2reg) and loop preheaders (loop-simplify).
  if ! "$OPT" -passes='mem2reg,loop-simplify' -S "$d/raw.ll" -o "$d/ssa.ll" 2> "$d/opt-prep.err"; then
    report_fail "$name" "mem2reg/loop-simplify failed (see $d/opt-prep.err)"
    continue
  fi

  # 3. Custom pipeline. loop-simplify first (a no-op after step 2, kept so the pipeline is
  #    self-contained). -verify-each verifies after every pass, so a bad intermediate state
  #    is blamed on the pass that made it; ",verify" is one explicit final check.
  if ! "$OPT" -load-pass-plugin="$PLUGIN" -verify-each -passes="$PIPELINE,verify" -S \
      "$d/ssa.ll" -o "$d/opt.ll" 2> "$d/opt-custom.err"; then
    report_fail "$name" "custom pipeline '$PIPELINE' failed (see $d/opt-custom.err)"
    continue
  fi

  # 4. Both IR files go through the same backend command.
  if ! "$CLANG" "$d/ssa.ll" -o "$d/base.bin" 2> "$d/link-base.err"; then
    report_fail "$name" "baseline backend failed (see $d/link-base.err)"
    continue
  fi
  if ! "$CLANG" "$d/opt.ll" -o "$d/opt.bin" 2> "$d/link-opt.err"; then
    report_fail "$name" "optimized backend failed (see $d/link-opt.err)"
    continue
  fi

  # 5. Run both. timeout turns an infinite loop into exit code 124, which then differs.
  timeout 10 "$d/base.bin" > "$d/base.out" 2> "$d/base.err"
  base_rc=$?
  timeout 10 "$d/opt.bin" > "$d/opt.out" 2> "$d/opt.err"
  opt_rc=$?

  # Whether our passes changed the IR at all. A pass that silently does nothing would
  # make every comparison trivially pass, so say it out loud.
  if cmp -s "$d/ssa.ll" "$d/opt.ll"; then changed="IR unchanged"; else changed="IR changed"; fi

  # 6. Compare. A baseline that crashed or timed out makes the program itself invalid.
  if [ "$base_rc" -ge 124 ]; then
    report_fail "$name" "baseline exited with $base_rc (timeout or crash): invalid test program"
  elif [ ! -s "$d/base.out" ]; then
    report_fail "$name" "baseline printed nothing: invalid test program"
  elif ! cmp -s "$d/base.out" "$d/opt.out"; then
    report_fail "$name" "stdout differs (diff -u $d/base.out $d/opt.out)"
    diff -u "$d/base.out" "$d/opt.out" | head -n 10
  elif [ "$base_rc" -ne "$opt_rc" ]; then
    report_fail "$name" "exit code differs: baseline=$base_rc optimized=$opt_rc"
  else
    echo "PASS  $name (exit=$base_rc, $(tail -n 1 "$d/base.out"), $changed)"
    pass=$((pass + 1))
  fi
done

echo "difftest: $pass passed, $fail failed (pipeline: $PIPELINE)"
if [ "$fail" -ne 0 ]; then
  echo "failed:$failed_names"
  exit 1
fi
exit 0
