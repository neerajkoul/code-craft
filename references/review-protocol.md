# Review protocol

Open when reviewing a diff, pull request or codebase, or when responding to review comments. The goal is to find what would hurt in production, and to explain it so that the author can act on it.

## Procedure

1. **Understand the intent.** Read the description and linked issue. State in one sentence what the change is supposed to do. A mismatch between that and the diff is itself a finding.
2. **Fix the scope.** Note the exact base and head revision. If the diff is large, group files by risk and start with the riskiest: auth, money, migrations, concurrency, public contracts, deletion.
3. **Scan for leads.** Run the repository's linters if available, and `scripts/review-scan.sh`. Hits are leads, not findings, and a clean scan proves nothing.
4. **Read around the diff.** Open callers, callees, the schema, configuration and tests. Many serious bugs lie in code that did *not* change but relied on the old behaviour.
5. **Pass through the nine lenses** in `SKILL.md`, loading references for the topics the change touches. With limited context, take one lens or one file group at a time and write findings down as you go.
6. **Try to disprove each finding** (below).
7. **Report.**

Do not edit the code, or post comments anywhere, unless asked.

## Where to slow down

- **Loops:** cost per element, and any query, call or allocation inside.
- **`await`, tasks, goroutines, callbacks:** what can change across the suspension? Who sees the error? Who cancels it?
- **Queries:** round trips, rows scanned, tenant condition, transaction scope, ordering.
- **Maps, caches, queues, globals:** what bounds them, what removes entries?
- **Remote calls:** is the response status checked before local state assumes success?
- **Retries and timeouts:** total deadline, idempotency, layers multiplying.
- **Error paths:** swallowed, mislabelled, or leaving state half-changed?
- **Boundaries:** validation, size limit, authorization on the specific object, for writes and redemptions as well as reads.
- **Schemas, messages, APIs:** do old and new versions work side by side?
- **Deleted code and tests:** what did they protect against?
- **Tests:** would they fail if the change were wrong?

## Verify before reporting

False findings cost the author time and cost the review its credibility. For each candidate:

1. Quote the exact line at the reviewed revision.
2. Give a concrete trigger: this input or interleaving leads to this wrong result.
3. Look for what would make it wrong: a guard in the caller, a database constraint, a framework default, an upper bound.
4. Decide:
   - **Confirmed:** you traced or ran it.
   - **Likely:** the mechanism is real, but it depends on a fact you cannot see. Name that fact.
   - **Drop it** if you cannot describe a trigger.

Do not lower confidence to avoid checking something you could check.

## Severity

Rate by consequence and likelihood, not by how interesting the bug is. Use the repository's scale if it has one.

| Level | Meaning | Typical examples |
|---|---|---|
| 🔴 **Must fix** (P0, P1) | Security hole, data loss or corruption, outage, wrong results, broken compatibility | Missing tenant check, lost update, blocking migration, unbounded growth on user input |
| 🟡 **Should fix** (P2) | A real defect under plausible conditions, or a cost that grows with load | N+1 on a bounded page, missing timeout on a secondary path, leak on an error path |
| 🟢 **Consider** (P3) | Limited impact; maintainability with a concrete reason | Duplicated rule, misleading name, missing test for an unlikely branch |

Severity is only useful if it separates. When most findings come out as must fix, compare them again: would you really hold the release for each one? List the few that matter most first.

The colours in the fingerprint lists of other references are defaults for a hot or exposed path. Adjust to context: the same pattern in a one-off script may not be worth mentioning. Per-request or per-row waste is at least 🟡 when the path is hot.

## Finding format

One issue per finding. State the defect, its consequence and the fix.

```
🔴 (concurrency) Two requests can redeem the same coupon — api/coupons.py:88

What: `redeem` reads `coupon.used`, then sets it in a separate statement.
Why:  Two concurrent requests both read `used = false`, and both apply the discount.
      A double-click is enough to trigger it.
Fix:  UPDATE coupons SET used_at = now() WHERE id = $1 AND used_at IS NULL
      and reject when no row was updated. Add a test with two concurrent calls.
Confidence: confirmed by reading; not executed.
```

- Plain language, neutral tone, about the code and not the person.
- Give a specific fix. If there are two reasonable options, name both and recommend one.
- Report a repeated problem once, listing all locations.
- Ask a question when intent is unclear, instead of asserting a bug.
- Skip style, anything the linter catches, praise and restating the diff.
- Label problems that existed before the change, and do not block on them.

## Summary

Begin with the verdict, then findings by severity, then coverage.

- **Verdict:** approve, approve with comments, or request changes. Do not block on 🟢.
- **Coverage:** one line per lens: finding numbers, "checked, nothing found", or "not applicable" with the reason.
- **Checks run**, with results, and **what was not checked**, such as files skipped or behaviour that needs a running system.

If nothing is wrong, say so briefly. Do not manufacture findings. If a large diff has no findings in a risky area, say what you examined there.

## Signals from the shape of a diff

- Mixed refactor and behaviour change: ask for a split, or review them separately.
- New branch without a test, or fewer tests alongside more code.
- Lockfile changed without the manifest, or the reverse.
- Removed validation, lock, retry, index or comment explaining why something exists.
- Migration and the code that depends on it in one deploy.
- New configuration or flag with no default, owner or documentation.

## Responding to review

1. Read all comments before acting; they may interact.
2. Restate each in your own words. If you cannot, ask.
3. Check the claim against the code. Reviewers can be wrong or lack context.
4. If it is right, fix it, search for the same issue elsewhere, and say what changed. If it is wrong, explain with evidence. If it is right but out of scope, say so and suggest a follow-up.
5. Re-run the checks before reporting completion.

Skip performative agreement. Neither accept a wrong suggestion to be agreeable nor defend a mistake.
