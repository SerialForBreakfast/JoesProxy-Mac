import XCTest
@testable import JoesProxy

/// Runs on macOS only: checks the setup's plain action names against the app's action list.
final class OneButtonSetupWiringTests: XCTestCase {
    func testEveryConsentActionIsARealActionThatCanBeAStandingPermission() {
        for item in SetupCopy.Assistant.items {
            for name in item.actionIDs {
                let action = MCPCapabilityID(rawValue: name)
                XCTAssertNotNil(action, "\(item.id): \(name)")
                XCTAssertFalse(action?.requiresOneUseApproval ?? true, "\(item.id): \(name) needs Allow Once")
                XCTAssertFalse(MCPAutomationClientGrantRecipe.alwaysDenyCapabilities.contains { $0.rawValue == name },
                               "\(item.id): \(name) is always denied")
            }
        }
    }
}
