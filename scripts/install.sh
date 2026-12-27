#!/usr/bin/env bash
#
# install.sh: put this skill where coding agents look for it.
#
# Usage: install.sh [--project DIR] [--claude] [--agents] [--link] [--replace] [--dry-run]
#   (default)       user-wide, for both locations below
#   --project DIR   install into one repository instead
#   --claude        only .claude/skills   (Claude Code)
#   --agents        only .agents/skills   (the shared location used by most other agents)
#   --link          symlink to this directory instead of copying
#   --replace       move an existing installation aside, then install
#   --dry-run       show what would happen
#
# An existing installation is never overwritten without --replace, and is never deleted.

set -euo pipefail

SOURCE="$(cd "$(dirname "$0")/.." && pwd -P)"
NAME=code-craft
ROOT="$HOME"
CLAUDE=0; AGENTS=0; LINK=0; REPLACE=0; DRY=0

while [ $# -gt 0 ]; do
  case "$1" in
    --project) [ $# -ge 2 ] || { echo "install: --project needs a directory" >&2; exit 2; }; ROOT="$2"; shift ;;
    --claude) CLAUDE=1 ;;
    --agents) AGENTS=1 ;;
    --link) LINK=1 ;;
    --replace) REPLACE=1 ;;
    --dry-run) DRY=1 ;;
    -h|--help) sed -n '3,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "install: unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done
if [ "$CLAUDE" -eq 0 ] && [ "$AGENTS" -eq 0 ]; then CLAUDE=1; AGENTS=1; fi
[ -d "$ROOT" ] || { echo "install: no such directory: $ROOT" >&2; exit 2; }
ROOT="$(cd "$ROOT" && pwd -P)"

BASES=()
[ "$CLAUDE" -eq 1 ] && BASES+=("$ROOT/.claude")
[ "$AGENTS" -eq 1 ] && BASES+=("$ROOT/.agents")

# Check every target first, so that a conflict never leaves a half-finished install.
for base in "${BASES[@]}"; do
  target="$base/skills/$NAME"
  if [ -e "$target" ] || [ -L "$target" ]; then
    if [ "$(cd "$target" 2>/dev/null && pwd -P)" = "$SOURCE" ]; then
      echo "install: $target already is this directory; nothing to do there"
    elif [ "$REPLACE" -eq 0 ]; then
      echo "install: $target exists. Use --replace to move it aside first." >&2
      exit 1
    fi
  fi
done

for base in "${BASES[@]}"; do
  target="$base/skills/$NAME"
  [ "$(cd "$target" 2>/dev/null && pwd -P)" = "$SOURCE" ] && continue
  if [ -e "$target" ] || [ -L "$target" ]; then
    # Outside skills/, so that the old copy is not discovered as a second skill.
    backup="$base/$NAME.backup-$(date +%Y%m%d-%H%M%S)"
    echo "move aside: $target -> $backup"
    [ "$DRY" -eq 1 ] || mv "$target" "$backup"
  fi
  if [ "$LINK" -eq 1 ]; then
    echo "link: $target -> $SOURCE"
    [ "$DRY" -eq 1 ] || { mkdir -p "$base/skills"; ln -s "$SOURCE" "$target"; }
  else
    echo "copy: $SOURCE -> $target"
    if [ "$DRY" -eq 0 ]; then
      mkdir -p "$target"
      for item in SKILL.md references scripts assets LICENSE NOTICE; do
        cp -R "$SOURCE/$item" "$target/"
      done
    fi
  fi
done
