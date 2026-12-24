import SwiftUI

/// The first-run screen: choose goals, press Set Up, and watch the progress bar. The bar marks
/// each place where the setup stops for you (a hand) and each test (a seal), so you can see
/// where it will stop before it gets there.
struct OneButtonSetupView: View {
    @ObservedObject var model: OneButtonSetupModel
    let makePerformer: @MainActor (OneButtonSetupModel) -> any SetupStepPerforming
    let onStepByStep: () -> Void
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(SetupCopy.screenTitle).font(.title2.weight(.semibold))
            switch model.phase {
            case .choosing: choosing
            case .running(let step): progressSection(current: step)
            case .waitingForPerson(let step):
                progressSection(current: step)
                stopCard(step)
            case .consent(let step, _):
                progressSection(current: step)
                consentCard
            case let .failed(step, message, nextAction):
                progressSection(current: step)
                failureCard(message: message, nextAction: nextAction)
            case .finished: finished
            }
        }
        .onDisappear { model.cancel() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("oneButtonSetupView")
    }

    private var choosing: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(SetupCopy.screenIntro).foregroundStyle(.secondary)
            ForEach(model.goals) { goal in
                Toggle(isOn: Binding(
                    get: { model.chosenGoalIDs.contains(goal.id) },
                    set: { if $0 { model.chosenGoalIDs.insert(goal.id) } else { model.chosenGoalIDs.remove(goal.id) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(goal.title)
                        Text(goal.detail).font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.checkbox)
                .disabled(model.progress != nil)
                .accessibilityIdentifier("setupGoal-\(goal.id)")
            }
            stopSummary
            HStack {
                Button(SetupCopy.setUpButton) { model.setUp(performer: makePerformer(model)) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.chosenGoalIDs.isEmpty)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("oneButtonSetUpButton")
                Button(SetupCopy.stepByStepButton, action: onStepByStep)
                    .buttonStyle(.link)
                    .accessibilityIdentifier("setupStepByStepButton")
            }
            if model.progress != nil {
                Text(SetupCopy.savedRunLine).font(.callout).foregroundStyle(.secondary)
                Button(SetupCopy.startOverButton) { model.startOver() }
                    .accessibilityIdentifier("setupStartOverButton")
            }
            Text(SetupCopy.changeLater).font(.callout).foregroundStyle(.secondary)
        }
    }

    /// Before the person presses Set Up, list where the setup will stop for them.
    private var stopSummary: some View {
        let stops = model.plannedSteps.filter(\.needsPerson)
        return VStack(alignment: .leading, spacing: 4) {
            if !stops.isEmpty {
                Text("JoesProxy stops \(stops.count == 1 ? "1 time" : "\(stops.count) times") for you:")
                    .font(.callout.weight(.medium))
                ForEach(stops) { step in
                    Label(step.title, systemImage: Self.symbol(for: step.stop)).font(.callout)
                }
            }
        }
    }

    private func progressSection(current: SetupPlanStep) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let progress = model.progress {
                SetupProgressBar(progress: progress)
                    .frame(height: 28)
                    .accessibilityLabel(SetupCopy.progressLine(finished: progress.finishedCount, total: progress.plan.steps.count))
                    .accessibilityValue(current.title)
                Text(SetupCopy.progressLine(finished: progress.finishedCount, total: progress.plan.steps.count))
                    .font(.callout).foregroundStyle(.secondary)
                Text(current.title).font(.headline)
                Text(current.detail).fixedSize(horizontal: false, vertical: true)
                if let stop = progress.nextStop, stop.id != current.id {
                    Text(SetupCopy.nextStopLine(stop)).font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing: 16) {
                    Label(SetupCopy.legendMacOS, systemImage: Self.symbol(for: .macOSPrompt))
                    Label(SetupCopy.legendConsent, systemImage: Self.symbol(for: .consent))
                    Label(SetupCopy.legendDevice, systemImage: Self.symbol(for: .onDevice))
                    Label(SetupCopy.legendCheck, systemImage: "checkmark.seal")
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func stopCard(_ step: SetupPlanStep) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Label(step.stopNotice ?? step.detail, systemImage: Self.symbol(for: step.stop))
                    .fixedSize(horizontal: false, vertical: true)
                if step.id == SetupCopy.Steps.sendProfileToDevice.id {
                    Text(SetupCopy.DeviceProfile.airDropNote).font(.callout).foregroundStyle(.secondary)
                    Text(SetupCopy.DeviceProfile.qrCaption).font(.callout).foregroundStyle(.secondary)
                }
                HStack {
                    Button(SetupCopy.continueButton) { model.answerPerson(proceed: true) }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("setupContinueButton")
                    Button(SetupCopy.doLaterButton) { model.answerPerson(proceed: false) }
                }
            }
        }
    }

    @ViewBuilder
    private var consentCard: some View {
        if let draft = model.consentDraft {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Text(model.consentText.intro).fixedSize(horizontal: false, vertical: true)
                    ForEach(draft.items) { item in
                        Toggle(isOn: Binding(
                            get: { model.consentDraft?.isOn(item.id) ?? false },
                            set: { model.consentDraft?.set(item.id, on: $0) })) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                Text(item.detail).font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(.checkbox)
                        .disabled(item.isRequired)
                        .accessibilityIdentifier("setupConsent-\(item.id)")
                    }
                    ForEach(model.consentText.notes, id: \.self) { note in
                        Label(note, systemImage: "info.circle").font(.callout)
                    }
                    HStack {
                        Button(SetupCopy.Assistant.allowButton) { model.answerConsent(model.consentDraft) }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("setupConsentAllowButton")
                        Button(SetupCopy.Assistant.cancelButton) { model.answerConsent(nil) }
                    }
                }
            }
        }
    }

    private func failureCard(message: String, nextAction: String) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Label(message, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                Text(nextAction).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button(SetupCopy.tryAgainButton) { model.setUp(performer: makePerformer(model)) }
                        .buttonStyle(.borderedProminent)
                    Button(SetupCopy.stepByStepButton, action: onStepByStep).buttonStyle(.link)
                    Button(SetupCopy.startOverButton) { model.startOver() }
                        .accessibilityIdentifier("setupFailureStartOverButton")
                }
            }
        }
    }

    private var finished: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(SetupCopy.finishedTitle, systemImage: "checkmark.circle.fill").font(.headline)
            Text(SetupCopy.finishedDetail)
            Button(SetupCopy.continueButton, action: onDone).buttonStyle(.borderedProminent)
        }
    }

    static func symbol(for stop: SetupPlanStep.Stop) -> String {
        switch stop {
        case .none: return "circle"
        case .macOSPrompt: return "lock.shield"
        case .consent: return "hand.raised.fill"
        case .onDevice: return "iphone"
        }
    }
}

/// A progress bar with a marker at each stop and each test.
struct SetupProgressBar: View {
    let progress: SetupProgress

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.2)).frame(height: 8)
                Capsule().fill(Color.accentColor)
                    .frame(width: geometry.size.width * progress.fractionComplete, height: 8)
                    .animation(.easeInOut, value: progress.fractionComplete)
                ForEach(progress.markers, id: \.stepID) { marker in
                    Image(systemName: Self.symbol(for: marker))
                        .foregroundStyle(marker.isFinished ? Color.green : Color.orange)
                        .background(Circle().fill(.background).padding(-2))
                        .offset(x: geometry.size.width * marker.position - 8)
                        .accessibilityHidden(true)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    static func symbol(for marker: SetupProgress.Marker) -> String {
        switch marker.kind {
        case .check: return marker.isFinished ? "checkmark.seal.fill" : "checkmark.seal"
        case .stop(let stop): return marker.isFinished ? "checkmark.circle.fill" : OneButtonSetupView.symbol(for: stop)
        }
    }
}
