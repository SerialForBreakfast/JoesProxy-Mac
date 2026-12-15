import XCTest
import Combine
@testable import JoesProxy

@MainActor
final class SetupFlowCoordinatorTests: XCTestCase {

    func testReadySeparatesOptionalSkipsFromFailures() {
        XCTAssertEqual(SetupReadinessStatus.summary([.verified, .verified]), .verified)
        XCTAssertEqual(SetupReadinessStatus.summary([.verified, .skipped]), .skipped)
        XCTAssertEqual(SetupReadinessStatus.summary([.stale, .skipped]), .needsAttention)
        XCTAssertEqual(SetupReadinessStatus.summary([]), .notStarted)
    }

    func testCaptureReplacementDuringProbeCannotPublishVerified() async throws {
        let suite = "setup-epoch-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = UserDefaultsAppConfiguration(userDefaults: defaults)
        let runtime = Runtime(); runtime.configuration = config
        var epoch: UInt64 = 0
        let flow = SetupFlowCoordinator()
        flow.configure(configuration: config, runtime: runtime,
            readCertificate: { .init(rootCertificate: nil, trustStatus: .notInstalled) },
            sessions: { [] }, captureEpoch: { epoch })
        try await flow.start()
        flow.sendProbe = { _, _ in epoch += 1; return 200 }
        do { try await flow.verify(includeHTTPS: false); XCTFail("Replaced source must invalidate verification") } catch {}
        XCTAssertNotEqual(flow.stageStatus("verifyCapture"), .verified)
    }


    func testCertificateExpiryRemovalTrustLossAndSkipsNeverBecomeFreshSuccess() async throws {
        let suite = "setup-state-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = UserDefaultsAppConfiguration(userDefaults: defaults)
        let runtime = Runtime(); runtime.configuration = config
        var instant = ISO8601DateFormatter().date(from: "2027-01-01T00:00:00Z")!
        var snapshot = CertificateStatusSnapshot(rootCertificate: UITestCertificateAuthority.demoIdentity, trustStatus: .installed)
        let flow = SetupFlowCoordinator(now: { instant })
        flow.configure(configuration: config, runtime: runtime, readCertificate: { snapshot }, sessions: { [] })
        await flow.refresh()
        XCTAssertEqual(flow.stageStatus("certificate"), .verified)
        XCTAssertEqual(flow.stageStatus("verifyCapture"), .notStarted)
        snapshot = .init(rootCertificate: UITestCertificateAuthority.demoIdentity, trustStatus: .trustRequired(reason: "removed"))
        await flow.refresh()
        XCTAssertNotEqual(flow.stageStatus("certificate"), .verified)
        snapshot = .init(rootCertificate: UITestCertificateAuthority.demoIdentity, trustStatus: .installed)
        instant = ISO8601DateFormatter().date(from: "2032-01-01T00:00:00Z")!
        await flow.refresh()
        XCTAssertFalse(flow.hasHTTPS)
        XCTAssertEqual(flow.rows.first { $0.id == "certificate.validity" }?.status, .needsAttention)
        snapshot = .init(rootCertificate: nil, trustStatus: .notInstalled)
        await flow.refresh()
        XCTAssertFalse(flow.hasHTTPS)
        flow.httpOnly = true; flow.deviceSkipped = true; flow.agentSkipped = true
        XCTAssertEqual(flow.stageStatus("certificate"), .skipped)
        XCTAssertEqual(flow.stageStatus("devices"), .skipped)
        flow.selectTarget(flow.target)
        XCTAssertTrue(flow.deviceSkipped, "Revisiting the same target must preserve an explicit device skip")
        XCTAssertEqual(flow.stageStatus("mcpCLI"), .skipped)
        XCTAssertTrue(flow.projectedRows.filter { $0.stage == "certificate" }.allSatisfy { $0.status == .skipped })
    }

    private final class Runtime: ProxyRuntime {
        let state = CurrentValueSubject<ProxyRuntimeState, Never>(.stopped)
        var currentState: ProxyRuntimeState { state.value }
        var statePublisher: AnyPublisher<ProxyRuntimeState, Never> { state.eraseToAnyPublisher() }
        var configuration: (any AppConfiguration)!
        var failures: Set<UInt16> = []
        var starts = 0
        var beforeStart: (() async -> Void)?
        func start() async {
            starts += 1
            await beforeStart?()
            state.send(failures.contains(configuration.proxyPort) ? .failed(message: "occupied") : .running(port: configuration.proxyPort))
        }
        func stop() async { state.send(.stopped) }
        func sdkEventServerStatus() async -> SDKEventServerStatus { .stopped }
    }
    func testDuplicatePortUpdateCannotInterleaveWithRestart() async throws {
        let suite = "setup-duplicate-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = UserDefaultsAppConfiguration(userDefaults: defaults)
        config.proxyPort = 19090
        let runtime = Runtime(); runtime.configuration = config
        let flow = SetupFlowCoordinator()
        flow.configure(configuration: config, runtime: runtime,
            readCertificate: { .init(rootCertificate: nil, trustStatus: .notInstalled) }, sessions: { [] })
        try await flow.start()
        let entered = expectation(description: "Restart entered")
        var release: CheckedContinuation<Void, Never>?
        runtime.beforeStart = {
            entered.fulfill()
            await withCheckedContinuation { release = $0 }
        }
        let operation = Task { try await flow.updatePort(19091) }
        await fulfillment(of: [entered], timeout: 2)
        do { try await flow.updatePort(19092); XCTFail("Concurrent update admitted") } catch {}
        release?.resume()
        try await operation.value
        XCTAssertEqual(config.proxyPort, 19091)
        XCTAssertEqual(runtime.currentState, .running(port: 19091))
        XCTAssertEqual(runtime.starts, 2)
    }
    func testPortValidationRestartRollbackAndFailureAreTruthful() async throws {
        let suite = "setup-flow-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let config = UserDefaultsAppConfiguration(userDefaults: defaults)
        config.proxyPort = 19090
        let runtime = Runtime(); runtime.configuration = config
        let flow = SetupFlowCoordinator()
        flow.configure(configuration: config, runtime: runtime,
            readCertificate: { .init(rootCertificate: nil, trustStatus: .notInstalled) }, sessions: { [] })
        XCTAssertNil(flow.validatePort("0")); XCTAssertNil(flow.validatePort("65536"))
        XCTAssertNil(flow.validatePort("+443"))
        XCTAssertNil(flow.validatePort("000443"))
        try await flow.updatePort(19091)
        XCTAssertEqual(config.proxyPort, 19091); XCTAssertEqual(runtime.starts, 0)
        try await flow.start()
        XCTAssertEqual(runtime.currentState, .running(port: 19091))
        runtime.failures = [19092]
        do { try await flow.updatePort(19092); XCTFail() } catch {}
        XCTAssertEqual(config.proxyPort, 19091)
        XCTAssertEqual(runtime.currentState, .running(port: 19091))
        runtime.failures.insert(19091)
        do { try await flow.updatePort(19092); XCTFail() } catch {}
        XCTAssertFalse(flow.isRunning)
        XCTAssertTrue(flow.message?.contains("restoration failed") == true)
        XCTAssertNotEqual(flow.stageStatus("proxy"), .verified)
    }
}
