# Data access, SQL and storage efficiency

Use this reference whenever code reads or writes a database, ORM, search index, object store or durable queue.

## Query shape first

- Count round-trips per request/job. A loop issuing one query per entity is an N+1 smell; batch, join, prefetch or redesign the read model.
- Select explicit columns; avoid `SELECT *` in stable application paths. Avoid fetching rows/relations that are discarded.
- Push filtering, projection, aggregation and pagination to the database when it reduces transferred data and preserves semantics.
- Avoid repeated query construction, per-row ORM hydration and lazy loads in hot paths. Make ORM-generated SQL visible in tests/profiling.
- Prefer set-based operations over application loops for bulk updates/inserts, within safe transaction and batch limits.
- Batch sizes must be bounded by parameter limits, memory, lock duration, latency and retry cost.
- Avoid giant joins that multiply rows or duplicate large payloads. Compare plan and result cardinality.

```python
# N+1: one round trip per order
for order in orders:
    order.items = await db.fetch("SELECT id, sku, qty FROM items WHERE order_id = $1", order.id)

# One round trip, grouped in memory. Bound len(orders) by the page size.
rows = await db.fetch(
    "SELECT order_id, id, sku, qty FROM items WHERE order_id = ANY($1)", [o.id for o in orders]
)
items_by_order: dict[int, list[Row]] = defaultdict(list)
for row in rows:
    items_by_order[row["order_id"]].append(row)
```

Things that quietly disable an index: a function or cast on the column (`lower(email) = $1` without an expression index), a leading wildcard, mismatched types, and `OR` across different columns.

## Index-conscious schema design

An index is not free. It consumes disk, buffer cache, write amplification, WAL/replication bandwidth, CPU on writes, and migration/maintenance time.

1. Start from important query patterns and constraints, not a generic “index every foreign key” rule.
2. Use `EXPLAIN` / `EXPLAIN ANALYZE` (with care on production) and realistic cardinalities to inspect scans, selectivity, join order, sort, spill and row estimates.
3. Add the minimum index set that materially improves critical access paths or enforces a required uniqueness constraint.
4. Consider composite index order, equality predicates before range/order columns, covering/index-only opportunities, partial indexes and redundant prefix indexes.
5. Remove duplicate or unused indexes only after validating workload and constraints; observe index usage over a representative period.
6. Do not force index-free designs. A sequential scan is often right for small tables or large fractions of rows; it is often disastrous for selective lookups over huge tables.
7. Avoid over-indexing write-heavy tables. Each insert/update/delete may maintain multiple indexes.
8. Keep hot relational rows narrow. Move large blobs or rarely-read payloads to appropriate storage; avoid unbounded JSON fields as a substitute for a data model.

## Data model and access patterns

- Choose primary keys for uniqueness, locality, size and operational needs. Understand random UUID write locality versus ordered IDs and the privacy/guessability trade-offs.
- Use correct numeric precision, timezone-aware timestamps, bounded strings and explicit nullability.
- Enforce invariants with database constraints as well as application validation.
- Use atomic upsert/conditional update for uniqueness and quota/state transitions; never rely on read-then-write in application code under concurrency.
- Normalize by default for integrity; denormalize only for measured read paths and document the source of truth, update path and reconciliation strategy.
- Define tenant key placement in indexes and predicates. Every tenant-scoped query must be tenant-scoped; test cross-tenant isolation.
- Design retention, archival, deletion, partitioning and backfills before tables become large.

## Pagination and large datasets

- Prefer keyset pagination for deep pages and changing datasets: stable ordering, unique tie-breaker, cursor encoding and direction must be explicit.
- Offset pagination can be fine for small bounded tables or user-facing page-number requirements; understand that large offsets scan/skip rows and concurrent writes can shift pages.
- Always define deterministic `ORDER BY` for paginated results.

```sql
-- Index: (tenant_id, created_at DESC, id DESC). The id breaks ties.
SELECT id, created_at, total
  FROM orders
 WHERE tenant_id = $1 AND (created_at, id) < ($2, $3)   -- from the last row of the previous page
 ORDER BY created_at DESC, id DESC
 LIMIT 51;                                              -- page of 50, plus one to detect more
```
- Stream/cursor large results; do not load an unbounded result set into application memory.
- Bound export size, query duration, row count and concurrent exports. Use asynchronous jobs/object storage for very large exports.

## Transactions and locking

- Keep transactions short and scoped to one logical state transition.
- Never wait for remote HTTP, user input or long CPU work while holding a transaction/row lock.
- Choose isolation based on invariants, not habit. Understand lost updates, write skew, phantom reads and deadlocks.
- Acquire multiple locks in deterministic order. Retry deadlock/serialization failures only when the whole transaction is safe to repeat.
- Prefer a single guarded statement to read-then-write, and check the affected row count:

```sql
UPDATE accounts SET balance = balance - $2 WHERE id = $1 AND balance >= $2;
```

- Under snapshot isolation, two transactions can each read a valid state and together break a rule that spans rows (write skew). Use serializable isolation, lock a common parent row, or a constraint.
- Use optimistic version checks or atomic SQL where appropriate; do not introduce distributed locks for a database invariant that a constraint can enforce.
- Make commit/rollback and ambiguous commit outcomes explicit.

## Connection pools

- Reuse a process-scoped pool/client; do not create a new connection/client per request.
- Set maximum open/idle connections and acquire/connect/query timeouts. Close pools at process shutdown.
- Size pool across replicas: `replicas × per-process max` must fit database connection budget after reserving capacity for migrations, monitoring and administration.
- Pool size is not throughput. Excessive connections increase context switching, memory, lock contention and database scheduling overhead.
- Observe in-use/idle, waiters, acquisition latency, timeouts, connection lifetime and leaked transactions.
- Do not hold a connection while doing unrelated CPU work or remote calls.
- For serverless/high-churn workloads, consider a proxy/pooler and transaction/session semantics carefully.

## Caching and consistency

- First determine whether the query or data model can be made cheap enough without a cache.
- Cache only when hit rate, freshness, invalidation and memory budget are understood. See `caching.md`.
- Cache keys must include all dimensions that affect authorization or result correctness, including tenant and relevant locale/version.

## Required checks for a data change

- Query count and generated SQL reviewed; no accidental N+1.
- Query plan considered at expected and growth cardinality.
- Rows/bytes fetched and pagination bounded.
- Index read/write/storage trade-off justified.
- Pool sizing considered across all replicas.
- Transaction scope, isolation, locks and retries understood.
- Constraints enforce important invariants.
- Migration and rollback/forward recovery are safe.
- Tenant isolation and data deletion/retention requirements are tested.
