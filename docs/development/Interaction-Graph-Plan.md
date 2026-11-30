# JoesProxy Interaction Graph: Architecture and Delivery Backlog

Status: Approved planning scope; implementation not started. No graph functionality has been implemented or validated by this planning change. Publishing remains on hold.

## Summary

Build a local, evidence-backed interaction graph that connects identifiers across requests and services within one recording. Lead with **playback and advertising**, while keeping the correlation engine reusable for authentication, purchases and analytics.

The first release provides **Trace This ID**, a focused interaction graph, a timeline and inspectable evidence. Exact occurrences and explicit mappings are supported; timing-based hypotheses and cross-recording identity tracking are deferred.

Deliver this planning document in a separate planning PR. This work does not authorize product publication.

## Architecture and Boundaries

- Extend the existing lineage, authentication-chain and media-correlation foundations. Do not treat existing substring matches or numeric confidence scores as proof of identity or causation.
- Introduce shared graph types for identifier namespaces, typed observations, relationships, evidence references and coverage. Separate HTTP transaction IDs from application, playback and advertising session IDs.
- Extract observations from supported request/response headers, cookies, URL parameters and JSON scalar fields. Preserve value types and field locations; report unavailable, truncated, tunneled or unsupported content explicitly.
- Model exact matches as **shared identifier occurrences**, not causal links. Cross-service identity equivalence requires an explicit namespace mapping. Request order alone does not establish issuance, rotation or causation.
- Use an in-memory index over an immutable capture snapshot, outside the main UI thread. Bind results to capture revision; cancel or invalidate results when the recording changes.
- Keep credential comparisons internal using ephemeral keyed fingerprints and opaque labels. Never expose raw credentials or reusable credential digests in graph results, logs, exports or agent responses.
- Rebuild derived graphs on reopen without changing the recording format. Store user-authored namespace mappings in an explicit, versioned companion configuration containing no captured values or secrets.
- Add read-only graph interfaces to MCP and CLI using the same engine and existing disclosure controls. Queries select captured fields by evidence reference rather than requiring tokens in command arguments.

## Implementation Tasks

Each task becomes a separately reviewable change. All tasks below are **not started**. Owners identify engineering roles, not assigned people. Estimates are focused engineering days, excluding review and scheduling.

| ID | Task / Owner | Depends On | Estimate | Acceptance |
|---|---|---|---|---|
| IG-01 | Architecture, threat model and synthetic fixtures / Core + QA | None | 2-3 | Define relation semantics and expected graph for two concurrent playback sessions, ad breaks and deliberately colliding IDs. |
| IG-02 | Typed observation extraction / Core | IG-01 | 3-5 | Preserve numeric/string distinctions, duplicate fields and evidence locations; unsupported content produces coverage gaps rather than guessed values. |
| IG-03 | Secret-safe correlation index / Core + Security | IG-02 | 3-5 | Exact matching respects namespaces; tokens remain opaque; cancellation, revision invalidation and bounded queries work. |
| IG-04 | Playback/ad mappings / Media | IG-03 | 3-4 | Explicit mappings connect synthetic playback, content, ad-session and beacon identifiers without merging concurrent viewers. Existing media-derived links retain their provenance. |
| IG-05 | Trace This ID and evidence list / macOS UI | IG-03 | 3-4 | A selected field opens matching occurrences, coverage and source navigation. Sensitive fields use opaque labels. |
| IG-06 | Focused graph and timeline / macOS UI | IG-04, IG-05 | 4-6 | Selecting a node reveals its immediate relationships; every edge opens evidence. Keyboard navigation and an equivalent list remain available. |
| IG-07 | MCP, CLI and sanitized report export / Integration | IG-03, IG-04 | 3-4 | UI and API agree on the same snapshot; pagination, disclosure denial and output limits are tested. |
| IG-08 | Mapping configuration and reopen behavior / Core | IG-04 | 2-3 | Configuration round-trips without values or secrets; reopening reconstructs equivalent relationships and marks missing evidence unavailable. |
| IG-09 | Security, performance and Maximum-mini acceptance / QA + Security | IG-06, IG-07, IG-08 | 3-5 | Adversarial, large-recording and small-window tests pass; sanitized evidence and remaining limits are recorded. |

Estimated first-release effort: **26-39 engineering days**, not a calendar commitment. Core work is the critical path; UI and integration work can overlap after IG-03, with playback mapping dependent work following IG-04.

Each task handoff must record its commit, actual validation results, remaining limitations and next dependency-ready task. Do not mark a task complete based only on compilation or a mockup.

## Acceptance and Delivery Gates

- **Correctness:** Separate identical values in unrelated namespaces; distinguish `true` from `"true"`; preserve multiple possible matches rather than selecting an arbitrary winner. Lifecycle markers never become network interactions.
- **Media scenarios:** Cover concurrent playback, reused content IDs, seek/retry traffic, duplicated ad beacons, absent beacons and missing response bodies. Findings say "not observed in this capture/window," not "never happened."
- **Security:** Seed credentials and personal identifiers into headers, cookies, URLs and bodies. Verify graph exports, CLI/MCP results, logs and errors do not disclose forbidden values. Treat captured labels as untrusted data.
- **Responsiveness:** Test 10,000 synthetic transactions on Maximum-mini. Target initial indexing within five seconds and indexed tracing within 250 ms; report measured hardware and results. Bound the visible graph to 100 nodes with explicit expansion and truncation indicators.
- **UX:** Verify graph, timeline, evidence navigation and reachable Close at 1024x640. Do not rely on color alone to distinguish relationship types or incomplete coverage.
- **Compatibility:** Existing recordings and lineage commands continue working. New graph semantics are additive; legacy correlation behavior is not silently redefined.
- **Release gate:** Run focused tests, the repository's serial host wrapper, applicable policy tests and app build. Update Sillycon with tested SHA, counts, result locations and limitations. Publishing remains on hold.

Performance numbers above are acceptance targets, not measured results. This documentation-only PR requires content and diff checks, not an app build or a claim of graph test coverage.

## Later Milestones

- **Milestone 2:** Add authentication and purchase journey adapters using the same evidence model. Require account-switching, logout, token rotation and duplicate-conversion fixtures.
- **Milestone 3:** Compare equivalent journeys across recordings by structure and explicit role mappings, without persistent identity tracking.
- **Milestone 4:** Connect approved synthetic interventions to baseline/result graph comparisons. Preserve existing mutation approvals; graph analysis itself remains read-only.
- Defer timing-based hypotheses, automatic vendor attribution, persistent identity storage and broad SDK adapters until their accuracy and privacy contracts are separately specified.

## Planning Delivery

Use `codex/interaction-graph-plan` from fetched `main`. Keep this PR limited to `docs/development/Interaction-Graph-Plan.md`, preserving existing work and dependencies. Commit, push and open a separate planning PR, then send Sillycon its link.

The Sillycon handoff must explicitly state that no graph functionality has yet been implemented or validated and that publishing remains on hold. IG-01 is the first implementation task after planning review; the planning PR does not complete IG-01.
