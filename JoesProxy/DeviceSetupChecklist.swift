import AppKit
import SwiftUI

// Shared one-screen layout for the device setup guides (iOS, tvOS, macOS, Simulator).
//
// Each step is one row: a status symbol, a plain title, a one-line summary of what the step
// does, and a status label. Clicking a row opens its detail panel, which holds the next action,
// short instructions and example screenshots. The step that needs attention next opens on its
// own, so the screen reads top to bottom without a separate status sidebar.

enum DeviceSetupStepState: Equatable {
    case toDo
    case working(String)
    case needsAttention(String)
    /// The user said they did this step on the device. The app cannot observe it, so this is
    /// not shown as verified.
    case confirmed(Date)
    /// Confirmed earlier, but the certificate, Mac address or port changed since.
    case stale
    /// Current evidence shows the step is done.
    case verified(String)

    var isDone: Bool {
        switch self {
        case .confirmed, .verified: true
        default: false
        }
    }

    var symbol: String {
        switch self {
        case .toDo: "circle.dashed"
        case .working: "clock"
        case .needsAttention: "exclamationmark.circle"
        case .confirmed: "person.crop.circle.badge.checkmark"
        case .stale: "arrow.clockwise.circle"
        case .verified: "checkmark.circle.fill"
        }
    }

    var label: String {
        switch self {
        case .toDo: "To do"
        case .working(let text): text
        case .needsAttention(let text): text
        case .confirmed: "Done — you confirmed"
        case .stale: "Check again"
        case .verified(let text): text
        }
    }

    var tint: Color {
        switch self {
        case .toDo: .secondary
        case .working: .blue
        case .needsAttention, .stale: .orange
        case .confirmed: .primary
        case .verified: .green
        }
    }

    /// Confirmation state from the store, shown as a step state.
    init(_ confirmation: DeviceSetupConfirmationState) {
        switch confirmation {
        case .notConfirmed: self = .toDo
        case .confirmed(let date): self = .confirmed(date)
        case .stale: self = .stale
        }
    }
}

/// Header line that replaces the old status sidebar: how many steps are done and what is next.
struct DeviceSetupProgressHeader: View {
    let title: String
    let purpose: String
    let states: [DeviceSetupStepState]
    let nextStepTitle: String?

    private var doneCount: Int { states.filter(\.isDone).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(purpose)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ProgressView(value: Double(doneCount), total: Double(max(states.count, 1)))
                    .frame(maxWidth: 160)
                    .accessibilityHidden(true)
                Text(progressText)
                    .font(.callout.weight(.medium))
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("deviceSetupProgress")
        }
    }

    private var progressText: String {
        if doneCount == states.count { return "All \(states.count) steps done" }
        if let nextStepTitle { return "\(doneCount) of \(states.count) done · Next: \(nextStepTitle)" }
        return "\(doneCount) of \(states.count) done"
    }
}

/// One expandable step row. The header is a button that opens or closes the detail panel.
struct DeviceSetupStepRow<Details: View>: View {
    let number: Int
    let title: String
    let summary: String
    let state: DeviceSetupStepState
    @Binding var isExpanded: Bool
    @ViewBuilder var details: () -> Details

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { isExpanded.toggle() }
            } label: {
                header
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Step \(number), \(title)")
            .accessibilityValue(state.label)
            .accessibilityHint(isExpanded ? "Hides the details" : "Shows the details")
            .accessibilityIdentifier("deviceSetupStep.\(number)")

            if isExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    details()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 36)
                .padding(.top, 6)
                .padding(.bottom, 2)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: state.symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(state.tint)
                .frame(width: 26)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(number). \(title)")
                    .font(.headline)
                Text(summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(state.label)
                .font(.callout.weight(.medium))
                .foregroundStyle(state.tint)
                .lineLimit(1)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}

/// The rows' shared container: one rounded panel with dividers between steps.
struct DeviceSetupStepList<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
    }
}

/// Numbered on-device instructions inside a detail panel.
struct SetupInstructionList: View {
    let steps: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, text in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(index + 1).")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(minWidth: 18, alignment: .trailing)
                    Text(text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .font(.callout)
    }
}

/// A short note inside a detail panel, such as what a button will do.
struct SetupNote: View {
    let text: String
    var systemImage = "info.circle"

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: systemImage)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}

// MARK: - Example screenshots

/// A screenshot from a real setup, bundled with the app.
struct SetupExample: Identifiable, Equatable {
    let resourceName: String
    let caption: String
    var id: String { resourceName }

    var image: NSImage? {
        Bundle.main.url(forResource: resourceName, withExtension: "jpg").flatMap(NSImage.init(contentsOf:))
    }
}

/// A row of small thumbnails. Clicking one opens it large.
struct SetupExampleThumbnails: View {
    let examples: [SetupExample]
    @Binding var selection: SetupExample?

    var body: some View {
        let available = examples.filter { $0.image != nil }
        if !available.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Examples from a real setup")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                // Scrolls sideways so a long set of examples never widens the sheet.
                ScrollView(.horizontal, showsIndicators: available.count > 4) {
                    HStack(alignment: .top, spacing: 10) {
                        ForEach(available) { example in
                            thumbnail(example)
                        }
                    }
                    .padding(.bottom, 2)
                }
            }
        }
    }

    private func thumbnail(_ example: SetupExample) -> some View {
        Button {
            selection = example
        } label: {
            VStack(spacing: 4) {
                if let image = example.image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 96, maxHeight: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary))
                }
                Text(example.caption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .frame(width: 96)
            }
        }
        .buttonStyle(.plain)
        .help("Show larger")
        .accessibilityLabel("Example: \(example.caption)")
        .accessibilityHint("Shows the screenshot larger")
        .accessibilityIdentifier("setupExample.\(example.resourceName)")
    }
}

/// Shows the selected example over the whole setup screen. Click anywhere or press Escape to close.
struct SetupExampleViewer: ViewModifier {
    @Binding var selection: SetupExample?

    func body(content: Content) -> some View {
        content.overlay {
            if let example = selection, let image = example.image {
                ZStack {
                    Color.black.opacity(0.75)
                        .ignoresSafeArea()
                        .onTapGesture { selection = nil }
                        .accessibilityHidden(true)
                    VStack(spacing: 10) {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .accessibilityLabel(example.caption)
                        Text(example.caption)
                            .font(.callout)
                            .foregroundStyle(.white)
                        Button("Close") { selection = nil }
                            .keyboardShortcut(.cancelAction)
                            .accessibilityIdentifier("setupExampleClose")
                    }
                    .padding(24)
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: selection)
    }
}

extension View {
    func setupExampleViewer(_ selection: Binding<SetupExample?>) -> some View {
        modifier(SetupExampleViewer(selection: selection))
    }
}

// MARK: - Sheet size

/// One fixed size for every device setup sheet. Opening a step or showing a wide example never
/// resizes the window; the step list scrolls instead. The size grows only with the app's text
/// size setting, so larger text still fits.
private struct DeviceSetupSheetSize: ViewModifier {
    @Environment(\.appTextScale) private var textScale

    static let baseWidth: CGFloat = 620
    static let baseHeight: CGFloat = 600

    func body(content: Content) -> some View {
        let scale = min(max(textScale, 1), 1.4)
        content
            .padding(16)
            .frame(width: Self.baseWidth * scale, height: Self.baseHeight * scale, alignment: .top)
    }
}

extension View {
    func deviceSetupSheetSize() -> some View {
        modifier(DeviceSetupSheetSize())
    }
}
