# tvOS setup guide

Revision 2026-12-06: One checklist with saved confirmations.

## Scope and evidence {#safety}

These explanations accompany the stateful setup controls in the app. Read the core setup topic first. Commands, addresses, ports, certificate state and recovery actions come from current app state, not this prose. Profile download is not proof of installation or trust. Captured traffic proves routing only for the observed request; verify HTTPS inspection separately. Obtain authorization before changing routing or trust, and restore the target's normal configuration when finished.

## How the guide works {#overview}

**Apple TV Setup** routes a supervised Apple TV's traffic through JoesProxy so you can inspect HTTPS. It is one checklist of four steps. The header shows how many are done and which step is next.

JoesProxy can't see the Apple TV's settings. For the steps that happen on the Apple TV, you click the step's confirmation button once you have done it. The step then shows **Done — you confirmed**, which is your confirmation, not a check by JoesProxy. Confirmations are kept after you quit and show **Check again** when JoesProxy has a new certificate.

## Step 1: Get this Mac ready {#mac-ready}

Start the proxy and create the HTTPS certificate. JoesProxy checks this step itself.

## Step 2: Install the profile {#install-profile}

Requires a supervised Apple TV and Apple Configurator on the Mac that supervises it. The profile sends the Apple TV's traffic to the address shown, which starts as this Mac's Wi-Fi address, and includes the JoesProxy certificate. Save the profile, then in Apple Configurator select the Apple TV and choose Add > Profiles. On the Apple TV, review the profile and choose Install. The warning lists a root certificate, a global HTTP proxy and an unsigned profile; choose Install again. Click **I installed the profile**.

## Step 3: Turn on full trust {#trust}

The profile adds the certificate but does not trust it. On the Apple TV, open Settings > General > About > Certificate Trust Settings, choose JoesProxy Root CA, then choose Continue. Click **I turned on full trust**. Confirming also starts watching for Apple TV traffic.

## Step 4: Check traffic {#check-traffic}

Open any app on the Apple TV. A request from the Apple TV is the only check that proves routing.

## Troubleshooting {#troubleshooting}

If no traffic arrives, check that the proxy is running, that the address in step 2 is this Mac's current address, that the certificate shows Trusted on the Apple TV, and that the Apple TV is on the same network. Apps that pin certificates or skip the system proxy can't be inspected.
