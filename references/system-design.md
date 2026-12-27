# System design and resource budgets

Use this reference for new services, architecture changes and production-readiness reviews. Patterns for growing an existing system are in `scalability.md`.

## Start with workload, not technology

Write down a rough workload envelope before choosing components:
- steady and peak requests/jobs per second;
- concurrency, burst shape and expected growth;
- payload size distribution and maximum legal size;
- read/write ratio, data cardinality, retention and tenant count;
- latency objectives (especially p95/p99), availability and consistency needs;
- downstream capacity, deployment replicas and failure domains.

If numbers are unknown, label estimates and identify which metric will validate them. Do not present guesses as capacity guarantees.

## Capacity arithmetic

Use simple estimates to expose impossible designs:
- Little's Law: average in-flight work ≈ arrival rate × average time in system.
- Approximate per-instance load: total peak load / healthy serving instances, accounting for uneven routing and one-instance failure.
- Connection budget: replicas × pool maximum + background/migration/admin connections ≤ database connection budget.
- Queue growth: arrival rate above service rate creates backlog; estimate time-to-fill from queue capacity and net growth rate.
- Memory envelope: baseline + (in-flight requests × per-request retained memory) + queues + caches + runtime overhead + safety margin.

These are first-order estimates, not substitutes for load tests and production measurements.

Worked example: 600 requests/s at peak, 80 ms each, of which 15 ms holds a database connection.

- In flight: `600 × 0.080 = 48` requests.
- Connections busy: `600 × 0.015 = 9` on average. Bursts need perhaps 3× that, so about 27 in total, not per instance.
- With 6 instances, surviving the loss of one: each must handle `600 / 5 = 120` requests/s.
- A pool of 6 per instance gives 36 connections. A default of 20 would give 120, which may exceed the server's limit during a rolling deploy, when old and new instances overlap.
- If a slow downstream raises latency to 2 s, in-flight work becomes 1,200. Without an admission limit, memory and pools fail well before traffic grows.

## Write the decision down

For anything hard to reverse, record in a page or less: the requirement and numbers, the chosen design, one or two real alternatives with the reason for rejecting them, how it fails, and what would make you revisit it.

## Bound every amplification point

A request can amplify into multiple database queries, downstream calls, tasks, messages, retries, bytes and retained objects. Trace the amplification chain. Set limits for:
- inbound body and decompressed body size;
- page size, batch size and result rows;
- concurrent requests and per-dependency concurrency;
- queue capacity and maximum message age;
- retry count and total retry deadline;
- cache bytes/entries and TTL;
- worker count, job duration and per-tenant quotas;
- fanout depth/width and total downstream calls.

Overload policy must be explicit: reject, shed low-priority work, backpressure, degrade optional features or queue within a fixed budget. Do not turn overload into unbounded memory growth.

## Service boundaries and modularity

- Split services for independent ownership, scaling, security, deployment or failure isolation - not because a diagram looks cleaner.
- A network boundary adds latency, serialization, retries, partial failure, versioning and operational burden. Keep a modular monolith when those costs are not justified.
- Define data ownership. Avoid multiple services writing the same records or sharing a database schema without clear contracts.
- Prefer synchronous calls for simple request/response needs; use async messaging when decoupling, buffering or independent processing is valuable and semantics are explicit.
- Avoid chatty service-to-service calls. Aggregate at the appropriate boundary and keep fanout bounded.
- Define API compatibility, timeout budgets and error semantics at every boundary.

## Latency budgets

- Allocate an end-to-end deadline across queueing, application work, database and downstream calls. A downstream timeout must fit inside the caller's remaining deadline.
- Measure queueing and pool-acquisition time separately from execution time.
- Tail latency compounds across serial dependencies. Reduce serial hops, fanout and shared bottlenecks on the critical path.
- Parallelize independent calls only when downstream capacity can absorb the concurrency and the combined response semantics are clear.
- Do not set every timeout to the same arbitrary number. Derive them from the end-to-end SLO and retry policy.

## Resilience and failure domains

- Identify single points of failure, correlated dependencies, shared credentials, shared pools and noisy-neighbour paths.
- Use bulkheads where one workload could consume all capacity needed by another.
- Health checks must distinguish process liveness from readiness; do not restart healthy processes merely because a dependency is briefly unavailable.
- Graceful shutdown: stop admission, drain bounded in-flight work, cancel at deadline, release resources and avoid acknowledging unfinished messages.
- Design deployment compatibility: old and new versions may coexist during rollout; schemas and message contracts must tolerate it.
- Backups are not recovery until restore time and data integrity are tested.

## Cost and operational efficiency

- Attribute compute, storage, network egress, database I/O, logs and third-party calls to workloads/tenants where possible.
- Prefer reducing work and data movement before buying capacity.
- Avoid high-cardinality metrics and verbose per-request logs that become a cost/availability incident themselves.
- Set retention and sampling policies for logs, traces and events.
- Use autoscaling with realistic signals and account for startup time, cold caches, connection storms and downstream capacity.
- Keep a capacity margin for failover and bursts; 100% utilization is not a resilient target.

## Architecture review questions

- What is the dominant cost path and how do we know?
- What is the worst-case amplification per request?
- Which resources can grow without bound?
- What happens at 10x traffic, rows, tenants or payload size?
- What happens when one dependency is slow, unavailable or returns malformed data?
- Can one tenant or job starve others?
- Can the system recover after process death at every state transition?
- Is each service boundary buying enough to justify its network and operational cost?
- What is the simplest architecture that satisfies the actual requirements?
