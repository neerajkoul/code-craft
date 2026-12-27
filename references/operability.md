# Operability

Open when adding logs, metrics, traces, health endpoints, shutdown handling or configuration, or when judging whether code is ready for production. Scope: what the *code* must do so that someone else can run it. Incident process and dashboards are out of scope.

## The test

Imagine this code failing in production for one customer. From its output alone, can someone tell that it is failing, who is affected, which step failed and why, and stop it without a deploy?

## Logs

- Emit structured events with stable names and fields, not prose to be parsed later.
- Attach request or trace id, tenant and entity ids through context, so that every line has them.
- Log an error once, where it is handled. Logging and re-raising at each layer prints one failure five times.
- Include what was attempted, the identifiers, the error type and the cause.
- Choose levels by the action expected: `error` means someone should look; `warn` means degraded but handled; `info` marks significant state changes; `debug` is off by default.
- An expected outcome, such as a rejected login or a cancelled request, is not an error.
- Never log secrets, tokens, full bodies or personal data. Redact by allowlist at the logger, not by remembering at each call.
- Neutralize newlines in untrusted values. Structured encoders do this for you.
- On hot paths, sample successes and keep all failures.

```python
logger.info("payment_captured", extra={"order_id": order.id, "amount_minor": amount, "attempt": attempt})
```

## Metrics

- **Request-driven code:** rate, errors, duration.
- **Resources** (pools, queues, workers): utilization, saturation such as wait time, errors.
- **Business outcomes:** orders placed, messages delivered. They catch failures that return 200.

- Record latency as a histogram; averages hide the tail and percentiles cannot be averaged across instances.
- Measure time waiting for a pool or queue separately from time working.
- Labels must come from a small fixed set. User ids, raw URLs and error messages as labels create unbounded series, in cost and in process memory. Use the route template and an error class.
- Count retries, fallbacks, cache misses, breaker changes and dropped work. Silent degradation is otherwise invisible.

## Traces

- Create spans around remote calls, queue operations and significant units of work, not around every function.
- Propagate context across HTTP, messages and background tasks. Gaps are usually at the queue.
- Record the outcome and key attributes on the span, under the same privacy rules as logs.

## Health checks

- **Liveness** answers "is this process beyond recovery?" Keep it local and cheap. If it checks the database, a database outage restarts every instance.
- **Readiness** answers "should this instance receive traffic now?" Fail it during startup and shutdown. Be careful with shared dependencies: if all instances fail together, the whole service disappears instead of degrading.
- **Startup** allowance is separate from liveness, so that a slow start is not killed repeatedly.

## Startup and shutdown

- Validate configuration first, and exit with a clear message naming the bad setting. This is different from waiting for dependencies, which should not block startup (`resilience.md`).
- On the termination signal: become unready, stop accepting work, let in-flight work finish within a deadline, flush telemetry, close pools, exit.
- Traffic can keep arriving briefly after termination begins, because routing updates take time. Keep serving during that window.
- The platform's grace period must exceed your drain deadline.
- Be safe under sudden death as well. Graceful shutdown is an optimization; crash safety is the requirement.

## Configuration

- Load once, at startup, into one typed and validated object. Pass it in; do not read the environment throughout the code.
- Give defaults to tuning values, and none to values that must differ per environment. A silent default database address is dangerous.
- Put units in names. Reject nonsense such as negative timeouts.
- Keep secrets separate from ordinary settings, redacted when printed, and rotatable.
- Report the version and effective non-secret configuration at startup.

## Control without a deploy

For anything risky, decide in advance how to turn it off, slow it down, drain it or replay it (`feature-flags.md`). Batch jobs and backfills need pause, resume and progress reporting. Destructive admin operations need a dry run and an audit record.

## Alerts implied by the code

When adding a failure mode, name the signal that reveals it. Good ones reflect user impact, or predict it with time to act: error ratio, tail latency, oldest-message age, pool wait, days until a certificate expires. Also alert on absence: no successful run, no events received.

## Fingerprints

- Exception swallowed with no log and no metric. 🔴
- Secret, token or full request body logged. 🔴
- Liveness probe that calls a dependency. 🔴
- Metric label with unbounded values. 🔴
- No handling of the termination signal in a service or consumer. 🟡
- Fallback path that emits nothing. 🟡
- Same error logged at several layers. 🟢
- Environment variables read outside the configuration module. 🟡
- Background job with no signal when it stops running. 🟡

## Checklist

- [ ] Every new failure mode has a signal, and every external call has a duration and outcome metric.
- [ ] Trace and tenant context survive queues and background tasks.
- [ ] No secrets or personal data in telemetry; label values bounded.
- [ ] Shutdown drains within the grace period. Tested by terminating under load.
- [ ] Configuration is typed, validated and fails with a clear message.
- [ ] There is a way to disable or roll back that does not need new code.
