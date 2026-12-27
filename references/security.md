# Security

Open when code touches untrusted input, authentication, authorization, secrets, tenant data, files, outbound URLs, dependencies, or model and tool output. Security is a design input, not a final pass.

## Threat model in five minutes

1. **What is worth attacking?** Data, money, credentials, compute, reputation.
2. **Which inputs can an attacker influence?** Include headers, filenames, webhook bodies, stored data written by other users, and text a model reads.
3. **What is the worst outcome** if each of those inputs is hostile?
4. **What stops it?** Name the control and where it runs. "The frontend validates it" is not a control.
5. **What if that control fails?** Look for a second layer.

Example, a CSV upload endpoint. Size: exhaustion, so cap while streaming. Rows and columns: cap both. Filename: path traversal, so generate the storage name. Content type: a claim, so check the content. Cell values: parameterize inserts, escape on display, and neutralize leading `=`, `+`, `-`, `@` when exporting to spreadsheets. Ownership: attach the tenant from the session, not from the form.

## Input

- Parse into a typed schema at the boundary. Reject unknown fields on requests that change state, to prevent setting `role` or `tenant_id` by adding a key.
- Bound size, length, count, nesting depth and decompressed size.
- Prefer allowlists. A blocklist is a list of the attacks you thought of.
- Validate again when data crosses into a new interpreter. Safe as JSON does not mean safe in SQL, a shell or HTML.

## Injection

The cause is always the same: data reaching an interpreter as code. The fix is always the same: keep them in separate channels.

| Interpreter | Safe approach |
|---|---|
| SQL | Bound parameters. For identifiers and sort order, map input to a fixed list of names. |
| Shell | Avoid it. Run the program with an argument list, and use `--` before untrusted values. |
| HTML | Auto-escaping templates; a maintained sanitizer if rich text is required; a content security policy as backup. |
| File paths | Generate names. Otherwise resolve the full path, following links, and verify that it is still inside the base directory. |
| Templates, expressions, `eval` | Never build them from user input. |
| Deserializers | Plain data formats only. Native object formats (pickle, unsafe YAML loading, Java serialization) execute code. |
| Log lines, headers | Structured encoders; reject CR and LF. |

## Authorization

Broken access control is among the most common serious web vulnerabilities, and scanners rarely find it.

- Authentication says who. Authorization says whether *this* identity may do *this* action on *this* object. Check the last part on every request, including reads, lists, exports, bulk operations and background jobs.
- Put ownership in the query, so that it cannot be forgotten afterwards:

```sql
SELECT ... FROM invoices WHERE id = $1 AND tenant_id = $2;   -- $2 from the session, never the request
```

- Default to deny. A new route should fail closed until a rule is written.
- Check object references inside the body as well: a `project_id` in a payload needs the same check as one in the path.
- Return the same response for "does not exist" and "not yours" where existence is sensitive.
- Enforce in the service that owns the data, not only at the gateway or in the UI.

### Multi-tenancy

Tenant scope must hold in every store and side channel: SQL, cache keys, search indexes, object storage paths, queues, logs, exports, and file URLs. Enforce it centrally (a scoped repository or row-level security) instead of trusting each query. With connection pooling, set the tenant per transaction so that it cannot leak to the next user of the connection. Test with two tenants.

## Sessions, passwords and tokens

- Use a maintained library or identity provider. Do not design your own protocol.
- Store passwords with a memory-hard hash such as Argon2id, or scrypt or bcrypt, with parameters tuned to your hardware.
- Generate tokens from a cryptographically secure source with at least 128 bits. Store only a hash of long-lived ones.
- Compare secrets with a constant-time function.
- For signed tokens, fix the accepted algorithm, and verify signature, issuer, audience and expiry. Plan for revocation.
- Browser sessions: cookies with `HttpOnly`, `Secure` and `SameSite`, plus CSRF protection for state-changing requests. Issue a new session id at login.
- Rate-limit login, reset, code verification and anything expensive, by account as well as by address.

## Cryptography

- Use high-level library functions with authenticated encryption. Never reuse a nonce with the same key.
- Do not use MD5 or SHA-1 where an attacker matters, or ECB mode, or a hash where a MAC is needed.
- Keep a key identifier with the data so that keys can be rotated.
- Do not disable certificate verification. If a development setup truly needs it, make it impossible to enable in production.

## Outbound requests from user input (SSRF)

If a user can influence a URL that your server fetches, they can reach whatever your server can, including internal services and cloud metadata endpoints.

- Prefer an allowlist of hosts. Permit only the schemes and ports you need.
- For arbitrary URLs: resolve the name, reject private, loopback, link-local and other reserved ranges in IPv4 and IPv6, and connect to the address you checked. Checking the name and then letting the client resolve it again can be bypassed.
- Disable redirects, or apply every check to each hop.
- Bound time and response size, and do not return raw responses or errors to the caller.
- Enforce the same rule with network egress controls.

## Secrets

- Never in source, images, URLs, logs, error messages, client bundles, analytics or model prompts.
- Load from a secret manager or injected files or environment. Use short-lived, narrowly scoped credentials.
- Assume that anything committed is compromised. Rotate it; deleting the line does not help.
- Run a secret scanner before commit and in CI.

## Races are security bugs

Coupon redemption, balance checks, quotas and one-time tokens are all check-then-act. An attacker will send fifty requests at once. Consume atomically: `UPDATE ... WHERE used_at IS NULL`, then check the row count.

## Applications built on language models

- Everything the model reads can carry instructions: web pages, documents, emails, tickets, tool results. Everything it writes is untrusted input to the next component.
- Prompt wording is not a security boundary. Enforce permissions in the tool, using the *end user's* identity, not a powerful service account.
- Treat as high risk any agent that combines private data, untrusted content and a way to send data out. Remove one of the three, or require approval.
- Validate tool arguments against a schema, and check authorization as for any API call.
- Require confirmation for actions that are irreversible, cost money, or are visible to others.
- Do not run generated code, SQL or shell commands outside a sandbox with limits on time, memory, files and network.
- Escape model output before rendering. A markdown image URL can carry data out.
- Limit tokens, steps and spend per user and per run. Loops are both a bug and an attack.

## Dependencies and build

- Commit lockfiles, and install from them in CI.
- Scan for known vulnerabilities, and triage by whether the vulnerable code is reachable.
- Before adding a package, verify the exact name: typosquats exist, and suggested package names may not. Check maintenance and transitive size.
- Pin CI actions and base images to immutable versions. Give CI tokens minimal rights, and do not expose secrets to builds of untrusted forks.

## Errors and privacy

- Give callers a stable code and a trace id. Keep stack traces, queries and internal hostnames in the logs.
- Fail closed: if the authorization check errors, deny.
- Collect less, keep it for less time, and make sure deletion reaches caches, indexes, exports and logs.

## If you find a vulnerability

Confirm that it is reachable, and report it to the user privately and plainly, without putting exploit details in public commits or issues. Fix the class, not just the instance. Rotate anything that may have been exposed, and check logs for earlier use.

## Fingerprints

- Query, command, path or markup built by string concatenation. 🔴
- Object loaded by id with no ownership or tenant condition. 🔴
- Tenant, user or role taken from the request body. 🔴
- Certificate verification disabled. 🔴
- Unsafe deserialization of external data. 🔴
- Server-side fetch of a user-supplied URL without address checks. 🔴
- `==` on secrets, or a general-purpose random source for tokens. 🔴
- Secret in a log, URL or error. 🔴
- Webhook accepted without signature and timestamp checks. 🔴
- Model output executed, or rendered unescaped. 🔴
- Wildcard CORS origin reflected together with credentials. 🔴
- Expensive or login endpoint with no rate limit. 🟡

## Checklist

- [ ] Every untrusted input is identified, parsed and bounded.
- [ ] Authorization is checked per object and per action, with a cross-tenant test.
- [ ] No interpreter receives concatenated input.
- [ ] Outbound destinations are constrained.
- [ ] Secrets are absent from code, logs, URLs and prompts, and can be rotated.
- [ ] One-time and limited resources are consumed atomically.
- [ ] New dependencies are verified, locked and scanned.
