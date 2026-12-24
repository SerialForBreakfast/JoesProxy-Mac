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

/// The assistant steps run against an isolated controller, with a stand-in for the command tool.
@MainActor
final class AssistantSetupTests: XCTestCase {
    private struct Performer: SetupStepPerforming {
        let assistant: AssistantSetup
        func perform(_ step: SetupPlanStep) async -> SetupStepOutcome {
            switch step.id {
            case SetupCopy.Steps.approveAssistant.id: return await assistant.approve(at: step)
            case SetupCopy.Steps.connectCommandTool.id: return await assistant.connectCommandTool()
            case SetupCopy.Steps.checkAssistant.id: return await assistant.check()
            default: return .done
            }
        }
    }

    private let suite = "AssistantSetupTests-\(UUID().uuidString)"
    private lazy var defaults = UserDefaults(suiteName: suite)!

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    /// A new model and new steps, as after the app opens again.
    private func launch(_ mcp: MCPServerController, tool: String) -> (OneButtonSetupModel, Performer) {
        let model = OneButtonSetupModel(contributors: SetupEdition.contributors, defaults: defaults)
        model.chosenGoalIDs = [SetupGoal.letAssistantHelp.id]
        return (model, Performer(assistant: AssistantSetup(
            model: model, mcp: mcp, commandTool: CommandToolConnector(toolURL: URL(fileURLWithPath: tool)))))
    }

    private func wait(for model: OneButtonSetupModel, until reached: (OneButtonSetupModel.Phase) -> Bool) async {
        for _ in 0..<500 where !reached(model.phase) { try? await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(reached(model.phase), "\(model.phase)")
    }

    private func isConsent(_ phase: OneButtonSetupModel.Phase) -> Bool {
        if case .consent = phase { return true }
        return false
    }

    func testAFailedSignInContinuesAfterRelaunchWithTheSameClientAndChoices() async throws {
        let mcp = try MCPIsolatedControllerStack.make(userDefaults: defaults).controller
        let (first, failing) = launch(mcp, tool: "/usr/bin/false")
        first.setUp(performer: failing)
        await wait(for: first, until: isConsent)
        first.answerConsent(first.consentDraft)
        await wait(for: first) { if case .failed = $0 { return true } else { return false } }
        XCTAssertEqual(first.progress?.currentStep?.id, SetupCopy.Steps.connectCommandTool.id)
        let client = try XCTUnwrap(mcp.clientRegistry.client(id: XCTUnwrap(first.assistantClientID)))
        let choices = Set(mcp.grantStore.activeGrants(for: client.id).map(\.capability))
        XCTAssertFalse(choices.isEmpty)

        let (second, working) = launch(mcp, tool: "/usr/bin/true")
        second.setUp(performer: working)
        await wait(for: second) { $0 == .finished }
        XCTAssertEqual(second.progress?.outcome(for: SetupCopy.Steps.connectCommandTool.id), .done)
        let after = try XCTUnwrap(mcp.clientRegistry.client(id: client.id))
        XCTAssertGreaterThan(after.credentialGeneration, client.credentialGeneration)
        XCTAssertEqual(Set(mcp.grantStore.activeGrants(for: client.id).map(\.capability)), choices)
        XCTAssertNil(second.assistantClientID)
    }

    func testNotNowSkipsTheRestAndFinishesWithoutAClient() async throws {
        let mcp = try MCPIsolatedControllerStack.make(userDefaults: defaults).controller
        let before = mcp.clientRegistry.clients.count
        let (model, performer) = launch(mcp, tool: "/usr/bin/false")
        model.setUp(performer: performer)
        await wait(for: model, until: isConsent)
        model.answerConsent(nil)
        await wait(for: model) { $0 == .finished }
        XCTAssertEqual(mcp.clientRegistry.clients.count, before)
        guard case .skipped = model.progress?.outcome(for: SetupCopy.Steps.checkAssistant.id) else {
            return XCTFail("The check has nothing to test after Not Now.")
        }
    }

    func testAToolThatExitsBeforeReadingItsInputReturnsItsExitCode() async throws {
        let tool = CommandToolConnector(toolURL: URL(fileURLWithPath: "/usr/bin/false"))
        // Larger than the pipe holds, so the write is still in progress when the tool exits.
        let result = try await tool.run([], input: String(repeating: "x", count: 1_000_000))
        XCTAssertEqual(result.exitCode, 1)
    }
}
