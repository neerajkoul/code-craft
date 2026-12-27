# Queues and background jobs

Open when writing a producer, consumer, background job, scheduler or dead-letter handler, or when deciding whether to use a queue. Dual writes, ordering across services and distributed locks are in `distributed.md`. Processes with several dependent steps belong in `workflows.md`.

## Do you need one?

Use a queue to finish work after responding, to absorb bursts, to isolate a slow or failing dependency, or to spread work over a pool of workers.

A queue does not add capacity. If arrivals exceed throughput on average, it turns a fast failure into a slow one. It also costs you a synchronous answer: the caller needs another way to learn the outcome.

If the caller waits for the result anyway, a direct call with a concurrency limit is simpler.

A table in the database you already run is a good queue at moderate volume, and it commits atomically with your data. Move to a broker when throughput, fanout or retention demands it.

## The consumer contract

Assume every message is delivered at least once, possibly concurrently, possibly out of order.

1. **Validate** the envelope and payload. Malformed messages go to the dead-letter queue immediately; retrying cannot help.
2. **Deduplicate** in the same transaction as the effect.
3. **Do the work** within a deadline shorter than the visibility timeout or lease.
4. **Commit, then acknowledge.** Acknowledging first loses the message on a crash.
5. **Classify failures:** transient means retry with backoff, permanent means dead-letter, unknown means retry a limited number of times.

```python
async def handle(message: Message) -> None:
    try:
        event = OrderPaid.model_validate_json(message.body)
    except ValidationError as exc:
        await dead_letter(message, reason="invalid_payload", error=exc)
        await message.ack()                    # only after the dead letter is stored
        return

    try:
        async with asyncio.timeout(HANDLER_DEADLINE_SECONDS):   # < visibility timeout
            async with db.transaction() as tx:
                first_time = await tx.insert_if_absent("processed_events", id=event.id)
                if first_time:
                    await apply_payment(tx, event)
    except PermanentError as exc:
        await dead_letter(message, reason=exc.code, error=exc)
    except (TransientError, TimeoutError):
        await message.retry(delay=backoff_with_jitter(message.attempt))
        return

    await message.ack()
```

Any other exception propagates: the message is not acknowledged and is redelivered. The broker's delivery limit must catch it eventually.

When the effect is outside your database, such as sending an email or charging a card, the transaction cannot cover it. Pass the event id as an idempotency key to the provider. If the provider offers none, choose deliberately between possibly twice and possibly never.

## Visibility timeouts and leases

- If processing outlasts the lease, another worker starts the same message while the first is still running.
- Set the lease well above p99 processing time, or extend it with a heartbeat while work progresses. Stop working if an extension fails.
- With prefetching, the lease may start when the message is *fetched*. A large prefetch of slow messages expires in the local buffer. Keep prefetch near `concurrency × small factor`.

## Retries and dead letters

- Back off exponentially with jitter. Immediate redelivery turns one bad dependency into a hot loop.
- Do not sleep inside the handler to delay a retry. It occupies a worker and the lease. Use delayed delivery or a retry queue.
- Cap attempts. A poison message must not block a partition or cycle forever.
- When a dependency is down, pause consumption rather than burning every message's attempts.
- Store with each dead letter: the original payload, the reason, attempt count, timestamps and trace id.
- A dead-letter queue needs an owner, an alert on arrival, a retention longer than your response time, and a tested way to replay. Replay goes through the same idempotent handler.

## Ordering

- Ask for the weakest order that is correct. Usually it is per entity, not global.
- Partition by entity id, and process each partition sequentially.
- Retrying one message while continuing with later ones breaks order. Either block that key, or make handlers tolerate reordering by carrying a version and ignoring older ones.
- Increasing the partition count remaps keys. Drain or plan for it.

## Backpressure and lag

- Bound the queue by length, bytes or age, and define what producers do when it is full.
- Monitor the **age of the oldest message**. Depth alone does not say whether you are keeping up.
- Estimate recovery: `backlog / (throughput − arrival rate)`. If throughput barely exceeds arrivals, an hour of outage can take a day to clear.
- Expire work that has lost its value. A password-reset email two hours late is noise.
- Consumer concurrency must respect the downstream. Fifty workers with ten parallel calls each is 500 connections.
- Separate queues by latency class so that bulk jobs do not delay urgent ones, and keep large tenants from starving small ones (`scalability.md`).

## Messages

- Include id, type, schema version, time of occurrence, tenant, trace context and payload.
- Keep payloads small. Store large objects elsewhere and send a reference, making sure the object outlives the message, including its time in the dead-letter queue.
- Choose between carrying the data and carrying an id to look up. Carrying data gives a snapshot that may be stale; an id gives current state but adds load and may find the record gone.
- Producers and consumers deploy at different times. Add optional fields only; consumers ignore fields they do not know (`api-contracts.md`).
- Do not put secrets in messages. They persist in logs, dead letters and backups.

## A queue in a relational table

```sql
-- Claim a batch. SKIP LOCKED lets workers pass over each other's rows.
UPDATE jobs
   SET status = 'running', attempts = attempts + 1,
       lease_token = gen_random_uuid(), leased_until = now() + interval '60 seconds'
 WHERE id IN (
         SELECT id FROM jobs
          WHERE run_at <= now() AND attempts < max_attempts
            AND (status = 'ready' OR (status = 'running' AND leased_until < now()))
          ORDER BY run_at, id
          LIMIT 10
          FOR UPDATE SKIP LOCKED)
RETURNING id, payload, attempts, lease_token;

-- Finish only if we still hold the lease. 0 rows means we lost it: discard our result.
UPDATE jobs SET status = 'done', finished_at = now()
 WHERE id = $1 AND status = 'running' AND lease_token = $2;
```

- Commit the claim before starting work. Do not hold the row lock while processing.
- Index the claim path with a partial index over unfinished rows.
- A sweeper moves expired jobs that have used all attempts to a failed state; the claim query skips them.
- Delete or partition away finished rows. Heavy churn bloats the table and slows claims.

## Scheduled jobs

- Decide what happens when a run is missed, overlaps the previous one, or fires twice.
- Key each run by its scheduled period (`report:2026-01-31`) with a unique constraint, so that duplicates do nothing.
- Process "everything since the last successful checkpoint" rather than "the last hour". It heals after an outage.
- Spread start times. Everything at midnight is a self-inflicted spike.
- Alert when a job has *not succeeded* recently. A job that never starts reports no errors.

## Shutdown

Stop fetching, finish or abandon in-flight work within the grace period, return unfinished messages for redelivery, then close connections. Set the grace period longer than the handler deadline.

## Fingerprints

- Acknowledge before the effect is durable, or automatic acknowledgement with side effects. 🔴
- Handler with side effects and no deduplication. 🔴
- Unlimited or immediate retries. 🔴
- Processing time that can exceed the lease with no heartbeat. 🔴
- Database write and publish as separate steps. 🔴 (`distributed.md`)
- Catch-all that logs and acknowledges. 🔴
- Dead-letter queue without an alert or replay path. 🟡
- Alerting on depth but not on age. 🟡
- Sleeping in the handler to delay a retry. 🟡
- Large payload embedded in the message. 🟡

## Checklist

- [ ] The same message delivered twice, including concurrently, has one effect. Tested.
- [ ] A crash between the effect and the acknowledgement is safe. Tested.
- [ ] Handler deadline < lease, and grace period > handler deadline.
- [ ] Attempts capped, backoff jittered, dead letters alerted and replayable.
- [ ] Oldest-message age monitored; consumer concurrency fits downstream capacity.
- [ ] Old and new message versions can coexist.
