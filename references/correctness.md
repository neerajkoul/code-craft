# Correctness

Open for any bug fix, and whenever code holds state, enforces a rule, parses input, or handles time, money or partial failure. Fast wrong code is still wrong; this comes before every other lens.

## Start from invariants

An invariant is a sentence that must be true at every observable moment: "a seat has at most one booking", "balance equals the sum of ledger entries". Write it down before the code, then choose what enforces it. Stronger layers first:

1. **Unrepresentable.** The type cannot express the bad state.
2. **Rejected by storage.** Unique, foreign key, check and exclusion constraints hold for every writer, including scripts and future services.
3. **Atomic in one place.** A single conditional write or transaction.
4. **Checked in application code.** Holds only for callers that use this path, and only without races.
5. **Documented.** Enforces nothing.

If an important invariant lives only at level 4 or 5, treat that as a finding.

## Make illegal states unrepresentable

```python
# Allows paid=True with paid_at=None, and refunded without paid.
@dataclass
class Order:
    paid: bool
    refunded: bool
    paid_at: datetime | None

# Each state carries exactly the data it needs.
@dataclass(frozen=True)
class Pending: ...

@dataclass(frozen=True)
class Paid:
    paid_at: datetime

@dataclass(frozen=True)
class Refunded:
    paid_at: datetime
    refunded_at: datetime

OrderState = Pending | Paid | Refunded
```

- Two booleans that cannot both be true are one enum.
- Parse once at the edge into a precise type. Do not pass raw strings inward and re-check them.
- Use distinct types for values that must not be swapped: `UserId` and `TenantId`, cents and dollars.
- Match exhaustively, so that adding a state becomes a compile or lint error rather than a silent default.

## State transitions

List the legal transitions and make each one a conditional write. The condition is the guard; reading first and then writing is a race.

```sql
UPDATE orders
   SET status = 'shipped', shipped_at = now()
 WHERE id = $1 AND status = 'paid';
-- 1 row: this caller made the transition. 0 rows: someone else did, or it was illegal.
```

Always check the affected row count. Zero rows is an outcome that needs handling, not a success.

## Partial failure

For each function with side effects, list them in order and ask what is true if the process dies between any two.

- Put effects that must agree in one transaction.
- If they cannot share one, record intent first, make each step idempotent, and make something responsible for finishing: a retry, a reconciler or a workflow (`workflows.md`).
- A timeout means *unknown*, not *failed*. Look up the outcome or retry with the same idempotency key.
- Update in-memory state after the durable write succeeds, never before.

## Boundary values

Try each of these against the code. Most escaped bugs are on this list.

| Kind | Values |
|---|---|
| Collections | empty, one, exactly the limit, limit plus one, duplicates, unsorted |
| Numbers | 0, negative, maximum, overflow, NaN, infinity, division by zero |
| Text | empty, whitespace only, combining characters, emoji, right-to-left, very long, embedded NUL |
| Optional | missing, explicitly null, and empty are three different things |
| Ranges | inclusive or exclusive ends, start equals end, start after end |
| Pagination | last page exactly full, rows inserted or deleted mid-scan, ties in the sort key |
| Concurrency | same request twice at once, cancelled halfway, retried after success |

## Time

- Store instants in UTC. For future local events such as "9am in Berlin", store local time plus zone name; the offset can change before the date arrives.
- Measure durations and deadlines with a monotonic clock. Wall clocks jump.
- A day is not always 24 hours, and a local time can occur twice or never. Use a calendar library.
- Do not order events from different machines by timestamp (`distributed.md`).
- Pass the clock in, so tests can control it.
- Prefer half-open intervals `[start, end)`: adjacent ranges neither overlap nor leave gaps.

## Numbers and money

- Use integer minor units or a decimal type for money, always with its currency. Never binary floats.
- State the rounding rule and where it is applied. Round once, at the end.
- When splitting an amount, allocate the remainder explicitly so that the parts sum to the whole.
- Check for overflow before narrowing or multiplying. JavaScript numbers lose integer precision above 2^53, so send 64-bit ids as strings.
- Compare floats with a tolerance suited to the scale. NaN is not equal to itself and breaks sorting.

## Text and encoding

- Bytes, code points and user-visible characters have different lengths. Know which one a limit counts.
- Decode at the input edge and encode at the output edge, naming UTF-8 explicitly.
- Normalize Unicode before comparing or enforcing uniqueness. Lowercasing alone is not enough.
- Truncate on character boundaries, never in the middle of a byte sequence.

## Errors

- Separate expected outcomes (not found, conflict), transient faults (retryable) and bugs (crash loudly). Callers need to tell them apart without parsing messages.
- Catch the narrowest type, at the level that can do something about it.
- Do not turn an error into a default value. Returning an empty list when the query failed tells the caller that nothing exists.
- Cleanup must not hide the original error, and must run on cancellation too.
- In batches, decide explicitly between all-or-nothing and per-item results, and report which items failed.

## Finding the cause of a bug

1. Reproduce it, ideally as an automated test. If you cannot, add the logging that would settle it.
2. Read the actual error and the actual data. Do not start from a theory.
3. State the mechanism as a causal chain: "X is null because Y returns early when Z". If you cannot, you have a correlation.
4. Check that the mechanism explains *all* the symptoms, including why it worked before.
5. Fix where the bad state is created, not where it crashes. A null check at the crash site usually relocates the bug.
6. Search for the same pattern elsewhere.

Changing several things until the symptom goes away is not a fix. Revert experiments that did not help.

## Fingerprints

- Read, decide in code, then write without a condition or lock. 🔴
- Affected row count ignored on a conditional update. 🔴
- Float used for money. 🔴
- Error converted to an empty result or default. 🔴
- In-memory state changed before the durable write. 🟡
- Several booleans or nullable fields that encode one state. 🟡
- Local time without a zone, or wall clock used for durations. 🟡
- Sorting or paginating on a non-unique key without a tie-breaker. 🟡
- `default:` branch that silently accepts unknown enum values. 🟡
- Sleep added to make a race go away. 🔴

## Checklist

- [ ] Invariants named, each with the layer that enforces it.
- [ ] Every transition is conditional and its result is checked.
- [ ] State after a crash between any two effects is acceptable or repaired.
- [ ] Boundary values tested, including empty and duplicate input.
- [ ] Bug fixes explain the mechanism and carry a test that failed first.
