# macOS setup guide

Revision 2026-12-06: One checklist.

## Scope and evidence {#safety}

These explanations accompany the stateful setup controls in the app. Read the core setup topic first. Commands, addresses, ports, certificate state and recovery actions come from current app state, not this prose. Profile download is not proof of installation or trust. Captured traffic proves routing only for the observed request; verify HTTPS inspection separately. Obtain authorization before changing routing or trust, and restore the target's normal configuration when finished.

## How the guide works {#overview}

**Set Up HTTPS on This Mac** lets JoesProxy inspect HTTPS traffic from apps on this Mac. It is one checklist of four steps. JoesProxy reads the keychain to check each step, so no confirmations are needed.

## Step 1: Create the root certificate {#create}

Creates the JoesProxy Root CA on this Mac. Nothing is installed or trusted yet. If the certificate exists but its signing key is locked, macOS asks for your login password so JoesProxy can use the key. That is a different macOS action from trusting the certificate.

## Step 2: Install it in the login keychain {#install}

Adds the certificate to your login keychain. It is not trusted until step 3.

## Step 3: Trust the certificate {#trust}

HTTPS inspection won't work until the certificate is set to Always Trust. macOS asks for your login password, then changes the trust setting. To do it by hand, open Keychain Access, select the login keychain and Certificates, double-click the certificate, open Trust, set **When using this certificate** to Always Trust, close the window, then click **Refresh Status**.

## Step 4: Check traffic from this Mac {#check-traffic}

Opens a test page in your browser and watches JoesProxy for its request for 15 seconds. This checks routing from this Mac over plain HTTP; it does not test HTTPS inspection or any other device.

## Troubleshooting {#troubleshooting}

If the check finds nothing, make sure the proxy is running and this Mac's traffic goes through it. If trust doesn't change, click Refresh Status. Old or duplicate certificates can be cleared with Reset Certificate State in the full certificate tools.
