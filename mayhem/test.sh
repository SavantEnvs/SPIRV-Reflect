#!/usr/bin/env bash
# mayhem/test.sh — run SPIRV-Reflect's own tests (built by build.sh):
#  1. upstream's gtest suite (tests/test-spirv-reflect.cpp: reflection asserts + golden YAML compares)
#  2. golden-output diff: `spirv-reflect -y -v 1 <shader>.spv` must equal tests/**/<shader>.spv.yaml
#     (the files upstream's tests/build_golden_yaml.py generates).
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"
cd "$SRC"

emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

B="$SRC/build-mayhem/test"
for x in "$B/spirv-reflect" "$B/test-spirv-reflect"; do
  [ -x "$x" ] || { echo "test.sh: missing $x — run mayhem/build.sh" >&2; emit_ctrf gtest+golden-yaml 0 1; exit 1; }
done

passed=0; failed=0; skipped=0

# 1) gtest: it opens ../tests/... relative to cwd, so run it from a direct subdir of $SRC.
log=$(mktemp)
( cd "$SRC/build-mayhem" && "$B/test-spirv-reflect" --gtest_brief=1 ) >"$log" 2>&1
grc=$?
gt=$(sed -n 's/^\[==========\] \([0-9]*\) tests\? from .* ran.*/\1/p' "$log" | tail -1)
gp=$(sed -n 's/^\[  PASSED  \] \([0-9]*\) test.*/\1/p' "$log" | tail -1)
gs=$(sed -n 's/^\[  SKIPPED \] \([0-9]*\) test.*/\1/p' "$log" | tail -1)
gt=${gt:-0}; gp=${gp:-0}; gs=${gs:-0}
gf=$(( gt - gp - gs ))
if [ "$gt" -eq 0 ] || { [ "$grc" -ne 0 ] && [ "$gf" -eq 0 ]; }; then gf=$(( gf + 1 )); fi   # no run / crashed
[ "$gf" -eq 0 ] || tail -40 "$log"
echo "gtest: passed=$gp failed=$gf"
passed=$((passed + gp)); failed=$((failed + gf)); skipped=$gs
rm -f "$log"

# 2) golden YAML diffs through the CLI.
while IFS= read -r -d '' y; do
  spv="${y%.yaml}"
  [ -f "$spv" ] || continue
  if "$B/spirv-reflect" -y -v 1 "$spv" 2>/dev/null | tr -d '\r' | cmp -s - <(tr -d '\r' < "$y"); then
    passed=$((passed + 1))
  else
    echo "FAIL golden-yaml: $spv"; failed=$((failed + 1))
  fi
done < <(find tests -name '*.spv.yaml' -print0 | sort -z)

emit_ctrf "gtest+golden-yaml" "$passed" "$failed" "$skipped"
