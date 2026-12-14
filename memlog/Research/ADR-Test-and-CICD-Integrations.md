# ADR: JoesProxy as a test and CI/CD evidence service

**Proposed - 2026-12-12.** Documentation and architecture only. No workflows, integrations, dependencies, device settings or runtime policies have changed. No CI compatibility trial was run. Publishing remains on hold.

## Context

JoesProxy can complement existing test frameworks with network/media evidence, controlled faults and reproducible diagnostics. It should not replace application assertions, the test runner or the CI orchestrator. A downloaded segment is not proof of playback, a telemetry beacon is not proof of vendor ingestion, and a successful tool call is not proof of a passing test.

Primary use cases are API contract regression, observed analytics/ad-event checks, HLS/subtitle delivery validation, error/retry recovery, before/after recording comparison and bounded failure investigation. Native player/UI tests supply rendering and playback evidence that a proxy cannot independently establish. Agent-led diagnosis is optional enrichment, not the authority for deterministic release gates.

## Existing foundations and gaps

- [CLI application](../../JoesProxyCLI/CLIApplication.swift) exposes structured output, doctor, app/MCP/proxy lifecycle, scenario preview/validate/observe/assert/report/cleanup, media inspection and operation cancellation. Availability still depends on the running build, grants and approval state.
- The CLI already supports content-free efficiency receipts. Receipt-export failure intentionally preserves the original operation exit status; a CI adapter must separately require its mandatory report artifacts rather than interpreting that exit status as evidence completeness.
- [Public build workflow](../../.github/workflows/public-preview-build.yml) demonstrates pinned action revisions, a named Xcode runner, locked-package build helpers and bounded retained evidence. That is source-build automation, not proof of a turnkey customer CI integration or a true headless proxy runtime.
- [Serial host wrapper](../utility_scripts/host_ui_test.sh) requires explicit host-control permission and checks desktop readiness. It must remain the path for this repository's authorized UI acceptance; a CI integration cannot remove that boundary.
- [Autonomous evaluation runner](../../evals/edge-release/autonomous/run.cjs) demonstrates synthetic fixtures and MCP dispatch. Generalizing its historical build assumptions and tool allowlists is new work.
- The reported Pro projections and failure graph are not assumed to be present in this Mac checkout. Discover product/build capabilities and qualify each integration separately.

## Decision

Provide a CI-neutral orchestration/report adapter around the existing CLI/MCP contracts. Test frameworks drive the application; JoesProxy observes or applies explicitly authorized experiments; the adapter evaluates deterministic assertions and writes portable reports. Do not build a CI vendor plugin or a new proxy engine first.

Keep these layers separate: test intent and application assertions; proxy experiment lifecycle; evidence calculation; report/gate policy; CI-specific artifact upload. The same test specification should run locally and in an authorized lab without changing its expected results.

### Execution lanes

| Lane | Purpose | Required environment |
|---|---|---|
| Artifact analysis | Validate supplied synthetic/sanitized recordings or reports without touching a device/network. | A qualified analyzer; until an offline capture-analysis contract exists, do not advertise arbitrary saved-capture analysis as headless or Linux-compatible. |
| Live synthetic traffic | Exercise HTTP routing, contracts and controlled-origin behavior. | Qualified macOS runtime, isolated test state, enrolled client and allowed destinations. HTTP-only can be the first slice. |
| HTTPS/browser/simulator | Verify inspection and test flows using supported trust/proxy configuration. | Prepared and qualified Mac environment; explicit trust bootstrap and per-runtime proxy setup. |
| Physical-device/media/UI | Test real playback, device routing and rendered behavior. | Approved serial Mac/device lab with paired/managed devices and required local permissions. |

No currently inspected interface proves a daemon-only/headless app lifecycle. Make startup behavior, signing/Keychain access, desktop requirements and reconnect behavior a qualification task. Unsupported unattended prerequisites fail promptly as blocked rather than hanging for a dialog. A Windows/Linux pipeline may consume portable results or invoke an authorized Mac job, but the proxy itself is not promised on those hosts.

### Integration priorities

| System | Proposed integration | Initial qualification |
|---|---|---|
| GitHub Actions | Thin job wrapper, JSON/JUnit artifacts and bounded step summary. | First CI target on a trusted, explicitly provisioned Mac lane. No marketplace action initially. |
| XCTest / Swift Testing / existing TVTestRig | Before/after hooks and an explicit correlation context around the existing test journey. | First native test target; retain xcresult as application-test evidence. |
| Playwright | Test-scoped browser proxy configuration and correlation with proxy evidence. | Second test adapter; trust and actual routing must be verified per browser. |
| GitLab CI / Jenkins / Buildkite | Invoke the same adapter and map reports to the vendor's supported artifact/test reporting. | Follow after portable reports pass, without separate diagnostic logic. |
| Appium / physical-device farms | Device preparation plus test-case correlation and exported evidence. | Later, conditional on proxy/trust control and network access on the chosen farm. |
| Xcode Cloud and other managed Mac CI | Capability/prerequisite probe before proposing live capture. | Unqualified until runtime startup, trust and network restrictions are tested; no assumed support. |
| promptfoo / agent runners | Investigate a bounded failure handle and evaluate explanations. | Separate scored diagnostic lane, never a replacement for deterministic pass/fail. |

[Playwright documents browser/context proxy configuration](https://playwright.dev/docs/network); this makes a browser adapter plausible, not automatically validated. [GitLab accepts JUnit XML reports](https://docs.gitlab.com/ci/testing/unit_test_reports/), which motivates a portable report format rather than bespoke dashboards.

## Run contract and state machine

Propose a versioned run specification with run/test/attempt IDs, product and capability constraints, synthetic fixture identity, allowed targets, expected observations, scope/time limits, required evidence, output directory and cleanup obligations. Specifications describe data and assertions, not embedded arbitrary shell code. Framework setup scripts remain reviewed framework code.

Use the lifecycle: preflight -> acquire lane -> prepare -> await authorized readiness -> execute external test -> bounded observation/drain -> assert -> report -> cleanup -> finalize. Every stage has a timeout and a classified result. Finalization records both primary test outcome and cleanup/report failures; cleanup always runs when feasible, including on cancellation and failed assertions.

Preflight verifies exact app/CLI/capability identity, client grants, required tools, listener reachability, fixture digest, output capacity and any required trust. Reuse doctor rather than duplicate readiness rules. Reject incompatible specs with an actionable version report. Never install dependencies, rotate a CA, broaden grants or change system proxy settings as an implicit repair.

Default to one owned run per app instance/device lane. Acquire the repository's established serial host lane where applicable. Use per-run ports, output directories, markers and synthetic URL/request tags; filter by that context, not aggregate background counts. For traffic that cannot carry test tags, use explicit fixture/session mappings and time scope, reporting attribution limits. Do not inject headers into signed/third-party requests without a reviewed compatibility choice.

Use a finite observation window and defined drain policy for delayed requests/corrections. Evaluate against a coherent capture revision and retain that revision in reports. A missing body, incomplete capture, late correction outside the window or unknown attribution cannot become a passing zero. Retry only an explicitly safe stage; preserve every attempt and never retry an uncertain mutation before inspecting owned state.

The initial adapter reuses existing commands; any convenience command such as a future `ci run` is proposed, not existing syntax. Freeze its schema, exit behavior and help only after contract tests establish mappings to real CLI/MCP responses.

### Outcomes and report formats

Keep assertion failure, prerequisite blocked, infrastructure error, inconclusive coverage, cancellation and cleanup failure distinct from pass. A required check passes only with complete required evidence. Optional, preregistered exclusions may be skipped but must not reduce coverage silently.

Produce versioned JSON as the authoritative receipt, JUnit XML for test dashboards and a short sanitized Markdown summary. Include source/test revision, toolchain/app/capability identity, fixture/run IDs, time/revision scope, expected/observed facts, evidence references, completeness, durations, attempts and cleanup state. Keep raw traffic and credentials out by default.

Map assertion violations to JUnit failures and required infrastructure/blocked/inconclusive outcomes to errors, with reason properties. Only intentionally optional checks are skips. If a CI consumer cannot represent a state exactly, retain it in JSON and choose a non-success gate for required checks. The adapter exits zero only when all required assertions, report writes and cleanup requirements succeed; preserve original command exit codes as fields rather than redefining existing CLI exit contracts.

Cleanup failure must fail the run even when assertions passed. If artifact upload is required by a pipeline, upload failure must also fail that job independently of the adapter. Never rely on report ingestion alone to change a CI job's exit status. Avoid XML/Markdown injection and unsafe paths from captured values. Artifact paths must stay within the run directory.

## Authorization, isolation and cleanup

Untrusted pull requests must not execute on a persistent Mac with pairing material, signing keys, CA private keys, MDM access, enrolled clients or production network access. [GitHub's security guidance](https://docs.github.com/en/actions/reference/security/secure-use) warns that self-hosted runners can be persistently compromised by untrusted code. This is a proposed integration trust boundary, not a claim that the inspected workflow's deployment has been audited.

Separate untrusted source checks on appropriately isolated disposable infrastructure from trusted approved lab execution. Approval must bind to the exact revision and selected fixture; a moving branch name is insufficient. Do not check out untrusted changes in a privileged follow-up job or interpolate PR/captured text into commands. Pin CI dependencies and restrict artifact/log access and retention.

Provision isolated automation state and least-privilege clients deliberately. Do not expose the local MCP listener directly to the internet. Use an approved job runner or separately reviewed authenticated transport for remote orchestration. Secrets are not command arguments or report fields. Synthetic fixtures and narrow target allowlists are the default.

CI cannot approve its own pending live mutations. First delivery is read-only/assertion-led plus already authorized test preparation. If scoped unattended experiments are supported by the runtime's existing policy, qualify their exact bounds; if not, mark those tests blocked or assisted. A new unattended authorization mechanism requires a separate security decision, not an "approve all" setting in a workflow.

Record owned effects, start state and cleanup receipts. On normal completion, disable/remove only owned effects and stop only services started by the run. Preserve preexisting captures, settings and client enrollment. Cleanup after job termination also needs an external recovery check: on the next preflight, detect stale owned effects and refuse reuse until authorized recovery succeeds. An `always` step or process exit hook cannot guarantee cleanup after power loss or forced termination.

Trust/bootstrap policy follows the [device onboarding ADR](ADR-Apple-Device-Onboarding-MDM-DeviceHub.md). Ordinary tests do not reset shared CAs or enroll devices. Keep a direct recovery path if the proxy is unavailable. Bound recordings, artifacts and retention; never perform broad cache or filesystem cleanup as part of a test adapter.

## Troubleshooting and release gates

On failure, retain a small incident packet: failed assertion, exact scope, relevant evidence references, coverage, applied experiment revision and reproducible fixture steps. Use narrow projections where the qualified build supports them; use graph expansion only for cross-layer questions. Preserve contradictions and label agent output as hypotheses rather than verified causes.

An agent may draft a bug report from sanitized evidence. External vendor queries, ticket creation, PR comments and production actions require separate authorization. Deterministic tests decide gates; an agent cannot override a failure or baseline mismatch with a convincing explanation.

Baseline changes are reviewed artifacts with fixture/app/configuration provenance, not automatically accepted new outputs. Include volatile-field normalization explicitly and test that it does not suppress meaningful typed changes. Keep performance gates separate from correctness and use repeated measurements on qualified hardware. CD integration initially consumes the result as a release gate; it never deploys or publishes on its own.

## Validation and implementation sequence

| Stage | Deliverable | Acceptance |
|---|---|---|
| CI-01 | Runtime feasibility and run-spec/report contracts | Document supported lane startup, prompts, capability negotiation and every outcome. No blanket headless claim. |
| CI-02 | Portable adapter using current CLI/MCP | Controlled HTTP fixture succeeds locally; altered status/body fails; missing evidence and report-write failure cannot pass. |
| CI-03 | Isolation, ownership and recovery | Concurrent runs, port collisions, timeout, cancellation, stale effects and partial cleanup preserve unrelated state. |
| CI-04 | Native-test and GitHub Actions examples | Local and CI runs agree on synthetic results; JSON/JUnit parse, artifact failure gates and trusted-runner boundaries are verified. |
| CI-05 | HTTPS/browser/media qualification | Normal trust, actual routed traffic, browser bypass, pinned-app limitations and player-versus-delivery evidence are exercised on qualified targets. |
| CI-06 | Additional CI adapters and agent handoff | Reuse unchanged reports/contracts; test each advertised consumer and measure bounded diagnosis without weakening gates. |

Include malformed specs, unavailable capabilities, denied approvals, nonzero external test exits, delayed responses, late corrections, dropped bodies, baseline drift, disk exhaustion and hostile capture strings. Confirm state reset between attempts and measure proxy overhead on timing-sensitive tests. Keep all failed attempts and qualified skips in receipts.

Run focused contract tests first, then applicable policy/build checks at implementation convergence; UI/device validation uses approved serial host control. This documentation-only change needs content/link checks, not a build. No provider account, paid runner, CI trigger, dependency update or commit is authorized by this ADR request.

## Alternatives and proposed rollout

Native CI plugins first would duplicate lifecycle/report logic and slow portability; defer them until the neutral adapter is proven. GUI scripting as the core integration would be fragile and require desktop access; reserve it for explicitly authorized UI tests. A new cross-platform headless proxy would be a separate product/runtime project, not implied by CLI availability. Always-on agents would add nondeterminism and cost to ordinary tests; keep deterministic execution primary.

Recommended first proof: a trusted Mac job runs a synthetic HTTP test through JoesProxy, checks exact scoped results, emits JSON/JUnit, verifies cleanup and intentionally fails on one seeded regression. Follow with XCTest integration and HTTPS qualification before physical-device farms or additional CI vendors. Publishing remains on hold.

## First-slice contract refinement - 2026-12-13

This section specifies the next implementation slice; it is not a completed runtime feasibility test or approval of the ADR. No CI workflow should be enabled until local adapter acceptance passes.

### Confirmed contract details

- [CLI exit codes](../../JoesProxyCLI/CLIModels.swift) distinguish success (0), unavailable server (10), authentication failure (11), approval required (20), policy denial (21), timeout (22), partial result (23), stale session (24), rate limit (25), stale proposal (26) and internal failure (70). Preserve those raw codes in per-operation diagnostics. Doctor explicitly returns 23 when its result is not ready.
- [Runtime readiness](../../JoesProxy/MCP/Contracts/MCPRuntimeReadiness.swift) includes unattended-control readiness, policy revision, compatibility, cleanup status and `systemProxyManagementEnabled`. The initial isolated traffic lane must refuse to start the proxy with system-proxy management enabled; report the setting for a human to resolve, not silently change it.
- [Scenario phases](../../JoesProxy/MCP/Scenarios/MCPScenarioDTOs.swift) distinguish armed, running, observing, evaluating, cleaningUp, completed, failed, inconclusive, cleanupRequired and canceled. Armed is not active; cleanupRequired is not a successful terminal result.
- [Scenario evaluation reports](../../JoesProxy/MCP/Scenarios/MCPScenarioObservationDTOs.swift) include per-assertion passed/failed/inconclusive, evidence sources, warnings and optional cleanup results. Their shape does not by itself prove complete evidence or atomic capture scope; adapter qualification must establish those guarantees or return inconclusive.

### Bound the first executable proof

Use an already provisioned, isolated Mac test instance and enrolled read-only client. Require the intended listener to be running, system-proxy management disabled and no conflicting effects. The adapter does not launch/quit the user's app, clear recordings, start/stop shared proxy state, install certificates or create scenario mutations. This deliberately proves evidence-to-CI gating before runtime lifecycle automation.

The external synthetic harness owns one disposable loopback HTTP origin. It emits deterministic 200, 404, 502 and empty 204 responses plus a JSON echo response for POST with status 201. Each run uses a unique path prefix and synthetic request ID. Curl uses an explicit proxy, disables proxy bypass for the proxied arm and makes each request once with finite timeouts and no retries. Preserve error response bodies. A direct control request bypasses the proxy and is excluded from expected captured membership.

The origin, curl result and scoped capture must agree on method, path, status, request ID and expected body/digest. Validate both positive and negative assertions: exactly five expected proxied requests, no direct-control capture, no unrelated rows included. Require authorized fields and retained bodies before claiming body agreement. Do not infer device playback, HTTPS trust or general application coverage from this HTTP proof.

Use a reviewed harness entry point, not arbitrary command strings supplied in a test JSON. The harness records its PIDs/ports and emits a manifest of expected traffic. On failure or cancellation it stops only its origin. Assert no changes to preexisting runtime settings or active effects; capture append is expected, but no capture deletion/replacement is allowed.

### Proposed adapter I/O

| Input | Required behavior |
|---|---|
| Specification version | Accept only version 1 initially; unknown versions fail validation before execution. |
| Run identity | Unique run ID, test ID and attempt number; separate every retry's receipts. |
| Runtime constraint | Expected product/build and capability/schema digest; mismatch blocks instead of silently selecting another app. |
| Scope | Exact origin, generated run prefix, observation boundaries and fixture digest. No catch-all host or full-capture export. |
| Assertions | Declarative expected request membership/status/body digests with explicit required fields; no executable predicates in user data. |
| Budgets | First proof: 10 seconds per curl request, 15-second bounded observation drain and 120-second whole-run deadline including a reserved 15-second cleanup allowance. Record actual values in every receipt. |
| Output | A new run-owned directory under the checkout; reject existing report paths, traversal and symlink escape. No secrets in filenames. |

These are proposed adapter fields, not an existing CLI command or a modification to the scenario schema. Implementation must map the field-access and scope requirements to discovered current read contracts. If exact required membership or body evidence cannot be established with those contracts, record a contract gap rather than broadening reads or weakening assertions.

Write `result.json`, `junit.xml` and `summary.md` as finalized artifacts. JSON carries separate `testOutcome`, `evidenceOutcome`, `cleanupOutcome` and `overallOutcome`, along with runtime identity, scope/revision, artifact digests and operation errors. Use explicit incomplete states if finalization is interrupted. Verify all required artifacts can be read back before claiming success; if report writing fails, emit a bounded stderr reason and fail the process without masking the primary failure.

For the initial adapter, use process exit 0 for verified pass, 1 for assertion failure, 2 for invalid input, 3 for missing/denied prerequisites, 4 for required inconclusive evidence, 5 for execution/report/cleanup error and 130 for cancellation. These codes belong to the new wrapper, not joesproxyctl. Preserve all outcomes when several occur; cancellation takes exit precedence, then execution/report/cleanup error, invalid input, blocked prerequisites, assertion failure, inconclusive and pass. Every nonpass required result remains a nonzero CI gate.

JUnit includes independent required cases for traffic assertions, evidence completeness and cleanup, so a passed application assertion cannot hide failed cleanup. JSON remains the full diagnostic source when a consumer has fewer outcome categories. Test-case names and XML content must be escaped and not contain captured secrets.

### First-slice work packets

| Packet | Deliverable | Done when |
|---|---|---|
| A: pure contract/report tests | Versioned adapter input, outcome evaluator and JSON/JUnit/Markdown serializer with synthetic DTOs. | All outcome combinations map correctly; malformed input, XML injection, missing fields and report failures cannot produce success. No app or network needed. |
| B: bounded read integration | CLI subprocess adapter with timeouts, bounded output, runtime checks, scope/revision handling and cancellation. | Fake responses cover all exit codes, auth denial, stale evidence, pagination limits and invalid JSON; tests verify no hidden mutation calls. |
| C: controlled HTTP proof | Owned origin/harness and three-way curl/origin/capture reconciliation. | A prepared authorized Mac passes the baseline; a deliberately incorrect expected status fails; missing body and direct-request contamination are detected. |
| D: trusted CI example | Manual, trusted-revision job invoking the already validated adapter and uploading bounded reports. | Artifact loss fails the job, failures retain sanitized evidence, cleanup is verified and untrusted source cannot access the lab. |

Implement A before B, then qualify C before enabling D. Live C remains conditional on explicit access to a prepared test instance, required disclosure and permission for synthetic traffic. Runtime startup/stop, HTTPS trust, native UI and device orchestration remain subsequent slices. A code-level contract test is not a substitute for live qualification.

### Required negative tests

Cover startup prerequisites absent; system proxy enabled; unexpected app/build; unauthorized body fields; identical IDs outside the run prefix; zero observed traffic; extra matching traffic; missing/late response; stale capture revision; truncated pagination; unknown JSON fields/version; test subprocess timeout; cancellation during observation; origin cleanup failure; disk/report write failure; and seeded assertion regression. Verify equivalent outcomes locally and in CI before advertising an integration as supported.
