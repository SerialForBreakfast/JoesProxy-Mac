import AppKit
import SwiftUI

/// Walkthrough for routing an Xcode simulator's traffic through JoesProxy.
/// Accessible from Help > Simulator Setup Guide.
///
/// One screen of four steps. Each row shows its own status from current evidence (the device
/// list, the simulator's trust store, the system proxy controller and the routing test), so there
/// is no separate status panel. The next step that needs the user opens automatically; any row can
/// be opened to see its action, and each step keeps its manual Terminal fallback in a nested panel.
struct SimulatorSetupWalkthroughView: View {
    @Binding var isPresented: Bool
    @ObservedObject var viewModel: SimulatorSetupViewModel
    @ObservedObject var systemProxyController: SystemProxyController
    let isProxyRunning: Bool
    let startProxy: () -> Void

    @State private var expandedStep: Int?

    enum Step: Int, CaseIterable {
        case pickSimulator = 1, installCertificate, routeTraffic, testRouting

        var title: String {
            switch self {
            case .pickSimulator: "Pick a simulator"
            case .installCertificate: "Install the certificate"
            case .routeTraffic: "Route traffic"
            case .testRouting: "Test routing"
            }
        }

        var summary: String {
            switch self {
            case .pickSimulator: "Choose the booted simulator to set up."
            case .installCertificate: "Add the JoesProxy Root CA so HTTPS can be inspected."
            case .routeTraffic: "Point this Mac's proxy, which the Simulator uses, at JoesProxy."
            case .testRouting: "Open a test page in the simulator and watch for its request."
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeviceSetupProgressHeader(
                title: "Simulator Setup",
                purpose: "Route a simulator's traffic through JoesProxy so you can inspect it.",
                states: Step.allCases.map(state),
                nextStepTitle: nextStep?.title
            )
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DeviceSetupStepList {
                        ForEach(Step.allCases, id: \.self) { step in
                            if step != .pickSimulator { Divider() }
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
                        .accessibilityIdentifier("simulatorSetupTroubleshooting")
                }
                .padding(.bottom, 8)
            }
            .accessibilityIdentifier("simulatorSetupGuide")
        }
        .deviceSetupSheetSize()
        .alert("Route system proxy through JoesProxy?", isPresented: $viewModel.pendingRoutingConsent) {
            Button("Cancel", role: .cancel) { viewModel.cancelRoutingConsent() }
            Button("Enable") { viewModel.confirmRoutingConsent() }
        } message: {
            Text(viewModel.systemProxyConsentMessage)
        }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { isPresented = false }
            }
        }
        .onAppear {
            if case .idle = viewModel.discoveryState {
                viewModel.refreshDevices()
            }
            expandedStep = nextStep?.rawValue
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // The user drags the cert onto the Simulator (leaving JoesProxy), accepts the install,
            // then returns. There is no OS callback for the drop, so re-read the TrustStore whenever
            // JoesProxy regains focus to flip "not detected" → "installed".
            viewModel.refreshCertInstallStatuses()
        }
        .onChange(of: Step.allCases.map { state($0).isDone }) { _, _ in
            // When the open step is finished, move on to the next one that needs the user.
            if let expandedStep, let step = Step(rawValue: expandedStep), state(step).isDone {
                self.expandedStep = nextStep?.rawValue
            }
        }
    }

    // MARK: - State

    private var nextStep: Step? {
        Step.allCases.first { !state($0).isDone }
    }

    func state(_ step: Step) -> DeviceSetupStepState {
        switch step {
        case .pickSimulator:
            if let device = viewModel.selectedDevice, device.isSelectable {
                return device.isBooted ? .verified("Selected") : .needsAttention("Not booted")
            }
            switch viewModel.discoveryState {
            case .idle, .loading: return .working("Loading…")
            case .failed(let message):
                return .needsAttention(SimulatorSetupViewModel.isSandboxError(message) ? "Use Terminal" : "Can't list")
            case .loaded:
                if viewModel.devices.isEmpty { return .needsAttention("None found") }
                if viewModel.bootedFilterHidesDevices { return .needsAttention("None booted") }
                return .toDo
            }
        case .installCertificate:
            if case .installing = viewModel.installState { return .working("Installing…") }
            guard let device = viewModel.selectedDevice, device.isBooted else { return .toDo }
            switch viewModel.certInstallStatus(for: device) {
            case .installed?:
                return .verified("Installed")
            case .notInstalled?:
                switch viewModel.installState {
                case .failed: return .needsAttention("Install failed")
                case .succeeded: return .needsAttention("Not detected")
                case .idle, .installing: return .toDo
                }
            case .unknown?:
                return .needsAttention("Status unknown")
            case nil:
                if case .failed = viewModel.installState { return .needsAttention("Install failed") }
                return .toDo
            }
        case .routeTraffic:
            switch systemProxyController.status {
            case .active: return .verified("Active")
            case .failed: return .needsAttention("Failed")
            case .inactive:
                guard viewModel.isSystemProxyRoutingEnabled else { return .toDo }
                return isProxyRunning ? .working("Turning on…") : .needsAttention("Start the proxy")
            }
        case .testRouting:
            switch viewModel.verificationResult {
            case .ready: return .toDo
            case .openingURL: return .working("Testing…")
            case .captured: return .verified("Traffic seen")
            case .noTrafficDetected: return .needsAttention("No traffic yet")
            case .commandFailed(let message):
                return .needsAttention(SimulatorSetupViewModel.isSandboxError(message) ? "Use Terminal" : "Test failed")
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
        case .pickSimulator: pickDetails
        case .installCertificate: certificateDetails
        case .routeTraffic: routingDetails
        case .testRouting: testDetails
        }
    }

    // MARK: Step 1: Pick a simulator

    private var pickDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch viewModel.discoveryState {
            case .idle, .loading:
                progressLine("Loading simulators…")
            case .failed(let message):
                warningLine(SimulatorSetupViewModel.isSandboxError(message)
                            ? "JoesProxy can't run simctl inside the App Sandbox. Pick a simulator by UDID below."
                            : message)
            case .loaded:
                Toggle("Show booted simulators only", isOn: $viewModel.showBootedOnly)
                    .accessibilityIdentifier("simulatorSetupBootedOnlyToggle")
                if viewModel.devices.isEmpty {
                    warningLine("No simulators found. Install a simulator runtime in Xcode, then refresh.")
                } else if viewModel.bootedFilterHidesDevices {
                    warningLine("No simulator is booted. Open one in Simulator, then refresh.")
                } else {
                    deviceList
                }
            }

            if let device = viewModel.selectedDevice, device.isSelectable, !device.isBooted {
                SetupNote(text: "Boot \(device.name) in Simulator, then refresh.",
                          systemImage: "exclamationmark.triangle")
            }

            Button {
                viewModel.refreshDevices()
            } label: {
                Label("Refresh List", systemImage: "arrow.clockwise")
            }
            .disabled(viewModel.discoveryState == .loading)
            .accessibilityIdentifier("simulatorSetupRefreshButton")

            if case .failed = viewModel.discoveryState {
                manualSelection
            }
        }
    }

    private var deviceList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(viewModel.devicesByPlatform, id: \.platform) { group in
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.platform.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                    ForEach(group.devices) { device in
                        simulatorRow(device)
                    }
                }
            }
        }
    }

    private func simulatorRow(_ device: SimulatorDevice) -> some View {
        let isSelected = viewModel.selectedDeviceID == device.id
        return Button {
            guard device.isSelectable else { return }
            viewModel.selectedDeviceID = device.id
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.name)
                        .fontWeight(.medium)
                    Text("\(device.runtimeName ?? device.runtimeIdentifier) · \(device.state) · \(device.supportTier.title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !device.availability.isAvailable {
                        Text(device.availability.displayText)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Color.accentColor.opacity(0.12) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!device.isSelectable)
        .help(device.supportTier.detail)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("simulatorSetupDeviceRow-\(device.udid)")
    }

    private var manualSelection: some View {
        DisclosureGroup("Select manually by UDID") {
            VStack(alignment: .leading, spacing: 8) {
                SetupNote(text: "Run this in Terminal and copy a booted simulator's UDID.")
                copyableTextRow(
                    title: "List simulators",
                    value: viewModel.simulatorListCommandText,
                    copyIdentifier: "simulatorSetupListDevicesCopyButton"
                )
                HStack(spacing: 8) {
                    TextField("Simulator UDID", text: $viewModel.manualSimulatorUDID)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { viewModel.selectManualSimulator() }
                        .accessibilityIdentifier("simulatorSetupManualUDIDField")
                    Button("Select") { viewModel.selectManualSimulator() }
                        .accessibilityIdentifier("simulatorSetupSelectManualUDIDButton")
                }
                if let error = viewModel.manualSimulatorSelectionError {
                    warningLine(error)
                        .accessibilityIdentifier("simulatorSetupManualUDIDError")
                }
                if let selectedDevice = viewModel.selectedDevice {
                    Label("Selected \(selectedDevice.udid)", systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("simulatorSetupManualUDIDSelected")
                }
            }
            .padding(.top, 6)
        }
        .accessibilityIdentifier("simulatorSetupManualUDIDDisclosure")
    }

    // MARK: Step 2: Install the certificate

    private var certificateDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            certificateDragTile
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                certificateStatusNote
                Spacer(minLength: 8)
                Button {
                    viewModel.refreshCertInstallStatuses()
                } label: {
                    Label("Recheck", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .help("Read the simulator's trust store again.")
                .accessibilityIdentifier("simulatorSetupRecheckCertButton")
            }
            SetupNote(text: viewModel.rootCertificateExpiryDescription, systemImage: "calendar.badge.clock")
                .accessibilityIdentifier("simulatorSetupRootCAExpiry")
            manualInstall
        }
    }

    private var certificateDragTile: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.badge.gearshape")
                .font(.title)
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("JoesProxy Root CA.cer")
                    .fontWeight(.medium)
                Text("Drag onto the open Simulator window.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "hand.draw")
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: 360, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        .onDrag {
            viewModel.logCertificateDragInitiated()
            if let url = viewModel.rootCertificateDragURL() {
                return NSItemProvider(contentsOf: url) ?? NSItemProvider()
            }
            return NSItemProvider()
        }
        .help("Drag onto a booted Simulator window to install the root certificate")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("JoesProxy Root CA certificate, draggable to Simulator")
        .accessibilityIdentifier("simulatorSetupCertificateDragIcon")
    }

    /// What the app knows about the selected simulator's trust store. The row label carries the
    /// verdict; this line says where it came from and what happens next.
    @ViewBuilder
    private var certificateStatusNote: some View {
        if case .installing = viewModel.installState {
            progressLine("Installing the certificate…")
        } else if let device = viewModel.selectedDevice {
            if !device.isBooted {
                SetupNote(text: "Boot \(device.name) to check it.", systemImage: "exclamationmark.triangle")
            } else {
                switch viewModel.certInstallStatus(for: device) {
                case .installed?:
                    SetupNote(text: "Found in \(device.name)'s trust store.", systemImage: "checkmark.seal")
                case .notInstalled?:
                    SetupNote(text: "Not in \(device.name) yet. JoesProxy checks again when you come back to it.")
                case .unknown(let reason)?:
                    SetupNote(text: reason, systemImage: "questionmark.circle")
                case nil:
                    SetupNote(text: "Checking \(device.name)…", systemImage: "hourglass")
                }
            }
        } else {
            SetupNote(text: "Pick a simulator in step 1 first.")
        }
    }

    private var manualInstall: some View {
        DisclosureGroup("Install manually (Terminal)") {
            VStack(alignment: .leading, spacing: 8) {
                SetupNote(text: "Runs simctl for the selected simulator. Then turn on full trust in Settings > General > About > Certificate Trust Settings.")
                commandBlock(viewModel.installCommandText)
                HStack {
                    Button("Install in Selected Simulator") {
                        viewModel.installCertificateInSelectedSimulator()
                    }
                    .disabled(!viewModel.canInstallCertificate)
                    .accessibilityIdentifier("simulatorSetupInstallCertificateButton")
                    if let command = viewModel.installCommandText {
                        copyButton(command, label: "Copy Command")
                    }
                }
                installResult
            }
            .padding(.top, 6)
        }
        .accessibilityIdentifier("simulatorSetupManualInstallDisclosure")
    }

    @ViewBuilder
    private var installResult: some View {
        switch viewModel.installState {
        case .idle, .installing:
            EmptyView()
        case .succeeded:
            Label("The install command finished.", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .failed(let message, _):
            warningLine(SimulatorSetupViewModel.isSandboxError(message)
                        ? "JoesProxy can't run simctl inside the App Sandbox. Copy the command and run it in Terminal."
                        : message)
        }
    }

    // MARK: Step 3: Route traffic

    private var routingDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle("Route this Mac's proxy through JoesProxy", isOn: $viewModel.isSystemProxyRoutingEnabled)
                .accessibilityIdentifier("simulatorSetupSystemProxyToggle")
            SetupNote(text: (viewModel.isSystemProxyStrictCapture ? Self.strictCaption : Self.failOpenCaption)
                      + " Turn it off to restore your previous settings.")
            routingStatus
            DisclosureGroup("Configure manually") {
                SetupInstructionList(steps: [
                    "Open System Settings > Network > your connection > Details > Proxies.",
                    "Turn on Web Proxy (HTTP) and Secure Web Proxy (HTTPS).",
                    "Use server 127.0.0.1 and port \(String(viewModel.proxyPort)) for both.",
                    "Restart Simulator if it was already open.",
                ])
                .padding(.top, 6)
            }
            .accessibilityIdentifier("simulatorSetupManualRoutingDisclosure")
        }
    }

    private static let failOpenCaption = "If JoesProxy stops, traffic goes direct so the network keeps working."
    private static let strictCaption = "Strict capture: if JoesProxy stops, the internet stops until you reopen JoesProxy or turn the proxy off in System Settings."

    @ViewBuilder
    private var routingStatus: some View {
        switch systemProxyController.status {
        case .active(let host, let port, _):
            Label("Routing through JoesProxy at \(host):\(String(port)).", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            SetupNote(text: "A Simulator that was already open may need a restart to pick this up.")
        case .failed(let message):
            warningLine("Couldn't change the system proxy: \(message)")
        case .inactive:
            if viewModel.isSystemProxyRoutingEnabled {
                if isProxyRunning {
                    progressLine("Turning on routing…")
                } else {
                    Button {
                        startProxy()
                    } label: {
                        Label("Start Proxy", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("simulatorSetupStartProxyButton")
                    SetupNote(text: "Routing turns on when the proxy starts. MCP and CLI can't start it.")
                }
            }
        }
    }

    // MARK: Step 4: Test routing

    private var testDetails: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    viewModel.verifySelectedSimulatorRouting()
                } label: {
                    Label(testButtonTitle, systemImage: "checkmark.seal")
                }
                .buttonStyle(.borderedProminent)
                .disabled(!viewModel.canVerifyRouting)
                .accessibilityIdentifier("simulatorSetupRunRoutingTestButton")
                if viewModel.selectedDevice == nil {
                    SetupNote(text: "Pick a simulator in step 1 first.")
                }
            }
            testResult
            manualTest
        }
    }

    private var testButtonTitle: String {
        switch viewModel.verificationResult {
        case .ready, .openingURL: "Run Routing Test"
        case .captured, .noTrafficDetected, .commandFailed: "Run Again"
        }
    }

    @ViewBuilder
    private var testResult: some View {
        switch viewModel.verificationResult {
        case .ready:
            SetupNote(text: "Opens \(viewModel.verificationURLString) in the simulator and waits for the request.")
        case .openingURL:
            progressLine("Opening the test page and watching for traffic…")
        case .captured:
            Label("JoesProxy saw the simulator's request.", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
            SetupNote(text: "This checks HTTP routing. HTTPS inspection needs the certificate from step 2.")
        case .noTrafficDetected:
            warningLine("No request arrived. Check that step 3 is Active, restart the Simulator if it was already open, then run again.")
        case .commandFailed(let message):
            warningLine(SimulatorSetupViewModel.isSandboxError(message)
                        ? "JoesProxy can't open URLs in the simulator from the App Sandbox. Use Test manually below."
                        : message)
        }
    }

    private var manualTest: some View {
        DisclosureGroup("Test manually") {
            VStack(alignment: .leading, spacing: 8) {
                SetupNote(text: "Open this URL in the simulator's Safari, or run the command. Then look for the request in JoesProxy.")
                copyableTextRow(
                    title: "Test URL",
                    value: viewModel.verificationURLString,
                    copyIdentifier: "simulatorSetupVerificationURLCopyButton"
                )
                commandBlock(viewModel.verificationCommandText)
                if let command = viewModel.verificationCommandText {
                    copyButton(command, label: "Copy Command")
                }
            }
            .padding(.top, 6)
        }
        .accessibilityIdentifier("simulatorSetupManualVerifyDisclosure")
    }

    // MARK: - Troubleshooting

    private var troubleshootingContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            troubleshootingRow("No traffic in the test",
                               "Step 3 must show Active. A Simulator opened before routing turned on may need a restart.")
            troubleshootingRow("A message mentions the App Sandbox",
                               "This build can't run simctl. Use the manual option inside each step and run it in Terminal.")
            troubleshootingRow("Some apps never appear",
                               "Apps that pin certificates or skip the system proxy can't be inspected. Check tvOS and visionOS on the exact runtime you use.")
            troubleshootingRow("When you're done",
                               "Turn off routing in step 3 to restore this Mac's previous proxy settings.")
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

    private func progressLine(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
            Text(text)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func warningLine(_ text: String) -> some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
        .font(.callout)
    }

    private func copyableTextRow(title: String, value: String, copyIdentifier: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Text(value)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("Copy") { viewModel.copyToPasteboard(value) }
                .controlSize(.small)
                .accessibilityLabel("Copy \(title)")
                .accessibilityIdentifier(copyIdentifier)
        }
        .padding(8)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func commandBlock(_ command: String?) -> some View {
        Text(command ?? "Pick a simulator to show the command.")
            .font(.system(.caption, design: .monospaced))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func copyButton(_ text: String, label: String) -> some View {
        Button {
            viewModel.copyToPasteboard(text)
        } label: {
            Label(label, systemImage: "doc.on.doc")
        }
    }
}
