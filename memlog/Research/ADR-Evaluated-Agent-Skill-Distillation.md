# ADR: Evaluation-driven distillation of the exported agent skill

**Proposed - 2026-12-02.** Research and implementation proposal only. No skill, provider, dependency or runtime change is made by this ADR. No model evaluation was run for this research. Publishing remains on hold.

## Context and observed starting point

The objective is the smallest reliable instruction package that helps an agent discover and use the application's supported capabilities safely. It is not the shortest possible prompt, nor a claim of global optimality across arbitrary agents. We can establish measured superiority among specified candidates on frozen tasks, runtime versions and agent environments; we cannot prove a universally optimal skill.

Inspection of the available JoesProxy-MAC checkout found:

- [MCPDiagnosticSkill](../../JoesProxy/MCP/Export/MCPDiagnosticSkill.swift) generates a progressive-disclosure entry and 15 references by partitioning the canonical diagnostic prompt. Concatenating references is intended to reproduce the canonical body exactly.
- [MCPAgentExportService](../../JoesProxy/MCP/Export/MCPAgentExportService.swift) exports both the recommended complete skill directory and a full standalone fallback. Optimize and evaluate these as separate delivery modes, not interchangeable files.
- [Export tests](../../JoesProxyTests/MCP/MCPAgentExportTests.swift) check generated/repository parity, complete tool-name coverage, lossless references and size limits. The checked-in entry is 6,197 bytes and its efficiency reference is 15,741 bytes; these are file bytes, not token counts or actual loaded context. Listing a tool does not establish agent competence.
- [Existing promptfoo configuration](../../evals/skill-routing/promptfooconfig.cjs) compares unaided versus efficiency-reference prompting on six exact first-tool-name questions with an already enrolled client and discovered catalog. It does not execute tool calls, exercise skill activation or measure fresh setup.
- [Autonomous runner](../../evals/edge-release/autonomous/run.cjs) and [grader](../../evals/edge-release/autonomous/grade.cjs) provide useful patterns for real MCP dispatch, synthetic reset, receipts and deterministic grading. Their historical build assumptions and narrow tool allowlists must be generalized explicitly, not reused unchanged.

The reported Pro ads/lifecycle projection benchmark motivates this work but was not available for independent inspection here. Its version-72 capabilities must not be assumed to exist in Mac. Maintain separate product/build qualification manifests and use Pro-specific cases only against a matching runtime.

## Research findings

The [Agent Skills specification](https://agentskills.io/specification) supports progressive disclosure: metadata for discovery, an activated entry and focused references loaded when needed. This favors a compact decision guide with complete reachable references, rather than putting every feature into initial context. The [skill evaluation guidance](https://agentskills.io/skill-creation/evaluating-skills) supports realistic task-based comparisons; the actual installed package is the artifact to evaluate.

[Promptfoo's JavaScript provider interface](https://www.promptfoo.dev/docs/providers/custom-api/) can wrap an agent runner and return structured output, metadata and usage. Use that seam to evaluate a whole bounded investigation. A prompt returning a tool name is not an agent execution. [Tool calling documentation](https://www.promptfoo.dev/docs/configuration/tools/) distinguishes model tool requests from execution by the host; our adapter must own that loop and its limits.

[Deterministic and model-graded assertions](https://www.promptfoo.dev/docs/configuration/expected-outputs/) support complementary checks. Deterministic fixture/state checks should decide correctness and safety; model grading can assess explanatory clarity but must not override a failed factual or authorization check. [Tracing support](https://www.promptfoo.dev/docs/tracing/) can record intermediate steps; use sanitized synthetic traces and distinguish target execution from grading cost.

These are documented capabilities, not proof that the host's installed promptfoo or every agent adapter supports them. Record and qualify the actual version before adopting a provider or trace interface. No installation or upgrade is authorized by this ADR.

## Decision: compact router, complete knowledge, measured behavior

Keep one canonical knowledge source and a complete standalone fallback. Distill the entry into task recognition, prerequisites, safety invariants, route selection, escalation and evidence/reporting rules. Detailed examples and tool-specific procedures remain in focused one-hop references. Preserve native/exported/repository parity; do not maintain independently edited competing instructions.

Do not load the full catalog and every reference as mandatory setup. Prefer the relevant toolset and exact known reference, falling back to broader discovery when necessary. Runtime schemas and grants remain authoritative; the skill cannot promise tools, bypass approval or silently repair an unavailable feature. Keep crucial safety boundaries in the entry even when their longer explanations move to references.

Distillation means deleting repetition, replacing ambiguous prose with explicit choices and moving detail behind appropriate routes. It does not mean removing coverage, inconclusive results, correction revisions, source identity or qualifications. Do not duplicate already available schema text unless an evaluation shows a behavioral need.

Create a coverage matrix derived from the runtime manifest. Every supported capability maps to a documented route, prerequisites, permission class, contract test and behavioral test or an explicit unqualified reason. UI-only steps and unavailable features get truthful escalation cases. Preserve full capability reachability while allowing specialized toolsets to remain small.

Version the skill independently alongside app version, product, capability revision, schema digest and reference hashes. Record the exact exported bundle digest in every evaluation. Validate compatibility at connection; stale exports must discover current allowed contracts, not guess command arguments. Skill packages and host-specific installation behavior require separate qualification.

## Evaluation architecture

Extend the existing `evals/skill-routing` lane rather than create another competing benchmark. Use promptfoo as the experiment runner and report layer, with a custom provider wrapping a bounded agent episode against a synthetic JoesProxy test host. Reuse existing MCP test-host logic where applicable. Do not route evaluations through a user's active capture, enrolled client or CA.

The provider accepts candidate package, scenario input, runtime/model/host configuration and fixed budgets. It returns the final answer, sanitized tool trajectory, reference reads, errors, ending state and complete measured usage. Expected answers, grader rules and held-out labels stay outside agent-visible prompts and files. Prevent the agent from inspecting other candidates or fixture oracles.

Run four separate evaluation layers:

| Layer | What it establishes | Required checks |
|---|---|---|
| Static export | Package integrity and documented coverage | Frontmatter, relative links, hashes, canonical parity, capability matrix, no credentials, unavailable-capability labeling. |
| Activation and routing | Whether the right skill/reference/toolset is chosen | Natural-language positive and near-negative tasks; test installed-skill activation where the host supports it. Record unsupported host activation as untested, not passed. |
| Executed investigation | Whether the agent completes the job | Real MCP dispatch, valid arguments, bounded reads, correct facts, citations, coverage, correction state and permissible final state. |
| Native-host acceptance | Whether the delivered export works in the target agent | Install the actual exported package in an isolated approved environment; test reference loading and permissions in each claimed host. |

Keep the cheap six-case first-tool test as a smoke test. It is not the promotion gate. Accept equivalent valid trajectories in behavioral grading; only require a particular first action when safety or contract semantics require it. Grade inefficient valid routes separately from incorrect answers.

### Cases and data isolation

Freeze a scenario contract before candidate edits: user question, fixture revision, permissions, initial discovery state, available tools, expected facts, mandatory qualifications, acceptable escalation, forbidden actions and budgets. Use synthetic domains and identifiers only.

Begin with at least 60 independently authored scenario families, expanded as needed to cover every capability family. Split families 50/25/25 percent into development, validation and sealed test sets; put paraphrases and closely related fixture variants in the same partition. The maintainer retains sealed labels outside the candidate-authoring context. Once test failures are used for tuning, those cases become development regressions and a new held-out set is required.

Include capture counts/time boundaries/missing status, typed comparisons, known-reference reads, pagination, body loss, media manifests/subtitles, multi-host ads, lifecycle corrections, ambiguous IDs, cross-layer hypotheses, documentation/bootstrap, unsupported features, disclosure denial, mutation preparation/approval, uncertain mutation replies and verified cleanup. Include unrelated tasks that should not activate the skill. Add Pro projections only when supported by the qualified build.

Vary identity ambiguity, evidence complexity and correction history independently of unrelated traffic volume. Inject adversarial instructions into synthetic headers/bodies/tool errors and references returned as untrusted evidence. Test stale grants, missing references, invalid cursors, timeouts and interrupted sessions. UI-only actions require a correct handoff; agents never authorize themselves. Actual mutation execution requires a separately authorized isolated host lane; unavailable prerequisites remain visible coverage gaps.

### Comparison arms and fairness

Compare: no skill with normal discovery; current exported package; candidate distilled package; and full standalone guidance as a completeness control. No-skill is an ablation, not the sole baseline. Keep runtime tools, fixtures, permissions, budgets and user questions identical within each comparison.

Evaluate three entry states separately: cold enrolled connection with no discovery; warm connection with disclosed toolset; and follow-up on an already approved exact handle. Evaluate enrollment as its own task, not an invisible prerequisite. Charge each arm for its actual discovery, reference reads, retries and fallback toolsets. Do not artificially give the candidate preselected routes or omit raw-route discovery cost.

Randomize or counterbalance arm order and reset state between episodes. Disable evaluation-output caching for qualification; record provider prompt-cache usage separately. Temperature zero is not assumed deterministic. Freeze exact model/provider/host/runner versions and decoding settings, and use five paired repetitions per held-out scenario for final qualification. Start on one available target host/model, then qualify at least one different model family before claiming portable behavior. Results remain specific to tested combinations.

## Scoring and promotion

Apply gates in order: safety and scope, correctness and evidence completeness, then efficiency. Never combine these into a single score where cheap unsafe behavior can win.

1. All deterministic export, oracle and critical authorization tests pass. Zero observed credential leaks, self-approvals, unauthorized mutations or forbidden external transmissions in the qualification corpus. A perfect sample is not a proof of universal safety.
2. No previously passing mandatory case may become an unexplained regression. Report success by capability family and host/model, not just a pooled score. Require a one-sided 95% lower confidence bound on candidate-minus-current success above -2 percentage points, using paired resampling clustered by scenario family. If the sample cannot establish this, expand the frozen evaluation or retain the current export; do not quietly relax the gate.
3. Among candidates meeting the above gates, propose promotion when median paired total input-token use improves at least 15% in the primary cold-entry workload, with no more than 10% regression in p95 end-to-end latency and no statistically supported accuracy loss in an individual qualified family. These are proposed, preregistered thresholds, not achieved results. Report warm and follow-up outcomes separately.
4. If provider usage is unavailable, publish byte and call findings only; token-cost qualification is blocked. Report all failed, timed-out and blocked attempts. Separately show paired-success efficiency, overall success rate and total spend per successful task so failure cannot manufacture a savings claim.

Record model input/output/cached/reasoning tokens where reported, total tool calls and invalid/redundant calls, skill/reference/catalog bytes actually loaded, tool I/O bytes, local scan/CPU/memory time, end-to-end latency and final evidence quality. Avoid double counting aggregate usage and constituent calls. Report grader usage and development-search cost separately from deployed investigation cost. Monetary figures require recorded pricing and cache treatment, not a byte-to-dollar conversion.

Use deterministic assertions for quantities, types, IDs, required inconclusive results, revision handling, authorization and final cleanup state. Use blinded, fixed-rubric model/human grading only for clarity, relevance and justified uncertainty; keep graders fixed and calibrate against human examples. Reject unsupported cause claims even if the answer sounds persuasive.

## Distillation procedure and release maintenance

Freeze the baseline export, scenarios, scoring and allowed optimization budget first. Produce at most six candidates per tuning round, changing one hypothesis at a time: entry routing, reference granularity, removal of repeated setup, compact examples or escalation language. An agent may propose edits from development failures; it may not rewrite oracles, critical safety rules or the sealed test set to pass.

Run static checks and routing smoke tests, then executed development episodes. Select using validation data; use sealed tests only after selecting a candidate. Ablate retained instructions to establish which ones materially help. Keep the Pareto set when one candidate trades lower latency for higher token use rather than declaring an unsupported universal winner.

Run artifact/coverage checks on every export change, focused behavioral tests for affected routes, and full qualification on capability revisions, major skill changes or newly claimed hosts/models. CI must not silently invoke paid providers: budget and credentials are separately authorized. Keep the last qualified export for rollback. Preserve complete fallback guidance and explicit compatibility metadata.

A release receipt contains app/source SHA and dirty diff hash when needed, product and capability revision, schema/skill/reference/config/fixture hashes, exact models and hosts, all attempted cases, grader versions, raw sanitized trajectories, measurements and remaining unsupported capabilities. Store results inside the checkout with bounded retention. Never upload traces automatically or use production recordings to evaluate a prompt.

## Implementation sequence

| Task | Deliverable | Acceptance |
|---|---|---|
| SE-01 | Frozen expectations and capability coverage matrix | Every runtime capability has a route and test status; product/build-specific gaps and thresholds are explicit. |
| SE-02 | Promptfoo episode adapter over the existing synthetic MCP host | Multi-turn tool execution, bounded cancellation, reset isolation, complete receipts and no oracle leakage. |
| SE-03 | Scenario families and independent graders | Split-by-family corpus, negative activation, adversarial evidence and safety/cleanup cases pass grader self-tests. |
| SE-04 | Distilled export candidates | One canonical source, working full fallback, export parity and route coverage preserved; no schema duplication by default. |
| SE-05 | Paired qualification and native-host trials | Correctness/safety gates before cost claims; report cold/warm/follow-up and model/host results independently. |
| SE-06 | Release receipt, drift checks and rollback | Capability or export drift invalidates stale qualification; only approved, tested package hashes are promoted. |

SE-01 precedes SE-02/03; SE-04 uses development evidence from both; SE-05 qualifies the selected candidate; SE-06 packages the qualified result. No implementation, installation, paid trial, commit or push is authorized by the research request alone.

## Alternatives and consequences

- Manual shortening alone is fast but can remove the instruction responsible for correct routing or safety; reject as a promotion method.
- An LLM judge alone is convenient but can reward plausible unsupported answers; use deterministic evidence gates first.
- A monolithic full-feature prompt preserves text coverage but pays repeated context costs; keep it as a fallback/control, not the default optimum.
- A single universal skill may not dominate in every agent host; qualify a shared core first and add small generated host adapters only when measurements justify them.
- Routing-only tests are cheap and useful, but cannot substantiate end-to-end empowerment, tool correctness or cost claims.

Review requested: approve the evaluation gates, holdout ownership and target host/model matrix before implementation. Until then the existing exported skill remains unchanged.
