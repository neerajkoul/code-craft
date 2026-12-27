# Concurrency

Open when writing or reviewing code with goroutines, async tasks, channels, locks, worker pools, or anything that can run "at the same time as itself." This is the design layer: which primitive, why, and how to compose them safely. Queue-backed work is in `queues.md`; coordination between machines is in `distributed.md`.

## Primitive choice — locks vs channels vs CAS vs sharding

| Need | Right primitive |
|---|---|
| Mutate one shared structure briefly | Mutex (`sync.Mutex`, `asyncio.Lock`, `Mutex<T>`) |
| Hand off ownership of data between tasks | Channel (Go), `asyncio.Queue`, MPSC channel (Rust) |
| Counter / single-cell update | Atomic / CAS (`atomic.AddInt64`, `compare_exchange`) |
| State partitionable by key | One owner per key (no shared mutation at all) |
| Many readers, occasional writers | `sync.RWMutex`, `RwLock` — but only if measured contention warrants |
| Coordinate "this many in flight at once" | Semaphore / bounded channel |
| One thing happens at a time across a process | Mutex |
| One thing happens at a time across a fleet | Distributed lock + fencing (see `distributed.md`) |

**Default order of preference:**

1. **No sharing.** Immutable data, per-task state merged at the end, or one owner per key.
2. **Let the datastore serialize it.** Conditional update, unique constraint, atomic increment. Required anyway once there is more than one process.
3. **A mutex around a short, I/O-free critical section.** Simple and easy to verify.
4. **Channels or queues** when ownership of work or data really moves between tasks.
5. **Hand-written lock-free code** only for single counters or flags, or with strong evidence. It is easy to get subtly wrong.

An in-process lock protects nothing once a second replica runs. Ask how many processes execute this code before choosing.

## Races to look for

| Shape | Example | Fix |
|---|---|---|
| Check then act | `if not exists: create` | Unique constraint plus upsert |
| Read, modify, write | `n = get(); set(n + 1)` | Atomic increment, version check, or row lock |
| Await between read and write | State re-read after `await` is stale, even on one thread | Re-check after the await, or lock per key |
| Duplicate in-flight work | Two callers miss the cache together | Share one in-flight result per key |
| Late response wins | An older request finishes after a newer one | Compare a sequence number, or cancel the older |
| Publish before init | Object visible to others while half built | Build fully, then publish one reference |
| Close while in use | Resource closed while a task still uses it | Join the users, then close |

Single-threaded event loops remove data races, not logical ones. Every `await` is a point where other code runs.

## Structured concurrency

The discipline: every concurrent unit has a defined lifetime, an owner, and a guaranteed cleanup path. No fire-and-forget tasks; no goroutines launched into the void.

**Python (3.11+):**
```python
async with asyncio.TaskGroup() as tg:
    tg.create_task(work_a())
    tg.create_task(work_b())
# block exits only when both tasks complete or one raises.
# raise → siblings cancelled; ExceptionGroup propagated.
```

`asyncio.gather(...)` is *not* structured — on first exception, siblings keep running. Prefer `TaskGroup` (or AnyIO / Trio's `nursery`) when one failure should stop the rest. `gather(..., return_exceptions=True)` is reasonable for independent best-effort work, if you inspect every result.

**Go:** `golang.org/x/sync/errgroup` for the same shape:
```go
g, ctx := errgroup.WithContext(ctx)
g.Go(func() error { return workA(ctx) })
g.Go(func() error { return workB(ctx) })
if err := g.Wait(); err != nil { ... }
```
The shared `ctx` cancels siblings when one errors. Don't `go fn()` without an errgroup unless the goroutine genuinely outlives the request (background worker with its own lifecycle).

**TypeScript:** `Promise.all` cancels nothing on rejection — sibling promises run to completion. Use `AbortController` + a wrapper that signals abort when any rejects, or libraries like `p-cancelable`.

## Cancellation propagation

A cancelled call must tear down everything it spawned. Required disciplines:

- **Every long-running call accepts a cancellation token** (`context.Context`, `asyncio.CancelledError`, `AbortSignal`). No exceptions.
- **The token reaches the bottom.** Every downstream call, every `await`, every blocking primitive. Drop it once → the whole chain becomes uncancellable below that point.
- **Cleanup is wired to cancellation, not just success.** `try/finally` (Py), `defer` (Go), `try/finally` (TS) — releases run on the cancel path. A breaker open count that increments on cancel but not on the cleanup path leaks.
- **Don't swallow `CancelledError`.** Catching `asyncio.CancelledError` and not re-raising breaks `TaskGroup` / `asyncio.timeout()`. If you must catch it for cleanup, re-raise after the cleanup.
- **Cancellation is cooperative.** A CPU-bound loop without `await` / `select` / yield doesn't cancel. Insert checkpoints in long compute, or run it in a worker pool with a stop signal.

## Backpressure

Producer faster than consumer + unbounded buffer = eventual OOM.

**Patterns:**
- **Bounded channel / queue.** Producer blocks (or selects on shutdown) when full. `make(chan T, 100)`, `asyncio.Queue(maxsize=100)`. Default in Go's standard channel idiom.
- **Semaphore-gated worker pool.** N workers, each pulls from the queue; queue capped. Bound total in-flight work.
- **Drop policies.** Newest-wins (replace), oldest-wins (ring buffer), reject-with-error (429). Pick deliberately.
- **Token bucket / leaky bucket at the entrance.** Cap rate, not just concurrency.

A `chan T` with no buffer **is** backpressure: producer blocks until a consumer is ready. A `make(chan T, 1000000)` is unbounded for practical purposes — same bug, slower failure.

## Worker pools — bounded fanout

`go func() { handle(item) }()` per item is wrong:
- No bound → OOM under burst.
- No semaphore → downstream sees N concurrent calls.
- No way to cancel mid-flight.

**Right shape:**
```go
g, ctx := errgroup.WithContext(ctx)
g.SetLimit(10) // g.Go blocks while 10 are running
for _, item := range items {
    if ctx.Err() != nil {
        break // a sibling failed; stop starting work
    }
    g.Go(func() error { return handle(ctx, item) }) // Go < 1.22: copy item first
}
return g.Wait()
```

Python — a fixed set of workers over a shared iterator, so that neither running work nor waiting tasks grow with the input:
```python
async def run_bounded(items: Iterable[Item], limit: int) -> None:
    pending = iter(items)

    async def worker() -> None:
        for item in pending:          # next() has no await, so workers never collide
            await handle(item)

    async with asyncio.TaskGroup() as tg:
        for _ in range(limit):
            tg.create_task(worker())
```

A semaphore with one task per item also limits *running* work, but still creates every task up front. That is fine for hundreds of items and a memory problem for millions.

Sizing: start from the capacity of the bottleneck downstream, divided by the number of instances and by the other work sharing it. With a pool of 20 connections serving several request types, one request's fanout should use a few of them, not all 20.

## Mutex hygiene

- **Hold for the smallest scope.** Acquire → mutate local → release. No `await` / network call inside.
- **Scoped release:** `with` / `async with` (Python), `defer` (Go), `using` or `try`/`finally` (TypeScript), so that error paths release too.
- **No re-entrant calls into a non-reentrant lock.** `asyncio.Lock` isn't reentrant — locked function called from inside its lock = deadlock.
- **Sort lock acquisition.** Path A locks `(X, Y)`, path B locks `(Y, X)` → deadlock under crossing traffic. Global ordering or single combined lock.
- **No `time.sleep` / `await sleep` inside a locked region.** Every waiter parks for that sleep.
- **`RWMutex` only with measured contention** — read locks aren't free; under low contention, `Mutex` is faster.

## Async-specific traps

**Event-loop blocking.** Sync CPU work in an `async` function freezes every coroutine:
- `json.dumps(huge_obj)` — 100ms blocked = 100ms latency on every concurrent request.
- `bcrypt.hashpw()` / `re.search(huge_pattern, huge_string)` — same.
- `time.sleep(1)` (sync) — kills the loop. Use `await asyncio.sleep(1)`.

Use `asyncio.to_thread` for blocking I/O and for native code that releases the GIL. Use a `ProcessPoolExecutor` for pure-Python CPU work, which threads do not speed up.

**ContextVar boundaries.** A task copies the current context when it is *created*. Values set earlier are visible inside it, even after the request ends; later changes in the parent, and changes in the child, do not cross. Two consequences: a background task can keep a request's tenant or user long after the request finished, and a long-lived worker created at startup never sees per-request values. Pass such values explicitly with the work item.

**Lost tasks.** The event loop keeps only a weak reference to tasks. A bare `asyncio.create_task(...)` whose result is not stored can be collected mid-run, and its exception goes unnoticed. Keep a reference, and add a done callback that logs failures.

## Go-specific traps

**Goroutine leaks.** Every `go fn()` needs a known exit. Common leak: `select { case <-ch: ... }` with no `case <-ctx.Done():` — goroutine blocks forever if the producer stops. Audit every `select` for a cancellation arm.

**`sync.WaitGroup` without timeout.** `wg.Wait()` blocks until counter hits zero, period. A leaked goroutine that forgets `wg.Done()` → forever. Either `errgroup` (cancels on error) or a `select { case <-done: ; case <-time.After(t): }`.

**Closure variable capture in `for` (pre-Go 1.22).** `for _, x := range xs { go fn(&x) }` captures the same `x` slot. Fix: `x := x` shadow inside the loop. Go 1.22+ changed loop semantics; check the project's Go version.

**Map under concurrent access.** A concurrent write is a data race. The runtime often detects it and aborts the whole process with a fatal error that `recover` cannot catch; undetected, the result is undefined. Use a mutex-wrapped map, or `sync.Map` for read-mostly or disjoint-key use.

## TS-specific traps

**`Promise.all` masks cancellation.** No abort propagation. Use `Promise.allSettled` if you want all results, or implement abort with `AbortController`.

**Unbounded `Promise.all`.** `items.map(async ...)` starts everything immediately. Limit it with `p-limit` / `p-queue`, or a fixed set of workers over a shared iterator.

**`setTimeout` for backpressure** — wrong tool. Use a bounded queue or token bucket.

## Actor model (where it fits)

When state is naturally per-entity and contention is high: route all messages for entity E through one handler. The handler owns the state; no locks needed. Implementations:
- Go: channel + single goroutine per entity (or a sharded set of goroutines).
- Erlang/Elixir: actors are the language model.
- Frameworks: Akka, Orleans, Ray.

Trade-off: per-actor mailbox memory; per-actor scheduling overhead. Right at high-cardinality state (user sessions, chat rooms); wrong for low-cardinality (one global counter).

## Anti-pattern fingerprints

- `go fn()` with no `ctx` / no errgroup — leak risk. 🟡
- `asyncio.gather` over an unbounded collection, or with exceptions returned and never inspected. 🟡
- In-process lock guarding state shared by several replicas. 🔴
- `create_task` result discarded. 🟡
- `for { go work(item) }` no semaphore — unbounded fanout. 🔴 (scale)
- Mutex held across `await` / network call — pool drain. 🔴 (concurrency)
- `time.sleep` (sync) inside `async def` — event-loop block. 🔴
- `CancelledError` caught and not re-raised — `TaskGroup` semantics broken. 🔴
- Channel `make(chan T, 1000000)` — pseudo-unbounded. 🟡
- `WaitGroup` with no timeout / no cancel arm — deadlock on leak. 🟡
- `sync.Map` used for write-heavy workload — slower than mutexed map. 🟢 (perf)
- Lock acquisition order varies by code path — deadlock waiting. 🔴

## Checklist

- [ ] Number of processes running this code is known, and the chosen primitive covers that.
- [ ] Concurrent units are structured (TaskGroup / errgroup) — no fire-and-forget unless lifecycle is named.
- [ ] Cancellation token threads through every hop.
- [ ] CPU-bound work doesn't run on the event loop.
- [ ] Every fanout has a semaphore / bounded queue / worker pool sized to the downstream.
- [ ] Locks: smallest scope, no I/O inside, deferred release, consistent acquisition order.
- [ ] Backpressure: bounded buffers, named full-policy.
- [ ] Tests: race detector (Go `-race`), concurrent callers exercising the shared state.
