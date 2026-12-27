#!/usr/bin/env python3
"""Check the skill's own files: frontmatter, links, size limits, portability. Standard library only.

Usage: python3 scripts/validate.py
Exit:  0 valid, 1 problems found.
"""

from __future__ import annotations

import ast
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MAX_NAME_CHARS = 64
MAX_DESCRIPTION_CHARS = 1024
MAX_COMPATIBILITY_CHARS = 500
MAX_SKILL_LINES = 500
MAX_SKILL_TOKENS = 5000
CHARS_PER_TOKEN = 4  # rough estimate; tokenizers differ between models

# Instructions the model reads must not depend on one vendor's tools or commands.
VENDOR_TERMS = re.compile(
    r"\b(claude|codex|gemini|copilot|cursor rules|openai|anthropic|gpt-?\d|TodoWrite|WebFetch|AskUserQuestion)\b",
    re.IGNORECASE,
)


def frontmatter(text: str) -> dict[str, str]:
    """Read the small YAML subset used here: scalars and folded blocks at top level."""
    match = re.match(r"---\n(.*?)\n---\n", text, re.DOTALL)
    if not match:
        return {}
    fields: dict[str, str] = {}
    key = ""
    for line in match.group(1).splitlines():
        top = re.match(r"([a-z-]+):\s*(.*)$", line)
        if top:
            key = top.group(1)
            fields[key] = "" if top.group(2) in (">-", ">", "|") else top.group(2)
        elif key and line.startswith("  "):
            fields[key] = f"{fields[key]} {line.strip()}".strip()
    return fields


def check_frontmatter(fields: dict[str, str]) -> list[str]:
    problems = []
    name = fields.get("name", "")
    if not re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", name) or len(name) > MAX_NAME_CHARS:
        problems.append(f"SKILL.md: invalid name {name!r}")
    if name != ROOT.name:
        problems.append(f"SKILL.md: name {name!r} must match directory {ROOT.name!r}")
    description = fields.get("description", "")
    if not 1 <= len(description) <= MAX_DESCRIPTION_CHARS:
        problems.append(f"SKILL.md: description is {len(description)} characters, limit {MAX_DESCRIPTION_CHARS}")
    if re.search(r"[<>]", description):
        problems.append("SKILL.md: description contains angle brackets, which some loaders reject")
    if len(fields.get("compatibility", "")) > MAX_COMPATIBILITY_CHARS:
        problems.append("SKILL.md: compatibility is too long")
    return problems


def check_document(path: Path, text: str, references: set[str]) -> list[str]:
    label = path.relative_to(ROOT)
    problems = []
    if text.count("\n```") % 2 + text.startswith("```"):
        problems.append(f"{label}: unbalanced code fence")
    for name in re.findall(r"`(?:references/)?([a-z0-9-]+\.md)`", text):
        if name not in references and not (ROOT / name).exists():
            problems.append(f"{label}: refers to missing {name}")
    for script in re.findall(r"scripts/([a-z-]+\.(?:sh|py))", text):
        if not (ROOT / "scripts" / script).exists():
            problems.append(f"{label}: refers to missing scripts/{script}")
    for term in sorted({m.group(0) for m in VENDOR_TERMS.finditer(text)}):
        problems.append(f"{label}: vendor-specific term {term!r}")
    for block in re.findall(r"\n```python\n(.*?)\n```", text, re.DOTALL):
        try:
            # Snippets may use top-level await, as in an async context.
            compile(block, str(label), "exec", ast.PyCF_ONLY_AST | ast.PyCF_ALLOW_TOP_LEVEL_AWAIT)
        except SyntaxError as exc:
            problems.append(f"{label}: Python snippet does not parse: {exc.msg}: {(exc.text or '').strip()}")
    return problems


def main() -> int:
    skill = (ROOT / "SKILL.md").read_text(encoding="utf-8")
    documents = {p: p.read_text(encoding="utf-8") for p in sorted((ROOT / "references").glob("*.md"))}
    references = {p.name for p in documents}

    problems = check_frontmatter(frontmatter(skill))
    problems += check_document(ROOT / "SKILL.md", skill, references)
    for path, text in documents.items():
        problems += check_document(path, text, references)
        if f"references/{path.name}" not in skill:
            problems.append(f"references/{path.name}: not reachable from SKILL.md")
    core = ROOT / "assets" / "core.md"
    problems += check_document(core, core.read_text(encoding="utf-8"), references)

    lines, tokens = skill.count("\n"), len(skill) // CHARS_PER_TOKEN
    if lines > MAX_SKILL_LINES or tokens > MAX_SKILL_TOKENS:
        problems.append(f"SKILL.md: {lines} lines, about {tokens} tokens; over the recommended size")

    print(f"SKILL.md: {lines} lines, about {tokens} tokens")
    for path, text in documents.items():
        print(f"{path.relative_to(ROOT)}: about {len(text) // CHARS_PER_TOKEN} tokens")
    for problem in problems:
        print(f"PROBLEM {problem}", file=sys.stderr)
    print("invalid" if problems else "valid")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
