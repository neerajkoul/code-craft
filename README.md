# code-craft

An [Agent Skill](https://agentskills.io) that gives a coding model a consistent engineering standard for writing, changing, debugging, designing and reviewing production code.

It is plain Markdown, and does not depend on any vendor's tools, commands or syntax. The same folder, unmodified, works with Claude Code and with other agents that read the Agent Skills format. For models that cannot read files, there is a compact version to paste.

## Install

```bash
scripts/install.sh
```

This copies the skill to two user-wide locations, which cover the common agents:

| Location | Read by |
|---|---|
| `~/.claude/skills/code-craft` | Claude Code |
| `~/.agents/skills/code-craft` | Codex, Cursor, Gemini CLI, GitHub Copilot and others that use the shared location |

Useful options: `--project DIR` installs into one repository (commit it to share with a team), `--claude` or `--agents` picks one location, `--link` symlinks instead of copying, `--dry-run` shows what would happen. An existing installation is left alone unless you pass `--replace`, which moves it aside.

Some agents, including Cursor and VS Code, read both locations and may list the skill twice. If so, install to only one of them.

Agents change where they look, so check your tool's documentation if the skill does not appear: [Codex](https://developers.openai.com/codex/skills), [Cursor](https://cursor.com/docs/skills), [Gemini CLI](https://geminicli.com/docs/cli/skills/), [VS Code and Copilot](https://code.visualstudio.com/docs/agent-customization/agent-skills).

### Tools without skill support

- **The model can read files:** add this to the instructions file your tool loads (`AGENTS.md`, `GEMINI.md`, a rules file or similar), with the path adjusted:

  ```markdown
  For any task that writes, changes or reviews code, first read `.agents/skills/code-craft/SKILL.md` and follow it.
  ```

- **The model cannot read files** (chat window, plain API call, small context): paste [`assets/core.md`](assets/core.md) into the system prompt. It is about 1,000 tokens and stands on its own.

## How it adapts to different models

Behaviour depends on what a model can do, not on which model it is.

| Situation | What the skill asks for |
|---|---|
| Ample context and file access | Read every reference that matches the change |
| Limited context | One reference at a time, noting the rules that matter; one review lens at a time |
| No file access | Work from `SKILL.md` or `assets/core.md` alone |
| Cannot run commands | Give the commands, and label the result as unverified |

`SKILL.md` is about 3,000 tokens. References are 1,400 to 5,900 tokens each and load only when the change calls for them. Process scales with risk, so a typo fix does not trigger a design review.

## What is inside

`SKILL.md` holds the risk tiers, the reference routing table, the order of work, pre-coding questions, rules that always hold, evidence requirements and the nine review lenses.

| Area | References |
|---|---|
| Working method | `engagement` `tdd` `review-protocol` |
| Correctness and safety | `correctness` `security` `concurrency` |
| Efficiency | `performance` (measuring) `cpu` `memory` |
| Data | `data-access` `migrations` `caching` |
| Scale and distribution | `scalability` `system-design` `distributed` `queues` `workflows` `resilience` |
| Change and structure | `api-contracts` `feature-flags` `modularity` `operability` |
| Languages | `python` `golang` `typescript` |

| Script | Purpose |
|---|---|
| `review-scan.sh` | Greps the lines added by a change for risky patterns in Python, Go, TypeScript, JavaScript and SQL. Produces leads, not verdicts. |
| `lint.sh`, `test.sh` | Fallbacks for projects without their own commands. They check only, unless given `--fix`, and list tools that were not run. |
| `install.sh` | Installs the skill |
| `validate.py` | Checks this repository: frontmatter, links, sizes, snippet syntax, vendor-neutral wording |

## Changing it

- **Add a topic:** create `references/<topic>.md` with the same outline (when to open, patterns, fingerprints, checklist), and add a row to the routing table in `SKILL.md`. A reference missing from that table will not be read.
- **Add a language:** the same, following an existing language file.
- **Keep it neutral:** describe the action ("search the repository"), not one product's tool.
- If you change a rule in section 5 of `SKILL.md`, update `assets/core.md` to match.
- Run `python3 scripts/validate.py` afterwards.

## Attribution

`references/engagement.md` is adapted from [multica-ai/andrej-karpathy-skills](https://github.com/multica-ai/andrej-karpathy-skills) (MIT). See [NOTICE](NOTICE).

[MIT license](LICENSE).
