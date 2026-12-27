# Workflows and durable execution

Open for processes with several dependent steps, waits, approvals or compensations, and for any code that runs on a workflow engine. The question throughout: if the process dies right here, what finishes the job?

## Pick the lightest thing that works

| Situation | Use |
|---|---|
| All effects in one database | A transaction. Not a workflow. |
| One effect after commit | Outbox plus an idempotent consumer |
| A few linear steps, one owner | A state column plus a worker that resumes |
| Many steps, timers, human input, compensation, or runs lasting hours to months | A durable execution engine |
| Independent reactions to one fact | Events with separate consumers |

An engine brings its own operations, versioning rules and limits. Adopt it when you would otherwise be rebuilding timers, retries, state and visibility yourself.

Prefer one orchestrator that owns the sequence over a chain of services reacting to each other once there are more than two or three steps. Otherwise nobody can say what state an order is in.

## Rules for any multi-step process

1. **Persist progress after every step.** A restart continues from the last completed step.
2. **Make every step idempotent.** It will be re-run after succeeding, when the crash came before progress was recorded. Derive its key from the workflow id and step name, which stay the same across retries. Never generate a new key inside the attempt.
3. **Make starting idempotent.** Derive the workflow id from the business entity, so that a duplicate request finds the existing run.
4. **Bound every step and the whole process.** Each has a deadline, and something defined happens when it passes.
5. **Allow for being stuck.** Someone can list, inspect, retry, skip or cancel a run.

## A state machine in a table

Sufficient for many cases:

```sql
CREATE TABLE fulfilment (
  order_id     bigint PRIMARY KEY,             -- one run per order
  step         text        NOT NULL,
  version      integer     NOT NULL DEFAULT 0, -- optimistic concurrency
  attempts     integer     NOT NULL DEFAULT 0,
  next_run_at  timestamptz NOT NULL DEFAULT now(),
  deadline_at  timestamptz NOT NULL,
  context      jsonb       NOT NULL DEFAULT '{}'
);

-- Advance only if nobody else has.
UPDATE fulfilment
   SET step = 'ship', version = version + 1, attempts = 0, next_run_at = now()
 WHERE order_id = $1 AND step = 'charge' AND version = $2;
```

A worker claims due rows with a lease (`queues.md`), performs the step with key `order_id:step`, then advances. If the update affects zero rows, another worker got there first, and the idempotency key made the duplicate harmless.

## Compensation

Effects in other systems cannot be rolled back, only countered.

- Order steps so that the ones that can fail or be undone come first, and the irreversible one comes last.
- Record the intent to compensate *before* running the step. A step that timed out may have succeeded and still needs undoing.
- Compensations must be idempotent, must tolerate the original never having happened, and must be retried until they succeed or reach a person.
- Compensation is a business action. A refund is visible to the customer; "undo the email" does not exist.
- Others can see intermediate states. Model them (`reserved`, `pending`) rather than pretending the process is atomic.

## Durable execution engines

These engines rebuild a workflow's state by replaying its recorded history through your code. That yields the most important rule.

### Workflow code must be deterministic

On replay it must issue the same commands in the same order. Inside workflow code, do not use directly:

| Avoid | Use instead |
|---|---|
| Wall clock, random numbers, UUIDs | The engine's deterministic versions |
| Network, disk, database, environment | An activity or step |
| Native threads, tasks and sleeps | The engine's timers and concurrency |
| Iteration over unordered collections | Sort first |
| Mutable globals | Workflow state or input |
| Configuration or feature flags read live | Read in an activity, or pass as input, so the value is recorded |

A helper called from both workflow and activity code is where this usually slips in. Check the call path, not just the file. Engines vary in what they intercept, so check yours.

### Changing a running workflow

Runs that started on old code will replay on new code. Adding, removing or reordering steps, or changing a timer, can break every run in flight.

- Guard behaviour changes with the engine's version or patch marker, or route new runs to a new version and let old ones finish on the old workers.
- Keep the old branch until no run that used it can still replay, including retention and resets.
- Replay recorded production histories against new code in CI. This is the check that catches the mistake.
- Code inside activities is not replayed and can change freely, as long as its inputs and outputs stay compatible.

### Payloads and history

- Every input, output and signal is stored in the history and loaded again on replay. Pass references to large data, not the data.
- Histories have hard limits on size and event count. Look up your engine's numbers, and stay far below them.
- Long loops must periodically continue as a new run carrying compact state.
- Before starting a new run, drain buffered signals so that none are lost.
- Split very wide fanouts into batches or child workflows, with a concurrency limit.
- History is readable by operators. Encrypt sensitive payloads or keep them out.

### Activity timeouts and retries

- Limit a single attempt (how long can one try legitimately take?) and the total across retries (when is the result no longer useful?).
- Long activities send heartbeats, so that a dead worker is noticed in seconds rather than at the full timeout. Heartbeats can carry progress to resume from, and are how cancellation usually reaches the activity.
- Default retry policies are often unlimited. Set limits, and mark validation and permission errors as non-retryable.
- Engine retries multiply with retries inside your client library. Choose one layer.
- Activities run at least once. The idempotency rules above still apply.

### Signals, updates and queries

- Signals can arrive early, twice, or after the workflow has moved on. Handle each case.
- Validate them like any other input.
- Queries must not change state.
- Waiting for a person needs a timeout and an escalation path.

## Cancellation

- Decide per step whether cancelling means stop now, finish the step, or compensate.
- Run cleanup in a scope that the cancellation does not also cancel.
- Terminating skips cleanup entirely. Reserve it for runs that are beyond repair.

## Testing

- Crash after each step, before progress is recorded, then resume. The final result must be the same.
- Deliver each signal twice, and out of order.
- Skip time with the engine's test clock. Do not sleep in tests.
- Exercise compensation from every step, including failure of the compensation itself.
- Replay saved histories for every workflow change.

## Fingerprints

- Multi-step external effects with progress held only in memory. 🔴
- Non-deterministic call in workflow code. 🔴
- Workflow logic edited with no version guard while runs are in flight. 🔴
- Idempotency key generated inside the retried attempt. 🔴
- Step without a timeout, or with unlimited retries on permanent errors. 🟡
- Large document or list passed through workflow history. 🟡
- Endless loop without continuing as a new run. 🔴
- Compensation registered only after the step succeeds. 🟡
- Workflow engine used where a transaction would do. 🟡

## Checklist

- [ ] For each step: idempotency key, timeout, retry policy, compensation or reason for none.
- [ ] Starting twice yields one run.
- [ ] A crash at any point resumes correctly. Tested.
- [ ] Changes are versioned, and histories replayed in CI.
- [ ] Payload and history growth are bounded.
- [ ] Stuck runs are detected, visible, and can be repaired.
