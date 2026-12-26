#!/usr/bin/env bash
# E40: does custom-licm hoist anything that LLVM's own licm leaves in the loop?
#
# For every input: loop-simplify it once, then
#   ours  = custom-licm on the loop-simplified IR       (what we hoist)
#   llvm  = -passes=licm on the SAME loop-simplified IR
#   extra = custom-licm run on llvm's output
# Anything listed in "extra" is an instruction we would still hoist after
# LLVM's licm has run, i.e. a hoist we do that LLVM did not. LLVM's licm also
# deletes dead instructions and sinks some out of the loop; those vanish from
# its loops and are not counted as differences (see the report).
#
# Inputs: test/licm-*.ll and test/difftest/*.c (clang -O0, mem2reg).
# Exit 1 if any input has an extra hoist, 2 on a tool failure.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CLANG=${CLANG:-clang-18}
OPT=${OPT:-opt-18}
PLUGIN=${PLUGIN:-$ROOT/build/lib/libCustomOptPass.so}
WORK=${WORK:-$ROOT/build/licm-vs-llvm}
[ -f "$PLUGIN" ] || { echo "error: plugin not found: $PLUGIN (run: ninja -C build)" >&2; exit 2; }
mkdir -p "$WORK"

total_ours=0
total_extra=0
files_with_extra=""

compare() { # name input.ll
  local name=$1 in=$2 d="$WORK/$1"
  mkdir -p "$d"
  "$OPT" -passes=loop-simplify -S "$in" -o "$d/ls.ll" 2> "$d/ls.err" || { echo "error: loop-simplify failed on $name" >&2; exit 2; }
  "$OPT" -load-pass-plugin="$PLUGIN" -passes=custom-licm,verify -disable-output "$d/ls.ll" 2> "$d/ours.err" \
    || { echo "error: custom-licm failed on $name" >&2; exit 2; }
  "$OPT" -passes=licm -S "$d/ls.ll" -o "$d/llvm.ll" 2> "$d/llvm.err" || { echo "error: licm failed on $name" >&2; exit 2; }
  "$OPT" -load-pass-plugin="$PLUGIN" -passes=custom-licm -disable-output "$d/llvm.ll" 2> "$d/extra.err" \
    || { echo "error: custom-licm failed on llvm output of $name" >&2; exit 2; }
  local ours extra
  # Match the exact log prefix: a bare 'hoist:' would also match a function
  # name such as @..._hoist: in the summary line.
  ours=$(grep -c '^licm:     hoist:' "$d/ours.err")
  extra=$(grep -c '^licm:     hoist:' "$d/extra.err")
  total_ours=$((total_ours + ours))
  total_extra=$((total_extra + extra))
  printf '%-28s ours %3d   extra vs llvm %3d\n' "$name" "$ours" "$extra"
  if [ "$extra" -gt 0 ]; then
    files_with_extra="$files_with_extra $name"
    # Print each extra hoist with the function it is in.
    awk '/licm: function @/ { fn = $3 } /^licm:     hoist:/ { sub(/.*hoist: */, ""); print "    " fn ": " $0 }' "$d/extra.err"
  fi
}

for f in "$ROOT"/test/licm-*.ll; do
  compare "$(basename "$f" .ll)" "$f"
done
for src in "$ROOT"/test/difftest/*.c; do
  name=c-$(basename "$src" .c)
  mkdir -p "$WORK/$name"
  "$CLANG" -O0 -Xclang -disable-O0-optnone -S -emit-llvm "$src" -o "$WORK/$name/raw.ll" 2> /dev/null \
    || { echo "error: clang failed on $src" >&2; exit 2; }
  "$OPT" -passes=mem2reg -S "$WORK/$name/raw.ll" -o "$WORK/$name/ssa.ll" || exit 2
  compare "$name" "$WORK/$name/ssa.ll"
done

echo "total: ours $total_ours hoists, $total_extra not done by LLVM's licm"
if [ "$total_extra" -gt 0 ]; then
  echo "inputs with extra hoists:$files_with_extra"
  exit 1
fi
