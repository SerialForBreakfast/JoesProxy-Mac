# iOS setup guide

Revision 2026-12-06: One checklist with saved confirmations, Server and Port first, and real-setup examples.

## Scope and evidence {#safety}

These explanations accompany the stateful setup controls in the app. Read the core setup topic first. Commands, addresses, ports, certificate state and recovery actions come from current app state, not this prose. Profile download is not proof of installation or trust. Captured traffic proves routing only for the observed request; verify HTTPS inspection separately. Obtain authorization before changing routing or trust, and restore the target's normal configuration when finished.

## How the guide works {#overview}

**iPhone and iPad Setup** routes an iPhone or iPad's Wi-Fi traffic through JoesProxy so you can inspect HTTPS. It is one checklist of five steps. The header shows how many are done and which step is next; the next step opens by itself when the current one is done. Small example pictures from a real setup sit under the steps that happen on the device. Click one to see it full size, and press Escape to close it.

JoesProxy can't see the device's settings. For the steps that happen only on the device, you click the step's confirmation button once you have done it. The step then shows **Done — you confirmed**, which is your confirmation, not a check by JoesProxy. Confirmations are kept after you quit. Trust and profile confirmations show **Check again** when JoesProxy has a new certificate. The proxy confirmation shows **Check again** when this Mac's address or the proxy port changes. Click **Mark as not done** to clear one.

## Step 1: Get this Mac ready {#mac-ready}

The proxy must be running and the HTTPS certificate must be ready on this Mac. Use **Start Proxy** or **Set Up HTTPS…** if either is missing. JoesProxy checks this step itself.

## Step 2: Install the profile {#install-profile}

**AirDrop to iPhone or iPad** is the most reliable way to send the trust profile. It works whatever the device's default browser is. You can also scan the QR code with the Camera and open the link in Safari, use **Copy Link** and open it in Safari, or **Save Profile File…** and transfer it another way.

Then on the device, open Settings and tap **Profile Downloaded**. Tap Install, enter your passcode, then tap Install again. The profile may show **Not Signed**; that is expected for a profile made on this Mac. Click **I installed the profile**. Downloading the profile is not proof that it was installed.

## Step 3: Turn on full trust {#trust}

Installing the profile is not enough. On the device, open Settings > General > About > Certificate Trust Settings, turn on JoesProxy Root CA, then tap Continue. Certificate Trust Settings appears only after the profile is installed. Click **I turned on full trust**.

## Step 4: Set the Wi-Fi proxy {#proxy}

The device must be on the same Wi-Fi network as this Mac. **Server and port** is the default method. The guide shows this Mac's address and the proxy port in large type, with Copy buttons. On the device, open Settings > Wi-Fi, tap ⓘ next to the network, then tap Configure Proxy > Manual. Enter the Server and Port exactly as shown, leave Authentication off, and tap Save. Click **I saved the proxy settings**.

A mistyped Server address is the most common reason no traffic arrives. Each of the four numbers is separated by one dot. The Troubleshooting examples show a missing dot and a misplaced dot next to the correct entry.

## Setup URL (automatic proxy) {#automatic-proxy}

**Setup URL** is the alternative method. It serves a PAC file from the running proxy listener. Click **Copy Setup URL**, then on the device choose Configure Proxy > Automatic, paste the URL and tap Save. The default PAC requires the proxy, so requests fail while JoesProxy is stopped. With optional direct fallback (**Connect directly when JoesProxy is stopped**), requests made while JoesProxy is stopped connect directly and are not captured. Neither option provides transaction protection or forces apps to honor the system proxy. iOS can cache PAC configuration; changing the fallback choice produces a different URL that must be pasted and saved again. PAC availability and file download do not establish device routing, certificate trust, or complete capture.

Proxy settings are per Wi-Fi network. Set them again if you switch networks or this Mac's address or proxy port changes. When finished, set Configure Proxy to Off on the device.

## Step 5: Check traffic {#check-traffic}

Click **Watch for Device Traffic**, then open Safari on the device and load any https:// page. JoesProxy watches for 60 seconds. A request from the device marks steps 4 and 5 as verified; this is the only check that proves routing. Traffic from another client does not verify this device. Downloading the PAC file is not captured and can't satisfy this check. **Show Request** opens the captured request.

## Troubleshooting {#troubleshooting}

- **No traffic, or the device can't connect:** most often the Server address was mistyped. Compare it digit by digit with step 4. Also allow JoesProxy in the macOS firewall.
- **The link only downloads a file:** only Safari shows the install prompt. Open the link in Safari, or use AirDrop.
- **HTTPS pages fail after installing:** full trust is still off. Repeat step 3.
- **Some apps never appear:** the proxy covers Wi-Fi only, not cellular. Apps that pin certificates or skip the system proxy can't be inspected.
