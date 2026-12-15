# Release operations

## 1.9.4 (31) handoff

1. Match the local [installer manifest and slot rules](../../Releases/README.md)
   to the [versioned notes](../releases/1.9.4.md). For this build, run the following
   from the repository root while it occupies Latest.

   ```sh
   (cd Releases/Latest && shasum -a 256 -c SHA256SUMS)
   cmp docs/releases/1.9.4.md Releases/Latest/ReleaseNotes.md
   ```

2. If either check fails, reconcile the image, manifest and release record before
   using it. Do not edit the managed slot to hide a mismatch.
3. Record [installation and upgrade checks](../VALIDATION.md#acceptance-record)
   separately from the mounted-image checks. For the public upgrade path use
   1.9.1 (28). The local Previous slot may contain an unpublished testing build.
4. For a publication review, verify the chosen tag, public source, links, image
   digest and rollback instructions. A local slot alone does not establish publication.

## Historical tooling guidance

Revision 2026-11-07. Use the [release workflow](../../RELEASE.md) and the checked-in fastlane/Fastfile for current packaging behavior. Configure your own signing and notarization setup. Validate the exact packaged source, install, upgrade and local consent flows before publication. Keep release outputs outside source distribution.
