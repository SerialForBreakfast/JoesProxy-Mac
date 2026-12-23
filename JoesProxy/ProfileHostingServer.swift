//
//  ProfileHostingServer.swift
//  JoesProxy
//
//  On-demand HTTP server that serves the root CA certificate and iOS trust profile over the
//  local network. Intended to run only while a device setup walkthrough is presented.
//
//  Lifecycle:
//  - start(port:) — binds on 0.0.0.0:<port> via NWListener, resolves the LAN-reachable URL
//  - stop()       — cancels the listener, releases the port, clears serverURL
//
//  Endpoints:
//  - GET /                    → HTML landing page with download links. Opened in a browser
//                                other than Safari, it adds an "Open in Safari" button, since
//                                only Safari installs a .mobileconfig.
//  - GET /profile.mobileconfig → .mobileconfig trust profile (application/x-apple-aspen-config),
//                                served with an explicit Content-Disposition filename so a
//                                browser/OS that falls back to extension-based recognition (no
//                                Safari-specific download interception, e.g. Chrome on iOS) still
//                                saves a correctly-named, correctly-typed .mobileconfig file.
//  - GET /profile              → same response as /profile.mobileconfig; kept for backward
//                                compatibility with anything that already links the bare path.
//  - GET /cert                → DER root certificate bytes (application/x-x509-ca-cert)
//

import Foundation
import Network
import os

/// An on-demand HTTP server that serves the JoesProxy root CA certificate and iOS trust profile
/// over the local network.
///
/// Create one instance, call ``start(port:)`` when the device setup walkthrough opens, and
/// ``stop()`` when the walkthrough is dismissed. ``serverURL`` reflects the reachable base URL
/// while the server is running.
///
/// The server uses a simple HTTP/1.0-style model: one request per connection, no keep-alive.
/// This is appropriate for file download from Safari on a local network.
actor ProfileHostingServer {

    // MARK: - Errors

    enum ServerError: LocalizedError {
        case bindFailed(String)

        var errorDescription: String? {
            switch self {
            case .bindFailed(let reason):
                return "Profile server could not start: \(reason)"
            }
        }
    }

    // MARK: - Properties

    /// The base URL for the running server, e.g. `http://192.168.1.5:8765`.
    /// `nil` when the server is not running.
    private(set) var serverURL: URL?

    private let certificateAuthority: any CertificateAuthorityProviding
    private let profileExporter: any IOSDeviceTrustProfileExporting
    private var listener: NWListener?
    private let logger = Logger(subsystem: "com.JoesProxyApp.ProfileServer", category: "ProfileHostingServer")

    /// Called once when the trust profile is successfully served (first request only).
    /// Invoked from within the actor's isolation; dispatch to MainActor in the handler if needed.
    private var profileServedHandler: (@Sendable () -> Void)?

    func setProfileServedHandler(_ handler: @escaping @Sendable () -> Void) {
        profileServedHandler = handler
    }

    // MARK: - Init

    init(
        certificateAuthority: any CertificateAuthorityProviding,
        profileExporter: any IOSDeviceTrustProfileExporting
    ) {
        self.certificateAuthority = certificateAuthority
        self.profileExporter = profileExporter
    }

    // MARK: - Lifecycle

    /// Starts the profile server on the given port, binding to all local interfaces.
    ///
    /// If the server is already running this is a no-op. Calling `start` again after `stop`
    /// is safe.
    ///
    /// - Parameter port: TCP port. Defaults to 8765 to avoid conflict with the proxy listener.
    /// - Throws: ``ServerError/bindFailed(_:)`` if the port cannot be acquired.
    func start(port: UInt16 = 8765, host: String? = nil) async throws {
        guard listener == nil else {
            logger.info("Profile server start requested but already running on port \(port)")
            return
        }

        guard let networkPort = NWEndpoint.Port(rawValue: port) else {
            throw ServerError.bindFailed("Invalid port \(port)")
        }

        let newListener: NWListener
        do {
            newListener = try NWListener(using: .tcp, on: networkPort)
        } catch {
            throw ServerError.bindFailed(error.localizedDescription)
        }

        let networkInfo = LocalNetworkInfo.current()
        let resolvedHost = host ?? networkInfo.bonjourName ?? networkInfo.lanIP ?? "127.0.0.1"
        serverURL = URL(string: "http://\(resolvedHost):\(port)")

        newListener.newConnectionHandler = { [weak self] connection in
            Task { [weak self] in
                await self?.handleConnection(connection)
            }
        }

        newListener.stateUpdateHandler = { [weak self] state in
            Task { [weak self] in
                await self?.listenerDidChangeState(state)
            }
        }

        newListener.start(queue: .global(qos: .utility))
        listener = newListener
        logger.info("Profile server started — \(self.serverURL?.absoluteString ?? "(unknown URL)")")
    }

    /// Stops the profile server and releases the port.
    func stop() {
        listener?.cancel()
        listener = nil
        serverURL = nil
        logger.info("Profile server stopped")
    }

    // MARK: - Listener State

    private func listenerDidChangeState(_ state: NWListener.State) {
        switch state {
        case .failed(let error):
            logger.error("Profile server listener failed: \(error.localizedDescription)")
            listener?.cancel()
            listener = nil
            serverURL = nil
        case .cancelled:
            listener = nil
            serverURL = nil
        default:
            break
        }
    }

    // MARK: - Connection Handling

    private func handleConnection(_ connection: NWConnection) async {
        connection.start(queue: .global(qos: .utility))
        let requestData = await receiveData(from: connection)
        let requestText = String(data: requestData, encoding: .utf8) ?? ""
        let path = extractPath(from: requestText)
        logger.debug("Profile server: request path '\(path)'")
        let response = buildResponse(for: path, requestText: requestText)
        await send(response, on: connection)
        connection.cancel()
    }

    private func receiveData(from connection: NWConnection) async -> Data {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { data, _, _, _ in
                continuation.resume(returning: data ?? Data())
            }
        }
    }

    private func send(_ data: Data, on connection: NWConnection) async {
        await withCheckedContinuation { continuation in
            connection.send(content: data, completion: .contentProcessed { _ in
                continuation.resume()
            })
        }
    }

    // MARK: - Request Parsing

    private func extractPath(from request: String) -> String {
        // First line of an HTTP request is "METHOD /path HTTP/version"
        guard let firstLine = request.components(separatedBy: "\r\n").first,
              firstLine.contains(" ") else {
            return "/"
        }
        let parts = firstLine.components(separatedBy: " ")
        guard parts.count >= 2 else { return "/" }
        // Strip query string
        let rawPath = parts[1]
        return rawPath.components(separatedBy: "?").first ?? rawPath
    }

    // MARK: - Response Building

    private func buildResponse(for path: String, requestText: String) -> Data {
        switch path {
        case "/profile.mobileconfig", "/profile":
            return profileResponse()
        case "/cert":
            return certResponse()
        default:
            return landingPageResponse(userAgent: Self.headerValue("User-Agent", in: requestText),
                                       host: Self.headerValue("Host", in: requestText))
        }
    }

    /// The value of one request header, matched case-insensitively.
    static func headerValue(_ name: String, in request: String) -> String? {
        let prefix = name.lowercased() + ":"
        for line in request.components(separatedBy: "\r\n").dropFirst() {
            if line.isEmpty { break }
            if line.lowercased().hasPrefix(prefix) {
                return line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            }
        }
        return nil
    }

    /// Whether the page was opened in a browser that can't install profiles. iOS installs a
    /// `.mobileconfig` only from Safari; Chrome, Firefox, Edge and in-app browsers just save the file.
    static func isNonSafariBrowser(userAgent: String?) -> Bool {
        guard let userAgent else { return false }
        let otherBrowsers = ["CriOS", "FxiOS", "EdgiOS", "OPT/", "OPiOS", "GSA/", "DuckDuckGo", "Brave",
                             "FBAN", "FBAV", "Instagram", "LinkedInApp", "Twitter", "Line/"]
        if otherBrowsers.contains(where: userAgent.contains) { return true }
        let isIOS = userAgent.contains("iPhone") || userAgent.contains("iPad") || userAgent.contains("iPod")
        return isIOS && !userAgent.contains("Safari/")
    }

    /// A link that asks iOS to open this page in Safari. Only for a host made of address characters.
    static func safariLink(forHost host: String?) -> String? {
        guard let host, !host.isEmpty,
              host.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || ".-:[]".unicodeScalars.contains($0) })
        else { return nil }
        return "x-safari-http://\(host)/"
    }

    /// "iPhone" or "iPad" from the user agent, for the page's wording. Never the raw header.
    static func deviceName(userAgent: String?) -> String {
        guard let userAgent else { return "device" }
        if userAgent.contains("iPad") { return "iPad" }
        if userAgent.contains("iPhone") || userAgent.contains("iPod") { return "iPhone" }
        return "device"
    }

    /// The certificate setup page, laid out like Guided Setup & Repair: one step per row, each
    /// saying what to do and what happens next. Downloading or installing the profile doesn't
    /// verify anything; the check happens on the Mac.
    static func landingPageHTML(userAgent: String?, host: String?) -> String {
        let device = deviceName(userAgent: userAgent)
        let inSafari = !isNonSafariBrowser(userAgent: userAgent)
        var safariStep = ""
        if !inSafari {
            let link = safariLink(forHost: host)
            let address = link.map { String($0.dropFirst("x-safari-".count)) }
            let button = link.map { "<a class=\"button\" href=\"\($0)\">Open in Safari</a>" } ?? ""
            let copy = address.map { "If nothing happens, copy <b>\($0)</b> into Safari." } ?? "Open this page in Safari."
            safariStep = """
            <section class="step attention">
              <div class="marker" aria-hidden="true">!</div>
              <div class="body">
                <h2>Open this page in Safari</h2>
                <p>Only Safari can install the profile. In this browser, the download is saved as a file and does nothing.</p>
                \(button)
                <p class="note">\(copy)</p>
                <p class="note">Or, on your Mac, click <b>Send with AirDrop</b> in JoesProxy. AirDrop does not need Safari.</p>
              </div>
            </section>
            """
        }
        let downloadAction = inSafari
            ? "<a class=\"button\" href=\"/profile.mobileconfig\">Download profile</a>"
            : "<span class=\"button disabled\" aria-disabled=\"true\">Download profile</span>"
        return """
        <!DOCTYPE html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
        <meta name="color-scheme" content="light dark">
        <title>Trust JoesProxy on this \(device)</title>
        <style>
        :root { --bg: #f2f2f7; --card: #fff; --text: #1c1c1e; --secondary: #6c6c70; --accent: #007aff;
                --line: #d1d1d6; --warn: #b25000; --warn-bg: #fff4e5; }
        @media (prefers-color-scheme: dark) {
          :root { --bg: #000; --card: #1c1c1e; --text: #f2f2f7; --secondary: #98989f; --accent: #0a84ff;
                  --line: #38383a; --warn: #ff9f0a; --warn-bg: #2c2112; }
        }
        * { box-sizing: border-box; }
        body { font: -apple-system-body; font-family: -apple-system, system-ui, sans-serif; margin: 0;
               background: var(--bg); color: var(--text); -webkit-text-size-adjust: 100%; }
        main { max-width: 560px; margin: 0 auto; padding: 28px 18px calc(32px + env(safe-area-inset-bottom)); }
        header p { color: var(--secondary); margin: 4px 0 0; }
        h1 { font-size: 1.6em; line-height: 1.2; margin: 0; }
        h2 { font-size: 1.05em; margin: 0 0 4px; }
        p { margin: 0 0 8px; line-height: 1.4; }
        .steps { margin-top: 22px; display: grid; gap: 12px; }
        .step { display: flex; gap: 14px; background: var(--card); border-radius: 14px; padding: 16px; }
        .marker { flex: none; width: 30px; height: 30px; border-radius: 50%; border: 2px solid var(--accent);
                  color: var(--accent); font-weight: 700; display: grid; place-items: center; }
        .body { flex: 1; min-width: 0; }
        .next { color: var(--secondary); }
        .button { display: block; margin: 10px 0 8px; padding: 13px 16px; border-radius: 12px; background: var(--accent);
                  color: #fff; text-align: center; font-weight: 600; text-decoration: none; }
        .button.disabled { background: var(--line); color: var(--secondary); }
        .attention { background: var(--warn-bg); }
        .attention .marker { border-color: var(--warn); color: var(--warn); }
        .note { font-size: 0.9em; color: var(--secondary); }
        details { margin-top: 22px; color: var(--secondary); }
        summary { cursor: pointer; }
        details a { color: var(--accent); }
        </style>
        </head>
        <body>
        <main>
        <header>
          <h1>Trust JoesProxy on this \(device)</h1>
          <p>So JoesProxy on your Mac can show this \(device)'s HTTPS traffic.</p>
        </header>
        <div class="steps">
        \(safariStep)
        <section class="step">
          <div class="marker" aria-hidden="true">1</div>
          <div class="body">
            <h2>Download the profile</h2>
            <p>Gets the JoesProxy certificate profile. Nothing is installed yet.</p>
            \(downloadAction)
            <p class="next">Next: Safari asks to allow a configuration profile. Tap <b>Allow</b>, then <b>Close</b>.</p>
          </div>
        </section>
        <section class="step">
          <div class="marker" aria-hidden="true">2</div>
          <div class="body">
            <h2>Install it in Settings</h2>
            <p>Open <b>Settings</b> and tap <b>Profile Downloaded</b> near the top. Tap <b>Install</b> and enter your passcode.</p>
            <p class="next">Not there? Look in Settings &gt; General &gt; VPN &amp; Device Management.</p>
          </div>
        </section>
        <section class="step">
          <div class="marker" aria-hidden="true">3</div>
          <div class="body">
            <h2>Turn on full trust</h2>
            <p>In Settings &gt; General &gt; About &gt; <b>Certificate Trust Settings</b>, turn on <b>JoesProxy Root CA</b>.</p>
            <p class="next">Without this, apps still refuse HTTPS connections through JoesProxy.</p>
          </div>
        </section>
        <section class="step">
          <div class="marker" aria-hidden="true">4</div>
          <div class="body">
            <h2>Check it on your Mac</h2>
            <p>Back in JoesProxy, choose <b>Check again</b>. Installing the profile doesn't prove it works; the Mac checks a fresh request from this \(device).</p>
          </div>
        </section>
        </div>
        <details>
          <summary>Need the certificate file instead?</summary>
          <p><a href="/cert">Download JoesProxy Root CA (.cer)</a>. For tools that import a certificate directly. Most people should use the profile above.</p>
        </details>
        </main>
        </body>
        </html>
        """
    }

    private func profileResponse() -> Data {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("joesproxy-profile-\(UUID().uuidString)")
            .appendingPathExtension("mobileconfig")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        do {
            try profileExporter.exportTrustProfile(to: tempURL)
            let profileData = try Data(contentsOf: tempURL)
            logger.info("Profile server: serving trust profile (\(profileData.count) bytes)")
            profileServedHandler?()
            profileServedHandler = nil  // fire once per server session
            return httpResponse(
                status: "200 OK",
                contentType: "application/x-apple-aspen-config",
                filename: "JoesProxy.mobileconfig",
                body: profileData
            )
        } catch {
            logger.error("Profile server: profile generation failed — \(error.localizedDescription)")
            return errorResponse(message: "Certificate not ready: \(error.localizedDescription)")
        }
    }

    private func certResponse() -> Data {
        guard let identity = certificateAuthority.currentRootCertificate() else {
            logger.warning("Profile server: certificate requested but unavailable")
            return errorResponse(message: "Certificate not available. Complete HTTPS setup first.")
        }
        logger.info("Profile server: serving root certificate (\(identity.certificateData.count) bytes)")
        return httpResponse(
            status: "200 OK",
            contentType: "application/x-x509-ca-cert",
            filename: "JoesProxy-Root-CA.cer",
            body: identity.certificateData
        )
    }

    private func landingPageResponse(userAgent: String?, host: String?) -> Data {
        let html = Self.landingPageHTML(userAgent: userAgent, host: host)
        return httpResponse(
            status: "200 OK",
            contentType: "text/html; charset=utf-8",
            body: Data(html.utf8)
        )
    }

    private func errorResponse(message: String) -> Data {
        httpResponse(
            status: "503 Service Unavailable",
            contentType: "text/plain; charset=utf-8",
            body: Data(message.utf8)
        )
    }

    /// - Parameter filename: When present, sent as `Content-Disposition: attachment;
    ///   filename="..."`. Safari's install-profile interception keys off `Content-Type` alone and
    ///   doesn't need this, but any client that falls back to extension-based type recognition —
    ///   a non-Safari browser saving to Files, or a generic download tool — needs an explicit,
    ///   correctly-suffixed filename to have any chance of the OS recognizing the saved file as a
    ///   `.mobileconfig`/`.cer` afterward.
    private func httpResponse(status: String, contentType: String, filename: String? = nil, body: Data) -> Data {
        var headerLines = [
            "HTTP/1.1 \(status)",
            "Content-Type: \(contentType)"
        ]
        if let filename {
            headerLines.append("Content-Disposition: attachment; filename=\"\(filename)\"")
        }
        headerLines.append("Content-Length: \(body.count)")
        headerLines.append("Connection: close")
        headerLines.append("")
        headerLines.append("")
        var response = Data(headerLines.joined(separator: "\r\n").utf8)
        response.append(body)
        return response
    }
}
