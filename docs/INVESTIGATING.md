# Investigate a failed request in JoesProxy

Use the [first-run guide](GETTING-STARTED.md) to verify forwarding, or reopen a saved
`.jproxy` recording to investigate offline. No agent connection is required in the app.

## Find a failed request

1. Filter for HTTP 503. Select a request and note the method, visible host, path and start time.
2. Look for a matching request immediately before and after it. Compare status, timing and
   any local override. A later 200 can be a retry or a separate request. Check the client
   log or an explicit request identifier before calling it recovery.
3. If a body is unavailable, check the recording mode and capture limits. For tunneled
   HTTPS, JoesProxy cannot show the encrypted request path or response body.
4. Save the smallest useful recording. Review headers and identifiers even in metadata-only
   files. Keep originals local when a summary answers the question.

A useful handoff might say “Two of eight recorded requests to this path returned 503.
A later request returned 200. We have no client evidence showing whether it retried.”
Include the observation window, filters and any missing data.

## Check a stream

Find the HLS playlist request and compare successive responses for the same rendition.
Look at media sequence numbers, segment references and any end marker. Check whether the
player requested the next segment and what the proxy observed. A fixed playlist with
an end marker can be expected for on-demand media. A single snapshot cannot establish
that a live playlist stopped advancing.

Report network observations separately from playback. A segment 503 does not establish a
visible stall. A successful download cannot establish that a frame was displayed.

## Ask an agent

First [connect the CLI](GETTING-STARTED.md#optional-terminal-connection) or enroll an MCP
client. Start with metadata access. A copied prompt or a tool appearing in discovery
does not grant access. Try this prompt after connecting.

> Find the recorded 503 responses. Group them by endpoint and tell me which group is
> most affected by count. Give me the time window, one example and any coverage gaps.
> Use metadata only. Do not replay requests or change settings.

Use `sessions_search` for examples and `capture_calculate` for counts. The CLI equivalents
below assume the app is in Applications. Replace the example UTC times with a window
from your capture. The first command searches the retained capture. The second counts
**all statuses in the chosen window**, across endpoints.

```sh
cli=/Applications/JoesProxy.app/Contents/MacOS/joesproxyctl
"$cli" sessions search --status-code 503 --deduplicate-by endpoint --row-format table
"$cli" capture calculate --started-after 2026-12-12T18:00:00Z \
  --started-before 2026-12-12T18:05:00Z --dataset sessionMetadata \
  --operation groupCount --field-pointer /statusCode
```

Use matching host, path and time filters before computing a per-endpoint rate. Check
omitted groups and missing status values. A stale result handle requires a fresh search.
Stop when the evidence answers the question. For troubleshooting, see the
[CLI reference](../JoesProxy/Resources/Documentation/doc-reference-cli.md),
[MCP reference](../JoesProxy/Resources/Documentation/doc-reference-tools.md) and
[agent guide](../.agents/skills/joesproxy-mcp-diagnostics/references/efficient-reads.md).
