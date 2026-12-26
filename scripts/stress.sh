#!/usr/bin/env bash
# Stress test (E42): for a fixed list of seeds, generate random IR with llvm-stress, run it
# through custom-opt with -verify-each, and check three things:
#   1. opt does not crash or reject the input   2. the output verifies
#   3. a second run on the output changes nothing (idempotence, E41)
# Every seed is run; a failing seed is reported and the script exits 1 at the end.
#
# Overridable from the environment:
#   SEEDS     space-separated seed list (default: the fixed list below)
#   SIZE      llvm-stress --size, roughly the number of instructions (default: 200)
#   PIPELINE  passes to run (default: custom-opt)
#   PLUGIN    path to libCustomOptPass.so     OPT / STRESS   tool names
#   WORK      scratch directory (default: build/stress)
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
OPT=${OPT:-opt-18}
STRESS=${STRESS:-llvm-stress-18}
PLUGIN=${PLUGIN:-$ROOT/build/lib/libCustomOptPass.so}
PIPELINE=${PIPELINE:-custom-opt}
SIZE=${SIZE:-200}
WORK=${WORK:-$ROOT/build/stress}
# Fixed list: the run is reproducible. Do not remove a seed because it fails.
SEEDS=${SEEDS:-"1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 \
31 32 33 34 35 36 37 38 39 40 100 200 300 400 500 1000 2024 31337 65535 123456"}
if [ ! -f "$PLUGIN" ]; then
  echo "error: plugin not found: $PLUGIN (run: ninja -C build)" >&2
  exit 2
fi
mkdir -p "$WORK"
pass=0
fail=0
failed=""
report_fail() { # seed reason
  echo "FAIL  seed $1: $2"
  fail=$((fail + 1))
  failed="$failed $1"
}
# Run opt with the plugin. timeout turns a hang into exit code 124.
run_opt() { # input output errfile
  timeout 60 "$OPT" -load-pass-plugin="$PLUGIN" -verify-each -passes="$PIPELINE" -S "$1" -o "$2" 2> "$3"
}
for seed in $SEEDS; do
  d="$WORK/seed-$seed"
  mkdir -p "$d"
  # 1. Generate the input. If the generator fails or its output does not verify,
  #    the seed says nothing about our passes; report it instead of passing it.
  if ! "$STRESS" --seed="$seed" --size="$SIZE" -o "$d/in.ll" 2> "$d/stress.err"; then
    report_fail "$seed" "llvm-stress failed (see $d/stress.err)"
    continue
  fi
  #    The same run re-prints the input through opt (in.norm.ll), so the "changed?" check below
  #    compares opt output with opt output; llvm-stress's own text formatting differs from opt's.
  if ! "$OPT" -passes=verify -S "$d/in.ll" -o "$d/in.norm.ll" 2> "$d/in-verify.err"; then
    report_fail "$seed" "generated input does not verify (see $d/in-verify.err)"
    continue
  fi
  # 2. First run. -verify-each verifies after every pass, so the pass that broke the IR is named.
  if ! run_opt "$d/in.ll" "$d/out1.ll" "$d/run1.err"; then
    report_fail "$seed" "custom-opt crashed or produced invalid IR (see $d/run1.err)"
    continue
  fi
  # 3. The output must verify on its own, in a fresh opt process.
  if ! "$OPT" -passes=verify -disable-output "$d/out1.ll" 2> "$d/out1-verify.err"; then
    report_fail "$seed" "output does not verify (see $d/out1-verify.err)"
    continue
  fi
  # 4. Second run on the saved output, in a fresh process (no cached analyses).
  if ! run_opt "$d/out1.ll" "$d/out2.ll" "$d/run2.err"; then
    report_fail "$seed" "second run crashed or produced invalid IR (see $d/run2.err)"
    continue
  fi
  # The ModuleID line holds the file name, so it is ignored.
  if ! diff -u -I '^; ModuleID' "$d/out1.ll" "$d/out2.ll" > "$d/idem.diff"; then
    report_fail "$seed" "second run changed the IR (see $d/idem.diff)"
    continue
  fi
  # Say whether the passes did anything; a pass that never fires makes every seed pass trivially.
  if diff -q -I '^; ModuleID' "$d/in.norm.ll" "$d/out1.ll" > /dev/null; then changed="IR unchanged"; else changed="IR changed"; fi
  echo "PASS  seed $seed ($(grep -c '^define' "$d/in.norm.ll") functions, $(grep -c '^  ' "$d/in.norm.ll") -> $(grep -c '^  ' "$d/out1.ll") instruction lines, $changed)"
  pass=$((pass + 1))
done
echo "stress: $pass passed, $fail failed (pipeline: $PIPELINE, size: $SIZE)"
if [ "$fail" -ne 0 ]; then
  echo "failed seeds:$failed"
  exit 1
fi
exit 0
