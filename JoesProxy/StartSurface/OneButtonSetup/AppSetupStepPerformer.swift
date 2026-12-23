import Foundation

/// Does each one-button setup step with the app's existing services.
///
/// Concurrency: `@MainActor`, because every service it calls (`ProxyViewModel`, `SettingsViewModel`,
/// `MCPServerController`, `OneButtonSetupModel`) is main-actor isolated. `SetupSequence.run`
/// awaits one `perform` at a time. Waits (certificate trust, device traffic, command-tool child
/// process) suspend with `Task.sleep` or an awaited continuation, never by blocking the main thread.
/// Editions add steps through `extraSteps` without changing this type.
@MainActor
final class AppSetupStepPerformer: SetupStepPerforming {
    typealias StepHandler = @MainActor (SetupStep, AppSetupStepPerformer) async -> SetupStepOutcome

    let model: OneButtonSetupModel
    private let viewModel: ProxyViewModel
    private let mcp: MCPServerController
    private let commandTool: CommandToolConnector
    private let extraSteps: [String: StepHandler]
    private var assistantSignIn: String?

    init(model: OneButtonSetupModel, viewModel: ProxyViewModel,
         mcp: MCPServerController, commandTool: CommandToolConnector = .bundled,
         extraSteps: [String: StepHandler] = [:]) {
        self.model = model
        self.viewModel = viewModel
        self.mcp = mcp
        self.commandTool = commandTool
        self.extraSteps = extraSteps
    }

    func perform(_ step: SetupStep) async -> SetupStepOutcome {
        if step.stop == .macOSPrompt || step.stop == .onDevice {
            guard await model.waitForPerson(at: step) else { return .skipped(reason: "You chose to do this step later.") }
        }
        model.markRunning(step)
        if let handler = extraSteps[step.id] { return await handler(step, self) }
        switch step.id {
        case SetupCopy.Steps.startProxy.id: return await startProxy()
        case SetupCopy.Steps.makeCertificate.id: return makeCertificate()
        case SetupCopy.Steps.trustCertificateOnMac.id: return await trustCertificateOnMac()
        case SetupCopy.Steps.checkMacTraffic.id: return await checkMacTraffic()
        case SetupCopy.Steps.sendProfileToDevice.id: return sendProfile()
        case SetupCopy.Steps.installProfileOnDevice.id, SetupCopy.Steps.trustCertificateOnDevice.id,
             SetupCopy.Steps.setDeviceWiFiProxy.id:
            return .done
        case SetupCopy.Steps.checkDeviceTraffic.id: return await checkDeviceTraffic()
        case SetupCopy.Steps.startAssistantConnection.id: return await startAssistantConnection()
        case SetupCopy.Steps.approveAssistant.id: return await approveAssistant(step)
        case SetupCopy.Steps.connectCommandTool.id: return await connectCommandTool()
        case SetupCopy.Steps.checkAssistant.id: return await checkAssistant()
        default:
            return .failed(message: "JoesProxy does not know the step \"\(step.title)\".",
                           nextAction: "Click Set Up Step by Step Instead.")
        }
    }

    /// Asks the person to choose actions, then connects one client with exactly those actions.
    /// The client gets durable permissions, so a relaunch does not ask again.
    func connectClient(named name: String, items: [SetupConsentItem], text: SetupConsentText, at step: SetupStep) async
        -> (outcome: SetupStepOutcome, signIn: String?, actions: [MCPCapabilityID]) {
        guard let consent = await model.askConsent(SetupConsent(items: items), text: text, at: step) else {
            return (.skipped(reason: "You chose Not Now."), nil, [])
        }
        let actions = consent.allowedActionIDs.compactMap(MCPCapabilityID.init(rawValue:))
        let profile: MCPDisclosureProfileID = actions.contains(.bodyRead) ? .developerInspection : .shareable
        do {
            let enrollment = try mcp.enrollClient(displayName: name, profileID: profile)
            for action in actions {
                _ = try mcp.grantStore.addGrant(clientID: enrollment.client.id, capability: action, mode: .durablePolicy)
            }
            for denied in MCPAutomationClientGrantRecipe.alwaysDenyCapabilities {
                _ = mcp.grantStore.addDenial(clientID: enrollment.client.id, capability: denied)
            }
            return (.done, enrollment.plaintextCredential, actions)
        } catch {
            return (.failed(message: "JoesProxy could not save your choices.",
                            nextAction: "Click Try Again. If the problem continues, restart JoesProxy."), nil, [])
        }
    }

    private func startProxy() async -> SetupStepOutcome {
        if viewModel.isProxyRunningNow { return .alreadyDone }
        viewModel.startProxy()
        for _ in 0..<20 where !viewModel.isProxyRunningNow { try? await Task.sleep(for: .milliseconds(250)) }
        if viewModel.isProxyRunningNow { return .done }
        if case .failed(let message) = viewModel.proxyState {
            return .failed(message: message, nextAction: "Close the other app that uses the same port, or choose a new port in Settings. Then click Try Again.")
        }
        return .failed(message: "The proxy did not start.", nextAction: "Click Try Again.")
    }

    private func makeCertificate() -> SetupStepOutcome {
        guard viewModel.certificateWorkflowState == .notSetUp else { return .alreadyDone }
        viewModel.installRootCertificate()
        return viewModel.certificateWorkflowState == .notSetUp
            ? .failed(message: "JoesProxy could not make its certificate.", nextAction: "Click Try Again.")
            : .done
    }

    private func trustCertificateOnMac() async -> SetupStepOutcome {
        if viewModel.certificateWorkflowState == .ready { return .alreadyDone }
        viewModel.trustRootCertificate()
        for _ in 0..<240 where viewModel.certificateWorkflowState != .ready {
            try? await Task.sleep(for: .milliseconds(500))
        }
        return viewModel.certificateWorkflowState == .ready ? .done
            : .failed(message: "Your Mac does not trust the JoesProxy certificate yet.",
                      nextAction: "Click Try Again and enter your Mac password when macOS asks.")
    }

    private func checkMacTraffic() async -> SetupStepOutcome {
        viewModel.runLiveSetupChecks(includeHTTPS: viewModel.certificateWorkflowState == .ready)
        for _ in 0..<60 where viewModel.runningSetupChecks { try? await Task.sleep(for: .milliseconds(500)) }
        let failures = viewModel.setupCheckResults.values.compactMap { outcome -> String? in
            if case .failed(let message) = outcome { return message }
            return nil
        }
        return failures.isEmpty ? .done
            : .failed(message: failures.joined(separator: " "), nextAction: "Click Try Again.")
    }

    private func sendProfile() -> SetupStepOutcome {
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("JoesProxy-Settings-\(UUID().uuidString)")
            .appendingPathExtension("mobileconfig")
        do {
            try viewModel.exportIOSTrustProfile(to: fileURL)
        } catch {
            return .failed(message: "JoesProxy could not make the settings file.", nextAction: "Click Try Again.")
        }
        guard ProfileSending.sendWithAirDrop(fileURL) else {
            return .skipped(reason: "AirDrop is not available. Use the QR code or the link in iPhone and iPad Setup.")
        }
        return .done
    }

    private func checkDeviceTraffic() async -> SetupStepOutcome {
        viewModel.startDeviceVerify()
        for _ in 0..<240 where viewModel.deviceVerifyResult == .watching {
            try? await Task.sleep(for: .milliseconds(500))
        }
        if case .captured = viewModel.deviceVerifyResult { return .done }
        return .failed(message: "JoesProxy did not get traffic from the device.",
                       nextAction: "On the device, check the Wi-Fi proxy Server and Port. Then click Try Again.")
    }

    private func startAssistantConnection() async -> SetupStepOutcome {
        mcp.isCLIAutomationStartEnabled = true
        if case .running = mcp.state { return .alreadyDone }
        await mcp.start()
        if case .running = mcp.state { return .done }
        return .failed(message: "The AI connection did not start.", nextAction: "Restart JoesProxy, then click Try Again.")
    }

    private func approveAssistant(_ step: SetupStep) async -> SetupStepOutcome {
        let result = await connectClient(named: "AI assistant (set up by JoesProxy)", items: SetupCopy.Assistant.items, text: .assistant, at: step)
        assistantSignIn = result.signIn
        return result.outcome
    }

    private func connectCommandTool() async -> SetupStepOutcome {
        guard let signIn = assistantSignIn else {
            return .skipped(reason: "The AI assistant was not approved, so the command tool has no sign-in.")
        }
        defer { assistantSignIn = nil }
        guard let result = try? await commandTool.signIn(with: signIn), result.exitCode == 0 else {
            return .failed(message: "The command tool did not save its sign-in.",
                           nextAction: "Click Try Again. If macOS asks about the keychain, click Always Allow.")
        }
        return .done
    }

    private func checkAssistant() async -> SetupStepOutcome {
        guard let result = try? await commandTool.checkConnection(), result.exitCode == 0 else {
            return .failed(message: "The command tool could not reach JoesProxy.",
                           nextAction: "Click Try Again. If the problem continues, restart JoesProxy.")
        }
        return .done
    }
}
