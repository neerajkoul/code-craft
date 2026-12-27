# Scalability

Open when traffic, tenants or data will grow, when one key or customer dominates, or when a system must survive more load than it can serve. `system-design.md` covers capacity arithmetic and service boundaries; this covers the patterns that change how a system scales.

## Find the first thing that saturates

Something always saturates first: CPU, memory, connections, a lock, a partition, a third-party quota. Scaling anything else changes nothing, or makes it worse: more application instances put more connections on the same database.

For each dimension of growth, name what breaks first and roughly when:

| Dimension | Typical first failure |
|---|---|
| Requests per second | Connection pool, CPU, downstream quota |
| Rows | Queries without a selective index, deep offsets, long migrations |
| Tenants | Per-tenant loops, per-tenant connections or processes, metric cardinality |
| Size of the largest tenant | Hot partition, timeouts for that customer only |
| Payload size | Memory, event-loop stalls, request limits |
| Fanout per action | Queue backlog, write amplification |

Design for about ten times current load, and know what you would change for a hundred. Do not build the hundred-times version today; just avoid decisions that rule it out.

## Climb in this order

Each rung costs more to operate than the one before.

1. Remove waste: N+1 queries, over-fetching, missing index, chatty calls.
2. Use a bigger machine. It is simple, and often right for longer than expected.
3. Make the application stateless and add instances.
4. Cache reads that tolerate staleness (`caching.md`).
5. Move work that can wait to a queue (`queues.md`).
6. Add read replicas, and handle replication lag explicitly.
7. Partition within one database: by time for retention, by tenant for locality.
8. Shard across databases. Last, because it affects every query, migration and transaction.

## Stateless instances

Any instance should be able to serve any request and disappear at any time.

- Keep sessions, uploads, locks and schedules out of process memory and local disk.
- In-process caches are fine if they are only an optimization and staleness across instances is acceptable.
- A scheduled job in every instance runs once *per instance*. Use a leased scheduler, or make the job idempotent per period.
- Rate limits held in memory multiply by the number of instances.

## Choosing a partition key

This is the hardest decision to reverse. A good key has high cardinality, spreads load evenly, and appears in nearly every query, so that a request touches one partition.

- Tenant id gives locality and isolation, until one tenant outgrows a partition. Plan how to move or split a large tenant.
- Time concentrates all writes on the newest partition. Combine it with another key for write-heavy data.
- Hash of an id spreads evenly but turns range queries into scatter-gather.
- Map keys to many logical partitions and assign those to machines, so that adding a machine moves whole partitions. `hash(key) % machines` moves nearly everything.
- Cross-partition transactions and unique constraints become application problems. Check that the invariants you need fit inside one partition.

## Hot keys

Even distribution of keys is not even distribution of load.

- **Hot reads:** coalesce concurrent requests, add a short in-process cache, replicate the key.
- **Hot writes:** split a counter into N sub-counters and sum on read; buffer and aggregate; append and compact later.
- **Hot row lock:** shorten the transaction, make the hot update the last statement, or serialize through a queue per key.
- **Large fanout** (an account with millions of followers): write to recipients for ordinary accounts, compute on read for the few huge ones.

Watch the top keys, not only the averages.

## Tenant isolation

One customer must not be able to take the system from the rest.

- Limit per tenant: request rate, concurrent work, queue depth, storage, and cost of a single query.
- Schedule fairly. One shared first-in-first-out queue lets a bulk import block everyone. Use per-tenant queues with round robin, or cap in-flight work per tenant.
- Separate interactive traffic from batch traffic, with different pools and workers.
- Give very large tenants dedicated capacity when their load pattern warrants it.
- Attribute usage and latency by tenant, so that you can see who is affected and who is causing it.

## Overload

Above capacity, an unprotected system does not serve its maximum. It serves almost nothing, because it spends its time on requests whose callers have given up.

- **Limit concurrency at admission**, and reject early and cheaply with 429 or 503 plus `Retry-After`.
- **Bound the wait.** Drop work that has waited longer than its caller's timeout. Under sustained overload, serving newest first helps more callers than strict order.
- **Shed by importance:** drop prefetch and analytics before checkout.
- **Budget retries** across the client, for example at most 10% extra. Three layers that each make 3 attempts send 27 requests to the bottom one.
- **Degrade:** cached, partial or simpler results.
- **Recover gently:** ramp traffic up, and jitter reconnects and cache refills.

Test this by driving the system past its limit. Goodput should flatten, not collapse.

## Autoscaling

- Scale on the signal that precedes pain: concurrency or queue age rather than CPU for I/O-bound services.
- Compare startup time with how fast load rises. If instances take two minutes, keep headroom for two minutes of growth.
- Set a maximum that downstreams can bear: `max instances × pool size` must fit the database's connection limit.
- Scale in slowly, and drain before stopping.

## Data growth

- Decide retention when the table is created. Dropping an old partition is instant; deleting a billion rows is a project.
- Keep per-request work independent of total data: keyset pagination, precomputed aggregates, incremental processing.
- Exact counts and arbitrary sorts over unbounded sets stop being affordable. Offer estimates, limits or a search index.
- Load-test with production-shaped data, including the skew. Uniform synthetic data hides hot keys and bad plans.

## Fingerprints

- Per-request cost that grows with total rows or total tenants. 🔴
- Unbounded fanout per request. 🔴
- No admission limit in front of a scarce resource. 🔴
- Retries at several layers. 🔴
- Shared queue or pool that one tenant can fill. 🟡
- Scheduled job running in every replica without coordination. 🟡
- Autoscaling maximum that exceeds the downstream connection limit. 🔴
- Sharding or a new service proposed before removing obvious waste. 🟡
- State held in local memory or disk behind a load balancer. 🟡

## Checklist

- [ ] First saturating resource identified for each growth dimension that matters.
- [ ] Work per request is independent of total data size.
- [ ] Per-tenant limits and fair scheduling where tenants share resources.
- [ ] Behaviour above capacity is defined and has been tested.
- [ ] Instance maximum × pool size fits every downstream limit.
- [ ] Retention and partitioning decided for tables that only grow.
