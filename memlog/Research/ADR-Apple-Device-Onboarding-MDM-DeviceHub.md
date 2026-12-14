# ADR: Apple device onboarding through Device Hub and existing MDM

**Proposed - 2026-12-03.** Research and architecture only; no device enrollment, certificate change, profile installation or management-service integration has been performed. Publishing remains on hold.

## Context and terminology

JoesProxy should make authorized developer/QA devices easy to configure for HTTP routing and HTTPS inspection, with clear approval steps, verifiable readiness and reliable removal. "Device Hub" here means Apple's Xcode Device Hub, not an unrelated third-party product.

Separate four concepts in the UI and model: pairing a device with a Mac; enrolling it in an MDM service; installing configuration profiles; and trusting the JoesProxy inspection root. None implies all the others. MCP client enrollment is a fifth, unrelated permission boundary and does not authorize device management.

The existing [certificate/profile exporters](../../JoesProxy/CertificateManagement/PersistentCertificateAuthority.swift) generate an iOS trust profile and an Apple TV profile containing a root and global HTTP proxy. [Profile lifecycle code](../../JoesProxy/ProfileLifecycle.swift) tracks profile kinds and endpoint selection. [Profile hosting](../../JoesProxy/ProfileHostingServer.swift) and the device walkthroughs already provide distribution paths. Extend those owners rather than build a second CA/profile subsystem. Generated/exported artifacts are not proof of installation or trust.

One implementation hazard to address: the existing host resolver can fall back to `127.0.0.1`. A physical-device profile must reject loopback and unspecified destinations rather than silently export a nonworking endpoint. Simulator endpoint policy is separate and needs runtime verification.

## Verified Apple constraints

- [Device Hub](https://developer.apple.com/documentation/xcode/device-hub/) manages simulated and paired physical development devices. Apple's [WWDC26 walkthrough](https://developer.apple.com/videos/play/wwdc2026/260/) shows installing a configuration profile in its Profiles panel and confirming on the iPhone. It also describes devicectl automation, but does not establish that every profile operation has a public CLI equivalent. Do not infer automatic installation or trust from pairing.
- Apple's [certificate trust guidance](https://support.apple.com/en-us/102390) distinguishes manually downloaded profiles, which need explicit SSL trust on the covered platforms, from certificate payloads installed through Configurator, MDM or an MDM enrollment profile, which receive SSL trust automatically. That article covers iOS, iPadOS and visionOS; do not extrapolate it to all tvOS/macOS versions or assume Device Hub shares Configurator's trust behavior. Verify those combinations physically.
- The [Global HTTP Proxy contract](https://developer.apple.com/documentation/devicemanagement/globalhttpproxy) and [Apple payload schema](https://github.com/apple/device-management/blob/release/mdm/profiles/com.apple.proxy.http.global.yaml) constrain installation by platform, supervision and enrollment mode. The schema requires supervision on iOS and tvOS and forbids User Enrollment for this payload; it allows only one instance. Validate against a pinned schema/version matrix rather than presenting global proxy as a universally available switch.
- [Wi-Fi profiles](https://developer.apple.com/documentation/devicemanagement/wifi) have proxy configuration fields. A network-scoped route is a separate deployment choice, not equivalent to a global proxy or a guarantee that every app honors proxy settings.
- [Enrollment methods](https://support.apple.com/guide/deployment/enrollment-methods-for-apple-devices-dep08f54fcf6/1/web/1.0) and [Automated Device Enrollment](https://support.apple.com/guide/deployment/automated-device-enrollment-management-dep73069dd57/1/web/1.0) are organizational management workflows. JoesProxy configuration does not create supervision or grant enrollment authority.
- Apple's [enterprise network requirements](https://support.apple.com/en-us/101555) must remain reachable. Inspection must not strand device management, enrollment or certificate-validation connectivity.

Sources checked on 2026-12-03. Documentation support is not a completed platform acceptance test.

## Decision

JoesProxy is a configuration assistant and evidence owner, not a new MDM server. Use supported Apple profile formats, the existing CA lifecycle and existing management systems. Do not implement APNs enrollment infrastructure, Apple organizational account management, device erasure or a private Device Hub protocol.

### Route selection

| Device situation | Proposed route | Boundary |
|---|---|---|
| Personal/unmanaged physical test device | Export public-root profile, guide installation through Device Hub/Configurator or existing manual distribution, then guide supported network proxy settings. | Device owner confirms installation/trust as required. No supervision or MDM enrollment is silently added. |
| Already managed lab device | Export administrator-reviewed root and proxy artifacts for deployment through the existing MDM. | Admin verifies supported payloads, assignment scope, conflicts and removal authority. |
| New organization-owned lab device | Hand off to the organization's supported enrollment process; return to JoesProxy configuration after eligibility is established. | Enrollment, supervision and any erase/setup requirements are separate explicit admin actions. |
| Simulator | Use the existing supported simulator workflow with explicit simulator identity and capability checks. | Do not describe this as MDM enrollment or assume physical-device trust/routing semantics. |
| Restricted or incompatible device | Show the blocked capability and a supported manual alternative where available. | Never suggest bypassing supervision, management restrictions, certificate pinning or local approvals. |

Initial qualification covers iPhone/iPad, Apple TV and Mac as distinct platform lanes. Other Apple platforms remain unqualified until tested. Do not require Developer Mode just for a certificate profile; distinguish prerequisites for a chosen development/pairing workflow from profile requirements.

### User flow in Setup & Repair -> Devices

1. **Choose target and method.** Select or describe the device, platform/OS, physical versus simulated, and managed versus local setup. Record whether metadata was observed or user-reported; unknown eligibility is not silently treated as supported.
2. **Check connection.** Show the selected Mac listener address/port, listener status, network reachability prerequisites and inspection-root fingerprint. Do not advertise loopback, an unspecified address or an unverified fallback to a physical device. Mac-local checks do not prove device-to-Mac connectivity.
3. **Review configuration.** Show root fingerprint/expiry, exact endpoint, network/global scope, affected traffic, installation authority, approval steps and how to undo. Explain that root trust permits inspection of eligible HTTPS traffic and does not make pinned applications inspectable.
4. **Install and approve.** Export the artifact and offer supported app launch/reveal actions for Device Hub or Configurator. Show concise instructions for the documented Profiles panel. For MDM, provide an admin import/assignment packet. Never fabricate a deep link, silently click approvals or equate downloaded with installed.
5. **Verify from the device.** Run or guide a nonce-tagged synthetic HTTP and HTTPS check on the target. Record routing and inspected-HTTPS evidence separately from certificate/profile status. Mac curl alone does not validate another device. Use normal device trust, not disabled verification or an explicitly supplied CA that masks missing system trust.
6. **Finish or remove.** Provide a persistent configuration summary and a removal checklist. Optional devices setup must not block completion of local JoesProxy setup. Keep Close reachable and preserve incomplete state for a later return.

Each unfinished action has one clearly labeled next step; unknown, blocked, waiting-for-user and failed are distinct. Show operation-in-progress state and prevent duplicate installation requests. Keep "root installed," "trust reported/verified," "proxy configured," "HTTP observed" and "HTTPS inspected" as separate evidence-backed statuses with timestamps and source.

### Artifact and profile design

Export only the public root certificate, never its private key, a client identity PKCS#12 bundle, MDM credential, pairing record or device secret. Bind every artifact to the current CA instance, SHA-256 fingerprint, profile revision, endpoint, payload IDs and supported deployment route.

Provide independently removable root and proxy artifacts for managed deployments so routing can be rolled back without changing trust. Preserve existing combined exports for compatibility but label their combined removal effects. Use stable logical profile identifiers for deliberate update/replacement, with artifact revisions tracked separately; don't accumulate a fresh global-proxy profile on every retry. Test actual replacement semantics with the chosen delivery mechanism.

Default to an explicit manual endpoint for a test device's scoped network; expose global proxy only after eligibility/conflict checks and explicit administrator choice. Never overwrite an existing organization-owned proxy or Wi-Fi payload. Enterprise Wi-Fi credentials stay with the MDM; JoesProxy should supply an endpoint/certificate packet for the administrator to merge rather than rewrite network identity settings.

Do not introduce PAC or automatic direct fallback in the first slice. Document that a fixed proxy can disrupt connectivity when the Mac sleeps or leaves the network. PAC availability, caching and fail-open/fail-closed behavior require a separately reviewed and tested policy, not an implicit convenience default.

Configuration-profile signing is distinct from CA trust and MDM enrollment. Clearly identify unsigned artifacts; optional signing must use a separately selected authorized signing identity, not automatically repurpose the interception CA private key. Any authenticated distribution channel and downloaded-artifact fingerprint verification must avoid trusting the very uninstalled CA being bootstrapped.

### MDM and Device Hub adapters

Start with export and human-guided deployment, which requires no MDM vendor API or secrets. A later adapter may submit/install/query/remove only JoesProxy-owned artifacts on explicitly selected authorized targets. It must declare supported platforms, commands, acknowledgment/status semantics and credentials handling before use. No vendor API support is implied by this ADR.

Use documented Device Hub UI handoff first. Qualify any devicectl automation against the installed Xcode help/schema and official documentation before implementation. No private CoreDevice interfaces, pairing-secret extraction or unverified CLI commands. A successful command or MDM acknowledgment is transport evidence, not proof of current trust or inspected capture.

Keep management-channel enrollment identities separate from the inspection root. Exclude required management/enrollment traffic from interception according to validated Apple and administrator requirements; if the proposed proxy would break those channels, block deployment. Offline devices stay pending, with bounded retries and cancellation, not an optimistic success badge.

### Lifecycle and cleanup

Track preparation, submission, reported installation, verification and removal separately for each artifact/target. Scope idempotency to target, logical profile ID and revision. After an uncertain response, query state before retrying. Do not expose stable device identifiers in public receipts.

On CA rotation, mark prior artifacts stale and show affected configurations. Install and verify the replacement public root through the chosen authority, coordinate the signing switch, then remove the old owned root after confirmation. Do not assume removing a root locally removes it remotely. If the previous CA is already gone, report the interruption and guide recovery rather than claim seamless rotation.

For cleanup, restore/remove the owned proxy configuration first and verify direct connectivity, then remove the owned inspection root when no other owned test configuration needs it. Never unenroll the device from MDM or remove unrelated certificates, trust settings or profiles. If offline or administrator policy prevents removal, retain an explicit pending-cleanup item and recovery instructions accessible without the proxy. A UI TTL or expired hosting link is not automatic device-profile removal.

## Acceptance plan

| Area | Required evidence |
|---|---|
| Export correctness | Parse generated plists; validate pinned platform/payload restrictions, port/address checks, stable update identities and certificate fingerprint; assert no private key or enrollment secrets. |
| Device Hub | On the qualified Xcode/device combination, install once, deny/cancel once, retry deliberately, inspect profile state and observe actual trust behavior. No presumed automatic trust. |
| MDM | On an authorized test target, validate assignment, installation, acknowledgment versus verification, policy conflict, offline retry and removal. Missing MDM access is blocked, not passed. |
| Network | Test LAN hostname/IP, DHCP change, unreachable proxy, Mac sleep, alternate network, VPN/captive network constraints and existing proxy conflicts without losing the recovery path. |
| Capture | From the target, observe unique HTTP and HTTPS requests with normal trust; assert HTTPS Inspected rather than tunneled. A pinned-app failure remains an explained limitation. |
| CA lifecycle | Reinstall without reset, fingerprint preservation, replacement/rotation, stale profile warnings and exact owned-root removal; leave MDM identity and other trust intact. |
| UX/security | Clear next action and local approvals, 1024x640 Close access, cancellation/relaunch, no duplicate action, no credentials/device IDs in exported diagnostics. |

Record platform, OS, Xcode, delivery method, supervision/enrollment evidence, CA/profile revision, observed approvals and verification results independently. No test requiring enrollment, erasure, CA rotation, device UI control or an MDM credential runs without specific authorization.

## Implementation sequence

1. Audit existing exporters and schema eligibility; add physical-device endpoint rejection and regression fixtures without changing current device state.
2. Add the shared configuration-plan and deployment-state model, artifact ownership/revision records and idempotent export tests.
3. Implement the Devices setup route chooser, public-root/proxy packet and documented Device Hub/Configurator handoff with recovery instructions.
4. Add device-origin verification and separately evidenced readiness, then exercise install/remove/reinstall/rotation on explicitly approved devices.
5. Add existing-MDM import instructions and validate an admin-run lab deployment; select any direct vendor adapter only after its API and permissions are reviewed.
6. Qualify supported platform/version combinations, update agent guidance and ship sanitized receipts with remaining limitations. Preserve publication hold until separately authorized.

## Alternatives and review decisions

Building an MDM server would introduce enrollment identities, push infrastructure and fleet-management obligations unrelated to proxy diagnostics; deferred. Requiring MDM for every developer device would add unnecessary enrollment friction; rejected. A universal global-proxy profile would misrepresent platform restrictions and risk breaking managed connectivity; rejected.

Review the proposed export-first approach, separate root/proxy artifacts for managed deployments, and explicit device-side verification. Confirm the intended MDM provider and lab platform matrix before committing to a direct connector. No Device Hub install/trust automation beyond documented and tested capabilities is promised.
