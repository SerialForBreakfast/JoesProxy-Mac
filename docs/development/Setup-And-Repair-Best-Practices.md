# Setup and repair flows: best practices and handoff

Revision: 2026-12-07. Status: handoff guide, based on the JoesProxy device setup guides as they
stand after the December 6 redesign. Use it when building setup, pairing or repair screens in
another app.

## Why this exists

JoesProxy's setup went through several rounds before it worked for a real person setting up a
real iPhone. The earlier versions had the problems the maintainer called "slop":

- **A wall of text.** Explanations sat above the controls, so the user had to read before they
  could act.
- **Duplicates.** The same instruction appeared in the step, in a sidebar and again in help.
- **A separate status sidebar.** It repeated the steps in a second place, and the two could
  disagree.
- **State that didn't stick.** "Mark certificate trusted" and "proxy configured" were forgotten
  when the guide was reopened.
- **Unclear steps.** It wasn't obvious what each step needed the user to do, or where.
- **No pictures of the real thing.** When the user mistyped the Mac's address, nothing showed
  what the mistake looked like.

The current design fixed these. This guide records the rules behind it so the next app starts
from the working version instead of repeating the rounds.

**Treat "slop" as a usability defect, not a wording problem.** Name the question the user has at
that moment, keep what answers it, and move or remove everything else. Shorter wording alone
doesn't fix a screen with no clear purpose.

## Principles

1. **One screen, top to bottom.** Every step fits on one fixed-size screen as a list of rows.
   The detail lives in panels that open in place. No pages, no sidebar.
2. **The row is the status.** Each row shows its own state. Don't build a second status view.
3. **Open the next step for the user.** The first step that isn't done opens on its own. When
   the open step finishes, the next one opens.
4. **Action first, explanation after.** In a detail panel, the button or value the user needs
   comes first, then short numbered steps, then examples. Background goes in Troubleshooting
   or Help.
5. **Say each thing once.** If two places say the same thing, delete one.
6. **Be honest about what the app knows.** Show "verified" only when the app has seen evidence.
   A step only the user can see is "Done — you confirmed", never verified.
7. **Remember what the user confirmed, and notice when it stops being true.** Save
   confirmations with the facts they depended on, and mark them "Check again" when those facts
   change.
8. **Show the real thing.** Use small thumbnails of screenshots from a real setup, including the
   common mistake, and open them large on click.
9. **Name every system dialog before it appears.** Say which button triggers it, what it asks
   for, and where to type a password. Never cause a system dialog on launch or on a status
   refresh.
10. **Repair is the same screen.** Repair reuses the setup rows: a stale or failed row explains
    what changed and offers the fix in the same place.

## Anatomy of a setup screen

From top to bottom:

| Part | What it holds | JoesProxy component |
| --- | --- | --- |
| Header | Title, one sentence on what this setup is for, a progress bar and "2 of 5 done · Next: Set the Wi-Fi proxy" | `DeviceSetupProgressHeader` |
| Step list | One rounded panel of rows, divided | `DeviceSetupStepList` |
| Step row | Status symbol, "3. Turn on full trust", a one-line summary, the status label and a chevron. The whole row toggles its panel | `DeviceSetupStepRow` |
| Detail panel | The action, then numbered on-device steps, then the confirm button, then example thumbnails | `SetupInstructionList`, `SetupNote`, `SetupExampleThumbnails` |
| Troubleshooting | One collapsed group: symptom in bold, fix in one or two sentences, thumbnails of the mistake, a link to Help | `DisclosureGroup` |
| Done | One toolbar button. Closing never depends on how far the user scrolled | `.confirmationAction` toolbar item; `SetupNavigationFooter` in the multi-section hub |

Source: `JoesProxy/DeviceSetupChecklist.swift` and the four guides that use it,
`iOSSetupWalkthroughView`, `tvOSSetupWalkthroughView`, `macOSSetupWalkthroughView` and
`SimulatorSetupWalkthroughView`.

### Steps

- **Keep to four or five steps.** Each step is one place the user goes (this Mac, the device's
  Settings, the device's Wi-Fi), not one tap.
- **Titles are short verb phrases** in the user's words: "Install the profile", "Turn on full
  trust", "Set the Wi-Fi proxy", "Check traffic".
- **The summary is one line** saying what the step achieves: "Point the device's Wi-Fi at this
  Mac."
- **End with a check step that watches for real evidence:** "Watch for Device Traffic", then
  "A request from the device came through JoesProxy", with Show Request.

### Detail panels

- **The main action is a prominent button** ("AirDrop to iPhone or iPad", "Start Proxy", "Watch
  for Device Traffic"). Alternatives come after it as plain buttons or links ("Copy Link",
  "Save Profile File…").
- **Values the user must type are large, monospaced and selectable,** each with its own Copy
  button. The Copy confirmation repeats the value and says where to enter it.
- **On-device steps are a numbered list of two or three short lines** that use the device's own
  labels and paths: "Open Settings > General > About > Certificate Trust Settings."
- **When there are two ways to do a step,** use a segmented picker ("Server and port" or "Setup
  URL") and show only the chosen way.
- **Use a `SetupNote` only for a fact the user would otherwise trip on:** what a toggle changes,
  or that the device must be on the same Wi-Fi.

### Fixed size

Every setup sheet opens at one size (620 × 600 points, scaled with the app's text size up to
1.4×). Opening a step or a wide example never resizes the window; the list scrolls instead.
Thumbnails scroll sideways so a long set never widens the sheet.

## Step states and evidence

| State | Symbol | Label | Use when |
| --- | --- | --- | --- |
| To do | dashed circle | To do | Nothing has happened yet |
| Working | clock, blue | "Starting…", "Watching…", "Downloaded — install it" | The app is waiting on something it can observe |
| Needs attention | exclamation, orange | "Proxy stopped", "Certificate needed", "No traffic yet" | The app sees a problem; the panel says what to do |
| Confirmed | person with check | Done — you confirmed | The user said they did a step the app can't observe |
| Stale | circular arrow, orange | Check again | A confirmation was made, but what it depended on has changed |
| Verified | filled check, green | "Ready", "Installed", "Traffic seen" | The app has current evidence |

**Rules:**

- **Prefer evidence to confirmation.** Ask the user to confirm only what the app truly can't see.
- **Let later evidence settle earlier steps.** Traffic seen from the device marks "Set the Wi-Fi
  proxy" verified. A trusted certificate implies the profile was installed.
- **Status labels are a few words.** The panel holds the explanation.
- **Color is never the only signal:** each state also has its own symbol and its own words.

## Remembering manual confirmations

The app can't see whether a certificate was trusted on an iPhone. So the user confirms it, and
the app keeps that confirmation honest. Source: `JoesProxy/DeviceSetupConfirmationStore.swift`.

- **Each manual step has a stable ID,** such as `ios.certificateTrusted`.
- **A confirmation is saved with a digest of the facts it depended on:** the certificate
  fingerprint for profile and trust steps, the Mac's address and port for the proxy step.
- **On read, the saved digest is compared with the current facts.** If they match, the step
  shows as confirmed. If not, it shows as stale, and the panel says why: "JoesProxy has a new
  certificate since you did this. Repeat it on the device, then confirm again."
- **Only the one-way digest is stored,** never the address or fingerprint in plain text.
- **Confirming can be undone:** "Mark as not done" appears once a step is confirmed.
- **Confirm buttons are first person and specific:** "I installed the profile", "I turned on
  full trust", "I saved the proxy settings".

Tests to copy (`JoesProxyTests/DeviceSetupConfirmationStoreTests.swift`):

- the confirmation survives reopening
- a new certificate makes trust stale
- a new address or port makes the proxy step stale
- saved preferences hold no address or fingerprint
- clearing persists
- confirmed is done but not verified
- every example image is bundled

## Writing the words

**The test for every sentence:** does the user need it to take the next action, here, now? If
not, move it to Troubleshooting or Help, or delete it.

- **One idea per sentence, one or two sentences per note.** No paragraph runs longer than three
  lines at the default size.
- **Use the words on the device's screen,** in its order, with ">" between levels. Don't
  paraphrase "Certificate Trust Settings".
- **Lead with the verb:** "Tap Install, enter your passcode, then tap Install again."
- **Use the exact button names** in the app and on the device.
- **Say what a choice changes:** "Requests fail while JoesProxy is stopped" versus "Requests made
  while JoesProxy is stopped are not captured."
- **State limits plainly, once, in Troubleshooting:** "The proxy covers Wi-Fi only, not
  cellular."
- **In Troubleshooting, lead each item with the symptom,** not the cause: "No traffic, or the
  device can't connect". Then put the most likely fix first: "Most often the Server address was
  mistyped. Compare it digit by digit with step 4."
- **Don't write:**
  - marketing ("seamless", "powerful")
  - reassurance ("Don't worry")
  - "simply" or "just"
  - headings that restate the step title
  - internal names (state machines, phases, task IDs)
- **Read every screen at the largest text size.** If it no longer fits as one screen of rows,
  cut words before shrinking anything.

### De-slop review checklist

Run this on every setup or repair screen before it ships:

- [ ] Can a first-time user tell, from the rows alone, what is done and what comes next?
- [ ] Is the next action the first thing in the open panel?
- [ ] Is any instruction, status or value shown in two places?
- [ ] Is anything shown as verified that the app hasn't actually observed?
- [ ] Does reopening the screen keep every step the user confirmed?
- [ ] Does changing the certificate, address or port mark the right steps "Check again"?
- [ ] Is every system dialog named before the button that causes it?
- [ ] Does the most common mistake have a picture in Troubleshooting?
- [ ] Does the screen keep its size when a step opens or an example is shown?
- [ ] Does it work by keyboard and VoiceOver, and at the largest text size?

## System dialogs and permissions

Users stall or click Deny when a dialog appears without warning. Source:
`memlog/Research/Audit-macOS-System-Prompts.md`.

- **Audit every call that can raise a system dialog,** and record its trigger, the dialog, and
  how confident you are.
- **Launch and status refreshes must never show a dialog.** Read protected items without user
  interaction, and show a "needs unlock" state with an explicit Unlock button instead.
- **Put the warning in the step, next to its button:** "When you choose Trust Root CA, macOS asks
  for your Mac login password or Touch ID… Enter it only in that macOS dialog."
- **Say when a step shows no dialog:** "This step adds the certificate without a macOS dialog."
- **Explain the dialog's buttons when they matter:** "Allow grants access once. Always Allow
  remembers access for this item. Deny leaves it locked."
- **Don't state unverified dialog behavior as fact.** Mark it "verify" in the audit until someone
  has seen it on a Mac.
- **Request notification and similar permissions only when the user turns on the feature** that
  needs them.

## Example screenshots

- **Use screenshots from a real setup on a real device,** bundled with the app. Source:
  `JoesProxy/Resources/SetupExamples/`.
- **Name them by flow and moment,** for example `setup-example-ios-trust-toggle.jpg`. Give each
  a short caption ("Turn on JoesProxy Root CA"), which is also its accessibility label.
- **Thumbnails are about 96 × 72 points,** under a quiet "Examples from a real setup" label.
  Clicking one opens it over the sheet; click anywhere or press Escape to close.
- **Show the mistake beside the right answer.** In JoesProxy, real screenshots of a mistyped proxy
  address ("Wrong: a dot is missing", "Wrong: a dot is misplaced") sit next to "Right: four
  numbers". Crop to the field that matters.
- **Before bundling, remove anything identifying:** names, Wi-Fi network names, serial numbers,
  account details, notifications. Use addresses that identify no one.
- **Illustrations of system windows are read-only and labelled** "Illustration · macOS appearance
  may vary". Opening them never reads the keychain or causes a dialog.

## Repair

Repair starts from the evidence, not from the beginning of setup.

- **Diagnose before asking.** Compare what the device has with what the app has now: profile
  fingerprint against the current certificate, saved address and port against the current ones.
  Show the result as a row state.
- **Explain what changed in one sentence, then offer the fix in the same place.** A new
  certificate makes the profile and trust rows "Check again", and the panel says to repeat them.
- **Say what the app can't fix:** "iOS and Apple TV profiles must be removed or replaced on the
  device unless they were installed through a managed path."
- **Separate refresh, retry and reset.** "Refresh Status" and "Retry Status Check" only read
  status again; they change nothing. "Reset Certificate State…" is destructive, so it has an ellipsis, a confirmation
  dialog with a destructive button, and a note on any system dialog that follows.
- **Verify the outcome, not the setting.** "HTTPS passes only when this test request is
  inspected, not tunneled." A repair is finished when the check step sees real traffic again.
- **Keep one place to come back to.** `GuidedSetupRepairView` is the shared destination for
  capture, certificate repair, devices and agent connections. Its status rows jump to the
  section or action that fixes them.

## Pairing and handing values to another device

- **Offer one recommended path and a fallback.** For example: AirDrop (works with any default
  browser), then a QR code, then Copy Link, then Save File.
- **QR codes encode a plain `https://` or `http://` link.** A custom prefix (`x-safari-`) made
  the iPhone Camera say "No usable data". Test that the code scans on a current device, and keep
  a unit test that pins the encoded text (`iOSSetupWalkthroughViewTests`).
- **Say which app must open the link** when it matters: "Only Safari shows the install prompt."
- **Serve the setup file only while the guide is open.** Start the server when the guide appears
  and stop it when the guide closes.
- **Every way of pairing leads to the same validation and the same confirmation.** A QR code and
  AirDrop must not take different trust decisions.

## Accessibility and the design system

- Each step row is one button. It reads as "Step 3, Turn on full trust", with its status as the
  value and a hint to show or hide the details.
- Symbols that repeat the text are hidden from VoiceOver.
- The header's progress reads as one element.
- Give every row, confirm button, example and important value a stable accessibility identifier
  (`deviceSetupStep.3`, `confirm.ios.certificateTrusted`, `iosProxyServer`), so tests don't
  depend on wording.
- Escape closes the example viewer, and Done is the default action.
- Use the existing pieces: `ContextHelpButton` for optional help in a popover, `appFont` and
  `appTextScale` for text that follows the app's size setting, system symbols and semantic colors
  for state.

## Testing and review

- **Unit-test the state logic and the persistence,** not just the views. Treat the states as a
  function of observable facts plus saved confirmations.
- **Render the screen offscreen for review:**
  - default text size and the largest
  - every step to do
  - mid-way, with the next step open
  - all done
  - a stale confirmation
  - Troubleshooting open
  - an example open

  Look at every image yourself. A decoded PNG proves only that it is an image.
- **Run the flow once on a real device before calling it done.** Then turn what went wrong into a
  Troubleshooting entry with a picture.
- **Keep review evidence small and free of identifying data.**

## Porting checklist

1. List the steps as places the user goes, four or five at most. Mark which ones the app can
   verify and which only the user can confirm.
2. Find the facts each confirmation depends on (a key, a pairing identity, an address, a port, an
   app version), for the stale check.
3. Audit every system dialog the flow can raise, and write the one-sentence warning for each.
4. Capture real screenshots of each step and of the most common mistake, then crop and clean
   them.
5. Build the screen from the pieces above: header, rows, panels, Troubleshooting, Done.
6. Make repair reuse the same rows, with diagnosis first and a final check of real evidence.
7. Write the state and persistence tests, render the review set, then test once on a device.
8. Run the de-slop checklist.

## Known gaps in the current JoesProxy version

- The device setup rows use system text styles. The sheet grows with the app's text size, but
  the row text doesn't use `appFont`. A port should use `appFont` from the start, and JoesProxy
  should adopt it here too.
- Several system-dialog rows in the audit (removing a trusted root, local network, firewall,
  standard accounts) still need checking on a Mac before setup states them as fact.
