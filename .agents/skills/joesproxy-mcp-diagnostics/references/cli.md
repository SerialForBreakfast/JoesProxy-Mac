## Bundled JoesProxy CLI

Use `joesproxyctl help` for installed syntax. Read `joesproxyctl docs read --topic reference-cli`
for all command forms or `joesproxyctl docs read --topic reference-tools` for the MCP index.
Use `joesproxyctl docs search --query "result handle"` to narrow the answer first.
MCP and CLI have different entry points. Never infer a command from a tool name.

- Check connectivity with `joesproxyctl doctor --json`. A stored login does not prove connectivity.
- For examples use `joesproxyctl sessions search --status-code 503 --row-format table --retain-result`.
  Read the returned columns. Pass the handle ID to `joesproxyctl capture calculate --result-handle <id> --dataset sessionMetadata --operation rowCount`.
  After eviction or a stale handle, repeat the original search and disclose the new coverage.
- For approved captured conversations use `joesproxyctl llm audit --result-handle <id> --finding-limit 5`
  on a relevant search. Report repeated bytes and gaps. A repeated representation alone cannot establish wasted work.
- Use `joesproxyctl toolset status` to check discovery. Change it only when needed with `joesproxyctl toolset select --name capture`.

`joesproxyctl` is bundled at `JoesProxy.app/Contents/MacOS/joesproxyctl` for deterministic shell
automation and compact machine-readable evidence. Enroll it as a separate **JoesProxy CLI** client
in MCP Management, run `joesproxyctl auth login`, and paste the one-time credential at the hidden
prompt. The credential is stored in Keychain, never in command arguments or a project config file.
`auth status` reports whether a credential is currently stored for the target endpoint (no network
call); `auth logout` deletes the stored credential and any cached session — use it before enrolling
a freshly-minted credential to rule out a stale one. `mcp wait` polls for MCP readiness without also
requesting a start (use after `app launch`, which already requests start itself). `setup guide
[--format markdown|json]` fetches the same portable onboarding content as the
`joesproxy://setup/guide` resource, without requiring an established MCP session first.

The CLI uses the same loopback MCP transport, disclosure profile, approvals, audit trail, response
budgets, and cleanup rules as an agent client. It provides capture/session/media reads, operation
status/cancellation, waits, capture notifications, cleanup status, explicit logical-session
termination, `doctor` (non-mutating readiness diagnosis), and — as of workstream AK-5 — real
mutation commands: `app launch`/`mcp start|stop`/`proxy start|stop` (runtime control, gated behind
a stored credential and an opt-in "Let the command tool turn on the AI connection" toggle in MCP Management),
`rewrite preview|prepare|apply|activate|disable` (live response rewriting), and a full
`scenario draft|validate|arm|activate|observe|assert|report|stop|cleanup` lifecycle. These go
through the same propose/approve/apply model and non-idempotent-retry-safe handling as any other
mutation in this catalog — the CLI does not bypass policy.

`sessions export --format json|ndjson|har` supports filtering by `--method`/`--host-category`/
`--session-id-prefix`/`--domain`/`--path`/`--since`/`--until`. Plain `json`/`ndjson` without
`--include-headers`/`--include-body` stays metadata-only and needs no approval, exactly as before.
Requesting `--format har`, or either `--include-*` flag, routes through a single bulk,
approval-gated `sessions_export` MCP tool call (one approval covers the whole export — it does not
prompt per session). With `--output` (and for HAR generally), the CLI sets `deliverFile` so JoesProxy
writes the full matching capture under Application Support `MCPExports/` and the CLI copies it to
`--output` — same completeness as GUI Export All HAR, not limited by the 1 MB inline MCP budget or
the default 500-session inline cap (pass `--max-sessions` only as an optional safety valve). Inline
MCP tool results without file delivery remain bounded (500 / 1 MB) and auto-spill to a managed file
when oversized. This does *not* bypass disclosure policy — a record whose header/body wasn't
approved is exported with those fields simply absent, same redact-don't-error behavior as
`session_summary`.

Use `joesproxyctl help` for the exact command surface and `--json` for stable result envelopes.

### Deterministic session filtering and CLI JSON output

When searching, filtering, or extracting captured network traffic via the CLI, **always pass `--json`** to receive the structured `CLIResultEnvelope` (session pages are in `.result.payload`, with rows in `items` and continuation in `nextCursor`), and parse output directly with `jq`.

**Supported `joesproxyctl sessions search` filter options:**
- `--domain <domain>` — Filter by host/domain name (e.g. `--domain api.example.com`).
- `--path <path>` — Match a case-insensitive substring of the disclosed request path (e.g. `--path /v1/auth` or `--path .m3u8`).
- `--method <method>` — Filter by HTTP method (e.g. `--method POST`, `--method GET`).
- `--host-category <category>` — Filter by classified category (`local`, `api`, `cdn`, `other`).
- `--status-code <code>` / `--status-class 2xx|3xx|4xx|5xx|error|non200` — Filter by exact HTTP status or family.
- `--min-duration-ms <ms>` — Filter by minimum session duration in milliseconds.
- `--has-override-hit` / `--no-override-hit` — Filter by whether an active rule or effect matched.
- `--body-available` / `--no-body-available` — Filter by retained response body availability.
- `--deduplicate-by endpoint` — Group all matches within the cursor range into up to 32 displayed groups. Compare the displayed groups’ counts with `aggregateMatchCount` to identify omitted groups.
- `--include-auth-chain` — Attach a zero-secret HMAC `authChain` report across the same matches, including those on other pages. For either aggregate option, narrow the filters if the range exceeds 50,000 matches. For selected sessions, use `joesproxyctl lineage trace --auth-chain --candidate-sessions <id,id>` (`trace_data_lineage` with `mode: "authChain"`).
- `--since <iso-timestamp>` / `--until <iso-timestamp>` — Filter by start timestamp range.
- `--session-id-prefix <prefix>` — Filter by the starting hex/UUID characters of the session ID.
- `--limit <n>` — Maximum number of sessions per page (default: 10).
- `--projection minimal|summary|full` — Information depth (`minimal` is fastest and avoids large payloads).
- `--json` — Format output as standardized JSON.

**Common CLI recipes with `jq`:**
```bash
# Find all POST requests to a specific domain and extract IDs and status codes
joesproxyctl sessions search --domain api.example.com --method POST --projection summary --json | jq '.result.payload.items[] | {id, path: .sanitizedPath, statusCode}'

# Find media playlist requests
joesproxyctl sessions search --path .m3u8 --projection summary --json | jq '.result.payload.items[] | {id, path: .sanitizedPath}'

# List the first 10 sessions in capture sequence order
joesproxyctl sessions list --limit 10 --projection minimal --json | jq '.result.payload.items'

# Inspect one session's summary (status, headers, timing)
joesproxyctl session show <session-id> --include-headers --json | jq '.result'
```

**MCP equivalent (`sessions_search` tool):**
Pass structured arguments:
`{"domain": "api.example.com", "path": "/v1/data", "method": "POST", "limit": 20, "projection": "minimal"}`

