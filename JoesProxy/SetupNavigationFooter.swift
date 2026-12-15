import SwiftUI

/// Lives outside the scrolling page so dismissal never depends on checklist height.
struct SetupNavigationFooter: View {
    let nextTitle: String
    let finishes: Bool
    let back: (() -> Void)?
    let close: () -> Void
    let next: () -> Void
    var readiness: SetupReadinessStatus = .notStarted
    var skipTitle: String? = nil
    var skip: (() -> Void)? = nil

    var body: some View {
        ViewThatFits(in: .horizontal) {
            navigationRow
            VStack(alignment: .trailing, spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        if let back { Button("Back", action: back) }
                        skipButton
                        nextButton
                    }
                    VStack(alignment: .trailing, spacing: 8) {
                        if let back { Button("Back", action: back) }
                        skipButton
                        nextButton
                    }
                }
                HStack {
                    Button("Close", action: close)
                        .keyboardShortcut(.cancelAction)
                        .accessibilityIdentifier("guidedSetupClose")
                    Spacer()
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .layoutPriority(1)
    }

    private var navigationRow: some View {
        HStack {
            Button("Close", action: close)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("guidedSetupClose")
            Spacer()
            if let back { Button("Back", action: back) }
            skipButton
            nextButton
        }
    }

    @ViewBuilder private var skipButton: some View {
        if let skipTitle, let skip {
            Button(skipTitle, action: skip)
                .accessibilityIdentifier("guidedSetupSkip")
        }
    }

    private var nextButton: some View {
        Button(action: next) {
                if readiness == .verified { Label(nextTitle, systemImage: "checkmark.circle.fill") }
                else { Text(nextTitle) }
            }
                .tint(readiness == .verified ? .green : .accentColor)
                .buttonStyle(.borderedProminent)
                .accessibilityValue(readiness.label)
                .accessibilityIdentifier(finishes ? "guidedSetupFinish" : "guidedSetupNext")
    }
}
