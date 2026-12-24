import Foundation

/// The AI assistant steps of the one-button setup: approve, sign in the command tool, connect the
/// assistant app and check the connection.
///
/// Concurrency: `@MainActor`, like the services it calls. `SetupSequence.run` awaits one step at a
/// time, and each child process is awaited without blocking the main thread.
@MainActor
final class AssistantSetup {
    private let model: OneButtonSetupModel
    private let mcp: MCPServerController
    private let commandTool: CommandToolConnector
    /// Held only until the command tool saves it. After a failure or a relaunch the app makes a new one.
    private var signIn: String?

    init(model: OneButtonSetupModel, mcp: MCPServerController, commandTool: CommandToolConnector) {
        self.model = model
        self.mcp = mcp
        self.commandTool = commandTool
    }

    /// Asks the person to choose actions, then adds one client with exactly those actions.
    /// The client gets durable permissions, so a relaunch does not ask again.
    func approve(at step: SetupPlanStep) async -> SetupStepOutcome {
        guard let consent = await model.askConsent(SetupConsent(items: SetupCopy.Assistant.items), text: .assistant, at: step) else {
            return .skipped(reason: "You chose Not Now.")
        }
        let actions = consent.allowedActionIDs.compactMap(MCPCapabilityID.init(rawValue:))
        let profile: MCPDisclosureProfileID = actions.contains(.bodyRead) ? .developerInspection : .shareable
        var addedClientID: String?
        do {
            let enrollment = try mcp.enrollClient(displayName: "AI assistant (set up by JoesProxy)", profileID: profile)
            addedClientID = enrollment.client.id
            for action in actions {
                _ = try mcp.grantStore.addGrant(clientID: enrollment.client.id, capability: action, mode: .durablePolicy)
            }
            for denied in MCPAutomationClientGrantRecipe.alwaysDenyCapabilities {
                _ = mcp.grantStore.addDenial(clientID: enrollment.client.id, capability: denied)
            }
            signIn = enrollment.plaintextCredential
            model.assistantClientID = enrollment.client.id
            return .done
        } catch {
            if let addedClientID { try? mcp.removeClients(clientIDs: [addedClientID]) }
            return .failed(message: "JoesProxy could not save your choices.",
                           nextAction: "Click Try Again. If the problem continues, restart JoesProxy.")
        }
    }

    func connectCommandTool() async -> SetupStepOutcome {
        guard let client = approvedClient else {
            return .skipped(reason: "The AI assistant was not approved, so the command tool has no sign-in.")
        }
        // A new sign-in replaces the lost one and keeps the person's choices.
        guard let current = signIn ?? (try? mcp.rotateClient(clientID: client.id).plaintextCredential) else {
            return .failed(message: "JoesProxy could not make a sign-in for the command tool.",
                           nextAction: "Click Try Again. If the problem continues, restart JoesProxy.")
        }
        signIn = current
        guard let result = try? await commandTool.signIn(with: current), result.exitCode == 0 else {
            return .failed(message: "The command tool did not save its sign-in.",
                           nextAction: "Click Try Again. If macOS asks about the keychain, click Always Allow.")
        }
        signIn = nil
        return .done
    }

    func check() async -> SetupStepOutcome {
        if case .skipped = model.progress?.outcome(for: SetupCopy.Steps.connectCommandTool.id) {
            return .skipped(reason: "The command tool is not connected, so there is nothing to test.")
        }
        guard let result = try? await commandTool.checkConnection(), result.exitCode == 0 else {
            return .failed(message: "The command tool could not reach JoesProxy.",
                           nextAction: "Click Try Again. If the problem continues, restart JoesProxy.")
        }
        return .done
    }

    /// The client approved in this setup, unless the person removed its access since.
    private var approvedClient: MCPClientRecord? {
        guard let id = model.assistantClientID, let client = mcp.clientRegistry.client(id: id),
              client.credentialState != .revoked else { return nil }
        return client
    }
}
