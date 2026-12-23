import XCTest
@testable import JoesProxy

/// The QR code opens the landing page in the default browser. Only Safari installs the profile,
/// so other browsers get an "Open in Safari" button.
final class ProfileHostingLandingPageTests: XCTestCase {
    private let safari = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    private let chrome = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) CriOS/131.0 Mobile/15E148 Safari/604.1"
    private let inApp = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"

    func testSafariGetsThePlainPage() {
        XCTAssertFalse(ProfileHostingServer.isNonSafariBrowser(userAgent: safari))
        XCTAssertFalse(ProfileHostingServer.isNonSafariBrowser(userAgent: nil))
        let html = ProfileHostingServer.landingPageHTML(userAgent: safari, host: "mac.local:8765")
        XCTAssertFalse(html.contains("Open in Safari"))
        XCTAssertTrue(html.contains("/profile.mobileconfig"))
    }

    func testOtherBrowsersGetAnOpenInSafariButton() {
        for agent in [chrome, inApp] {
            XCTAssertTrue(ProfileHostingServer.isNonSafariBrowser(userAgent: agent))
            let html = ProfileHostingServer.landingPageHTML(userAgent: agent, host: "mac.local:8765")
            XCTAssertTrue(html.contains("href=\"x-safari-http://mac.local:8765/\">Open in Safari</a>"))
            XCTAssertTrue(html.contains("copy <b>http://mac.local:8765/</b> into Safari"))
            XCTAssertTrue(html.contains("<b>Send with AirDrop</b>"))
        }
    }

    func testUnsafeHostGetsNoLink() {
        XCTAssertNil(ProfileHostingServer.safariLink(forHost: "evil\"><script>"))
        XCTAssertNil(ProfileHostingServer.safariLink(forHost: nil))
        XCTAssertEqual(ProfileHostingServer.safariLink(forHost: "192.168.1.5:8765"), "x-safari-http://192.168.1.5:8765/")
        let html = ProfileHostingServer.landingPageHTML(userAgent: chrome, host: "evil\"><script>")
        XCTAssertFalse(html.contains("<script>"))
        XCTAssertTrue(html.contains("Open this page in Safari."))
    }

    func testThePageIsFourStepsEndingWithTheCheckOnTheMac() {
        let html = ProfileHostingServer.landingPageHTML(userAgent: safari, host: "mac.local:8765")
        XCTAssertTrue(html.contains("<title>Trust JoesProxy on this iPhone</title>"))
        for title in ["Download the profile", "Install it in Settings", "Turn on full trust", "Check it on your Mac"] {
            XCTAssertTrue(html.contains("<h2>\(title)</h2>"), title)
        }
        XCTAssertTrue(html.contains("href=\"/profile.mobileconfig\">Download profile</a>"))
        XCTAssertTrue(html.contains("<details>"), "the .cer download stays out of the way")
        XCTAssertEqual(ProfileHostingServer.deviceName(userAgent: "Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X)"), "iPad")
        XCTAssertEqual(ProfileHostingServer.deviceName(userAgent: nil), "device")
    }

    func testOtherBrowsersCantStartTheDownload() {
        let html = ProfileHostingServer.landingPageHTML(userAgent: chrome, host: "mac.local:8765")
        XCTAssertFalse(html.contains("href=\"/profile.mobileconfig\""), "the download only works in Safari")
        XCTAssertTrue(html.contains("aria-disabled=\"true\">Download profile</span>"))
    }

    func testHeadersAreReadCaseInsensitively() {
        let request = "GET / HTTP/1.1\r\nhost: mac.local:8765\r\nUser-Agent: \(chrome)\r\n\r\n"
        XCTAssertEqual(ProfileHostingServer.headerValue("Host", in: request), "mac.local:8765")
        XCTAssertEqual(ProfileHostingServer.headerValue("User-Agent", in: request), chrome)
        XCTAssertNil(ProfileHostingServer.headerValue("Referer", in: request))
    }
}
