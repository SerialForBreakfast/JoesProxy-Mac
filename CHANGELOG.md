# Changelog

JoesProxy development began on November 5, 2024, by Joseph McCraw. The 1.9.0 source preview follows two years of development.

## [Unreleased]

## 1.9.4 — build 31

[Release notes and installer checksum](docs/releases/1.9.4.md) · [Acceptance record](docs/VALIDATION.md) · [Investigating a failure](docs/INVESTIGATING.md)

- Open directly on Certificate at first launch. Resume an interrupted step and return to the workspace without marking setup complete.
- Choose HTTP only or check certificate validity, signing-key access, installation and trust separately.
- Edit the listening port with a restart warning and recovery if the new port fails. Verify forwarding and HTTPS inspection with fresh requests.
- Keep the device checklists from 1.9.3. Use a temporary test link to match target traffic, or skip Devices and Agent/CLI from the footer.
- Review setup outcomes on Ready. Copy optional instructions for an agent without sharing credentials.
- Include the 1.9.2 and 1.9.3 changes below. Stale result handles now reject missing sessions. Refresh the complete diagnostic skill after upgrading for current setup, discovery, CLI and compact-read guidance.

## 1.9.3 — build 30, unreleased

Prepared for testing; not published. See the [1.9.3 notes](docs/releases/1.9.3.md). No 1.9.2 installer was released, so 1.9.3 follows 1.9.1 (28) and includes the committed 1.9.2 source changes below. The stale result-handle correction is still being validated and is not in build 30.

- iPhone and iPad, Apple TV, Mac and Simulator setup are each one checklist on a fixed-size sheet, with a progress header, one open step at a time and Troubleshooting at the end. The separate status sidebar is gone.
- Steps that happen on the device are confirmed by you and saved. They show **Done — you confirmed**, which is not a JoesProxy check, and **Check again** after the certificate, this Mac's address or the proxy port changes. Saved confirmations hold digests, not addresses or fingerprints.
- iPhone and iPad proxy setup shows the Server and Port first, in large type with Copy buttons. The Setup URL remains the alternative.
- Example pictures from a real iPhone setup, including a mistyped Server address next to the correct entry, open full size.
- The iOS profile QR code encodes a plain web link again, so the Camera opens it in Safari.
- The agent setup prompt, setup readiness hints and setup help topics describe the new checklists.

## 1.9.2 — unreleased

Source changes under validation; no accepted installer yet. See the [acceptance checklist](docs/releases/1.9.2.md).

- Relay upgraded connections through inspected HTTPS, with backpressure, revocation and handshake-delivery evidence. Final installer acceptance remains pending.
- Improve HLS fixture authoring and manifest diagnostics; parse media sequence, playlist type and end-list tags.
- Match search/export filters against disclosed values and provide bounded, privacy-preserving rate-limit retry guidance.
- Add bounded tool discovery, compact session rows, conditional reads and scoped result handles for agent investigations.
- Reject stale result handles after retained sessions are removed, rather than silently reporting calculations over the surviving subset. The 1.9.4 Policy suite covers revocation, policy changes and retention.
- Calculate time buckets and exact percentiles locally; inspect repeated data in captured LLM conversations with body-read approval and explicit coverage limits.
- Clarify when setup opens macOS approval dialogs and repair prototype-target compilation.

## 1.9.1 — build 28 release

- Known issue in the released 1.9.1 installer: upgraded connections can stop after connecting while JoesProxy inspects that host's HTTPS. To work around it, click **HTTPS** in the toolbar, add the affected host under **Custom Bypass Domains**, and start the connection again. Relay changes are in the unreleased 1.9.2 source; this workaround remains relevant to installed 1.9.1.

- Setup & Repair brings Certificate, Proxy, Verify Capture, Devices and MCP/CLI into one flow. The toolbar and the JoesProxy, Certificate and Help menus open it. The toolbar wraps at larger text sizes. SDK controls are hidden from setup, Proxy settings and the Apple TV guide.
- Streaming waterfalls use captured playlist references to associate segments with their bitrate ladder, including across CDN hosts. When references are missing, a unique matching directory can supply the ladder. Ambiguous captures omit the inferred ladder. Capture-wide candidate filtering uses request paths and response headers. A replaced capture produces the same `source_changed` result as filtered calculations.
- The DMG packaging includes the portable diagnostic skill and uninstall instructions. Build 27 was privately tested on an upgrade account. Fresh installation, certificate retirement, MCP/CLI checklist transitions and acceptance of the final installer remain open. See the [release record](RELEASE.md).

## 1.9.1 private candidate — build 25

See the [versioned benchmark report](docs/releases/benchmarks/1.9.1-edge-v7.md) for the optimized rehearsal and subscription-token measurements comparing 1.9.0 with build 25.


Private candidate **1.9.1 (25)**. See the [candidate notes](docs/releases/1.9.1-build25.md) and [release workflow](RELEASE.md).

- Filter and calculate retained capture metadata over a bounded time window from MCP or the CLI. Search by response characteristics, request endpoint groups, or inspect scoped credential continuity.
- Use structured predicates and batch calculations for supported selected sources. Request bounded field projections, value differences, and rule near-miss diagnostics.
- Comparison briefs preserve JSON Boolean and string types. Search and list discovery point agents to filtered status grouping. Loopback routing includes local approval and upstream self-connection diagnostics.
- Capture details distinguish busy-traffic omissions, body retention, and session eviction. See the [build 24 record](docs/releases/1.9.1-build24.md) for the earlier candidate.


## 1.9.0 source release (build 23)

- Live text-size changes scale the Compact HUD's text and layout, main-window health statistics and inherited controls. The main header selects a layout with room for larger reading text.
- The marketing version remains 1.9.0; the build-only helper advances the build number to 23. A serial release controller delegates to the established signed/notarized release lane. Neither helper installs dependencies or writes Git history.
- The build-23 disk image was signed, notarized, stapled and verified for private testing. Those checks apply to that image, not to a rebuild of the released source.

## 1.9.0 — 2026-11-07

The initial private candidate used build 22. Build 23 above adds the text-size correction while preserving this feature scope.

- Guided mock authoring, batch preparation, drift recovery and explicit activation review.
- Immutable artwork and a bundled licensed non-brand icon catalog with manual selection and optional reviewed local suggestions.
- UI-based similar-item text proposals with review before use.
- MCP and CLI response briefs, comparison and run briefs, digest-qualified repeat reads and bounded analysis reuse.
- Opt-in content-free workflow receipts and offline efficiency reporting.
- Deterministic typed calculations for live capture and locally shared saved artifacts.
- Saved-artifact inventory, exact-match search references and single-response briefs.
- Compare once for an ordered pair of saved responses, with local consent and whole-result suppression if either share is revoked.
- Coverage, incomplete bodies and omitted changes remain explicit in analysis results.

Spoken VoiceOver and physical older-supported-OS/model-unavailable acceptance remain pending. See the snapshot validation record for checks performed on this source.
