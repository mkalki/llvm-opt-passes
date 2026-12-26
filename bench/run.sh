#!/usr/bin/env bash
# Benchmarks: build every bench/kernels/*.c three ways, then print and record
#   static IR instruction count, cachegrind instruction count, median time of 5 runs,
# and require that the three checksums are identical (E34).
#
# Pipelines (all start from the same C file):
#   baseline : clang -O0 (optnone off) -> opt mem2reg,loop-simplify
#   custom   : baseline IR -> opt custom-opt -verify-each
#   o2       : clang -O2 -S -emit-llvm
# All three IR files go through the same backend, `llc -O2`, so the machine-code generator is
# identical and only the IR differs. (`clang x.ll` alone would use -O0 code generation.)
#
# Output goes to stdout and to bench/results.md (overwritten on every run).
# Overridable: CLANG OPT LLC PLUGIN WORK RESULTS RUNS
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
CLANG=${CLANG:-clang-18}
OPT=${OPT:-opt-18}
LLC=${LLC:-llc-18}
PLUGIN=${PLUGIN:-$ROOT/build/lib/libCustomOptPass.so}
WORK=${WORK:-$ROOT/build/bench}
RESULTS=${RESULTS:-$ROOT/bench/results.md}
RUNS=${RUNS:-5}
COUNT="python3 $ROOT/bench/count_ir.py"

if [ ! -f "$PLUGIN" ]; then
  echo "error: plugin not found: $PLUGIN (run: ninja -C build)" >&2
  exit 2
fi
mkdir -p "$WORK"
OUT="$WORK/report.txt"
: > "$OUT"
say() { echo "$@" | tee -a "$OUT"; }

# Run a command; on failure print its stderr file and mark the whole script failed.
failed=0
step() { # errfile cmd...
  local err=$1; shift
  if ! "$@" 2> "$err"; then
    echo "FAILED: $*" | tee -a "$OUT"
    head -n 5 "$err" | tee -a "$OUT"
    failed=1
    return 1
  fi
}

# ---- environment ----
say "## Environment"
say ""
say "- Date: $(date -u +%Y-%m-%dT%H:%MZ)"
say "- CPU: $(grep -m1 'model name' /proc/cpuinfo | sed 's/.*: //') ($(nproc) logical CPUs)"
say "- Memory: $(free -m | awk '/Mem:/ {print $2}') MB, kernel: $(uname -sr)"
say "- LLVM: $("$OPT" --version | grep -m1 'LLVM version')"
say "- Compiler: $("$CLANG" --version | head -n 1)"
say "- Valgrind: $(valgrind --version)"
say "- Command: bench/run.sh (RUNS=$RUNS)"
say ""

# Median of the numbers on stdin (odd count expected).
median() { sort -n | awk '{a[NR]=$1} END {print a[int((NR+1)/2)]}'; }

# Build one pipeline's binary from an IR file.
build_bin() { # name tag
  local d=$1 tag=$2
  # llc defaults to static relocations; Ubuntu's clang links PIE executables, so ask for PIC
  # (the clang default). Same flags for all three pipelines.
  step "$d/$tag.llc.err" "$LLC" -O2 --relocation-model=pic -filetype=obj "$d/$tag.ll" -o "$d/$tag.o" || return 1
  step "$d/$tag.link.err" "$CLANG" "$d/$tag.o" -o "$d/$tag.bin" || return 1
}

say "## Results"
say ""
say "| kernel | pipeline | static IR instrs | cachegrind instrs (I refs) | median time of $RUNS (ms) | checksum |"
say "| :--- | :--- | ---: | ---: | ---: | ---: |"

mismatch=""
shopt -s nullglob
for src in "$ROOT"/bench/kernels/*.c; do
  name=$(basename "$src" .c)
  d="$WORK/$name"
  mkdir -p "$d"
  # -Wall -Wextra -Werror: a cheap guard against undefined behaviour in the kernels (E33).
  step "$d/clang.err" "$CLANG" -O0 -Xclang -disable-O0-optnone -Wall -Wextra -Werror \
      -S -emit-llvm "$src" -o "$d/raw.ll" || continue
  step "$d/prep.err" "$OPT" -passes='mem2reg,loop-simplify' -S "$d/raw.ll" -o "$d/baseline.ll" || continue
  step "$d/custom.err" "$OPT" -load-pass-plugin="$PLUGIN" -verify-each -passes='custom-opt,verify' \
      -S "$d/baseline.ll" -o "$d/custom.ll" || continue
  step "$d/o2.err" "$CLANG" -O2 -Wall -Wextra -Werror -S -emit-llvm "$src" -o "$d/o2.ll" || continue

  sums=""
  for tag in baseline custom o2; do
    build_bin "$d" "$tag" || continue 2
    static=$($COUNT "$d/$tag.ll")
    # Dynamic instruction count: cachegrind with the cache simulation off; "I refs" is the total.
    valgrind --tool=cachegrind --cache-sim=no --cachegrind-out-file=/dev/null \
        "$d/$tag.bin" > "$d/$tag.vg.out" 2> "$d/$tag.vg.err"
    irefs=$(grep 'I *refs' "$d/$tag.vg.err" | sed 's/.*refs: *//; s/,//g')
    # Wall time of the whole process, RUNS times, in ns from `date`; report the median in ms.
    : > "$d/$tag.times"
    for _ in $(seq "$RUNS"); do
      t0=$(date +%s%N)
      "$d/$tag.bin" > "$d/$tag.out"
      t1=$(date +%s%N)
      echo $((t1 - t0)) >> "$d/$tag.times"
    done
    ms=$(median < "$d/$tag.times" | awk '{printf "%.1f", $1 / 1000000}')
    sum=$(tail -n 1 "$d/$tag.out" | sed 's/checksum: //')
    sums="$sums $sum"
    say "| $name | $tag | $static | $irefs | $ms | $sum |"
  done
  # E34: all three checksums must be identical (and non-empty).
  uniq_count=$(echo $sums | tr ' ' '\n' | sort -u | wc -l)
  if [ "$uniq_count" -ne 1 ] || [ -z "$(echo $sums | tr -d ' ')" ]; then
    mismatch="$mismatch $name"
  fi
done

say ""
if [ -n "$mismatch" ]; then
  say "CHECKSUM MISMATCH:$mismatch"
  failed=1
elif [ "$failed" -eq 0 ]; then
  say "All checksums match (each kernel: baseline = custom = o2)."
fi
if [ "$failed" -ne 0 ]; then
  say "bench: FAILED (see messages above)"
fi

# Record the real run: header plus the captured output.
{
  echo "# Benchmark results"
  echo
  echo "Written by \`bench/run.sh\` from a real run; nothing here is edited by hand."
  echo "Pipelines: baseline = clang -O0 + mem2reg + loop-simplify; custom = baseline + custom-opt;"
  echo "o2 = clang -O2. All three use \`llc -O2\` as backend. Time is wall time of the whole process."
  echo
  cat "$OUT"
} > "$RESULTS"
exit "$failed"
