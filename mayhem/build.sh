#!/usr/bin/env bash
# mayhem/build.sh — build SPIRV-Reflect's fuzz harnesses (sanitized) and its test suite (normal flags).
# Re-runnable and offline: no fetches; googletest comes from the image's libgtest-dev.
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${STANDALONE_FUZZ_MAIN:=/opt/mayhem/StandaloneFuzzTargetMain.c}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"
B="$SRC/build-mayhem"            # gitignored by upstream's `/build*`
mkdir -p "$B/test"

# 1) The library itself (spirv_reflect.c), upstream's dumpers and the harnesses, instrumented.
#    Compiled twice: with libFuzzer's coverage instrumentation (-fsanitize=fuzzer-no-link) for the
#    fuzzers, and without it for the run-once standalone reproducers.
# UBSan nonnull-attribute is relaxed on spirv_reflect.c only: it passes NULL with a 0 length to
# memcpy on valid shaders (ParseStaticallyUsedResources), which would halt every run.
F="$SANITIZER_FLAGS $DEBUG_FLAGS -O1"
NONNULL_OFF=""; case "$SANITIZER_FLAGS" in *undefined*) NONNULL_OFF="-fno-sanitize=nonnull-attribute" ;; esac
$CXX $F -c "$SRC/mayhem/lsan_off.cc"   -o "$B/lsan_off.o"
$CC  $F -c "$STANDALONE_FUZZ_MAIN"     -o "$B/standalone_main.o"
compile_objs() {  # <outdir> <extra flags>
  local o="$1" x="$2"; mkdir -p "$o"
  $CC  $F $x $NONNULL_OFF -I"$SRC" -c "$SRC/spirv_reflect.c" -o "$o/spirv_reflect.o"
  $CXX $F $x -std=c++11 -I"$SRC" -c "$SRC/common/output_stream.cpp" -o "$o/output_stream.o"
  $CXX $F $x -std=c++11 -I"$SRC" -c "$SRC/mayhem/harnesses/fuzz_reflect.cpp" -o "$o/fuzz_reflect.o"
  $CC  $F $x -I"$SRC" -c "$SRC/mayhem/harnesses/fuzz_reflect_api.c" -o "$o/fuzz_reflect_api.o"
}
FUZZ_COMPILE=""; [ "$LIB_FUZZING_ENGINE" = "-fsanitize=fuzzer" ] && FUZZ_COMPILE="-fsanitize=fuzzer-no-link"
compile_objs "$B/fuzz" "$FUZZ_COMPILE"
compile_objs "$B/standalone" ""

# 2) Harnesses: libFuzzer binary + run-once standalone reproducer each.
Z="$B/fuzz"; S="$B/standalone"
$CXX $F $LIB_FUZZING_ENGINE "$Z/fuzz_reflect.o" "$Z/output_stream.o" "$Z/spirv_reflect.o" "$B/lsan_off.o" -o "$SRC/fuzz_reflect"
$CXX $F $LIB_FUZZING_ENGINE "$Z/fuzz_reflect_api.o" "$Z/spirv_reflect.o" "$B/lsan_off.o" -o "$SRC/fuzz_reflect_api"
$CXX $F "$B/standalone_main.o" "$S/fuzz_reflect.o" "$S/output_stream.o" "$S/spirv_reflect.o" "$B/lsan_off.o" -o "$SRC/fuzz_reflect-standalone"
$CXX $F "$B/standalone_main.o" "$S/fuzz_reflect_api.o" "$S/spirv_reflect.o" "$B/lsan_off.o" -o "$SRC/fuzz_reflect_api-standalone"

# 2b) The spirv-reflect CLI itself (main.cpp: reads a .spv file, prints YAML) as an AFL target,
#     instrumented the same way; it is its own reproducer outside afl-fuzz.
mkdir -p "$B/afl"
AFL_FLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS -O1"
afl-clang-fast   $AFL_FLAGS $NONNULL_OFF -I"$SRC" -c "$SRC/spirv_reflect.c" -o "$B/afl/spirv_reflect.o"
afl-clang-fast++ $AFL_FLAGS -c "$SRC/mayhem/lsan_off.cc" -o "$B/afl/lsan_off.o"
afl-clang-fast++ $AFL_FLAGS -std=c++14 -I"$SRC" "$SRC/main.cpp" "$SRC/examples/arg_parser.cpp" \
     "$SRC/common/output_stream.cpp" "$B/afl/spirv_reflect.o" "$B/afl/lsan_off.o" -o "$SRC/spirv-reflect-afl"

# 3) Test suite with normal flags: the spirv-reflect CLI (golden YAML diffs) and upstream's gtest suite.
T="-O2 $COVERAGE_FLAGS"
$CC  $T -I"$SRC" -c "$SRC/spirv_reflect.c" -o "$B/test/spirv_reflect.o"
$CXX $T -std=c++14 -I"$SRC" "$SRC/main.cpp" "$SRC/examples/arg_parser.cpp" "$SRC/common/output_stream.cpp" \
     "$B/test/spirv_reflect.o" -o "$B/test/spirv-reflect"
$CXX $T -std=c++14 -I"$SRC" "$SRC/tests/test-spirv-reflect.cpp" "$SRC/common/output_stream.cpp" \
     "$B/test/spirv_reflect.o" -lgtest_main -lgtest -pthread -o "$B/test/test-spirv-reflect"
# The gtest suite expects to run from a build dir holding `tests/` with the sources at `../tests`.
ln -sfn ../tests "$B/tests"
echo "build.sh: OK"
