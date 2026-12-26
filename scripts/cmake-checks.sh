#!/usr/bin/env bash
# CMake configure checks for E1 and E2. Every configure runs in a temp directory, so
# the real build/ is not touched.
#   E1 case 1: no LLVM_DIR            -> our message "LLVM_DIR is not set"
#   E1 case 2: LLVM_DIR is a wrong path -> our message "is not a directory containing LLVMConfig.cmake"
#   E1 case 3: LLVM_DIR holds a config that says LLVM 17 -> our message "LLVM 18 is required"
#              (a fake LLVMConfig.cmake is used because only LLVM 18 is installed here)
#   E2 (decision only): configuring against the real LLVM 18 puts -fno-rtti on the compile line
#              if and only if `llvm-config-18 --has-rtti` says NO. This does NOT reproduce the
#              load error of a plugin built with RTTI; it checks the CMake rule that prevents it.
# Exits 1 if any check fails. Overridable: LLVM_CONFIG (default llvm-config-18), CMAKE (default cmake).
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
LLVM_CONFIG=${LLVM_CONFIG:-llvm-config-18}
CMAKE=${CMAKE:-cmake}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
pass=0
fail=0

ok()  { echo "PASS  $1"; pass=$((pass + 1)); }
bad() { echo "FAIL  $1"; fail=$((fail + 1)); }

# expect_fail NAME PATTERN LOGFILE: the configure must have failed AND printed PATTERN.
expect_fail() {
  local name=$1 pattern=$2 log=$3 rc=$4
  if [ "$rc" -eq 0 ]; then
    bad "$name (cmake succeeded, it should have failed)"
  elif grep -q -- "$pattern" "$log"; then
    ok "$name (exit $rc, message contains: $pattern)"
  else
    bad "$name (exit $rc but the message does not contain: $pattern; see $log)"
    sed -n '1,15p' "$log"
  fi
}

# E1 case 1: LLVM_DIR missing.
"$CMAKE" -S "$ROOT" -B "$TMP/b1" > "$TMP/1.log" 2>&1
expect_fail "E1 LLVM_DIR not set" "LLVM_DIR is not set" "$TMP/1.log" $?

# E1 case 2: LLVM_DIR points at a directory without LLVMConfig.cmake.
mkdir -p "$TMP/empty"
"$CMAKE" -S "$ROOT" -B "$TMP/b2" -DLLVM_DIR="$TMP/empty" > "$TMP/2.log" 2>&1
# CMake wraps long messages, so match "LLVM_DIR=<path> is not a directory containing"
# (one line) rather than the whole sentence.
expect_fail "E1 wrong LLVM_DIR" "LLVM_DIR=$TMP/empty is not a directory containing" "$TMP/2.log" $?

# E1 case 3: a config for LLVM 17. find_package accepts it, our check must refuse it.
mkdir -p "$TMP/fake17"
cat > "$TMP/fake17/LLVMConfig.cmake" <<'EOF'
set(LLVM_VERSION_MAJOR 17)
set(LLVM_PACKAGE_VERSION 17.0.0)
set(LLVM_FOUND TRUE)
EOF
"$CMAKE" -S "$ROOT" -B "$TMP/b3" -DLLVM_DIR="$TMP/fake17" > "$TMP/3.log" 2>&1
expect_fail "E1 wrong LLVM version" "LLVM 18 is required, found 17.0.0" "$TMP/3.log" $?

# E2: configure for real, then look at the compile flags CMake chose.
"$CMAKE" -G Ninja -S "$ROOT" -B "$TMP/b4" -DLLVM_DIR="$("$LLVM_CONFIG" --cmakedir)" > "$TMP/4.log" 2>&1
if [ $? -ne 0 ]; then
  bad "E2 configure against the real LLVM failed (see $TMP/4.log)"
  sed -n '1,15p' "$TMP/4.log"
else
  has_rtti=$("$LLVM_CONFIG" --has-rtti)
  if grep -q -- '-fno-rtti' "$TMP/b4/build.ninja"; then flag=yes; else flag=no; fi
  if { [ "$has_rtti" = "NO" ] && [ "$flag" = "yes" ]; } || { [ "$has_rtti" = "YES" ] && [ "$flag" = "no" ]; }; then
    ok "E2 -fno-rtti decision (llvm-config --has-rtti: $has_rtti, -fno-rtti on compile line: $flag)"
  else
    bad "E2 -fno-rtti decision (llvm-config --has-rtti: $has_rtti, -fno-rtti on compile line: $flag)"
  fi
fi

echo "cmake-checks: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
