#!/usr/bin/env bash
#
# test.sh: fallback test run for Python, Go and TypeScript/JavaScript.
# Prefer the repository's own commands when it has them.
#
# Usage: test.sh [--coverage-floor N] [PATH]
#   --coverage-floor N   fail if Python or Go coverage is below N percent (default: report only)
#   PATH                 project directory (default: current directory)
#
# Exit: 0 all suites passed, 1 a suite failed, 2 bad usage, 3 no tests could be run.

set -uo pipefail

FLOOR=0
PROJECT="."
while [ $# -gt 0 ]; do
  case "$1" in
    --coverage-floor)
      [ $# -ge 2 ] || { echo "test: --coverage-floor needs a number" >&2; exit 2; }
      FLOOR="$2"; shift ;;
    -h|--help) sed -n '3,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "test: unknown option: $1" >&2; exit 2 ;;
    *) PROJECT="$1" ;;
  esac
  shift
done
case "$FLOOR" in ''|*[!0-9]*) echo "test: coverage floor must be a whole number" >&2; exit 2 ;; esac
cd "$PROJECT" 2>/dev/null || { echo "test: no such directory: $PROJECT" >&2; exit 2; }

PASSED=""; FAILED=""; NOT_RUN=""
PROFILE=""
cleanup() { [ -n "$PROFILE" ] && rm -f "$PROFILE"; }
trap cleanup EXIT

have() { command -v "$1" >/dev/null 2>&1; }
record() { if [ "$2" -eq 0 ]; then PASSED="$PASSED $1"; else FAILED="$FAILED $1"; fi; }

if [ -f pyproject.toml ] || [ -f setup.cfg ] || [ -f setup.py ] || [ -f requirements.txt ]; then
  if have pytest; then
    printf '\n==> pytest\n'
    if pytest --help 2>/dev/null | grep -q -- '--cov-branch'; then
      pytest --cov=. --cov-branch --cov-report=term-missing --cov-fail-under="$FLOOR"
    else
      [ "$FLOOR" -gt 0 ] && { echo "test: pytest-cov is required for --coverage-floor" >&2; exit 2; }
      pytest
    fi
    code=$?
    # 5 means that no tests were collected. That is not a pass.
    if [ "$code" -eq 5 ]; then NOT_RUN="$NOT_RUN pytest(no-tests-found)"; else record pytest "$code"; fi
  else NOT_RUN="$NOT_RUN pytest"; fi
fi

if [ -f go.mod ]; then
  if have go; then
    printf '\n==> go test -race\n'
    PROFILE=$(mktemp)
    go test -race -covermode=atomic -coverprofile="$PROFILE" ./...
    code=$?
    if [ "$code" -eq 0 ] && [ -s "$PROFILE" ]; then
      total=$(go tool cover -func="$PROFILE" | awk 'END { sub(/%/, "", $NF); print $NF }')
      echo "total coverage: ${total}%"
      if awk -v t="$total" -v f="$FLOOR" 'BEGIN { exit !(t + 0 < f + 0) }'; then
        echo "test: Go coverage ${total}% is below ${FLOOR}%" >&2
        code=1
      fi
    fi
    record go "$code"
  else NOT_RUN="$NOT_RUN go"; fi
fi

if [ -f package.json ]; then
  if ! have node; then NOT_RUN="$NOT_RUN node"
  elif node -e 'const s = require("./package.json").scripts || {}; process.exit(s.test && !/no test specified/.test(s.test) ? 0 : 1)'; then
    manager=npm
    [ -f pnpm-lock.yaml ] && manager=pnpm
    [ -f yarn.lock ] && manager=yarn
    { [ -f bun.lock ] || [ -f bun.lockb ]; } && manager=bun
    if have "$manager"; then
      printf '\n==> %s run test\n' "$manager"
      CI=1 "$manager" run test   # CI=1 keeps common runners out of watch mode
      record "$manager-test" $?
    else NOT_RUN="$NOT_RUN $manager"; fi
  else NOT_RUN="$NOT_RUN package.json(no-test-script)"; fi
fi

printf '\ntest: passed:%s\n' "${PASSED:- none}"
[ -n "$FAILED" ] && printf 'test: FAILED:%s\n' "$FAILED"
[ -n "$NOT_RUN" ] && printf 'test: NOT RUN:%s\n' "$NOT_RUN"
[ -n "$FAILED" ] && exit 1
if [ -z "$PASSED" ]; then echo "test: no tests were run in $(pwd)" >&2; exit 3; fi
exit 0
