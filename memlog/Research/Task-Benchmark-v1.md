# Task benchmark v1: calls and bytes per agent question

2026-11-24, capability revisions 34–36, local working tree on `HLS-and-MCP` (uncommitted). Source:
`JoesProxyTests/MCP/MCPTaskEfficiencyBenchmarkTests.swift`, test `testTaskBenchmarkCallsAndBytes`,
which prints `EFFICIENCY_METRIC task-bench-v1` lines and a `TASK_BENCH_TABLE`.

## Method

One synthetic capture: 600 sessions over ten minutes on four endpoints, with fixed formulas for
status, duration and body size. For each question the test runs two arms on separate fresh
stacks, each with its own client, so rate limits and caches cannot favour either arm:

- **before:** the cheapest path using only tools available at capability revision 33.
  Without an aggregate tool, that means paging `sessions_search` (100 rows a page, `summary`
  projection where timing is needed) and computing locally.
- **after:** the cheapest path with revision 34 tools.

Both arms must give the same answer, checked against an independent oracle, or the test fails.
Bytes are UTF-8 JSON-RPC request plus response bodies, without transport headers or session
initialization. No model is called, so these are not provider tokens; tokens need a separate
fixed-model trial with usage receipts.

## Results

| Question | Before: calls | Before: bytes | After: calls | After: bytes | Bytes saved |
| --- | ---: | ---: | ---: | ---: | ---: |
| Status histogram for a window (control) | 1 | 1,903 | 1 | 1,903 | 0% |
| 5xx errors per minute | 1 | 10,534 | 1 | 1,824 | 83% |
| Window latency p50/p95/p99 | 6 | 325,098 | 1 | 1,980 | 99.4% |
| p95 latency per endpoint | 6 | 325,098 | 1 | 3,672 | 98.9% |
| Find a permitted tool outside the core toolset | 1 | 64,120 | 1 | 1,066 | 98.3% |
| List every session in the window with path, status and duration (A7 table rows) | 6 | 325,098 | 6 | 192,582 | 41% |
| Poll one session five times while nothing changes (A9 `ifResultDigest`) | 5 | 12,000 | 5 | 4,528 | 62% |
| Find slow requests, then their status histogram (A8 result handle) | 2 | 40,182 | 2 | 3,335 | 92% |

Rows 6–8 were added at revision 35 (tranche 5). Their "before" is the cheapest revision-34
path: object rows, full re-reads, and explicit session IDs (which also needs sensitive-read
approval, where the handle uses search permission).

## LLM traffic (revision 36)

A second capture: three synthetic agent loops of eight Anthropic-format requests each (24
requests), every request resending the whole history. Source:
`LLMConversationAuditTests.swift`, test `testLLMTaskBenchmarkCallsAndBytes`. "Before" finds the
requests with `sessions_search` and reads every request body with `session_summary`, then computes
locally. Both arms are checked against the same local oracle.

| Question | Before: calls | Before: bytes | After: calls | After: bytes | Bytes saved |
| --- | ---: | ---: | ---: | ---: | ---: |
| Total tool-definition bytes sent in the window (`llmExchanges`) | 25 | 269,396 | 1 | 1,374 | 99.5% |
| Which tool result costs the most bytes over its conversation (`llm_conversation_audit`) | 25 | 269,396 | 1 | 4,234 | 98.4% |

The fixture keeps every request body under the 64 KiB `session_summary` excerpt limit so the
before arm can answer at all. Real agent requests are often larger; the before arm then needs
more than one read per request or cannot answer. These are bytes, not tokens.

Notes:

- The status histogram is a control row. Filtered `capture_calculate` already answered it at
  revision 33, so both arms make the same call. It guards against regressions only.
- Errors per minute needed one page before only because `statusClass: 5xx` narrows the search
  to 17 rows. A busier window would need more pages; the after arm stays one call.
- For finding a tool, "before" is the full `tools/list` an agent reads without `tool_find`, at
  today's size. At revision 33 that list was 74,268 bytes, so the real saving is larger.

## Discovery cost

Every session pays for `tools/list` before its first useful call. Wire bytes from
`testToolCatalogWireBytesAreReported`:

| Catalog | Revision 33 (2026-11-17) | Revision 34 | Revision 35 | Revision 36 | Change since 33 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Core toolset | 36,817 | 25,722 | 26,734 | 26,834 | −27% |
| Default (full) | 74,268 | 63,049 | 64,061 | 65,408 | −12% |

Revision 35 adds about 1 KB per session for the tranche 5 arguments. One avoided full re-read
or one avoided page of object rows repays it. Revision 36 adds 100 bytes to core (the
`llmExchanges` dataset) and 1.3 KB to the default catalog (`llm_conversation_audit`).

Most of the saving came from flattening the `capture_calculate` and `artifact_calculate`
operation schemas from a per-kind `oneOf` (9.7 KB and 9.5 KB) to one object (4.0 KB and 3.8 KB).
Shortening 21 tool descriptions to 160 characters or less had little effect on its own.

## Regression guards

- Each task's after-arm total has a ceiling at its recorded size plus 2% in
  `MCPTaskEfficiencyBenchmarkTests.taskByteCeilings`. After may never use more calls or bytes
  than before.
- Each toolset's canonical descriptor size has a ceiling at measured size plus 2% in
  `MCPMediaDiscoveryTests.discoveryByteCeilings`. No tool description may exceed 160 characters.

## Coverage limits

- `ifResultDigest` stability was verified on 4 of 11 listed tools (`agent_toolset_status`,
  `approvals_list`, `client_cleanup_status`, `session_summary`). The other 7 need arguments or
  services the test stack does not provide. The 2026-11-30 test review replaces silent skipping
  with an explicit supported/pending inventory and hard failures for the four supported routes.
  New pure digest and handle-boundary assertions passed in the November 30 focused run (206 passed,
  zero failed, one opt-in host skipped; see docs/releases/1.9.2.md). These do not
  expand the historical four-tool dispatch evidence. Unstable digests can cause extra data and
  follow-up work; authorization and invalidation remain separate correctness requirements.

- The result-handle baseline and candidate have different permission requirements as described
  above. A new release comparison must use a matched authorized profile or explicitly disclose
  that difference. These historical figures are not a final 1.9.2 acceptance receipt.

## Not measured

- Provider tokens, latency on a real model, and multi-turn agent behaviour.
- Answers that need body reads or approvals. Those workflows are covered by the earlier
  filtered-capture fixture in `Edge-Efficiency-Tranche-Acceptance.md`.
