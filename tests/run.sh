#!/usr/bin/env bash
# The catalog's gate: every check and test, one line each (GARDEN.md, Testing).
# Run from anywhere: BONE_BIN=/path/to/bone tests/run.sh [name-filter]
set -uo pipefail
cd "$(dirname "$0")/.."
: "${BONE_BIN:?set BONE_BIN to a bone 3 executable}"
export BONE_BIN
logs=$(mktemp -d /tmp/catalog-gate.XXXXXX)
filter=${1:-}
failed=0
total=0

run() {
  local name=$1 log start
  shift
  [[ -n $filter && $name != *"$filter"* ]] && return
  total=$((total + 1))
  log=$logs/${name//\//_}.log
  start=$SECONDS
  if timeout 300 "$@" > "$log" 2>&1 < /dev/null; then
    printf 'pass  %-34s %4ss\n' "$name" $((SECONDS - start))
  else
    printf 'FAIL  %-34s %4ss  %s\n' "$name" $((SECONDS - start)) "$log"
    failed=$((failed + 1))
  fi
}

run check.py python3 check.py
run gen-index python3 gen-index.py --check
run runtime-check python3 runtime-check.py
for t in tests/*_test.lua; do run "$t" luajit "$t"; done
for t in tests/*_test.py; do run "$t" python3 "$t"; done
echo "$((total - failed))/$total passed (logs: $logs)"
[ "$failed" -eq 0 ]
