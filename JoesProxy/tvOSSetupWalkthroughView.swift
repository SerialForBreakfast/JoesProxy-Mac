import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Walkthrough for configuring an Apple TV to use JoesProxy for HTTPS inspection.
/// Accessible from Help > Apple TV Setup Guide.
///
/// One screen of four steps, laid out like the iPhone and iPad guide. Each row shows its own
/// status, so there is no separate status panel. The next step that needs the user opens
/// automatically; any row can be opened to see its action and short instructions. Steps the app
/// cannot observe on the Apple TV (installing the profile, turning on trust) are confirmed by the
/// user and saved, so they stay done when the guide is reopened.
struct TVOSSetupWalkthroughView: View {
    @EnvironmentObject private var presentationState: AppPresentationState
    @Binding var isPresented: Bool
    @ObservedObject var viewModel: ProxyViewModel
    @ObservedObject var confirmations: DeviceSetupConfirmationStore
    @State private var networkInfo = LocalNetworkInfo(lanIP: nil, bonjourName: nil)
    @State private var proxyHostOverride: String = ""
    @State private var profileSaved = false
    @State private var exportAlert: ExportAlertContext?
    @State private var expandedStep: Int?

    enum Step: Int, CaseIterable {
        case macReady = 1, installProfile, trustCertificate, checkTraffic

        var title: String {
            switch self {
            case .macReady: "Get this Mac ready"
            case .installProfile: "Install the profile"
            case .trustCertificate: "Turn on full trust"
            case .checkTraffic: "Check traffic"
            }
        }

        var summary: String {
            switch self {
            case .macReady: "Start the proxy and create the HTTPS certificate."
            case .installProfile: "Save a proxy profile and install it with Apple Configurator."
            case .trustCertificate: "Let the Apple TV trust JoesProxy for HTTPS."
            case .checkTraffic: "Watch for a request from the Apple TV."
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeviceSetupProgressHeader(
                title: "Apple TV Setup",
                purpose: "Route a supervised Apple TV's traffic through JoesProxy so you can inspect HTTPS.",
                states: Step.allCases.map(state),
                nextStepTitle: nextStep?.title
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DeviceSetupStepList {
                        ForEach(Step.allCases, id: \.self) { step in
                            if step != .macReady { Divider() }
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
                        .accessibilityIdentifier("tvosSetupTroubleshooting")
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
        .onAppear {
            networkInfo = viewModel.currentLocalNetworkInfo()
            if proxyHostOverride.isEmpty {
                proxyHostOverride = networkInfo.lanIP ?? ""
            }
            viewModel.captureSetupNetworkSnapshot()
            expandedStep = nextStep?.rawValue
            // Once the Apple TV is set up, reopening the guide checks traffic straight away.
            if state(.trustCertificate).isDone, viewModel.deviceVerifyResult == .ready {
                viewModel.startDeviceVerify()
            }
        }
        .onDisappear {
            viewModel.cancelDeviceVerify()
        }
        .alert(item: $exportAlert) { context in
            Alert(title: Text(context.title), message: Text(context.message), dismissButton: .default(Text("OK")))
        }
        .onChange(of: Step.allCases.map { state($0).isDone }) { _, _ in
            // When the open step is finished, move on to the next one that needs the user.
            if let expandedStep, let step = Step(rawValue: expandedStep), state(step).isDone {
                self.expandedStep = nextStep?.rawValue
            }
        }
    }

    // MARK: - State

    /// Both Apple TV confirmations depend on the root certificate: a new certificate has to be
    /// installed and trusted again.
    private var trustContext: DeviceSetupConfirmationContext {
        .init(certificateFingerprint: viewModel.currentCertificateFingerprint)
    }

    private var isProxyRunning: Bool {
        if case .running = viewModel.proxyState { return true }
        return false
    }

    private var nextStep: Step? {
        Step.allCases.first { !state($0).isDone }
    }

    func state(_ step: Step) -> DeviceSetupStepState {
        switch step {
        case .macReady:
            switch viewModel.proxyState {
            case .starting, .stopping: return .working("Starting…")
            case .stopped, .failed: return .needsAttention("Proxy stopped")
            case .running: break
            }
            return viewModel.certificateWorkflowState == .ready
                ? .verified("Ready") : .needsAttention("Certificate needed")
        case .installProfile:
            // Trusting the certificate is only possible once the profile is installed.
            if state(.trustCertificate).isDone { return state(.trustCertificate) }
            let confirmed = DeviceSetupStepState(confirmations.state(.tvosProfileInstalled, context: trustContext))
            if confirmed != .toDo { return confirmed }
            // Saving the file is progress, not proof that the Apple TV installed it.
            if profileSaved { return .working("Saved — install it") }
            return .toDo
        case .trustCertificate:
            return DeviceSetupStepState(confirmations.state(.tvosCertificateTrusted, context: trustContext))
        case .checkTraffic:
            switch viewModel.deviceVerifyResult {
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
        case .macReady: macReadyDetails
        case .installProfile: installDetails
        case .trustCertificate: trustDetails
        case .checkTraffic: verifyDetails
        }
    }

    private var macReadyDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            readinessLine(isProxyRunning ? "Proxy running on port \(String(viewModel.configuration.proxyPort))"
                                         : proxyStoppedText,
                          ok: isProxyRunning)
            if viewModel.canStartProxy {
                Button("Start Proxy") { viewModel.startProxy() }
                    .buttonStyle(.borderedProminent)
            }
            readinessLine(viewModel.certificateWorkflowState == .ready
                          ? "HTTPS certificate ready on this Mac"
                          : viewModel.certificateStatusGuidance,
                          ok: viewModel.certificateWorkflowState == .ready)
            if viewModel.certificateWorkflowState != .ready {
                Button("Set Up HTTPS…") { presentationState.presentCertificateSetup() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var proxyStoppedText: String {
        if case .failed(let message) = viewModel.proxyState { return message }
        return "The proxy is not running."
    }

    private var trimmedProxyHost: String {
        proxyHostOverride.trimmingCharacters(in: .whitespaces)
    }

    private var installDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            SetupNote(text: "Needs a supervised Apple TV and Apple Configurator on the Mac that supervises it.",
                      systemImage: "exclamationmark.triangle")
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("Server").foregroundStyle(.secondary)
                    TextField("Proxy address", text: $proxyHostOverride)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                        .frame(maxWidth: 220)
                }
                GridRow {
                    Text("Port").foregroundStyle(.secondary)
                    Text(String(viewModel.configuration.proxyPort))
                        .font(.system(.body, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                }
            }
            SetupNote(text: "The profile sends the Apple TV's traffic to this address. It starts as this Mac's Wi-Fi address.")
            Button("Save Profile…", action: exportManagedProfile)
                .buttonStyle(.borderedProminent)
                .disabled(trimmedProxyHost.isEmpty)
            SetupNote(text: "Saves a .mobileconfig file with the proxy and the JoesProxy certificate.")
            Text("Then:").font(.callout.weight(.medium))
            SetupInstructionList(steps: [
                "In Apple Configurator, select the Apple TV, then choose Add > Profiles and pick the file.",
                "On the Apple TV, review the profile and choose Install.",
                "The warning lists a root certificate, a global HTTP proxy and an unsigned profile. Choose Install again.",
            ])
            confirmationButton(.tvosProfileInstalled, context: trustContext,
                               title: "I installed the profile")
        }
    }

    private var trustDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            SetupNote(text: "The profile adds the certificate but does not trust it.")
            SetupInstructionList(steps: [
                "On the Apple TV, open Settings > General > About > Certificate Trust Settings.",
                "Choose JoesProxy Root CA, then choose Continue. It now shows Trusted.",
            ])
            confirmationButton(.tvosCertificateTrusted, context: trustContext,
                               title: "I turned on full trust",
                               afterConfirm: { viewModel.startDeviceVerify() })
            if !state(.trustCertificate).isDone {
                SetupNote(text: "Confirming also starts watching for Apple TV traffic.")
            }
            Button("Why trust is required") { openHelpTopic(.certificateSetup) }
                .buttonStyle(.link)
        }
    }

    private var verifyDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch viewModel.deviceVerifyResult {
            case .ready:
                Button("Watch for Apple TV Traffic") { viewModel.startDeviceVerify() }
                    .buttonStyle(.borderedProminent)
                SetupNote(text: "Then open any app on the Apple TV.")
            case .watching:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Watching… open any app on the Apple TV now.")
                }
                Button("Cancel") { viewModel.cancelDeviceVerify() }
            case .captured(let id):
                Label("A request from a device came through JoesProxy.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                if let address = viewModel.deviceVerifyClientAddress {
                    Text("From \(viewModel.deviceVerifyHostname.map { "\($0) (\(address))" } ?? address)")
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                }
                HStack {
                    Button("Show Request") {
                        viewModel.selectSessionFromUser(id)
                        isPresented = false
                    }
                    Button("Check Again") { viewModel.startDeviceVerify() }
                        .buttonStyle(.link)
                }
            case .noTrafficDetected:
                Label("No request from the Apple TV in 60 seconds.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                SetupNote(text: "Check the address in step 2. See Troubleshooting below.")
                Button("Try Again") { viewModel.startDeviceVerify() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    // MARK: - Troubleshooting

    private var troubleshootingContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            troubleshootingRow("Configurator won't add the profile",
                               "Use the Mac that supervises this Apple TV. Configurator must show the device as supervised.")
            troubleshootingRow("HTTPS fails or the certificate shows Not Trusted",
                               "Full trust is still off. Repeat step 3.")
            troubleshootingRow("No traffic",
                               "Check that the proxy is running and the Apple TV is on the same network. Allow JoesProxy in the macOS firewall. Restart the Apple TV after installing the profile.")
            troubleshootingRow("Some apps never appear",
                               "Many streaming apps and some Apple apps pin certificates or skip the proxy. They can't be inspected.")
            Button("More help with missing traffic") { openHelpTopic(.trafficStates) }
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

    private func readinessLine(_ text: String, ok: Bool) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(ok ? .green : .orange)
        }
    }

    /// The button that records a step the app cannot observe. Once confirmed it offers undo, and
    /// once stale it asks the user to confirm again.
    @ViewBuilder
    private func confirmationButton(_ id: DeviceSetupConfirmationID,
                                    context: DeviceSetupConfirmationContext,
                                    title: String,
                                    afterConfirm: (() -> Void)? = nil) -> some View {
        switch confirmations.state(id, context: context) {
        case .notConfirmed:
            Button(title) {
                confirmations.confirm(id, context: context)
                afterConfirm?()
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("confirm.\(id.rawValue)")
        case .confirmed:
            Button("Mark as not done") { confirmations.clear(id) }
                .buttonStyle(.link)
                .accessibilityIdentifier("unconfirm.\(id.rawValue)")
        case .stale:
            SetupNote(text: "JoesProxy has a new certificate since you did this. Repeat it on the Apple TV, then confirm again.",
                      systemImage: "arrow.clockwise.circle")
            Button(title) {
                confirmations.confirm(id, context: context)
                afterConfirm?()
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("confirm.\(id.rawValue)")
        }
    }

    private func openHelpTopic(_ topic: MainWindowHelpTopic) {
        isPresented = false
        presentationState.presentHelpHub(topic: topic)
    }

    // MARK: - Export

    private func exportManagedProfile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "mobileconfig") ?? .data]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "JoesProxy-AppleTV.mobileconfig"
        panel.title = "Save Apple TV Proxy Profile"
        panel.message = "Install this profile on the supervised Apple TV with Apple Configurator."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let host = trimmedProxyHost
            try viewModel.exportTVOSManagedProfile(to: url, host: host.isEmpty ? nil : host)
            profileSaved = true
            exportAlert = ExportAlertContext(
                title: "Profile Saved",
                message: "Saved \(url.lastPathComponent). In Apple Configurator, select the Apple TV, then choose Add > Profiles and pick this file."
            )
        } catch {
            exportAlert = ExportAlertContext(title: "Save Failed", message: error.localizedDescription)
        }
    }
}

#Preview {
    let coordinator = AppCoordinator()
    return TVOSSetupWalkthroughView(isPresented: .constant(true), viewModel: coordinator.viewModel,
                                    confirmations: coordinator.deviceSetupConfirmations)
}
