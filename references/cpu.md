# CPU

Open when code runs per request, per row or per byte, when a service is CPU-bound, or when a review touches a loop, parser, serializer, regex or hash. `performance.md` covers how to measure. This covers what to look for and what to do about it.

## Order of attack

Each step usually beats all the ones after it. Do not start at the bottom.

1. **Do not do it.** Unused fields, duplicate validation, logs that are discarded, results nobody reads.
2. **Do it once.** Hoist out of the loop, compute at startup, or share across concurrent callers.
3. **Do it less often.** Batch, sample, debounce, process only what changed.
4. **Do it with a better algorithm or data structure.**
5. **Do it elsewhere.** In the database, on a background worker, at build time.
6. **Do it cheaper.** Faster library, fewer allocations, better data layout.
7. **Do it in parallel.** This uses more total CPU to finish sooner. It is the last option, not the first.

## Complexity

Ask how the cost scales at the largest legal input, not the one in the test.

```python
# O(n × m): list membership inside a loop. 10k × 10k is 100 million comparisons.
missing = [x for x in wanted if x not in existing_list]

# O(n + m)
existing = set(existing_list)
missing = [x for x in wanted if x not in existing]
```

Quadratic behaviour hides in:

- membership, index lookup or removal on a list inside a loop;
- repeated string or array concatenation;
- sorting inside a loop, or sorting everything to get the top few (use a bounded heap);
- nested loops that join two collections by key (build a map first);
- rebuilding an immutable structure for every element (`{...acc, [k]: v}` in a reduce);
- recomputing an aggregate from scratch on each change.

For small fixed sizes a linear scan of a compact array often beats a hash map. State the bound that makes it safe.

## Work that repeats needlessly

- Compiling regexes, schemas, templates or prepared statements per call. Do it once at startup.
- Constructing clients, serializers or formatters per request.
- Reading and parsing configuration on the request path.
- Building log arguments for a disabled level. Pass them lazily or guard the call.
- Parsing a payload at every layer. Parse once and pass the typed value.
- Serializing then deserializing to copy or convert.
- Re-validating data that a trusted inner layer already parsed.

## Serialization

Encoding and decoding frequently dominate the CPU time of an API service, more than the business logic does.

- Return only the fields the caller needs. It is the cheapest optimization available, and it saves network and memory too.
- Avoid reflective encoders on proven hot paths; use generated or typed ones.
- Switch to a binary format when a profile shows encoding dominates and you control both ends.
- Compress when bandwidth is the constraint, not by reflex. Small bodies and already-compressed data cost CPU for no gain. Use moderate levels for dynamic responses, high levels for assets built once.

## Regex

- Backtracking engines can take exponential time on patterns such as `(a+)+$` or `(\w|\d)*x`. With untrusted input that is a denial of service. Use a linear-time engine where available, bound the input length, and avoid nested or overlapping quantifiers.
- Anchor patterns and prefer specific character classes to `.*`.
- For a fixed prefix or delimiter, plain string search is faster and clearer.
- Do not parse HTML, JSON, URLs or source code with regex.

## Deliberately expensive work

Password hashing is meant to be slow, so treat it as a capacity item: tune it to a target time, run it off the event loop, cap how many run at once, and rate-limit the endpoint. Never weaken it to improve a benchmark. Use fast non-cryptographic hashes only where no attacker benefits from a collision.

## Event loops and schedulers

On a single-threaded event loop, CPU time in one handler is latency for every other request. A 50 ms parse at 20 requests per second uses the whole core.

- Move anything beyond a few milliseconds to a worker thread or process, or split it into chunks that yield.
- In runtimes with a global interpreter lock, threads do not speed up pure CPU work. Use processes, or native code that releases the lock.
- Moving data to another process costs serialization both ways. Offloading small jobs can be slower than doing them inline.
- Cap the worker pool near the number of available cores. More workers add switching, not throughput.
- Check that the runtime sees the container's CPU quota rather than the host's core count. Oversized pools get throttled, which shows up as tail latency at low average utilization.

## Parallelism

- Speedup is limited by the serial part: with 80% parallelizable, infinite cores give at most 5×.
- Partition so that workers share nothing, then merge. Contended locks and shared counters erase the gain.
- Counters updated by different threads on the same cache line slow each other down (false sharing). Keep per-worker totals and sum at the end.
- Make chunks large enough that work outweighs coordination.

## Data layout

For tight loops over large data, memory access dominates arithmetic.

- Iterate sequentially, and in the order the data is stored.
- Keep fields used together adjacent, and separate hot fields from cold ones.
- Prefer arrays of values to arrays of pointers.
- Use the vectorized or columnar library your language offers before writing a manual loop.

## Polling and background work

- Replace busy loops with blocking waits, notifications or long polling.
- Back off when idle and add jitter, so that instances do not wake together.
- Check that periodic jobs still finish within their interval as data grows, and cannot overlap themselves.

## Fingerprints

- Nested iteration over two inputs that both grow with users or data. 🔴
- Backtracking regex with nested quantifiers on untrusted input. 🔴
- CPU-heavy call on an event loop. 🔴
- Password hashing with no concurrency cap or rate limit. 🟡
- Regex, schema or client constructed inside a per-request function. 🟡
- Serialize-then-parse used as a copy. 🟡
- Full sort followed by taking the first few. 🟡
- Expensive arguments built for a disabled log level. 🟡
- Tight polling loop with a fixed short sleep. 🟡

## Checklist

- [ ] Complexity stated at the maximum legal input.
- [ ] Constant work hoisted out of loops and request paths.
- [ ] Nothing CPU-heavy runs on an event loop.
- [ ] Pool sizes match the CPU actually available to the container.
- [ ] A profile identified the hot spot, and before and after numbers are reported.
