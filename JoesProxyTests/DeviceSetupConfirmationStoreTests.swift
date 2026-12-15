import XCTest
@testable import JoesProxy

@MainActor
final class DeviceSetupConfirmationStoreTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "DeviceSetupConfirmationStoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        defaults = nil
        super.tearDown()
    }

    private let trust = DeviceSetupConfirmationContext(certificateFingerprint: "AA:BB")
    private let proxy = DeviceSetupConfirmationContext(proxyHost: "192.0.2.10", proxyPort: 9090)

    func testConfirmationSurvivesReopening() {
        let date = Date(timeIntervalSince1970: 1_000)
        let store = DeviceSetupConfirmationStore(defaults: defaults, now: { date })
        store.confirm(.iosCertificateTrusted, context: trust)
        store.confirm(.iosProxyConfigured, context: proxy)

        let reopened = DeviceSetupConfirmationStore(defaults: defaults)
        XCTAssertEqual(reopened.state(.iosCertificateTrusted, context: trust), .confirmed(date))
        XCTAssertEqual(reopened.state(.iosProxyConfigured, context: proxy), .confirmed(date))
        XCTAssertEqual(reopened.state(.iosProfileInstalled, context: trust), .notConfirmed)
    }

    func testNewCertificateMakesTrustStale() {
        let store = DeviceSetupConfirmationStore(defaults: defaults)
        store.confirm(.iosCertificateTrusted, context: trust)
        let newCertificate = DeviceSetupConfirmationContext(certificateFingerprint: "CC:DD")
        guard case .stale = store.state(.iosCertificateTrusted, context: newCertificate) else {
            return XCTFail("A different certificate should make trust stale")
        }
    }

    func testNewAddressOrPortMakesProxyStale() {
        let store = DeviceSetupConfirmationStore(defaults: defaults)
        store.confirm(.iosProxyConfigured, context: proxy)
        for changed in [DeviceSetupConfirmationContext(proxyHost: "192.0.2.11", proxyPort: 9090),
                        DeviceSetupConfirmationContext(proxyHost: "192.0.2.10", proxyPort: 9091)] {
            guard case .stale = store.state(.iosProxyConfigured, context: changed) else {
                return XCTFail("Changed proxy context \(changed) should be stale")
            }
        }
    }

    func testSavedPreferencesHoldNoAddressOrFingerprint() throws {
        let store = DeviceSetupConfirmationStore(defaults: defaults)
        store.confirm(.iosCertificateTrusted, context: trust)
        store.confirm(.iosProxyConfigured, context: proxy)
        let data = try XCTUnwrap(defaults.data(forKey: DeviceSetupConfirmationStore.defaultsKey))
        let saved = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(saved.contains("192.0.2.10"))
        XCTAssertFalse(saved.contains("AA:BB"))
    }

    func testClearRemovesConfirmationAcrossReopening() {
        let store = DeviceSetupConfirmationStore(defaults: defaults)
        store.confirm(.tvosCertificateTrusted, context: trust)
        store.clear(.tvosCertificateTrusted)
        XCTAssertEqual(DeviceSetupConfirmationStore(defaults: defaults)
            .state(.tvosCertificateTrusted, context: trust), .notConfirmed)
    }

    func testConfirmedStepIsDoneButNotVerified() {
        let state = DeviceSetupStepState(.confirmed(Date()))
        XCTAssertTrue(state.isDone)
        XCTAssertEqual(state.label, "Done — you confirmed")
        XCTAssertNotEqual(state.symbol, DeviceSetupStepState.verified("Ready").symbol)
        XCTAssertFalse(DeviceSetupStepState(.stale(Date())).isDone)
    }

    func testEverySetupExampleIsBundled() {
        let examples = iOSSetupWalkthroughView.installExamples + iOSSetupWalkthroughView.trustExamples
            + iOSSetupWalkthroughView.proxyExamples + iOSSetupWalkthroughView.mistakeExamples
        for example in examples {
            XCTAssertNotNil(example.image, "Missing bundled example \(example.resourceName).jpg")
        }
    }
}
