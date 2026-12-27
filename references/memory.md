# Memory

Open when code handles large payloads, keeps state in a long-lived process, buffers or caches, or when a service is growing, being OOM-killed or spending its time in garbage collection. Measurement method is in `performance.md`; allocator details per language are in the language references.

## The two questions

1. **What does its size grow with?** A constant, one request, concurrency, tenants, total data, or uptime?
2. **How long is it held?** A call, a request, a connection, or the life of the process?

Trouble is any pairing of "grows with users, data or uptime" and "held for the life of the process". Most leaks in managed languages are exactly this: reachable objects nobody removes. The garbage collector cannot help with those.

## Budget it

```
peak ≈ baseline + concurrency × per_request_peak + queues + caches + pools
```

Per-request peak is the largest *simultaneous* set. A 20 MB JSON body can exist as raw bytes, decoded text, a parsed tree and mapped objects all at once, and the parsed tree alone is often several times the raw size. At 50 concurrent requests, that decides your instance size.

Leave headroom below the container limit for native memory, thread stacks and collector overhead, and tell the runtime about the limit where it does not detect it.

## Patterns that keep memory flat

### Stream instead of materializing

Peak should track the working set, not the size of the input.

```python
async def import_rows(chunks: AsyncIterator[bytes], sink: Sink) -> int:
    imported = 0
    batch: list[Row] = []
    async for row in parse_rows(chunks):      # one row at a time
        batch.append(row)
        if len(batch) >= BATCH_SIZE:          # bounded batch, not all rows
            await sink.write(batch)
            imported += len(batch)
            batch = []
    if batch:
        await sink.write(batch)
        imported += len(batch)
    return imported
```

One materializing stage defeats the whole pipeline. Check each: the HTTP client, the parser, the ORM, the sort, the response writer. Database drivers commonly buffer the full result unless you ask for a server-side cursor.

### Cap before reading

Enforce the size limit while reading, not after. `Content-Length` may be absent or false. Limit decompressed size as well: a small archive can expand a thousandfold.

```go
r.Body = http.MaxBytesReader(w, r.Body, maxUploadBytes) // reads past the cap fail
```

### Bound everything that accumulates

- **Caches:** maximum entries, or bytes when entry sizes vary, plus eviction. TTL alone does not bound memory.
- **Maps keyed by user, session, tenant or request id:** name the line that deletes the entry, including on error and disconnect.
- **Queues and channels:** a capacity and a full policy. A bounded count of unbounded items is still unbounded.
- **Metric labels and log context:** each distinct label value is retained for the life of the process.
- **Interned or memoized values:** only when the key space is small and fixed.

### Do not retain more than you use

- A small slice or view can pin its entire backing buffer. Copy out the part you keep.
- Closures, callbacks and timers keep what they capture. Extract the needed fields before creating a long-lived one.
- Remove listeners and cancel subscriptions on the same path that created them.
- Store the id or the two fields you need, not the ORM entity with its session and relations.
- Memoizing an instance method keyed on the instance keeps every instance alive.

### Allocate less on hot paths

Only where a profile shows allocation or collector cost.

- Presize collections when the count is known.
- Hoist constant objects, compiled patterns and formatters out of the loop.
- Build strings with a builder or join.
- Use compact layouts for millions of small objects: slots, structs, typed arrays, struct of arrays.
- Pool buffers with care: reset before reuse, never retain after release, and drop unusually large ones so that a single spike does not become permanent.

### Copy with intent

Clone only when two owners will mutate. Deep-copying, or a JSON round trip used as a copy, costs CPU and memory in proportion to the whole structure. Sharing immutable data is usually enough.

## Diagnosing growth

1. Compare the resident size of the process with the runtime's own heap figure.
   - Both rise: objects are retained. Take two heap snapshots under steady load and diff them by type and retaining path.
   - Only resident size rises: fragmentation, native libraries, thread stacks or memory-mapped files.
2. Check whether it plateaus. A cache filling up is not a leak.
3. Correlate growth with a count: requests, tenants, connections, errors. Leaks on error paths are common because nobody load-tests them.
4. Confirm the fix with a soak run long enough to have shown the old slope.

Restarting workers periodically is a reasonable guard against fragmentation. It is not a fix for retained objects.

## Fingerprints

- Whole-body read of user-sized data (`read()`, `ReadAll`, `.text()`, `fetchall`). 🔴
- Module-level map keyed by user input with no eviction. 🔴
- Unbounded queue or channel between producer and consumer. 🔴
- Decompression without an output limit. 🔴
- Size check performed after the read. 🟡
- Cache with a TTL but no size limit. 🟡
- Listener, timer or subscription without matching removal. 🟡
- Long-lived closure capturing a request or a large buffer. 🟡
- Collecting all results in a list only to iterate once. 🟡
- Deep copy inside a loop. 🟡

## Checklist

- [ ] Peak memory at maximum concurrency and maximum payload has been estimated.
- [ ] Every process-lifetime collection has a bound and a removal path.
- [ ] Large inputs and outputs are streamed through every stage.
- [ ] Input limits are enforced during reading, before and after decompression.
- [ ] A claimed reduction is shown with heap or resident numbers before and after.
