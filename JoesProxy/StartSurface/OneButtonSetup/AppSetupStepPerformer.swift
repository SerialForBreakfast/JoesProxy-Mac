import Foundation

/// Does each one-button setup step with the app's existing services.
///
/// Concurrency: `@MainActor`, because every service it calls (`ProxyViewModel`, `SettingsViewModel`,
/// `MCPServerController`, `OneButtonSetupModel`) is main-actor isolated. `SetupSequence.run`
/// awaits one `perform` at a time. Waits (certificate trust, device traffic, command-tool child
/// process) suspend with `Task.sleep` or an awaited continuation, never by blocking the main thread.
/// The installed module adds steps through `extraSteps` without changing this type.
@MainActor
final class AppSetupStepPerformer: SetupStepPerforming {
    typealias StepHandler = SetupExtension.Handler

    let model: OneButtonSetupModel
    private let viewModel: ProxyViewModel
    private let mcp: MCPServerController
    private let assistant: AssistantSetup
    private let extraSteps: [String: StepHandler]

    init(model: OneButtonSetupModel, viewModel: ProxyViewModel,
         mcp: MCPServerController, commandTool: CommandToolConnector = .bundled,
         extraSteps: [String: StepHandler] = [:]) {
        self.model = model
        self.viewModel = viewModel
        self.mcp = mcp
        assistant = AssistantSetup(model: model, mcp: mcp, commandTool: commandTool)
        self.extraSteps = extraSteps
    }

    func perform(_ step: SetupPlanStep) async -> SetupStepOutcome {
        if step.stop == .macOSPrompt || step.stop == .onDevice {
            guard await model.waitForPerson(at: step) else { return .skipped(reason: "You chose to do this step later.") }
        }
        model.markRunning(step)
        if let handler = extraSteps[step.id] { return await handler(step, model) }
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
        case SetupCopy.Steps.approveAssistant.id: return await assistant.approve(at: step)
        case SetupCopy.Steps.connectCommandTool.id: return await assistant.connectCommandTool()
        case SetupCopy.Steps.checkAssistant.id: return await assistant.check()
        default:
            return .failed(message: "JoesProxy does not know the step \"\(step.title)\".",
                           nextAction: "Click Set Up Step by Step Instead.")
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
}
