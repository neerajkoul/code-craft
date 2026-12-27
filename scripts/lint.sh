#!/usr/bin/env bash
#
# lint.sh: fallback format, lint and type check for Python, Go and TypeScript/JavaScript.
# Prefer the repository's own commands when it has them.
#
# Usage: lint.sh [--fix] [PATH]
#   --fix    let tools modify files. The default only checks, so that running this
#            never adds unrelated formatting changes to a diff.
#   PATH     project directory (default: current directory)
#
# Exit: 0 every tool that ran passed, 1 findings, 2 bad usage, 3 nothing could be checked.
# Tools that are missing are listed as NOT RUN. Report that; it is not a pass.

set -uo pipefail

FIX=0
PROJECT="."
while [ $# -gt 0 ]; do
  case "$1" in
    --fix) FIX=1 ;;
    --check) FIX=0 ;;
    -h|--help) sed -n '3,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "lint: unknown option: $1" >&2; exit 2 ;;
    *) PROJECT="$1" ;;
  esac
  shift
done
cd "$PROJECT" 2>/dev/null || { echo "lint: no such directory: $PROJECT" >&2; exit 2; }

PASSED=""; FAILED=""; NOT_RUN=""

run() { # run LABEL COMMAND...
  local label="$1"; shift
  printf '\n==> %s\n' "$label"
  if "$@"; then PASSED="$PASSED $label"; else FAILED="$FAILED $label"; fi
}
missing() { NOT_RUN="$NOT_RUN $1"; }
have() { command -v "$1" >/dev/null 2>&1; }

# gofmt and goimports exit 0 even when files need formatting, so check their output.
format_is_clean() {
  local files
  files=$("$1" -l .) || return 1
  [ -z "$files" ] || { printf 'needs formatting:\n%s\n' "$files"; return 1; }
}

if [ -f pyproject.toml ] || [ -f setup.cfg ] || [ -f setup.py ] || [ -f requirements.txt ]; then
  if have ruff; then
    if [ "$FIX" -eq 1 ]; then
      run ruff-format ruff format .
      run ruff-check ruff check --fix .
    else
      run ruff-format ruff format --check .
      run ruff-check ruff check .
    fi
  else missing ruff; fi
  # Only type-check projects that configure mypy; otherwise the output is mostly noise.
  if [ -f mypy.ini ] || [ -f .mypy.ini ] || grep -qs '^\[tool\.mypy\]' pyproject.toml || grep -qs '^\[mypy\]' setup.cfg; then
    if have mypy; then run mypy mypy .; else missing mypy; fi
  fi
fi

if [ -f go.mod ]; then
  for tool in gofmt goimports; do
    if ! have "$tool"; then missing "$tool"
    elif [ "$FIX" -eq 1 ]; then run "$tool" "$tool" -w .
    else run "$tool" format_is_clean "$tool"; fi
  done
  if have go; then run go-vet go vet ./...; else missing go-vet; fi
  if have golangci-lint; then run golangci-lint golangci-lint run ./...; else missing golangci-lint; fi
fi

if [ -f package.json ]; then
  BIN=node_modules/.bin
  if [ -f tsconfig.json ]; then
    if [ -x "$BIN/tsc" ]; then run tsc "$BIN/tsc" --noEmit; else missing tsc; fi
  fi
  if [ -x "$BIN/eslint" ]; then
    if [ "$FIX" -eq 1 ]; then run eslint "$BIN/eslint" --fix .; else run eslint "$BIN/eslint" .; fi
  else missing eslint; fi
  if [ -x "$BIN/prettier" ]; then
    if [ "$FIX" -eq 1 ]; then run prettier "$BIN/prettier" --write .; else run prettier "$BIN/prettier" --check .; fi
  fi
fi

printf '\nlint: passed:%s\n' "${PASSED:- none}"
[ -n "$FAILED" ] && printf 'lint: FAILED:%s\n' "$FAILED"
[ -n "$NOT_RUN" ] && printf 'lint: NOT RUN (tool not installed):%s\n' "$NOT_RUN"
[ -n "$FAILED" ] && exit 1
if [ -z "$PASSED" ]; then echo "lint: nothing was checked in $(pwd)" >&2; exit 3; fi
exit 0
