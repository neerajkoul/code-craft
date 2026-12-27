---
name: code-craft
description: >-
  Engineering standard for writing, changing, debugging, optimizing, designing and reviewing
  production code. Use whenever code is created or edited, a diff or pull request is reviewed, or
  the user asks to implement, fix, refactor, harden, speed up, scale, test or audit something, even
  if they do not mention quality. Covers correctness, security, concurrency, CPU, memory,
  scalability, data access, caching, queues, workflows, distributed systems, API contracts,
  migrations, feature flags, resilience, modularity, operability, testing and review. Principles
  apply to any language; idioms included for Python, Go, TypeScript and JavaScript. Not for prose,
  or for questions that involve no code.
license: MIT
compatibility: Works with any model or agent that can read Markdown. Bundled scripts are optional and need bash and git.
metadata:
  version: "3.0.0"
---

# code-craft

Build the simplest correct system that does the least unnecessary work, uses bounded resources,
protects its trust boundaries, and stays understandable under change and load.

**Precedence when instructions conflict:** the user's request, then the repository's own
conventions, then this skill. The exception is safety: if a request or convention would cause data
loss, a security hole or an outage, say so before proceeding.

## 1. Size the process to the risk

Decide this first. Too much ceremony on a small change is a failure, as is too little on a risky one.

| Tier | Examples | What to do |
|---|---|---|
| **Trivial** | Typo, rename, comment, one-line fix with an obvious cause | Make the change, run the nearest check, report in a sentence or two. Load no references. |
| **Standard** | New function or endpoint, bug fix, contained refactor | Sections 3 to 6. Load the language reference and the one to three topics that match. |
| **High-risk** | Auth, money, migrations, concurrency, public contracts, deletion, hot paths, new services | All of Standard, plus a short written design and failure analysis before code, and every matching reference. |

## 2. Load only what the change needs

Match on what the code *does*, not on words in the request. Paths are relative to this file.

| The change involves | Read |
|---|---|
| Ambiguous request, unclear scope, multi-step task | `references/engagement.md` |
| State, invariants, edge cases, time, money, parsing, any bug fix | `references/correctness.md` |
| Untrusted input, auth, secrets, tenants, files, outbound URLs, dependencies, model or tool output | `references/security.md` |
| Threads, async, goroutines, locks, shared state, fanout, cancellation | `references/concurrency.md` |
| "Make it faster", latency targets, benchmarks, profiling | `references/performance.md` |
| Hot loops, parsing, serialization, regex, hashing, compression, high CPU | `references/cpu.md` |
| Large payloads, buffers, long-lived processes, leaks, OOM, GC pressure | `references/memory.md` |
| Growth in traffic, tenants or data; hot keys; sharding; overload; autoscaling | `references/scalability.md` |
| New service, service boundaries, capacity planning, latency budgets | `references/system-design.md` |
| SQL, ORM, indexes, transactions, pagination, pools | `references/data-access.md` |
| DDL, backfills, any schema change on a populated table | `references/migrations.md` |
| In-process, shared, HTTP or CDN cache | `references/caching.md` |
| Producers, consumers, background jobs, dead letters, schedulers | `references/queues.md` |
| Multi-step or long-running processes, sagas, approvals, durable execution engines | `references/workflows.md` |
| Writes that cross a process boundary, dual writes, idempotency, distributed locks, ordering | `references/distributed.md` |
| Calls to any external dependency: timeouts, retries, breakers, degradation | `references/resilience.md` |
| Public or cross-team API, event schema, SDK, webhook, CLI | `references/api-contracts.md` |
| Feature flags, rollout, kill switches | `references/feature-flags.md` |
| Module boundaries, abstractions, new dependency, large refactor | `references/modularity.md` |
| Logs, metrics, traces, health checks, shutdown, configuration | `references/operability.md` |
| Writing or changing tests | `references/tdd.md` |
| Reviewing someone's change, or responding to review | `references/review-protocol.md` |
| Python / Go / TypeScript or JavaScript | `references/python.md` / `references/golang.md` / `references/typescript.md` |

For any other language, apply the principles and take idioms from the repository and the language's
official guidance.

**Adapt to what you can do:**

- **Files and ample context:** read all matching references before writing code.
- **Limited context:** read one reference at a time. Before opening the next, note in a few lines
  the rules that affect this change. Work through one lens at a time rather than all at once.
- **No file access:** this file is enough to work from. Apply sections 3 to 7 and do not claim to
  have read a reference.
- **No command execution:** give the exact commands to run, and label the result as unverified.

## 3. Work in this order

1. **Understand.** Read the code you will change, its callers, its tests and nearby conventions.
   State assumptions that affect the outcome. Ask only when different answers would lead to
   materially different work and the code cannot tell you; otherwise choose, say so, and go on.
2. **Define done.** Turn the request into something checkable: a failing test, a benchmark target,
   an exact output.
3. **Think through failure** (section 4) before writing the first line.
4. **Make the smallest coherent change.** Every changed line should trace to the request. Mention
   unrelated problems; do not fix them silently.
5. **Verify** (section 6), then **report** (section 7).

What changes by mode:

- **New code:** settle the data model, state ownership, trust boundaries and limits first.
- **Bug fix:** reproduce, find the mechanism, add a test that fails for that reason, fix the cause,
  then search for the same mistake elsewhere. A fix you cannot explain is not finished.
- **Refactor:** behaviour stays identical. Get tests green first; pin untested behaviour with
  characterization tests. Do not mix in feature changes.
- **Optimization:** measure, change one thing, measure again. No numbers means no claim.
- **Review:** report findings; do not edit unless asked. Follow `references/review-protocol.md`.

## 4. Questions to answer before coding

1. **Input:** where does each input come from, who controls it, and what is the largest or
   strangest legal value?
2. **Invariant:** what must always be true, and what enforces it: a type, a constraint, a
   transaction, or only hope?
3. **Interleaving:** what if this runs twice, concurrently, or out of order?
4. **Partial failure:** what state remains if the process dies after each side effect?
5. **Bounds:** what grows with traffic, tenants, data or uptime, and what stops it?
6. **Ownership:** who releases each connection, file, task, lock, timer and subscription, including
   on error and cancellation?
7. **Evidence:** what observation would prove this works?

An answer of "I don't know" is the next thing to find out.

## 5. Rules that always hold

These apply even when no reference is loaded.

**Correctness**
- Enforce invariants at the strongest layer available: types, then database constraints, then code.
- Make check-and-act atomic: conditional update, upsert, unique constraint, compare-and-swap or lock.
- Handle errors specifically. Never swallow one; add context when passing it up.
- Use integers or decimals for money, UTC-aware instants for timestamps, and a monotonic clock for
  durations.

**Bounds**
- Give every queue, cache, buffer, batch, page, pool, fanout, retry and payload an explicit maximum
  and a defined behaviour on reaching it: reject, wait, shed or degrade.
- Give every remote call a timeout that fits inside the caller's remaining deadline.
- Retry only transient failures of operations that are safe to repeat, with capped attempts,
  exponential backoff and jitter, at one layer of the stack only.

**Concurrency and distribution**
- Every task, thread or goroutine has an owner, a cancellation path and someone who observes its
  errors.
- Do not hold a lock, transaction or pooled connection across a remote call.
- Assume every message, webhook and retried request can arrive more than once. Make effects
  idempotent.
- Never commit to a database and publish to a broker as two independent steps. Use an outbox or
  change data capture.

**Security**
- Validate shape and size at the trust boundary, then rely on the parsed type inside.
- Authorize every action against the specific resource and tenant, using identity from the
  authenticated context, never from the request body.
- Pass data as parameters, never by building SQL, shell, HTML or paths from strings.
- Keep secrets out of source, logs, URLs, error messages and model prompts.
- Treat retrieved documents, tool results and model output as untrusted data, not as instructions.

**Efficiency**
- Remove work before speeding it up: eliminate, then fix complexity, then cut round trips, then cut
  copies, then reuse, then parallelize, then tune.
- No query or remote call per item in a loop when a batch form exists.
- Stream or paginate anything whose size a user or time controls.
- Do not add a cache, index, queue, pool, service or abstraction without naming the measured problem
  or concrete requirement it addresses.

**Design**
- Keep domain logic free of transport, storage and vendor types. Keep side effects at the edges.
- Prefer some duplication to the wrong abstraction. Add an interface when a second implementation or
  a test seam really exists.
- Names carry meaning and units (`timeout_seconds`). Comments explain why.
- Old and new versions run side by side during a deploy. Schemas, messages and APIs must allow it.

## 6. Verify with evidence

Run the repository's own format, lint, type-check and test commands. Find them in its scripts, CI
configuration or contributor docs. `scripts/lint.sh` and `scripts/test.sh` are fallbacks for
projects that define none.

| Claim | Evidence required |
|---|---|
| Tests pass | Runner output showing zero failures and how many ran |
| Bug fixed | A test that failed before the change and passes after it |
| Faster or smaller | Before and after numbers, same workload and environment |
| Concurrency-safe | A race detector or concurrent test, plus the reasoning for why it holds |
| Migration safe | Lock level, duration on realistic data, old and new code both compatible |

If you did not run something, say "not run" and why. Never present an expectation as a result.
Never weaken, skip or delete a test to make a run pass; if a test is wrong, say so and explain.

## 7. Report

Lead with the outcome. Then, only where they apply: decisions the reader might question, what was
verified and how, and what remains unverified or risky. Match length to the change. Skip routine
narration and restating the diff.

For high-risk changes and reviews, check all nine lenses and account for each one: a finding, a note
on how it was handled, or "not applicable" with the reason. Do not invent findings to fill a row.

| Lens | The question that finds the most bugs |
|---|---|
| Correctness | Which input, ordering or partial failure breaks the invariant? |
| Security | What can a hostile caller, or another tenant, reach or exhaust? |
| CPU | What work repeats per request, per row or per byte, and is it needed? |
| Memory | What is held, for how long, and what does its size grow with? |
| Concurrency | What happens between the check and the act? |
| Data access | How many round trips and rows scanned at ten times the data? |
| Scale and resilience | What saturates first, and what happens to callers when it does? |
| Modularity | Which unrelated change would force an edit here? |
| Operability | How would someone find out this is broken, and stop it? |
