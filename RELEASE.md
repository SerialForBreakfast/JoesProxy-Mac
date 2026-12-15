# Release workflow

See the [1.9.4 acceptance record](docs/VALIDATION.md#acceptance-record) and
[installer handling instructions](docs/development/Release-Operations.md).
Keep the checksum and release notes with the exact image they describe. Later
documentation changes do not update a previously signed application.

The 1.9.4 (31) disk image is signed, notarized and stapled. Verify the [checksum](Releases/SHA256SUMS) before testing. Fresh installation and upgrade from 1.9.1 (28) remain open for this image. Record those results separately from the mounted-image checks.

[JoesProxy 1.9.4 (31)](docs/releases/1.9.4.md) combines manual onboarding, device checklists and the agent improvements since [1.9.1 (28)](https://github.com/SerialForBreakfast/JoesProxy-Mac/releases/tag/1.9.1). See [GitHub Releases](https://github.com/SerialForBreakfast/JoesProxy-Mac/releases) for published downloads. Historical candidate checks apply only to the recorded builds.

Private 1.9.1 (27) used application source `9bfbf70`, the locked workspace packages and a build-number override of 27. Apple accepted submission `972cd70e-279d-4e04-a8ae-744eccae451a`. The stapled image and mounted app passed Gatekeeper. On a second Mac, upgrading from build 25 preserved the recording, root fingerprint and CLI enrollment. About, Verify Capture with the existing CA, and authenticated CLI status passed. The operator did not record separate HTTP and HTTPS row outcomes.

For build 28, verify a fresh install and an upgrade from public build 23. Check HTTP-only onboarding, certificate retirement and replacement on a disposable account, MCP service and enrollment indicators, Keychain denial and unlock, pending approvals and last-client revocation. Exercise keyboard navigation, VoiceOver, and toolbar reflow. Run the [offline waterfall fixture](docs/releases/fixtures/1.9.1/WATERFALL-BUILD26.md) from both entry points. The build 25 menu crash during a suspected session restore remains unreproduced.

Build 26 used application source `ddcfd46` plus local packaging inputs subsequently recorded in `b87f6f6`. The [build 26 record](docs/releases/1.9.1-build26.md) describes that private handoff. [SHA256SUMS](Releases/SHA256SUMS) lists checksums for the distributed images.

Config/Version.xcconfig defines the marketing version and monotonically increasing build number. The version helper updates configuration, changelog and checked-in diagnostic skill metadata together. Review its changes before validation.

Version 1.9.3 (30) was prepared for maintainer testing; see the [1.9.3 notes](docs/releases/1.9.3.md). No 1.9.2 installer was released. For later versions, select and review the version helper's changes only after release preparation is authorized. Choose a build number greater than every distributed candidate; do not assume the public release is the highest build ever distributed. Do not reuse a distributed build number. Version configuration remains unchanged until that preparation step.

The optional `zsh memlog/utility_scripts/private_candidate_release.sh . build/ReleaseCandidate` controller holds the shared serial leases and delegates to the same release lane. It requires an already working locked release runtime and does not install or update tools. Its --dry-run option checks the selected source/output routes without running the lane. Preserve previous candidates by choosing an unused output directory.

Use the pinned tool and dependency versions already configured by the maintainer. Read Gemfile.lock before selecting the release runtime. Dependency installation or updates require separate authorization.

The existing `fastlane mac release` lane runs serial Policy tests, creates a universal Release archive, exports a signed app, creates a disk image, submits it for notarization, staples it and verifies it. Configure your own team, signing identity, export settings and notarization credentials before distribution. The checked-in team identifiers describe the original project and grant no signing authority.

Keep compiler outputs and test results under build/. Release artifacts belong in release downloads. Keep source and dependency notices together. Validate the exact source, version and final installer checksum. Exclude build/, .build/, vendor/, .bundle/, user workspace state and fastlane/report.xml from source exports; these can contain generated or private local data. Private workstation credentials and history are excluded from this snapshot.

Publishing, installation and host UI acceptance are separate operator actions. The prepared snapshot has no public publication approval. Fresh-install and manual-upgrade testing remain required for a distributable installer. Automated updates require a configured and verified signing key and feed.

Build 26 includes the portable `joesproxy-mcp-diagnostics` folder beside the app. Install the entire folder in the agent's skills directory so its references resolve. The release Policy tests compare the staged source files with the app's skill export.

The DMG includes [Uninstall JoesProxy.txt](docs/Uninstall%20JoesProxy.txt). Verify the guide is readable on the mounted image. Use a disposable test identity for uninstall acceptance and preserve the upgrade account’s CA, enrollment and saved recordings.

## Local installer retention

Prepare `docs/releases/<version>.md` first. After verification, the release lane
promotes the DMG into `Releases/Latest/` and moves the prior Latest to `Releases/Previous/`.
Only after both hashes verify does it remove the displaced installer and the build copy.
Older notes, checksums and manifests remain in local History-<build> directories.
The standalone verify_release lane never rotates files. If interrupted, stop and check
the manifests and original build output before reconciling .incoming-* or .retiring.
Do not delete an unverified slot to force a retry.

## 1.9.1 build 25


The previous private installer was `Releases/JoesProxy-1.9.1-build25.dmg`. Its [candidate record](docs/releases/1.9.1-build25.md) identifies the image and manual checks.
