import SwiftUI

/// Walkthrough for creating, installing and trusting the JoesProxy root CA on this Mac.
/// Accessible from Help > macOS Setup Guide.
///
/// One screen of four steps. Each row shows its own status, read from the app's certificate and
/// verification state, so there is no separate status panel and nothing to confirm by hand. The
/// next step that needs the user opens automatically; any row can be opened to see its action and
/// short instructions.
struct macOSSetupWalkthroughView: View {
    @EnvironmentObject private var presentationState: AppPresentationState
    @Binding var isPresented: Bool
    @ObservedObject var viewModel: ProxyViewModel
    @State private var expandedStep: Int?

    enum Step: Int, CaseIterable {
        case createRootCA = 1, installInKeychain, trustCertificate, checkTraffic

        var title: String {
            switch self {
            case .createRootCA: "Create the root certificate"
            case .installInKeychain: "Install it in the login keychain"
            case .trustCertificate: "Trust the certificate"
            case .checkTraffic: "Check traffic from this Mac"
            }
        }

        var summary: String {
            switch self {
            case .createRootCA: "Make the certificate JoesProxy uses to inspect HTTPS."
            case .installInKeychain: "Add the certificate to this Mac's login keychain."
            case .trustCertificate: "Set the certificate to Always Trust so HTTPS inspection works."
            case .checkTraffic: "Open a test page and watch for its request."
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeviceSetupProgressHeader(
                title: "Set Up HTTPS on This Mac",
                purpose: "Let JoesProxy inspect HTTPS traffic from apps on this Mac.",
                states: Step.allCases.map(state),
                nextStepTitle: nextStep?.title
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DeviceSetupStepList {
                        ForEach(Step.allCases, id: \.self) { step in
                            if step != .createRootCA { Divider() }
                            DeviceSetupStepRow(
                                number: step.rawValue,
                                title: step.title,
                                summary: step.summary,
                                state: state(step),
                                isExpanded: expansion(step)
                            ) {
                                details(step)
                            }
                        }
                    }
                    DisclosureGroup("Troubleshooting") { troubleshootingContent }
                        .accessibilityIdentifier("macSetupTroubleshooting")
                }
                .padding(.bottom, 8)
            }
        }
        .deviceSetupSheetSize()
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { isPresented = false }
            }
        }
        .certificateTrustAlert(viewModel)
        .onAppear { expandedStep = nextStep?.rawValue }
        .onDisappear { viewModel.cancelMacVerify() }
        .onChange(of: Step.allCases.map { state($0).isDone }) { _, _ in
            // When the open step is finished, move on to the next one that needs the user.
            if let expandedStep, let step = Step(rawValue: expandedStep), state(step).isDone {
                self.expandedStep = nextStep?.rawValue
            }
        }
    }

    // MARK: - State

    private var workflowState: ProxyViewModel.CertificateWorkflowState { viewModel.certificateWorkflowState }

    private var isInstalledInKeychain: Bool {
        workflowState == .installedTrustRequired || workflowState == .ready
    }

    /// The certificate authority exists but its private signing key is locked in the keychain.
    private var needsUnlock: Bool {
        workflowState == .notSetUp && viewModel.certificateAuthorityNeedsUnlock
    }

    private var nextStep: Step? {
        Step.allCases.first { !state($0).isDone }
    }

    func state(_ step: Step) -> DeviceSetupStepState {
        switch step {
        case .createRootCA:
            if workflowState == .needsCleanup { return .needsAttention("Needs cleanup") }
            if viewModel.isUnlockingCertificateAuthority { return .working("Unlocking…") }
            if needsUnlock { return .needsAttention("Locked") }
            return viewModel.rootCertificate != nil || isInstalledInKeychain ? .verified("Created") : .toDo
        case .installInKeychain:
            return isInstalledInKeychain ? .verified("Installed") : .toDo
        case .trustCertificate:
            if workflowState == .ready { return .verified("Trusted") }
            if viewModel.isTrustingCertificate { return .working("Trusting…") }
            return .toDo
        case .checkTraffic:
            switch viewModel.macVerifyResult {
            case .ready: return .toDo
            case .watching: return .working("Watching…")
            case .captured: return .verified("Traffic seen")
            case .noTrafficDetected: return .needsAttention("No traffic yet")
            }
        }
    }

    private func expansion(_ step: Step) -> Binding<Bool> {
        Binding(get: { expandedStep == step.rawValue },
                set: { expandedStep = $0 ? step.rawValue : nil })
    }

    // MARK: - Details

    @ViewBuilder
    private func details(_ step: Step) -> some View {
        switch step {
        case .createRootCA: createDetails
        case .installInKeychain: installDetails
        case .trustCertificate: trustDetails
        case .checkTraffic: verifyDetails
        }
    }

    @ViewBuilder
    private var createDetails: some View {
        if workflowState == .needsCleanup {
            SetupNote(text: viewModel.certificateStatusGuidance, systemImage: "exclamationmark.triangle")
            Button(viewModel.certificateSetupEntryPointTitle) { presentationState.presentCertificateSetup() }
                .buttonStyle(.borderedProminent)
            SetupNote(text: "Opens the full certificate tools, where Reset Certificate State clears the old certificate.")
        } else if needsUnlock {
            SetupNote(text: "The certificate exists, but its private signing key is locked in your login keychain.",
                      systemImage: "lock")
            Button("Unlock Certificate Authority", action: viewModel.unlockCertificateAuthority)
                .buttonStyle(.borderedProminent)
                .disabled(viewModel.isUnlockingCertificateAuthority)
            SetupNote(text: "macOS asks for your login password so JoesProxy can use its signing key. This is a different macOS action from trusting the certificate in step 3.")
            if let message = viewModel.certificateUnlockMessage {
                Text(message).fixedSize(horizontal: false, vertical: true)
            }
            KeychainSetupExample(step: .unlock)
        } else if viewModel.rootCertificate == nil && !isInstalledInKeychain {
            Button("Create Root CA") { viewModel.createOrLoadRootCertificate() }
                .buttonStyle(.borderedProminent)
            SetupNote(text: "Creates the certificate on this Mac. Nothing is installed or trusted yet.")
        } else {
            doneLine("Created \(viewModel.configuration.certificateLabel).")
        }
    }

    @ViewBuilder
    private var installDetails: some View {
        if isInstalledInKeychain {
            doneLine("The certificate is in your login keychain.")
        } else if workflowState == .notSetUp && viewModel.rootCertificate != nil {
            Button("Install in Login Keychain") { viewModel.installRootCertificate() }
                .buttonStyle(.borderedProminent)
            SetupNote(text: "Adds the certificate to your login keychain. It is not trusted until step 3.")
        } else {
            SetupNote(text: "Finish step 1 first.")
        }
    }

    @ViewBuilder
    private var trustDetails: some View {
        switch workflowState {
        case .ready:
            doneLine("macOS trusts the certificate. HTTPS inspection is ready.")
        case .installedTrustRequired where viewModel.isTrustingCertificate:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Waiting for you to approve the macOS password dialog…")
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .installedTrustRequired:
            HStack(spacing: 8) {
                Button("Trust Root CA") { viewModel.trustRootCertificate() }
                    .buttonStyle(.borderedProminent)
                Button("Refresh Status") { viewModel.refreshCertificateStatus() }
            }
            SetupNote(text: "macOS asks for your login password, then sets the certificate to Always Trust. Refresh Status only rereads the keychain.")
            Button("Why trust is required") { openHelpTopic(.certificateSetup) }
                .buttonStyle(.link)
            Text("Or trust it yourself in Keychain Access:")
                .font(.callout.weight(.medium))
            OpenKeychainAccessButton()
            SetupInstructionList(steps: [
                "Select the login keychain, then Certificates.",
                "Double-click \(viewModel.configuration.certificateLabel).",
                "Open Trust and set When using this certificate to Always Trust.",
                "Close the window and enter your password if asked.",
                "Return here and click Refresh Status.",
            ])
            KeychainSetupExample(step: .findCertificate)
            KeychainSetupExample(step: .trustCertificate)
        default:
            SetupNote(text: "Finish steps 1 and 2 first.")
        }
    }

    @ViewBuilder
    private var verifyDetails: some View {
        switch viewModel.macVerifyResult {
        case .ready:
            if workflowState == .ready {
                Button("Run Verify Test") { viewModel.startMacVerify() }
                    .buttonStyle(.borderedProminent)
                SetupNote(text: "Opens a test page in your browser and watches JoesProxy for its request for 15 seconds.")
            } else {
                SetupNote(text: "Finish steps 1 to 3 first.")
            }
        case .watching:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Opening the test page and watching for its request…")
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button("Cancel") { viewModel.cancelMacVerify() }
        case .captured(let id):
            doneLine("The test request from this Mac came through JoesProxy.")
            HStack {
                Button("View in JoesProxy") {
                    viewModel.selectSessionFromUser(id)
                    isPresented = false
                }
                Button("Test Again") { viewModel.startMacVerify() }
                    .buttonStyle(.link)
            }
        case .noTrafficDetected:
            Label("No request from this Mac in 15 seconds.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
            SetupNote(text: "Make sure the proxy is running and this Mac's traffic goes through it. See Troubleshooting below.")
            Button("Try Again") { viewModel.startMacVerify() }
                .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Troubleshooting

    private var troubleshootingContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            troubleshootingRow("Status doesn't change after trusting",
                               "Check that the trust change was saved, then click Refresh Status in step 3.")
            troubleshootingRow("Trust Root CA shows an error",
                               "The login keychain may be locked, or macOS blocked the change. Use the Keychain Access steps in step 3.")
            troubleshootingRow("The certificate isn't in Keychain Access",
                               "Install it again in step 2.")
            troubleshootingRow("HTTPS still fails",
                               "Check that Keychain Access shows Always Trust, then restart the app making the request.")
            troubleshootingRow("Old or duplicate certificates",
                               "Use Reset Certificate State in \(viewModel.certificateSetupEntryPointTitle), then delete any leftover \(viewModel.configuration.certificateLabel) in Keychain Access.")
            Button("More help with missing HTTPS bodies or tunneled traffic") { openHelpTopic(.trafficStates) }
                .buttonStyle(.link)
        }
        .padding(.top, 6)
    }

    private func troubleshootingRow(_ issue: String, _ resolution: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(issue).fontWeight(.medium)
            Text(resolution)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Shared pieces

    private func doneLine(_ text: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
    }

    private func openHelpTopic(_ topic: MainWindowHelpTopic) {
        isPresented = false
        presentationState.presentHelpHub(topic: topic)
    }
}

#Preview {
    macOSSetupWalkthroughView(
        isPresented: .constant(true),
        viewModel: AppCoordinator().viewModel
    )
}
