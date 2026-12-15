# Simulator setup guide

Revision 2026-12-06: One checklist.

## Scope and evidence {#safety}

These explanations accompany the stateful setup controls in the app. Read the core setup topic first. Commands, addresses, ports, certificate state and recovery actions come from current app state, not this prose. Profile download is not proof of installation or trust. Captured traffic proves routing only for the observed request; verify HTTPS inspection separately. Obtain authorization before changing routing or trust, and restore the target's normal configuration when finished.

## How the guide works {#overview}

**Simulator Setup** routes a simulator's traffic through JoesProxy so you can inspect it. It is one checklist of four steps, and JoesProxy checks each one itself.

## Step 1: Pick a simulator {#pick}

Choose the booted simulator to set up. If it isn't booted, boot it in Simulator, then refresh. You can also paste a booted simulator's UDID from Terminal.

## Step 2: Install the certificate {#certificate}

Adds the JoesProxy Root CA to the selected simulator so HTTPS can be inspected. You can drag the certificate onto an open Simulator window, or run the simctl command shown. Then turn on full trust in the simulator: Settings > General > About > Certificate Trust Settings. JoesProxy checks the simulator's trust store when you return to the step.

## Step 3: Route traffic {#route}

The Simulator has no proxy settings of its own; it uses this Mac's system proxy. Turn on routing to point this Mac's proxy, and so the Simulator, at JoesProxy. Routing turns on when you start the proxy in JoesProxy. MCP and CLI can't start it. To do it by hand, open System Settings > Network > your connection > Details > Proxies, turn on Web Proxy (HTTP) and Secure Web Proxy (HTTPS), and use server 127.0.0.1 with the proxy port for both. A Simulator that was already open may need a restart to pick this up.

## Step 4: Test routing {#test}

Opens the verification URL in the simulator and waits for the request. This checks HTTP routing; HTTPS inspection needs the certificate from step 2. You can also open the URL in the simulator's Safari, or run the command, then look for the request in JoesProxy.

## Troubleshooting {#troubleshooting}

If no request arrives, make sure the proxy is running and routing is on, then restart Simulator. Apps that pin certificates or skip the system proxy can't be inspected. When you're done, turn routing off so this Mac's traffic goes direct again.
