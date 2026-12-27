---
name: code-craft
description: Apply engineering standards when writing, refactoring, reviewing, auditing, or extending Python / Go / TypeScript / JavaScript / TSX code. Fires whenever such a file is created or edited, whenever a diff or PR is reviewed, and on "/review", "review this PR", "review the diff", "code review", "audit this", "fix the bug", "implement X", "add a feature", "refactor X", "make this faster", "make this safer", "add tests", "harden this", "is this production-ready". Also triggers on Bash `gh pr diff/view/create`, `git diff`, `git show`, and edits to `*.py`, `*.go`, `*.ts`, `*.tsx`, `*.js`, `*.jsx`. Covers TDD, modularity, performance, memory, resilience, security, review-comment style, and the five mandatory dimensions (performance, modularity, concurrency, memory, scale). Stays active for the whole conversation once triggered — re-apply on every code-touching turn without waiting for a re-trigger.
---

# code-craft

Engineering principles for production-grade Python, Go, TypeScript. Simplicity, correctness, performance, maintainability over cleverness. Non-negotiable defaults; deviate only on user instruction or when a principle genuinely doesn't apply.

## How to use

**Mandatory load — cross-cutting refs** before any code, diff, or review:

```
references/engagement.md   — engage before coding
references/tdd.md          — test-first workflow
references/resilience.md   — pools, timeouts, breakers, retries
references/security.md     — threat model, OWASP, dep hygiene
references/performance.md  — measurement loop, profilers, percentiles
```

**Language refs** for whatever's in play (mixed-language → every relevant one):

```
references/python.md      references/golang.md      references/typescript.md
```

**Topic refs — on demand.** Same binding force once loaded.

| Task touches… | Open |
|---|---|
| Queue consumer, retry, multi-service workflow, distributed lock, webhook | `distributed.md` |
| Goroutines / async tasks / channels / locks / worker pools | `concurrency.md` |
| Public API (REST / gRPC / proto / webhook / SDK) add or change | `api-contracts.md` |
| Any cache (in-process LRU, Redis, CDN) | `caching.md` |
| Any feature flag — new, change, removal | `feature-flags.md` |
| Any DDL or data backfill on populated table | `migrations.md` |

References and this file are **one prompt** — rules in refs bind as hard as rules here.

**Workflow:** detect mode → engagement principles → core principles → review checklist → `scripts/lint.sh` + `scripts/test.sh`.

**Persistence.** Stays active every code-touching turn. Off: user says "stop applying code-craft" / "skip the review", or no code involved.

---

## Mode detection

**Greenfield** — "build", "create", "scaffold", "new", "implement X", "design X" where X doesn't exist. Failing test first → minimum code to pass. Small interface in front of every external dep. Pool/breaker/timeout/retry chosen upfront. Threat-model before input/auth/secret. No params or abstractions beyond concrete need.

**Refactor** — "fix", "refactor", "update", "extend", "rename", "harden", "make this faster", "add tests", reference to existing files. In-path cleanup required; off-path mentioned, not made. No new abstractions unless change requires. Preserve existing tests. Minimal diff — every changed line traces to request.

**Review** — "/review", "review this PR", "audit this", `gh pr diff/view`, `git diff` on someone else's change. Every change through **Review checklist**. One comment per issue in **WHAT/WHY/FIX**. Skip style nits unless they change meaning.

Ambiguous ("add endpoint to existing service") → new code greenfield, surrounding refactor.

---

## Mandatory engineering dimensions

Every task examined across five dimensions even when user doesn't name them.

| Dimension | Forces you to ask |
|---|---|
| **Performance** | Hot-path allocations? Hidden serializations? N round-trips for N items? Regex / pydantic / JSON cost per call? Bottleneck measured or estimated? |
| **Modularity** | Layer boundaries respected? Ports / adapters separated? Logic duplicated across files? Imports that shouldn't exist? |
| **Concurrency** | Check-then-act races? TOCTOU on quota / state / cache? Shared mutable state across tasks / goroutines? Cancellation paths? ContextVar / async-task boundary leaks? Idempotency on retry? |
| **Memory** | Bounded buffers / queues / caches? Streaming over materializing? Allocations inside loops? Unbounded growth keyed by user input? Freed aggressively on long-lived workers? |
| **Scale** | What changes at 10× traffic / rows / users / payload? Keyset vs offset pagination? Fanout bounded? Sequential I/O that should batch? Cache budget vs eviction? |

**Rules:**

1. Tag dimension per finding: `🔴 (concurrency, scale): N sequential Redis GETs …`.
2. Greenfield/refactor: pre-flight table (see *Output expectations*) before first function.
3. N/A is stated with reason, not skipped. "No concurrency concerns: single-process script."
4. Reviews graded on dimension coverage, not finding count. 20 naming nits that missed N+1 and unbounded queue < 5 findings hitting each lens.

### Scan that enforces it

Failure mode: correctness + security dominate; perf/memory/concurrency/scale demoted to 🟢 or omitted. Run scan *before* verdict.

**Procedure.** Walk every loop, every `await`, every serialization boundary, every cache/map/dict, every new query. Match against catalogs below. Per-request / per-event / per-row smell = at least 🟡.

**Severity floor:**

1. Hot-path perf never 🟢. Per-request/event/row finding = minimum 🟡.
2. Multi-dim findings get every tag. 100 MB `file.read()` on event loop = `🔴 (memory, performance)`.
3. No "covered in summary" demotion. Perf finding inline as its own comment.

**Output gate.** Five-row table before findings, each dim → finding(s) or N/A with reason:

```
| Dim          | Finding(s)                                        |
|--------------|---------------------------------------------------|
| Performance  | F2 (100 MB buffer), F4 (per-request env read)     |
| Concurrency  | N/A — no new shared state, locks, or fan-out.     |
| Memory       | F2 (same as perf — tag both), F3 (unbounded cache)|
```

**Self-grade before posting:** every loop got perf-eye? every `await` in `for` a "should this be `gather`?"? every cache an eviction check? every new query a "10× rows" check? Missing → add.

---

## Engagement principles

Full in `references/engagement.md`.

**A. Think before coding.** State non-obvious assumptions. Present interpretations when ambiguous. Push back when simpler exists. Stop and ask when confused.

**B. Surgical changes.** In-path cleanup required (bad names, magic numbers on lines you touch). Off-path mentioned, not made. Match existing style. Remove only imports/vars your change made unused.

**C. Goal-driven execution.** Imperative → verifiable: "fix the bug" → "test reproducing it, then make it pass." Multi-step: plan with verification per step.

### Pre-flight — 5 questions before code

1. **Each input source?** External → validate at boundary, narrow types, bound size. Internal → trust signature.
2. **Resource lifecycle owner?** DB conn, file, subscription, goroutine, timer — every acquire needs matching release.
3. **Worst legal input?** Empty, 1-element, MAX_INT, negative, None, NaN, multi-byte Unicode, max contract size.
4. **Partial failure?** Crash mid-mutation, network blip after write, downstream timeout, deploy rollover mid-request.
5. **How will I know it worked?** Failing test green, log line, metric, exit-0 command.

Any "I don't know" is next question, not next line of code.

---

## Core principles

1. **Simplicity default.** Plain functions, simple data classes over inheritance. Explicit over decorator/metaclass/reflection/code-gen.
2. **One thing per entity.** Single nameable purpose. Name contains "and" → split.
3. **Naming is documentation.** `attempts_remaining` beats `n`. Units in name: `timeout_seconds`, `max_payload_bytes`.
4. **Comments explain why.** Constraint that forced the choice. Density high around concurrency, retries, edge cases, external systems.
5. **No magic numbers/strings.** Literal → named constant. `0`/`1`/`-1` exempt.
6. **Specific exceptions, no silent failures.** Narrowest catch. Every caught exception handled meaningfully + logged with context, or re-raised with added context. `except: pass` is almost always a bug.
7. **Open for extension, closed for modification.** New requirement → extend behind existing interface.
8. **TDD default.** Fail → minimum pass → refactor green. Unit + integration both required.
9. **Splitting signals:** function > one screen; boolean parameters; tuple returns.
10. **Lint, format, test before done.** `scripts/lint.sh`, `scripts/test.sh` are the gate.

---

## Review checklist

### Fast pass — anti-pattern fingerprints

30-second smoke pass.

#### Mechanical scan — grep before semantic review

**Run grep first, before reading for semantics.** The one automatable part of review.

```bash
scripts/review-scan.sh                  # diff vs origin/main
scripts/review-scan.sh main HEAD~5      # arbitrary range
scripts/review-scan.sh --staged         # staged changes
scripts/review-scan.sh --paths 'src/**' # explicit glob
scripts/review-scan.sh --list-patterns  # print patterns + descriptions
```

Output: `LANG | PATTERN | file:line: matched_text`. Exit 0 iff zero hits.

**Categories** (see `scripts/review-scan.sh --list-patterns` for full set):

- **Python** — silenced failures (`except: pass`, `except BaseException`), bare suppressions (`# noqa` / `# type: ignore` no code), inline imports, mutable default args, `== None`/`True`/`False`, `range(len(...))`, insecure RNG, missing `timeout=` on `requests`/`httpx`, `f"..."` in `execute()`/`subprocess.*`, `**kwargs` passthrough, `os.environ.get` outside config, `assert`/`print`/`time.sleep` in non-test, bare TODOs. **Security / boundary patterns**: `secret/token/hmac == …` timing-attack equality, `getattr(obj, dyn_name)` with non-literal name, FastAPI/Flask handlers with untyped `body: dict` / `payload: Any` (no Pydantic schema at the boundary).
- **TypeScript/JS** — `: any` / `as any`, `as <T>` (excl `as const`/`as unknown`), non-null `!`, `==`/`!=`, `Math.random`, bare `eslint-disable` / `// @ts-ignore` / `// @ts-nocheck`, non-test `console.log`, `fetch(` no `signal:`, bare `JSON.parse`, empty `.catch(() => {})`, `eval(` / `new Function(`, `setTimeout(string, …)`, banned `Function`/`Object` types, axios import, `process.env.X` outside config, bare TODOs. **Security / boundary patterns**: `catch (e: any)` (TS 5+ defaults to `unknown`), `token/secret/signature ===` timing-attack equality, `new XMLHttpRequest()` legacy, `localStorage.setItem(... token|secret|password|jwt ...)` XSS exfiltration vector.
- **Go** — ignored errors (`_ = fn()`), `http.DefaultClient`, `math/rand` for security, `fmt.Sprintf` into SQL, `fmt.Errorf` no `%w`, bare `// nolint`, non-test `panic(`, `defer` inside loop, `regexp.MustCompile` inside function body, `ioutil.*`, non-test `time.Sleep`, `interface{}` (Go 1.18+ has `any`), bare `recover()` no re-panic, `go func()` fire-and-forget without `errgroup`/wait, bare TODOs. **Security / boundary patterns**: `Token/Secret/HMAC == …` timing-attack equality, `context.Background()` outside `main`/`*_test.go` (request context not propagated). **Test hygiene**: `os.Setenv` in `*_test.go` (race risk; use `t.Setenv`), `time.Now()` in `*_test.go` (non-deterministic; inject a clock).

**Procedure:** run each applicable pass → triage hits (real / justified / FP) → real hits go inline (group by file) → one line per language in verdict ("Python pass: 8 hits → 5 findings, 3 justified. Go: N/A — no `.go` changes.").

**FP discipline:** intentional pattern gets one-line code comment (`# noqa: F401  cycle break`) so next scan doesn't re-flag. Patterns > 30% FP rate refined or dropped.

#### Shape catalog — beyond grep

- `except: pass` / `except Exception: pass` / Go `_ = something()` on returned error — silenced failure.
- `# noqa` / `# type: ignore` / `eslint-disable` / `// nolint` no inline reason.
- `==` on tokens/secrets/signatures/HMAC — timing attack. Use `hmac.compare_digest` / `subtle.ConstantTimeCompare`.
- `random.random()` / `Math.random()` for tokens/ids/session keys — use `secrets` / `crypto/rand` / `crypto.randomBytes`.
- `assert` for runtime validation in Python — disabled under `-O`. Raise.
- `getattr(obj, dyn_name)` with dynamic name → `dict` lookup or `match`.
- `def f(items=[])` / `def f(d={})` — mutable default shared across calls. Default `None`, build in body.
- `range(len(seq))` → `enumerate(seq)`.
- `if x == None` / `== True` / `== False` — use `is`.
- `for x in lst: lst.append(...)` — mutation during iteration. Iterate copy.
- String concat for paths — `Path()/"b"` (Py), `filepath.Join` (Go), `path.join` (Node).
- String-parsing URLs / datetimes / JSON / semver / IPs — use the library.
- `time.sleep()` in production — missing signal or backoff.
- `print()` in library code — structured logger.
- `try` wrapping 50+ lines — narrow to exact failing call.
- `try` + `finally` no `except` (Py), no `catch` (TS), bare `defer fn()` whose `fn` returns error (Go) — cleanup runs, failure invisible. Add observation + map to domain error before propagating.
- New Pydantic-less handler (Py), validator-less JSON bind (Go), zod-less `JSON.parse` of untrusted (TS) — every untrusted boundary owes a schema.
- `**kwargs` through 3+ layers — type erasure.
- **Inline import inside function** no cycle / optional-dep / cost justification. Legit: cycle break, optional dep gate, genuinely expensive imports.
- `catch (BaseException)` (Py) — catches `KeyboardInterrupt` / `SystemExit`.
- New `os.environ.get(...)` outside config — drift; perf smell when per-request.
- New `axios` import (TS), `requests.get` no `timeout=` (Py), `http.DefaultClient` (Go) — wrong "no timeout" defaults.
- `// TODO` / `# TODO` no issue link — fix, file, or remove.

### Discipline cheatsheet — points at refs

- **Scalability.** Unbounded fanout (goroutine/task/query per item) → bound it. Nested `for` over growing collection → map/set. Hidden remote calls in lazy getters / ORM lazy-load — make cost visible or batch. → `concurrency.md`, `distributed.md`.
- **Reliability.** Bounded retries + backoff + jitter; cancellation propagated; timeouts everywhere; bounded queues; graceful degradation; no startup health checks on deps. → `resilience.md`.
- **Distributed.** At-least-once assumed; no dual writes (CDC/outbox); idempotency built; locks need fencing; no cross-node wall-clock for correctness; per-partition ordering; saga over distributed txn. → `distributed.md`.
- **Concurrency.** Structured concurrency default (`TaskGroup`, `errgroup`, `AbortController` wrappers); cancellation propagates; bounded fanout; no locks across remote calls; CPU off event loop. → `concurrency.md`.
- **Backwards compatibility.** API change needs migration path + deprecation headers + contract tests. Schema: expand → migrate → contract. Feature flags + kill switches for non-trivial blast radius. → `api-contracts.md`, `migrations.md`, `feature-flags.md`.
- **Side effects.** Beyond-the-diff caller impact. Shared module state. Event emission = public-API change. New cache layer changes consistency + invalidation → `caching.md`.
- **Performance.** Claim without numbers → reproduce or downgrade. Mean without tail → demand p50/p99. CPU win without `-benchmem`/`tracemalloc` diff is suspect. No hot-path code without benchmark gate. → `performance.md`.
- **Memory.** Stream over materialize; reuse over reallocate; bounded caches with eviction; free aggressively in long-lived workers.
- **Security.** Boundary-validate untrusted input with narrow types. Parameterize SQL/shell/templates. Authn vs authz on every state-changing route. Secrets never logged/in URLs/in env defaults. Constant-time compare for tokens. SSRF protections on user URLs. Strong crypto; `secrets`/`crypto/rand` for tokens. Pin + scan deps. Rate-limit public endpoints. → `security.md`.
- **Production readiness.** Structured logs with correlation IDs (request_id, trace_id, user_id, tenant_id); no secrets / full bodies. Counters per event, histograms per latency, gauges per queue/pool. Spans per external call; `traceparent` propagated. Kill switch for newly-launched features → `feature-flags.md`.
- **Testing.** Failure-path test per `except X` / `if err != nil`. Timeout test injects slow fake. Concurrency test with concurrent callers; `go test -race`. → `tdd.md`.

### Subtle bugs — the deep pass

Concurrency, state, time, resource lifecycle.

**Concurrency.**
- **Check-then-act on shared state.** Atomic upsert, `INSERT … ON CONFLICT`, or lock the sequence.
- **Read-modify-write no sync.** `INCR`, `WATCH/MULTI`, optimistic version, row lock.
- **Lock-order inversion.** Sort by global order or collapse to one lock.
- **Lock across I/O.** Never hold across `await` to remote.
- **Cancellation gaps.** Wrap commits/acks/publishes to clean state; `asyncio.shield()` must-complete bit.
- **Goroutine/task leaks.** Every concurrent unit has known exit path.
- **Memory-visibility hazards.** Go shared state without `sync.Mutex`/atomics → stale reads.

**Locking.**
- **Wrong granularity.** Shard, `sync.Map`, or read-mostly when reads dominate.
- **Recursive on non-reentrant.** `asyncio.Lock` isn't reentrant.
- **Leaked on exception.** Acquire-then-raise without `finally`/`defer`.
- **Sleep inside lock.** Burns every waiter's budget.

**Memory.**
- **Closure captures world.** Long-lived callback capturing `request` pins request graph. Extract fields before awaiting.
- **Listener never removed.** `emitter.on("x", h)` no matching `off` leaks per subscription.
- **Cache no eviction/TTL.** `_CACHE[user_id] = obj` keyed by user input → OOM under enumeration.
- **Defer/cleanup not running.** Early `return` before `defer file.Close()`; `finally` raising and masking original error.
- **Slice retains backing array.** Go slice over 100 MB buffer keeps it all. Copy small bit out.

**Scheduling.**
- **CPU on event loop.** `json.dumps(huge)`, `bcrypt.hashpw()`, `re.search` on megabyte → thread/process pool.
- **Unbounded fanout under retry.** Retry × parallel × transient = N × attempts. Semaphore surviving across attempts.
- **Wake-up storms.** N consumers backing off same duration. Add jitter.
- **Priority inversion.** Background holds lock/pool slot foreground needs. Separate pools.
- **Tail timeouts.** p99 10× p50 from one slow caller. Per-call deadline + adaptive concurrency.

**Time, encoding, boundaries.**
- **Empty / single-element input.** `[].max()`, `"".split(",")`. Every iteration owes 0-item and 1-item tests.
- **Integer overflow.** `int * 1024 * 1024` on `int32` (Go) wraps negative.
- **Boundary values.** 0, 1, MAX_INT, negative, None, NaN, +Inf.
- **Clock skew.** TTL/expiry across nodes with different clocks. One source of truth or tolerate explicitly.
- **DST/timezone.** `datetime.now()` no tz; "midnight local" fires twice/year. UTC.
- **Unicode and length.** `len(s)` is code-points (Py), bytes (Go). 10-char username can be 40 bytes UTF-8.
- **Crash mid-mutation.** Next request must not assume "no rows" or "all rows" — transactions, idempotent retries, marker row.
- **`LIMIT` no `ORDER BY`.** Postgres returns undefined order.

### CPU & memory budget — review for waste

- **Unnecessary work.** Computed-and-never-used, loaded-and-discarded, logged at silenced level. Delete.
- **Recomputation in loop.** Same lookup / compiled regex / env read. Hoist.
- **Wrong data structure.** Linear scan where set/map is O(1).
- **Materialising intermediates.** `list(map(f, list(filter(g, items))))` → generator pipeline + one consumer.
- **Hot-path allocation.** New buffer per request, dict per row, closure per call. Pool, hoist, pre-allocate.
- **Serialise-then-reparse.** `json.loads(json.dumps(x))` for deep clone. `copy.deepcopy` only when needed.
- **Log eval at silenced level.** `logger.debug(f"big {expensive()}")` evaluates even when debug off. Use `%`-style or `isEnabledFor`.
- **Eager eval of optional paths.** Computed for `if` that runs 1%. Defer inside branch.
- **Reflection on hot paths.** `getattr` in loop, `encoding/json` reflection on write-heavy path. Cache or codegen.
- **Float where int suffices.** Counter, byte count, ms timestamp → `int`.
- **Bouncing encoding.** `bytes → str → bytes → str`. Pick a side at boundary.
- **Copy when you could window.** `memoryview` (Py), slice header (Go), `Buffer.subarray` (Node).
- **String concat in loops.** `s += part` is O(n²). Accumulate + join / `strings.Builder` / `Buffer[]`.

### Escalation — flag in PR description

Schema migrations (`migrations.md`); public API contract changes (`api-contracts.md`); new framework/library/vendor; hot paths (request handler, queue consumer, fan-out worker); auth/secrets/crypto/untrusted input; cross-service fanout on deploy; new saga/outbox/CDC (`distributed.md`); new distributed lock or leader election; new cache layer with non-trivial blast radius (`caching.md`); new feature flag with non-trivial blast radius (`feature-flags.md`).

---

## Diff-shape heuristics

- **> 500 net lines.** Suggest splitting.
- **> 10 files, mixed concerns.** "feat: add X, fix Y, refactor Z" is three PRs.
- **Test count fell while code rose.** Contract change or silent coverage regression.
- **No new test alongside new branch.** Every new `if`/`switch` arm owes a test.
- **Lock file changed no manifest change.** Transitive bump — CVE fix or silent regression. Note it.
- **Pure rename/move.** Verify no behaviour change.
- **Comment density dropped.** Check each deletion.
- **New `// TODO` / `# TODO`.** Fix, file, or delete.

---

## Review output style

Receiving developer reads, gets it in plain English, applies fix.

**Per-comment — WHAT / WHY / FIX:**

```
path/to/file.py:42 — 🔴 must-fix

WHAT: Retry loop has no maximum attempts — can loop forever
if downstream stays unreachable.

WHY: Unbounded retry under a flapping downstream holds this request,
its pool connection, and any locks — indefinitely; requests queue
behind the stuck slot until the pod OOMs. Standard pattern: bounded
retry + exponential backoff + breaker outside.

FIX:
    for attempt in range(MAX_RETRIES):       # was: while True
        try:
            return call_downstream()
        except RetryableError:
            backoff(attempt)
    raise GiveUp()
```

**Rules:**

1. One issue per comment.
2. Always WHAT/WHY/FIX. WHAT = one-line defect. WHY = mechanism + consequence + principle (2–4 sentences). FIX = concrete change, ideally code.
3. Plain English in all three.
4. Concrete fix. Two-line → paste. Structural → sketch shape in 3–5 lines. Words → under three sentences.
5. Severity: 🔴 must-fix (correctness, security, data loss, crash) / 🟡 should-fix (reliability, perf, maintainability cliff) / 🟢 nice-to-have. Add dimension tag when driven by one of five. Each review engages all five at least once, or states N/A in verdict.
6. Impact sentence when severity ≥ 🟡.
7. Link principle when non-obvious ("See code-craft → Scalability → hidden remote calls").
8. No praise, no restating diff, no linter-caught items, no drive-by style.
9. Suggest, don't dictate. Two reasonable fixes → name both, recommend one.
10. Tone: polite, neutral, peer-not-defendant. Uncertain → question.
11. Actionable. "Could be cleaner" is noise — name it or skip.
12. Approve when only minor remain. Don't block on style or 🟢.

### Review posture

- Mechanical pass first, prose pass second.
- Two semantic passes. Skim every file → map changes → then comment.
- Ask "why this, not that". Non-obvious choice has an answer; phrase as question.
- Cap one stretch at ~400 lines. Past that, comments drift to noise.
- Walk away when nit-picking — fatigue signal.
- Don't fix it yourself. Suggest, don't commit.
- Self-check each comment. WHAT specific? WHY names mechanism? FIX works as written?

### Pre-post checklist

- [ ] Mechanical scan ran. Hits triaged.
- [ ] Scan summary in verdict (one line per language).
- [ ] Five-dimension table at top. No dimension silent.
- [ ] Anti-relabel check. Hot-path 🟢 upgraded; multi-dim tags complete.
- [ ] Backwards-compat scan. Rename/removed field/type change in wire schema, public function, or DB column.
- [ ] PR description vs diff drift reconciled.
- [ ] No drive-by style nits.
- [ ] Severity floor honored. Every 🔴 = correctness/security/data-loss/crash. Every 🟡 has impact sentence.

Missed box = re-do, not submit.

---

## Receiving review feedback

Default LLM behavior — perform agreement, implement immediately — wrong on both counts.

No performative agreement. Skip "You're absolutely right!". Don't code before understanding; reviewer may be wrong, missing context, or pointing at symptom. Restate change, ask if unclear, push back with technical reason if wrong — *then* implement.

**READ → UNDERSTAND → VERIFY → EVALUATE → RESPOND → IMPLEMENT.**

1. **READ** every comment fully first (they interact).
2. **UNDERSTAND** — restate ask in one sentence; can't → ask.
3. **VERIFY** technical claim. "N+1" → grep call sites. "Crashes on empty" → run.
4. **EVALUATE** cost vs benefit. "Proper" refactor adding three files for one use case is YAGNI — say so.
5. **RESPOND** before implementing when contested.
6. **IMPLEMENT** with verification. No "done" until verification passed.

Trusted partner / own diff → implement after understanding; skip verify when unambiguous. External reviewer → verify claim first. Wrong → push back with evidence.

---

## Output expectations

1. Engage before coding on non-trivial tasks (assumptions, ambiguities, simpler alternatives).
2. State mode (greenfield/refactor/review) at top, one line.
3. State plan for multi-step, with verification per step.
4. Greenfield: test first, then implementation — show both.
5. Refactor: diff or changed sections, not whole file. In-path cleanup noted; off-path mentioned separately.
6. Surface non-obvious decisions ("I introduced an interface here because…").
7. **Pre-flight dimension table** before first function body:

   ```
   | Dim          | Pre-flight call-out                                   |
   |--------------|-------------------------------------------------------|
   | Performance  | What runs per request / per item? Where's the cost?   |
   | Modularity   | Where's the seam? What did I refuse to couple?        |
   | Concurrency  | Shared state? Cancellation path? Idempotency on retry?|
   | Memory       | What's bounded? What gets freed when?                 |
   | Scale        | What changes at 10×? Pagination, fanout, payload.     |
   ```

   One line per dim minimum. "N/A — single-process script" valid; silence isn't.
8. End with lint/test command; confirm each plan step's verification passed.

Avoid: long preambles, silent assumptions, drive-by off-path refactoring, fabricated "best practices" not in this skill, cleverness that doesn't earn its keep.

---

## Verification gates

**Iron law: no completion claim without fresh verification evidence.** "Tests pass" / "build green" / "bug fixed" / "ready to merge" — owe the output that proves it. "Should" / "probably" / "seems to" before a completion claim is lying.

**IDENTIFY → RUN → READ → VERIFY → CLAIM.**

1. **IDENTIFY** the command that proves it (`scripts/test.sh`, `scripts/lint.sh`, reproducer, benchmark).
2. **RUN** full command, not a subset.
3. **READ** output — exit code, failure count, specific lines.
4. **VERIFY** it supports the claim. "Tests pass" = 0 failures, not "no big errors shown."
5. **CLAIM** with evidence inline: "Tests pass — `scripts/test.sh` exited 0, 234 passed, 0 failed."

| Claim | Evidence |
|---|---|
| Tests pass | Runner output: 0 failures + pass count |
| Build succeeds | Build exit 0 |
| Lint clean | Lint exit 0 |
| Type check clean | `mypy --strict` / `tsc --noEmit` exit 0 |
| Bug fixed | Test reproducing original symptom now passes |
| Performance better | Benchmark numbers before *and* after |
| Requirements met | Line-by-line checklist mapping requirement → evidence |

**Red flags:** "should pass" / "probably works" / "seems fine" without running; satisfaction before verification ran; committing without local tests + lint; trusting subagent's report without re-running.

**Done-gate scripts:** `scripts/lint.sh` (format + lint), `scripts/test.sh` (test + coverage).
