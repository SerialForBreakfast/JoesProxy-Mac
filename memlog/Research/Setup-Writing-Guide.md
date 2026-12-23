# Setup writing guide

Classification: shared with free JoesProxy (no Pro content).
Revision 2026-12-23, initial. Applies to every line a person reads during setup and consent:
screens, buttons, errors, consent lists, the hosted iPhone page and the command-tool errors that
send a person back to the app. Developer docs and code comments keep technical words.

Basis: a subset of ASD-STE100 Simplified Technical English, adapted so the text still reads like a
person talking. `PlainWords` checks rules 1, 2 and 6 automatically
(`JoesProxyTests/OneButtonSetupTests.swift`).

## Rules

1. **Short sentences.** Instructions: 20 words or fewer. Descriptions: 25 words or fewer.
2. **No unclear starts.** Do not start a sentence with "it", "this", "that", "these" or "those".
   Name the thing again. Write "Install the settings file", not "Install it".
3. **One instruction per sentence.** Write the steps in the order the person does them.
4. **Start an instruction with the verb.** "Open Settings." "Click Allow."
5. **Say who does the action.** "JoesProxy makes a certificate." "macOS asks for your password."
6. **Use the approved word.** Use the same word for the same thing every time. See the word list.
7. **Condition first.** "If AirDrop does not show your device, use the QR code."
8. **Warn before the step.** Tell the person what a macOS window will ask before the window opens.
9. **Use "can" for a choice and "must" for a requirement.**
10. **Keep the small words.** Do not drop "the" or "a" to save space.
11. **Match the words on the screen.** When macOS or iOS shows a word (Keychain, Port, Profile
    Downloaded, Always Allow), use the same word and explain it one time.

## Word list

| Do not write | Write |
|---|---|
| MCP, MCP server | AI connection |
| CLI, joesproxyctl | command tool, the JoesProxy command tool |
| token, bearer, credential, API key | sign-in |
| credential verifier | sign-in check |
| rotate, rotation | refresh |
| revoke | disconnect |
| enroll, enrollment | connect, connection |
| root CA, certificate authority | the JoesProxy certificate |
| scope | what it can do |
| grant, standing approval | permission |
| capability | action |
| disclosure profile | how much it can see |
| loopback, localhost | this Mac only |
| socket, stdio, daemon | private connection, helper program |
| config, TOML | settings, settings file |
| request body, payload | full content of a request |
| intercept, MITM, TLS, SSL | read, secure (HTTPS) |
| authenticate, authorization, entitlement | sign in, permission |
| profile (iOS), .mobileconfig | settings file (and "profile" only where iOS shows the word) |

## Examples

- Before: "Rotating Codex invalidates its current bearer and active MCP sessions immediately."
  After: "The old sign-in stops working now. You must give Codex the new sign-in."
- Before: "Let joesproxyctl start MCP when it isn't running."
  After: "Let the command tool turn on the AI connection."
- Before: "Run this command once in Terminal. Allow the connection here."
  After: "Click Connect Codex, then click Allow. JoesProxy adds itself to Codex. You do not need Terminal."
