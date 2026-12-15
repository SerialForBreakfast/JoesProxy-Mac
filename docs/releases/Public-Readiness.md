# Public-source and candidate readiness

For 1.9.4 (31), see [installer verification](1.9.4.md#installer-verification)
and the [acceptance checklist](../VALIDATION.md#acceptance-record).

## Historical publication record

Revision November 9, 2026. Destination: **JoesProxy-Mac**, published November 9, 2026 as the
public repository `SerialForBreakfast/JoesProxy-Mac` with release `1.9.0`. Private history remains
separate. See [snapshot provenance](../PUBLIC-SNAPSHOT.md) for the checked publication status.

## Original 1.9.0 snapshot

The starting point is the reviewed 1.9.0 (23) source export: 2,722 original files, verified
against its manifest before editing. Source archive SHA-256:
`cd08d18fe7b27e0495cdaaa4c68bf20a4d6a271f776702c8fefc824649cc46d5`.
Project links target `SerialForBreakfast/JoesProxy-Mac`. The repository and its release page
are live; the project website was not checked. Later source edits require their own validation.

The unchanged [build-23 installer](1.9.0-build23.md) is the `1.9.0` release asset; its hosted
digest matches the checksum in `Releases/`. The DMG is ignored by Git and contains original
embedded links. It does not match the published source byte for byte, and it predates commit
`6cec757`. Upload any replacement binary as a release asset, not a source commit.

No installer was rebuilt for publication. Remaining manual acceptance is not implied by
notarization. See the November 14 entry below for subsequent hosted build and security results.

## Retained layout

Source targets, locked dependencies, synthetic fixtures and portable guidance remain included.
README introduces the product; bundled Help owns runtime guidance; RELEASE.md owns release
procedure. The private task board and raw audit evidence are intentionally excluded.

## Owner decisions recorded before public distribution

Publication has since occurred. Items below that were not completed remain open follow-ups.

- Original-material rights and retained identity decisions were recorded November 7. Changed
  material still needs review. Original signing identifiers grant no signing authority.
- Required fixture keys and privacy-test inputs are synthetic, not deployable credentials.
- Review/scan the exact edited source and record a final manifest. Bounded scans do not certify
  absence of secrets. Complete remaining manual acceptance and authorized hosted security checks.
- Configure and verify private vulnerability reporting at the destination. External code contributions remain closed.
- Classify/rotate historical private credentials if needed. Exclusion from a fresh snapshot does not revoke them.

## Preserved local material

Private histories, captures, profiles, audit logs and old installers are not part of this source
distribution. Source omission cannot revoke previously exposed credentials. See
[validation scope](../VALIDATION.md) and [snapshot provenance](../PUBLIC-SNAPSHOT.md).

## November 14, 2026 — build 25 readiness

The latest public release is 1.9.0. Build 25 is a private candidate. On the release Mac the app inside the final DMG passed strict signature and Gatekeeper verification. The app and CLI both reported 1.9.1 (25) and contained Intel and Apple silicon executables. See the [candidate record](1.9.1-build25.md) and [installer checksum](../../Releases/SHA256SUMS).

The latest inspected hosted [build](https://github.com/SerialForBreakfast/JoesProxy-Mac/actions/runs/43525252258), [Swift security analysis](https://github.com/SerialForBreakfast/JoesProxy-Mac/actions/runs/43525252349) and [secret scan](https://github.com/SerialForBreakfast/JoesProxy-Mac/actions/runs/43525252257) succeeded on public main at `8878f5f`. The unpublished candidate has separate local validation. Private vulnerability reporting was disabled at the time of this check. The repository owner can enable it in Settings before publication. Second-Mac acceptance remains open.
