import Combine
import Foundation

enum SetupReadinessStatus: String, Codable, Sendable {
    case notStarted, working, needsYourAction, verified, needsAttention, skipped, stale

    static func summary(_ stages: [Self]) -> Self {
        guard !stages.isEmpty else { return .notStarted }
        if stages.allSatisfy({ $0 == .verified }) { return .verified }
        if stages.allSatisfy({ $0 == .verified || $0 == .skipped }) { return .skipped }
        return .needsAttention
    }
}

struct SetupReadinessRow: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let stage: String
    let title: String
    let status: SetupReadinessStatus
    let detail: String
}

/// Shared host facts and operations. Reads do not unlock Keychain or construct the inspector.
@MainActor
final class SetupFlowCoordinator: ObservableObject {
    @Published private(set) var rows: [SetupReadinessRow] = []
    @Published private(set) var working = false
    @Published private(set) var certificateExpiringSoon = false
    @Published private(set) var message: String?
    @Published var httpOnly = false {
        didSet { if oldValue != httpOnly { invalidateChecks() } }
    }
    @Published var deviceSkipped = false
    @Published var agentSkipped = false
    @Published var target: MCPSetupReadinessTarget = .iOSiPadOS
    private var runtime: (any ProxyRuntime)?
    private var configuration: (any AppConfiguration)?
    private var readCertificate: (() async -> CertificateStatusSnapshot)?
    private var sessions: (() -> [SessionRecord])?
    private var captureEpoch: () -> UInt64 = { 0 }
    private var lastCaptureEpoch: UInt64?
    private var checksValidUntil: Date?
    private var observation: AnyCancellable?
    private var certificateFingerprint: String?
    private var certificateHealth: String?
    private var checks: [String: SetupReadinessRow] = [:]
    private var revision = UUID()
    private var targetProbe: (probe: SetupTrafficProbe, target: MCPSetupReadinessTarget, revision: UUID, expiry: Date)?
    @Published private(set) var targetProbeURL: String?
    private var refreshGeneration = 0
    private var now: () -> Date = Date.init
    init(now: @escaping () -> Date = Date.init) { self.now = now }
    var sendProbe: (SetupTrafficProbe, UInt16) async throws -> Int = { try await $0.send(port: $1) }

    func configure(configuration: any AppConfiguration, runtime: any ProxyRuntime,
                   readCertificate: @escaping () async -> CertificateStatusSnapshot,
                   sessions: @escaping () -> [SessionRecord],
                   captureEpoch: @escaping () -> UInt64 = { 0 }) {
        self.configuration = configuration
        self.runtime = runtime
        self.readCertificate = readCertificate
        self.sessions = sessions
        self.captureEpoch = captureEpoch
        observation = runtime.statePublisher.removeDuplicates().sink { [weak self] _ in
            guard let self else { return }
            self.invalidateChecks()
            Task { await self.refresh() }
        }
    }

    var port: UInt16 { configuration?.proxyPort ?? 9090 }
    var isRunning: Bool {
        if case .running = runtime?.currentState { return true }
        return false
    }
    var hasHTTPS: Bool { rows.first { $0.id == "certificate.trust" }?.status == .verified
        && rows.first { $0.id == "certificate.validity" }?.status == .verified
        && rows.first { $0.id == "certificate.key" }?.status == .verified }
    var projectedRows: [SetupReadinessRow] {
        rows.map { row in
            guard row.stage == "certificate" && httpOnly else { return row }
            return .init(id: row.id, stage: row.stage, title: row.title, status: .skipped,
                detail: "HTTP-only setup selected. HTTPS inspection is not verified.")
        }
    }
    func stageStatus(_ stage: String) -> SetupReadinessStatus {
        if stage == "certificate" && httpOnly { return .skipped }
        if stage == "devices" && deviceSkipped { return .skipped }
        if stage == "mcpCLI" && agentSkipped { return .skipped }
        let selected = rows.filter { $0.stage == stage }
        guard !selected.isEmpty else { return .notStarted }
        for state in [SetupReadinessStatus.working, .needsAttention, .stale, .needsYourAction, .notStarted] {
            if selected.contains(where: { $0.status == state }) { return state }
        }
        return selected.allSatisfy { $0.status == .verified } ? .verified : .skipped
    }

    func selectTarget(_ target: MCPSetupReadinessTarget) {
        guard self.target != target else { return }
        self.target = target
        deviceSkipped = false
        targetProbe = nil
        targetProbeURL = nil
    }

    func prepareTargetCheck() throws {
        guard isRunning else { throw failure("Start the proxy before checking the target.") }
        let probe = SetupTrafficProbe(kind: httpOnly ? .http : .https, nonce: UUID())
        targetProbe = (probe, target, revision, now().addingTimeInterval(300))
        targetProbeURL = probe.url
        deviceSkipped = false
    }

    func invalidateChecks() {
        revision = UUID()
        checks = checks.mapValues { .init(id: $0.id, stage: $0.stage, title: $0.title, status: .stale,
            detail: "Setup changed. Run a fresh check.") }
    }

    func refresh() async {
        guard let readCertificate, let runtime else { return }
        if lastCaptureEpoch != captureEpoch() {
            lastCaptureEpoch = captureEpoch()
            invalidateChecks()
        }
        if let expiry = checksValidUntil, expiry <= now() {
            checksValidUntil = nil
            invalidateChecks()
        }
        refreshGeneration += 1
        let generation = refreshGeneration
        let certificate = await readCertificate()
        guard generation == refreshGeneration else { return }
        let fingerprint = certificate.rootCertificate.map { ProfileSnapshotFactory.certificateFingerprint(from: $0.certificateData) }
        if fingerprint != certificateFingerprint {
            certificateFingerprint = fingerprint
            invalidateChecks()
        }
        let validity = certificate.rootCertificate.flatMap { CertificateValidity.dates(fromDER: $0.certificateData) }
        let valid = validity.map { $0.notBefore <= now() && $0.notAfter > now() } ?? false
        let expiring = validity.map { $0.notAfter.timeIntervalSince(now()) <= 30 * 86400 } ?? false
        let present = certificate.rootCertificate != nil
        certificateExpiringSoon = valid && expiring
        let accessible = certificate.rootCertificate?.privateKeyData != nil
        let trusted: Bool
        let installed: Bool
        switch certificate.trustStatus {
        case .installed: trusted = true; installed = true
        case .trustRequired: trusted = false; installed = true
        default: trusted = false; installed = false
        }
        let health = "\(valid)-\(trusted)-\(accessible)"
        if certificateHealth != health { certificateHealth = health; invalidateChecks() }
        var result: [SetupReadinessRow] = [
            .init(id: "certificate.validity", stage: "certificate", title: "Certificate present and valid",
                  status: valid ? .verified : .needsAttention,
                  detail: !present ? "Create a certificate to inspect HTTPS." : !valid ? "Certificate is expired, not yet valid or unreadable. Repair it before HTTPS inspection." :
                    expiring ? "Valid, but expires within 30 days. Plan a renewal." : "Certificate dates are valid."),
            .init(id: "certificate.key", stage: "certificate", title: "Signing key accessible",
                  status: accessible ? .verified : .needsYourAction,
                  detail: accessible ? "JoesProxy can use its signing key." : "macOS may ask to let JoesProxy read its key. Enter passwords only in the system dialog."),
            .init(id: "certificate.install", stage: "certificate", title: "Installed on this Mac",
                  status: installed ? .verified : .needsYourAction,
                  detail: "Installation makes the certificate available to this Mac; it does not grant trust."),
            .init(id: "certificate.trust", stage: "certificate", title: "Trusted on this Mac",
                  status: trusted && valid ? .verified : .needsYourAction,
                  detail: "Trust allows HTTPS inspection. It is separate from signing-key access and other devices' trust.")
        ]
        let state = runtime.currentState
        let actualPort: UInt16? = { if case .running(let value) = state { value } else { nil } }()
        let listener: SetupReadinessStatus
        if case .failed = state { listener = .needsAttention }
        else if let actualPort, actualPort != port { listener = .stale }
        else { listener = state.isTransitioning ? .working : isRunning ? .verified : .notStarted }
        result.append(.init(id: "proxy.listener", stage: "proxy", title: isRunning ? "Started — listening on port \(actualPort ?? port)" : "Start the proxy",
                            status: listener, detail: message ?? "The proxy receives traffic routed to this Mac."))
        for kind in SetupTrafficProbe.Kind.allCases where !httpOnly || kind == .http {
            result.append(checks[kind.rawValue] ?? .init(id: "verify.\(kind.rawValue)", stage: "verifyCapture",
                title: kind == .http ? "HTTP forwarding" : "HTTPS inspection", status: .notStarted,
                detail: "Run a fresh, matched test request. Previous capture traffic is not verification."))
        }
        let challenge = targetProbe
        let current = challenge.map {
            $0.revision == revision && $0.target == target && $0.expiry > now() && actualPort == port
        } ?? false
        let observed = current && (sessions?().contains { row in
            guard let challenge else { return false }
            return challenge.probe.matches(method: row.request.method, host: row.request.host,
                scheme: row.request.scheme.rawValue, path: row.request.path,
                inspection: row.request.inspectionKind.rawValue, status: row.response?.statusCode, clientStatus: 200)
        } ?? false)
        result.append(.init(id: "device.target", stage: "devices", title: "Selected target: \(target.rawValue)",
                            status: deviceSkipped ? .skipped : observed ? .verified : challenge != nil && !current ? .stale : .needsYourAction,
                            detail: observed ? "The device test request was captured. This verifies the request, not every app or the device’s OS settings." :
                                "Use a temporary test link to check this device’s connection. Downloading a profile does not verify the connection."))
        rows = result
    }

    func validatePort(_ draft: String) -> UInt16? {
        guard (1...5).contains(draft.utf8.count), draft.utf8.allSatisfy({ (48...57).contains($0) }),
              let value = UInt16(draft), value > 0,
              !(configuration?.authorizedLoopbackMapRemotePorts.contains(Int(value)) ?? false),
              value == port || ReservedListenerRegistry.shared.conflictsWithPort(Int(value)) == nil else { return nil }
        return value
    }

    func updatePort(_ value: UInt16, authorize: () throws -> Void = {}) async throws {
        guard !working, let runtime, let configuration, !runtime.currentState.isTransitioning,
              validatePort(String(value)) != nil else { throw failure("Port update is unavailable or invalid.") }
        try authorize()
        if value == port { return }
        working = true
        defer { working = false }
        let previous = port
        let restart = isRunning
        invalidateChecks()
        if restart { await runtime.stop() }
        do {
            guard !restart || runtime.currentState == .stopped else { throw failure("The listener could not stop.") }
            try authorize()
            try Task.checkCancellation()
            configuration.proxyPort = value
            if restart {
                await runtime.start()
                guard runtime.currentState == .running(port: value) else { throw failure("The new port could not start.") }
            }
            try authorize()
            message = restart ? "Updated and listening on port \(value)." : "Port saved for the next start."
        } catch {
            await runtime.stop()
            configuration.proxyPort = previous
            if restart { await runtime.start() }
            let recovery = restart && runtime.currentState != .running(port: previous)
                ? "Update and restoration failed. Proxy is not verified running. Restore this Mac's routing before continuing."
                : "Update failed; restored the previous port \(previous)."
            message = recovery
            await refresh()
            throw failure(recovery)
        }
        await refresh()
    }

    func start(authorize: () throws -> Void = {}) async throws {
        guard !working, let runtime else { throw failure("Setup is already working.") }
        try authorize()
        working = true
        defer { working = false }
        await runtime.start()
        try authorize()
        guard runtime.currentState == .running(port: port) else { throw failure("Proxy did not start on the configured port. Check the port and permissions.") }
        message = "Started — listening on port \(port)."
        await refresh()
    }

    func stop(authorize: () throws -> Void = {}) async throws {
        guard !working, let runtime else { throw failure("Setup is already working.") }
        try authorize()
        working = true
        defer { working = false }
        await runtime.stop()
        guard runtime.currentState == .stopped else { throw failure("Proxy did not stop. Inspect runtime and routing status.") }
        try authorize()
        message = "Proxy stopped. Restore any target routing you changed manually."
        await refresh()
    }

    func verify(includeHTTPS: Bool, authorize: () throws -> Void = {}) async throws {
        message = nil
        await refresh()
        guard !working, runtime?.currentState == .running(port: port), let sessions else { throw failure("Start the proxy on its configured port before testing.") }
        try authorize()
        working = true
        defer { working = false }
        checks.removeAll()
        checksValidUntil = nil
        let expected = revision
        let expectedCaptureEpoch = captureEpoch()
        let expectedPort = port
        for kind in includeHTTPS ? SetupTrafficProbe.Kind.allCases : [.http] {
            try authorize()
            let probe = SetupTrafficProbe(kind: kind, nonce: UUID())
            let title = kind == .http ? "HTTP forwarding" : "HTTPS inspection"
            if kind == .https && !hasHTTPS {
                checks[kind.rawValue] = .init(id: "verify.https", stage: "verifyCapture", title: title,
                    status: .needsYourAction, detail: "Review the certificate or select HTTP only before testing HTTPS.")
                await refresh()
                return
            }
            checks[kind.rawValue] = .init(id: "verify.\(kind.rawValue)", stage: "verifyCapture", title: title, status: .working, detail: "Checking…")
            await refresh()
            do {
                let status = try await sendProbe(probe, expectedPort)
                try authorize()
                try Task.checkCancellation()
                guard revision == expected, captureEpoch() == expectedCaptureEpoch, port == expectedPort, isRunning else { throw failure("Setup changed during verification. Run again.") }
                var matched = false
                for attempt in 0..<12 {
                    matched = sessions().contains { row in
                        probe.matches(method: row.request.method, host: row.request.host, scheme: row.request.scheme.rawValue,
                                      path: row.request.path, inspection: row.request.inspectionKind.rawValue,
                                      status: row.response?.statusCode, clientStatus: status)
                    }
                    if matched { break }
                    if attempt < 11 { try await Task.sleep(for: .milliseconds(200)) }
                }
                try authorize()
                guard revision == expected, captureEpoch() == expectedCaptureEpoch else { throw failure("Setup changed during verification.") }
                checksValidUntil = now().addingTimeInterval(300)
                checks[kind.rawValue] = .init(id: "verify.\(kind.rawValue)", stage: "verifyCapture", title: title,
                    status: matched ? .verified : .needsAttention,
                    detail: matched ? "Fresh request and captured response agree." : "No matching captured response. Check routing and HTTPS inspection.")
            } catch {
                checks[kind.rawValue] = .init(id: "verify.\(kind.rawValue)", stage: "verifyCapture", title: title,
                    status: .needsAttention, detail: error.localizedDescription)
                await refresh()
                throw error
            }
        }
        await refresh()
    }

    private func failure(_ text: String) -> MCPStructuredError { .init(code: .policyDenied, message: text) }
}
