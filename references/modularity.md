# Modularity

Open when creating a module, choosing a boundary, adding an abstraction or dependency, or doing a larger refactor. The aim is that a likely change touches one place and can be understood without reading the rest.

## Where to draw a boundary

Put things together when they change together, for the same reason. Useful tests:

- **Change:** list three plausible future requirements. How many modules does each touch?
- **Explain:** can you state the module's purpose in one sentence without "and"?
- **Hide:** what decision does it keep to itself? A module that hides nothing is only indirection.
- **Delete:** could you remove the feature by deleting one directory and a few registrations?

Organize by capability (`billing/`, `search/`) before technical layer (`controllers/`, `utils/`). Folders named `common`, `helpers` or `utils` attract unrelated code; name the concept instead.

## Dependency direction

Policy does not depend on mechanism. Domain code imports no web framework, ORM or vendor SDK; adapters import the domain.

```
transport (HTTP, CLI, consumer)  ──►  domain logic  ◄──  adapters (DB, queue, vendor)
                         wired together at one entry point
```

- Declare the interface where it is consumed, containing only what that consumer needs.
- Convert vendor types and errors to your own at the adapter. A database error code in a request handler is a leak.
- No cycles. Two modules that need each other are one module, or are missing a third.
- Another module's tables, internal files and private state are off limits. Go through its interface.
- Enforce the rule with an import linter if the codebase has more than a few contributors.

Small scripts and simple CRUD do not need these layers. Add them when there is logic worth protecting.

## Deep modules, small interfaces

A good interface is much simpler than what it hides. Suspect those that just forward calls, expose configuration for every internal detail, or require methods to be called in a particular order.

- Make misuse hard: required values in the constructor, no `init()` that callers must remember.
- Split functions with a boolean parameter that selects behaviour. `render(true, false)` says nothing at the call site.
- Keep side effects visible in the name and signature. `get_user` should not send email.
- Return data and let the caller decide, rather than accepting callbacks and flags for each variation.

## Functional core, imperative shell

Separate deciding from doing. Decisions become plain functions over plain data, testable without mocks; the shell loads, calls and saves.

```python
def plan_renewal(sub: Subscription, now: datetime) -> RenewalDecision:   # pure
    if sub.cancelled:
        return Skip(reason="cancelled")
    if sub.expires_at > now + RENEWAL_WINDOW:
        return Skip(reason="not_due")
    return Charge(amount=sub.price, key=f"{sub.id}:{sub.expires_at.isoformat()}")

async def renew(sub_id: str, deps: Deps) -> None:                        # effects
    sub = await deps.subscriptions.get(sub_id)
    decision = plan_renewal(sub, deps.clock.now())
    if isinstance(decision, Charge):
        await deps.payments.charge(sub.customer_id, decision.amount, decision.key)
```

If a unit test needs five mocks, the logic is probably tangled with its effects.

## Abstraction: when, and when not

Wait for real pressure. Two similar blocks may be coincidence; three that must change together are a concept.

**Justified:** a second implementation exists; a seam is needed to test without a network; a vendor is likely to be replaced; a rule must be applied identically everywhere.

**Not justified:** "we might need it"; one interface per class; a base class to share two helper functions; a configurable framework for a single use; a wrapper that renames a library's methods.

- Prefer composition to inheritance. Deep hierarchies couple every level.
- If a shared function keeps gaining parameters to satisfy different callers, inline it back and let them diverge.
- Remove indirection that no longer earns its place.

## Dependencies on other people's code

Before adding a package: does the standard library or an existing dependency cover it? How large is the transitive tree? Is it maintained? Is the license acceptable? How hard would removal be?

A few dozen lines you own can be cheaper than a package. The exceptions are cryptography, date arithmetic, parsers and protocols: use well-tested libraries for those.

## Refactoring safely

1. Get coverage of current behaviour, including quirks that callers may rely on.
2. Move in small steps, keeping tests green at each.
3. Keep structural changes and behaviour changes in separate commits.
4. For large replacements, build the new path beside the old, move callers over gradually, compare results, then delete the old one.
5. Finish. A half-migrated codebase with two ways to do everything is worse than either.

## Fingerprints

- Domain code importing HTTP, ORM or vendor types. 🟡
- Import cycle, or an import placed inside a function to avoid one. 🟡
- Reading or writing another module's tables directly. 🔴 across services, 🟡 within one
- Mutable module-level state shared between callers. 🟡
- Interface with one implementation and no test or replacement need. 🟢
- Same business rule implemented in several places. 🟡
- Small change that required edits in many files. 🟡
- Function whose behaviour depends on several boolean arguments. 🟡

## Checklist

- [ ] Each new module has a one-sentence purpose and hides a real decision.
- [ ] Dependencies point toward the domain; no cycles.
- [ ] Side effects are at the edges and visible in names.
- [ ] Every new abstraction or package names the present need it serves.
- [ ] Refactoring is separate from behaviour change, and verified by tests that predate it.
