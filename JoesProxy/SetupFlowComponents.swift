import SwiftUI

/// Reuses the setup tab treatment while keeping status icons visible on macOS.
/// Native segmented pickers discard the image in a title-and-icon label.
struct SetupStageTabs: View {
    @Environment(\.appTextScale) private var scale
    @Binding var selection: GuidedSetupSection
    let status: (GuidedSetupSection) -> SetupReadinessStatus
    var body: some View {
        HStack(spacing: 2) {
            ForEach(GuidedSetupSection.allCases) { section in
                tab(section)
            }
        }
        .padding(2)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Setup section")
    }

    private func tab(_ section: GuidedSetupSection) -> some View {
        let readiness = status(section)
        let selected = selection == section
        let iconColor: Color = readiness == .verified ? .green :
            readiness == .needsAttention ? .orange : selected ? .white : .secondary
        let textColor: Color = selected ? .white : .primary
        let backgroundColor: Color = selected ? .accentColor : .clear
        return Button { selection = section } label: {
                    HStack(spacing: 5) {
                        Image(systemName: readiness.symbol)
                            .foregroundStyle(iconColor)
                            .accessibilityHidden(true)
                        Text(section.title).appFont(.body, scale: scale)
                            .foregroundStyle(textColor)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(backgroundColor,
                                in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(section.title)
                .accessibilityValue(readiness.label)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
                .accessibilityIdentifier("guidedSetupTab.\(section.rawValue)")
                .help("\(section.title): \(readiness.label)")
    }
}

struct SetupStatusRowView: View {
    let row: SetupReadinessRow
    @Environment(\.appTextScale) private var scale
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(row.title, systemImage: row.status.symbol)
                .appFont(.headline, scale: scale).foregroundStyle(row.status == .verified ? Color.green : Color.primary)
                .accessibilityValue(row.status.label)
            Text(row.detail).appFont(.body, scale: scale).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension SetupReadinessStatus {
    var label: String {
        switch self {
        case .notStarted: "Not started"
        case .working: "Working"
        case .needsYourAction: "Needs your action"
        case .verified: "Verified"
        case .needsAttention: "Needs attention"
        case .skipped: "Skipped"
        case .stale: "Stale — check again"
        }
    }
    var symbol: String {
        switch self {
        case .verified: "checkmark.circle.fill"
        case .working: "clock"
        case .needsYourAction: "person.crop.circle.badge.exclamationmark"
        case .needsAttention: "exclamationmark.circle"
        case .skipped: "minus.circle"
        case .stale: "arrow.clockwise.circle"
        case .notStarted: "circle.dashed"
        }
    }
}

struct SetupPortEditor: View {
    @ObservedObject var flow: SetupFlowCoordinator
    @Environment(\.appTextScale) private var scale
    @State private var draft = ""
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Proxy listening port")
                TextField("9090", text: $draft).textFieldStyle(.roundedBorder)
                    .frame(width: 90 * scale).disabled(flow.working)
                    .accessibilityIdentifier("setupListeningPort")
                Button(flow.isRunning ? "Update and restart" : "Save port") {
                    guard let port = flow.validatePort(draft) else { return }
                    Task {
                        do { try await flow.updatePort(port); error = nil }
                        catch { self.error = error.localizedDescription }
                    }
                }.disabled(flow.working || flow.validatePort(draft) == nil || UInt16(draft) == flow.port)
            }
            if flow.isRunning && UInt16(draft) != flow.port {
                Label("Updating the port briefly interrupts capture. Device proxy settings must use the new port.", systemImage: "exclamationmark.triangle")
            }
            if let message = error ?? flow.message { Text(message).fixedSize(horizontal: false, vertical: true) }
        }
        .onAppear { draft = String(flow.port) }
        .onChange(of: flow.port) { _, value in draft = String(value) }
    }
}
