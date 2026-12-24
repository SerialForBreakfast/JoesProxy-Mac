import Foundation

/// Where the one-button setup is. A value type, so the app can save it and continue after a
/// relaunch, and tests can check it without a run loop.
struct SetupProgress: Hashable, Codable, Sendable {
    /// A point on the progress bar where the setup stops for the person or runs a test.
    struct Marker: Hashable, Sendable {
        enum Kind: Hashable, Sendable { case stop(SetupPlanStep.Stop), check }
        let stepID: String
        /// From 0 to 1: where the step starts on the bar.
        let position: Double
        let kind: Kind
        let isFinished: Bool
    }

    let plan: SetupPlan
    private(set) var outcomes: [String: SetupStepOutcome] = [:]

    init(plan: SetupPlan) { self.plan = plan }

    /// The first step that has no outcome, or a step that failed.
    var currentStep: SetupPlanStep? {
        plan.steps.first { step in
            guard let outcome = outcomes[step.id] else { return true }
            return !outcome.letsSetupContinue
        }
    }

    var isFinished: Bool { currentStep == nil }

    var finishedCount: Int { plan.steps.filter { outcomes[$0.id]?.letsSetupContinue == true }.count }

    /// From 0 to 1. Each step has the same width on the bar.
    var fractionComplete: Double {
        plan.steps.isEmpty ? 1 : Double(finishedCount) / Double(plan.steps.count)
    }

    /// The next step where the setup will stop for the person, from the current step forward.
    var nextStop: SetupPlanStep? {
        guard let current = currentStep, let start = plan.steps.firstIndex(of: current) else { return nil }
        return plan.steps[start...].first(where: \.needsPerson)
    }

    var markers: [Marker] {
        let count = Double(max(plan.steps.count, 1))
        return plan.steps.enumerated().compactMap { index, step in
            let kind: Marker.Kind
            if step.needsPerson {
                kind = .stop(step.stop)
            } else if step.isCheck {
                kind = .check
            } else {
                return nil
            }
            return Marker(stepID: step.id, position: Double(index) / count, kind: kind,
                          isFinished: outcomes[step.id]?.letsSetupContinue == true)
        }
    }

    mutating func record(_ outcome: SetupStepOutcome, for stepID: String) {
        guard plan.steps.contains(where: { $0.id == stepID }) else { return }
        outcomes[stepID] = outcome
    }

    /// Clears a failed step so that the next run tries it again.
    mutating func retry(_ stepID: String) {
        if outcomes[stepID]?.letsSetupContinue == false { outcomes[stepID] = nil }
    }

    func outcome(for stepID: String) -> SetupStepOutcome? { outcomes[stepID] }
}

/// Does one step. The app supplies the real work; tests supply a fake.
///
/// Concurrency: `perform` runs one step at a time, in plan order, from `SetupSequence.run`.
/// It may suspend for a long time at a stop (for example, while the person answers a macOS
/// window or works on a device), so it must not block a thread. The app's implementation is
/// `@MainActor` because it calls main-actor services; this protocol does not require that.
protocol SetupStepPerforming: Sendable {
    func perform(_ step: SetupPlanStep) async -> SetupStepOutcome
}

/// Runs the plan from the current step to the end, or to the first failure.
enum SetupSequence {
    /// Concurrency: runs the steps one after the other on the caller's task, never in parallel,
    /// because later steps need earlier ones (for example, the device check needs the profile).
    /// The run stays on the caller's actor (`#isolation`), so `onChange` runs there too: the
    /// main actor when the setup screen calls `run`.
    /// Cancelling the task stops the run before the next step; finished steps stay recorded,
    /// so a new run continues from the same place.
    static func run(_ start: SetupProgress, performer: some SetupStepPerforming,
                    isolation: isolated (any Actor)? = #isolation,
                    onChange: (SetupProgress) -> Void = { _ in }) async -> SetupProgress {
        var progress = start
        while let step = progress.currentStep, !Task.isCancelled {
            if case .failed = progress.outcome(for: step.id) { break }
            let outcome = await performer.perform(step)
            // Leaving the screen cancels the run. The answer to a stop that was open then is not
            // the person's, so the step stays open for the next run.
            if Task.isCancelled { break }
            progress.record(outcome, for: step.id)
            onChange(progress)
            if !outcome.letsSetupContinue { break }
        }
        return progress
    }
}
