#!/usr/bin/env bash
# Run the lit suite once under AddressSanitizer + UndefinedBehaviorSanitizer (E43).
#
# Why this is not just "cmake -DCMAKE_CXX_FLAGS=-fsanitize=address":
#   * The plugin is loaded by the apt `opt-18`, which is NOT built with ASan. The ASan runtime
#     must be in the process before anything else, so it is injected with LD_PRELOAD into opt.
#   * Only the plugin is instrumented (opt and LLVM are not), so the checks cover our code:
#     use-after-erase of an Instruction is caught when our code touches the freed memory.
#   * lit does not forward LD_PRELOAD to the commands it runs, so opt is replaced by a
#     wrapper script (lit --param opt=...) that sets the environment and then runs opt-18.
#   * UBSan only prints by default and the test would still pass, so it is built with
#     -fno-sanitize-recover=undefined and halt_on_error=1: a report fails the test.
#   * -fno-sanitize=vptr: kept from Prompt 8b, reason not established. The old reason ("the
#     plugin is built with -fno-rtti") is false for apt LLVM 18.1.3, which has RTTI on; without
#     this flag the suite also passed (39 of 39, 2026-12-26). See DESIGN.md Step 11.
#
# Overridable: LLVM_CONFIG (default llvm-config-18), CXX (default clang++-18), BUILD (default build/asan).
set -eu
ROOT=$(cd "$(dirname "$0")/.." && pwd)
LLVM_CONFIG=${LLVM_CONFIG:-llvm-config-18}
CXX=${CXX:-clang++-18}
BUILD=${BUILD:-$ROOT/build/asan}
# The runtimes live in the clang resource directory (clang_rt.*), found by asking clang.
RT_DIR=$("$CXX" -print-resource-dir)/lib/linux
ASAN_SO=$RT_DIR/libclang_rt.asan-x86_64.so
UBSAN_SO=$RT_DIR/libclang_rt.ubsan_standalone-x86_64.so
for f in "$ASAN_SO" "$UBSAN_SO"; do
  [ -f "$f" ] || { echo "error: sanitizer runtime not found: $f" >&2; exit 2; }
done
SAN_FLAGS="-fsanitize=address,undefined -fno-sanitize=vptr -fno-sanitize-recover=undefined -fno-omit-frame-pointer -g"
mkdir -p "$BUILD"
cmake -G Ninja -S "$ROOT" -B "$BUILD" -DLLVM_DIR="$("$LLVM_CONFIG" --cmakedir)" \
  -DCMAKE_BUILD_TYPE=Debug -DCMAKE_CXX_COMPILER="$CXX" -DCMAKE_CXX_FLAGS="$SAN_FLAGS" > "$BUILD/configure.log"
ninja -C "$BUILD"
# Wrapper: ASan runtime first in LD_PRELOAD, then UBSan. detect_leaks=0 because the
# uninstrumented opt exits without freeing everything, which is not a bug in our code.
WRAPPER=$BUILD/opt-asan.sh
cat > "$WRAPPER" <<EOF
#!/usr/bin/env bash
export LD_PRELOAD="$ASAN_SO $UBSAN_SO"
export ASAN_OPTIONS=detect_leaks=0:abort_on_error=0:exitcode=23
export UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1
exec opt-18 "\$@"
EOF
chmod +x "$WRAPPER"
lit -v "$ROOT/test" --param opt="$WRAPPER" --param plugin="$BUILD/lib/libCustomOptPass.so"
