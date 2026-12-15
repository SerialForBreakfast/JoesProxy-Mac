import XCTest
@testable import JoesProxy

/// The profile-install QR code encodes the plain web link. The iOS Camera app showed "No usable
/// data" for the `x-safari-` prefix it used to carry.
final class iOSSetupWalkthroughViewTests: XCTestCase {
    func testProfileQRCodeEncodesThePlainHTTPLink() {
        let url = URL(string: "http://192.168.1.5:8765/profile")!
        XCTAssertEqual(iOSSetupWalkthroughView.profileQRCodeString(for: url), "http://192.168.1.5:8765/profile")
    }

    func testProfileQRCodeKeepsPathAndQueryAndAddsNoCustomScheme() {
        for raw in ["https://joesproxy.local/profile.mobileconfig", "http://192.168.1.5:8765/profile?token=abc123"] {
            let encoded = iOSSetupWalkthroughView.profileQRCodeString(for: URL(string: raw)!)
            XCTAssertEqual(encoded, raw)
            XCTAssertTrue(encoded.hasPrefix("http://") || encoded.hasPrefix("https://"))
        }
    }
}
