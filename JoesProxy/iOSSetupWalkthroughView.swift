import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Walkthrough for configuring an iPhone or iPad to use JoesProxy for HTTPS inspection.
/// Accessible from Help > iOS Setup Guide.
///
/// One screen of five steps. Each row shows its own status, so there is no separate status
/// panel. The next step that needs the user opens automatically; any row can be opened to see
/// its action, short instructions and screenshots from a real setup. Steps the app cannot
/// observe on the device (installing, trusting, setting the proxy) are confirmed by the user and
/// saved, so they stay done when the guide is reopened.
struct iOSSetupWalkthroughView: View {
    @EnvironmentObject private var presentationState: AppPresentationState
    @Binding var isPresented: Bool
    @ObservedObject var viewModel: ProxyViewModel
    @ObservedObject var confirmations: DeviceSetupConfirmationStore
    @State private var networkInfo = LocalNetworkInfo(lanIP: nil, bonjourName: nil)
    @State private var lastExportedProfileURL: URL?
    @State private var exportAlert: ExportAlertContext?
    @State private var expandedStep: Int?
    @State private var usesSetupURL = false
    @State private var allowsDirectFallback = false
    @State private var selectedExample: SetupExample?

    enum Step: Int, CaseIterable {
        case macReady = 1, installProfile, trustCertificate, configureProxy, checkTraffic

        var title: String {
            switch self {
            case .macReady: "Get this Mac ready"
            case .installProfile: "Install the profile"
            case .trustCertificate: "Turn on full trust"
            case .configureProxy: "Set the Wi-Fi proxy"
            case .checkTraffic: "Check traffic"
            }
        }

        var summary: String {
            switch self {
            case .macReady: "Start the proxy and create the HTTPS certificate."
            case .installProfile: "Send the certificate profile to the device and install it in Settings."
            case .trustCertificate: "Let the device trust JoesProxy for HTTPS."
            case .configureProxy: "Point the device's Wi-Fi at this Mac."
            case .checkTraffic: "Watch for a request from the device."
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeviceSetupProgressHeader(
                title: "iPhone and iPad Setup",
                purpose: "Route the device's Wi-Fi traffic through JoesProxy so you can inspect HTTPS.",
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
                        .accessibilityIdentifier("iosSetupTroubleshooting")
                }
                .padding(.bottom, 8)
            }
        }
        .deviceSetupSheetSize()
        .setupExampleViewer($selectedExample)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { isPresented = false }
            }
        }
        .onAppear {
            networkInfo = viewModel.currentLocalNetworkInfo()
            viewModel.captureSetupNetworkSnapshot()
            expandedStep = nextStep?.rawValue
            Task { await viewModel.startProfileServer() }
        }
        .onDisappear {
            Task { await viewModel.stopProfileServer() }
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

    private var trustContext: DeviceSetupConfirmationContext {
        .init(certificateFingerprint: viewModel.currentCertificateFingerprint)
    }

    private var proxyContext: DeviceSetupConfirmationContext {
        .init(proxyHost: networkInfo.lanIP ?? networkInfo.bonjourName,
              proxyPort: viewModel.configuration.proxyPort)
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
            let confirmed = DeviceSetupStepState(confirmations.state(.iosProfileInstalled, context: trustContext))
            if confirmed != .toDo { return confirmed }
            if viewModel.profileServerDownloadDetected { return .working("Downloaded — install it") }
            if viewModel.profileServerStartErrorMessage != nil { return .needsAttention("Link unavailable") }
            return .toDo
        case .trustCertificate:
            return DeviceSetupStepState(confirmations.state(.iosCertificateTrusted, context: trustContext))
        case .configureProxy:
            if case .captured = viewModel.deviceVerifyResult { return .verified("Traffic seen") }
            return DeviceSetupStepState(confirmations.state(.iosProxyConfigured, context: proxyContext))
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
        case .configureProxy: proxyDetails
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

    private var installDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Button {
                        shareTrustProfile()
                    } label: {
                        Label("AirDrop to iPhone or iPad", systemImage: "airplayaudio")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("iosAirDropProfile")
                    SetupNote(text: "Works with any default browser. Accept the AirDrop on the device.")
                    if let serverURL = viewModel.profileServerURL {
                        Button {
                            copy(serverURL.absoluteString, title: "Link Copied",
                                 message: "Open \(serverURL.absoluteString) in Safari on the device.")
                        } label: {
                            Label("Copy Link", systemImage: "doc.on.doc")
                        }
                        Button("Save Profile File…") { exportTrustProfile() }
                            .buttonStyle(.link)
                            .help("Save the profile to transfer it by Files, Mail or another way.")
                    }
                }
                Spacer(minLength: 0)
                profileQRCode
            }
            Text("Then on the device:").font(.callout.weight(.medium))
            SetupInstructionList(steps: [
                "Open Settings and tap Profile Downloaded.",
                "Tap Install, enter your passcode, then tap Install again.",
            ])
            confirmationButton(.iosProfileInstalled, context: trustContext,
                               title: "I installed the profile")
            SetupExampleThumbnails(examples: Self.installExamples, selection: $selectedExample)
        }
    }

    @ViewBuilder
    private var profileQRCode: some View {
        if let serverURL = viewModel.profileServerURL {
            VStack(spacing: 4) {
                QRCodeView(urlString: Self.profileQRCodeString(for: serverURL), size: 120)
                    .accessibilityIdentifier("iosProfileQRCode")
                Text("Or scan with the Camera\nand open in Safari")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(width: 132)
        } else if let errorMessage = viewModel.profileServerStartErrorMessage {
            SetupNote(text: errorMessage, systemImage: "exclamationmark.triangle")
                .frame(maxWidth: 200)
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private var trustDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            SetupInstructionList(steps: [
                "Open Settings > General > About > Certificate Trust Settings.",
                "Turn on JoesProxy Root CA, then tap Continue.",
            ])
            confirmationButton(.iosCertificateTrusted, context: trustContext,
                               title: "I turned on full trust")
            SetupExampleThumbnails(examples: Self.trustExamples, selection: $selectedExample)
        }
    }

    private var proxyDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            SetupNote(text: "The device must be on the same Wi-Fi network as this Mac.", systemImage: "wifi")
            Picker("Setup method", selection: $usesSetupURL) {
                Text("Server and port").tag(false)
                Text("Setup URL").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: 280)
            .accessibilityIdentifier("iosProxySetupMethod")

            if usesSetupURL { automaticProxyControls } else { manualProxyControls }

            confirmationButton(.iosProxyConfigured, context: proxyContext,
                               title: "I saved the proxy settings")
            SetupExampleThumbnails(examples: Self.proxyExamples, selection: $selectedExample)
        }
    }

    private var manualProxyControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow {
                    Text("Server").foregroundStyle(.secondary)
                    Text(networkInfo.lanIP ?? networkInfo.bonjourName ?? "Not found")
                        .font(.system(.title3, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("iosProxyServer")
                    Button("Copy") { copyServerHost() }
                }
                GridRow {
                    Text("Port").foregroundStyle(.secondary)
                    Text(String(viewModel.configuration.proxyPort))
                        .font(.system(.title3, design: .monospaced).weight(.semibold))
                        .textSelection(.enabled)
                        .accessibilityIdentifier("iosProxyPort")
                    Button("Copy") { copyProxyPort() }
                }
            }
            SetupInstructionList(steps: [
                "Open Settings > Wi-Fi and tap ⓘ next to the network.",
                "Tap Configure Proxy > Manual.",
                "Enter the Server and Port exactly as shown. Leave Authentication off. Tap Save.",
            ])
        }
    }

    private var automaticProxyURL: URL? {
        guard case .running(let port) = viewModel.proxyState else { return nil }
        return DeviceProxyAutoConfiguration.url(host: networkInfo.lanIP, port: port,
                                               allowsDirect: allowsDirectFallback)
    }

    private var automaticProxyControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let url = automaticProxyURL {
                Text(url.absoluteString)
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .accessibilityIdentifier("iosProxyPACURL")
                HStack {
                    Button("Copy Setup URL") {
                        copy(url.absoluteString, title: "Setup URL Copied",
                             message: "Paste it into Configure Proxy > Automatic > URL on the device.")
                    }
                    .accessibilityIdentifier("iosProxyCopyPACURL")
                    Button("Refresh Address") { networkInfo = viewModel.currentLocalNetworkInfo() }
                }
                SetupInstructionList(steps: [
                    "Open Settings > Wi-Fi and tap ⓘ next to the network.",
                    "Tap Configure Proxy > Automatic, paste the URL, then tap Save.",
                ])
                Toggle("Connect directly when JoesProxy is stopped", isOn: $allowsDirectFallback)
                    .accessibilityIdentifier("iosProxyDirectFallback")
                SetupNote(text: allowsDirectFallback
                          ? "Requests made while JoesProxy is stopped are not captured."
                          : "Requests fail while JoesProxy is stopped.")
            } else {
                SetupNote(text: "Start the proxy to get a setup URL.", systemImage: "exclamationmark.triangle")
            }
        }
    }

    private var verifyDetails: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch viewModel.deviceVerifyResult {
            case .ready:
                Button("Watch for Device Traffic") { viewModel.startDeviceVerify() }
                    .buttonStyle(.borderedProminent)
                SetupNote(text: "Then open Safari on the device and load any https:// page.")
            case .watching:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Watching… open Safari on the device now.")
                }
                Button("Cancel") { viewModel.cancelDeviceVerify() }
            case .captured(let id):
                Label("A request from the device came through JoesProxy.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                HStack {
                    Button("Show Request") {
                        viewModel.selectSessionFromUser(id)
                        isPresented = false
                    }
                    Button("Check Again") { viewModel.startDeviceVerify() }
                        .buttonStyle(.link)
                }
            case .noTrafficDetected:
                Label("No request from the device in 60 seconds.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                SetupNote(text: "Check the Server address and port in step 4. See Troubleshooting below.")
                Button("Try Again") { viewModel.startDeviceVerify() }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    // MARK: - Troubleshooting

    private var troubleshootingContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            troubleshootingRow("No traffic, or the device can't connect",
                               "Most often the Server address was mistyped. Compare it digit by digit with step 4: each of the four numbers is separated by one dot. Also allow JoesProxy in the macOS firewall.")
            SetupExampleThumbnails(examples: Self.mistakeExamples, selection: $selectedExample)
            troubleshootingRow("The link only downloads a file",
                               "Only Safari shows the install prompt. Open the link in Safari, or use AirDrop.")
            troubleshootingRow("HTTPS pages fail after installing",
                               "Full trust is still off. Repeat step 3.")
            troubleshootingRow("Some apps never appear",
                               "The proxy covers Wi-Fi only, not cellular. Apps that pin certificates or skip the system proxy can't be inspected.")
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
                                    title: String) -> some View {
        switch confirmations.state(id, context: context) {
        case .notConfirmed:
            Button(title) { confirmations.confirm(id, context: context) }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("confirm.\(id.rawValue)")
        case .confirmed:
            Button("Mark as not done") { confirmations.clear(id) }
                .buttonStyle(.link)
                .accessibilityIdentifier("unconfirm.\(id.rawValue)")
        case .stale:
            SetupNote(text: id == .iosProxyConfigured
                      ? "This Mac's address or port changed since you set the proxy. Update the device, then confirm again."
                      : "JoesProxy has a new certificate since you did this. Repeat it on the device, then confirm again.",
                      systemImage: "arrow.clockwise.circle")
            Button(title) { confirmations.confirm(id, context: context) }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("confirm.\(id.rawValue)")
        }
    }

    // MARK: - Examples

    static let installExamples = [
        SetupExample(resourceName: "setup-example-ios-download-page", caption: "Safari download page"),
        SetupExample(resourceName: "setup-example-ios-profile-downloaded", caption: "Profile downloaded"),
        SetupExample(resourceName: "setup-example-ios-settings-profile-row", caption: "Settings shows the profile"),
        SetupExample(resourceName: "setup-example-ios-install-warning", caption: "Tap Install"),
        SetupExample(resourceName: "setup-example-ios-install-confirm", caption: "Confirm Install"),
    ]

    static let trustExamples = [
        SetupExample(resourceName: "setup-example-ios-general-about", caption: "General > About"),
        SetupExample(resourceName: "setup-example-ios-trust-settings-row", caption: "Certificate Trust Settings"),
        SetupExample(resourceName: "setup-example-ios-trust-toggle", caption: "Turn on JoesProxy Root CA"),
        SetupExample(resourceName: "setup-example-ios-trust-continue", caption: "Tap Continue"),
    ]

    static let proxyExamples = [
        SetupExample(resourceName: "setup-example-ios-proxy-correct", caption: "Manual, Server and Port"),
    ]

    static let mistakeExamples = [
        SetupExample(resourceName: "setup-example-ios-proxy-mistake-missing-dot", caption: "Wrong: a dot is missing"),
        SetupExample(resourceName: "setup-example-ios-proxy-mistake-misplaced-dot", caption: "Wrong: a dot is misplaced"),
        SetupExample(resourceName: "setup-example-ios-proxy-correct", caption: "Right: four numbers"),
    ]

    /// The text the profile-install QR code encodes: the plain `http(s)://` link. The Camera app
    /// recognizes plain web links on every iOS version. It no longer recognizes the undocumented
    /// `x-safari-` prefix this used to add, and showed "No usable data" for it.
    static func profileQRCodeString(for url: URL) -> String {
        url.absoluteString
    }

    // MARK: - Actions

    private func copy(_ text: String, title: String, message: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        exportAlert = ExportAlertContext(title: title, message: message)
    }

    private func exportTrustProfile() {
        let savePanel = NSSavePanel()
        savePanel.allowedContentTypes = [UTType(filenameExtension: "mobileconfig") ?? .data]
        savePanel.canCreateDirectories = true
        savePanel.nameFieldStringValue = "JoesProxy-iOS-Trust-Profile.mobileconfig"
        savePanel.title = "Save iPhone/iPad Trust Profile"
        savePanel.message = "Transfer this file to the device, install it, then turn on full trust."

        guard savePanel.runModal() == .OK, let destinationURL = savePanel.url else { return }

        do {
            try viewModel.exportIOSTrustProfile(to: destinationURL)
            lastExportedProfileURL = destinationURL
            exportAlert = ExportAlertContext(
                title: "Trust Profile Saved",
                message: "Saved \(destinationURL.lastPathComponent). Transfer it to the device, install it, then turn on full trust."
            )
        } catch {
            exportAlert = ExportAlertContext(title: "Save Failed", message: error.localizedDescription)
        }
    }

    private func shareTrustProfile() {
        let shareURL: URL
        do {
            if let lastExportedProfileURL {
                shareURL = lastExportedProfileURL
            } else {
                let temporaryURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("JoesProxy-iOS-Trust-Profile-\(UUID().uuidString)")
                    .appendingPathExtension("mobileconfig")
                try viewModel.exportIOSTrustProfile(to: temporaryURL)
                lastExportedProfileURL = temporaryURL
                shareURL = temporaryURL
            }
        } catch {
            exportAlert = ExportAlertContext(title: "Share Failed", message: error.localizedDescription)
            return
        }

        if let airDropService = NSSharingService(named: .sendViaAirDrop) {
            airDropService.perform(withItems: [shareURL])
            return
        }
        if let sharingService = NSSharingService(named: .composeEmail) {
            sharingService.perform(withItems: [shareURL])
            return
        }
        exportAlert = ExportAlertContext(
            title: "Share Unavailable",
            message: "No supported sharing service is available. Save the profile file and transfer it another way."
        )
    }

    private func copyServerHost() {
        let host = networkInfo.lanIP ?? networkInfo.bonjourName ?? ""
        guard !host.isEmpty else {
            exportAlert = ExportAlertContext(
                title: "Copy Failed",
                message: "JoesProxy could not determine this Mac's LAN address yet."
            )
            return
        }
        copy(host, title: "Server Copied", message: "Copied \(host). Enter it as the Server on the device.")
    }

    private func copyProxyPort() {
        let port = String(viewModel.configuration.proxyPort)
        copy(port, title: "Port Copied", message: "Copied \(port). Enter it as the Port on the device.")
    }

    private func openHelpTopic(_ topic: MainWindowHelpTopic) {
        isPresented = false
        presentationState.presentHelpHub(topic: topic)
    }
}

#Preview {
    let coordinator = AppCoordinator()
    return iOSSetupWalkthroughView(
        isPresented: .constant(true),
        viewModel: coordinator.viewModel,
        confirmations: coordinator.deviceSetupConfirmations
    )
}
