# JoesProxy releases

The two local slots contain verified installers for this checkout only. Latest is the
newest verified build and Previous is the rollback copy. Neither label certifies
publication or a successful install. From either directory run `shasum -a 256 -c SHA256SUMS`.
The local files are ignored by Git. Release notes and historical checksum records stay
in source control. Verify the exact image before using it on another Mac.

## 1.9.4 (31)

[Manual onboarding and release checks](../docs/releases/1.9.4.md) · [Changelog](../CHANGELOG.md)

[GitHub release downloads](https://github.com/SerialForBreakfast/JoesProxy-Mac/releases) · [Checksums](SHA256SUMS) · [Install and connect](../docs/GETTING-STARTED.md)

Use the whole diagnostic skill folder shipped beside the application. Re-export after an upgrade to keep the references aligned with the installed tools.

## Earlier versions

JoesProxy is released as source under the [MIT License](../LICENSE). See [Getting started](../docs/GETTING-STARTED.md) to build and run it on your Mac.

This directory contains the [checksum](SHA256SUMS) for the original build-23 disk image, not an installer download. The image itself is attached to the [1.9.0 release](https://github.com/SerialForBreakfast/JoesProxy-Mac/releases/tag/1.9.0). It predates the public repository link updates. Its [verification record](../docs/releases/1.9.0-build23.md) describes exactly what was tested.

## 1.9.1 (24) local candidate

Build 24 was the earlier private candidate. Apple accepted the submission and the stapled disk image passed Gatekeeper assessment. Its SHA-256 is listed in SHA256SUMS. [Candidate notes](../docs/releases/1.9.1-build24.md)

## 1.9.1 (25) private candidate

Build 25 is historical. Its final stapled checksum is in [SHA256SUMS](SHA256SUMS). The candidate includes the filtered status grouping used in the [autonomous benchmark](../docs/releases/benchmarks/1.9.1-edge-v7.md). See the [build 25 verification record](../docs/releases/1.9.1-build25.md).
