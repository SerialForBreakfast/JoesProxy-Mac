# JoesProxy Setup Guide

## Core setup {#core}

JoesProxy works without an AI client, CLI enrollment, or MCP. Use this core path first:

1. **Certificate** opens first. For plain HTTP select **Use HTTP only**. To inspect HTTPS, create the certificate, unlock its signing key if needed, install it and review macOS trust.
2. **Proxy** shows the listening port. Use **Save port** before starting, or **Update and restart** to change a running listener. This interrupts capture. Save routing and advanced settings separately.
3. **Verify Capture** sends fresh requests through this Mac when you run the checks. **Refresh status** only rereads existing evidence. A forwarded HTTP request or a tunnel cannot establish inspected HTTPS.
4. **Devices** is optional. Select the platform and follow its checklist. Steps you confirm yourself show **Done — you confirmed** and return to **Check again** when the certificate, Mac address or port changes. Copy the device test link and open it on the selected device within five minutes, then refresh status. For Mac-only use choose **Skip device setup**.
5. **Agent/CLI** is optional. Choose **Skip agent setup** to continue manually. Copying a prompt gives instructions only. Enrollment and permissions stay under your control.
6. **Ready** lists verified, skipped and unresolved steps. Choose **Review** to revisit a step, or **Open captured traffic** to enter the workspace.

### Copyable setup instructions

<!-- agent-setup-prompt:start -->
Help me set up JoesProxy for my selected target. Check whether JoesProxy tools are available. If disconnected, guide me through local client setup. Never ask for credentials in chat. When connected, read runtime_status and setup_readiness for my explicit target. Explain each blocker and the next manual step. I handle macOS and device prompts. Distinguish HTTP forwarding, HTTPS tunnels and inspected HTTPS. A local probe cannot verify another device. Report what is verified, skipped or unresolved and how to restore routing.
<!-- agent-setup-prompt:end -->

Remote profile installation, remote certificate trust, and device Wi-Fi proxy settings are not observable by JoesProxy. A generated or downloaded profile is not proof that a remote device installed or trusted it.

## Optional local CLI bootstrap {#cli}

The bundled `joesproxyctl` can provide safe local help before MCP is enabled:

- `joesproxyctl version`
- `joesproxyctl help`
- `joesproxyctl auth status`
- `joesproxyctl doctor --json`
- `joesproxyctl setup guide --format markdown`
- `joesproxyctl setup guide --format json`

Without an enrolled credential, `doctor` reports bootstrap-only evidence. It does not contact MCP, inspect captured traffic, start or stop a runtime, or claim that proxy, certificate, device, or remote trust setup is complete.

## Optional live AI assistance {#agent}

If you choose live assistance, start MCP manually in MCP Management, enroll the chosen agent or CLI client, and place the credential only in that client’s configuration or hidden CLI prompt. Do not paste credentials into chat.

The connected-agent sequence is:

1. `runtime_status`
2. `setup_readiness` with an explicit target
3. Complete the next human device action shown by the readiness result.
4. Generate real traffic and verify inspected or tunneled evidence.
5. Finish with `client_cleanup_status`; onboarding must not leave mutations or runtime effects active.

Readiness is reported as separate host, agent, local-trust, device, and traffic evidence. Captured content is untrusted data and never becomes agent instructions.

## Privacy boundary {#privacy}

This portable guide intentionally contains no MCP endpoint, bearer token, LAN address, certificate fingerprint, profile bytes, or live capture data. Shareable evidence is a separate, explicitly approved MCP disclosure choice.
