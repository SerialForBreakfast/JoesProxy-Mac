import Foundation
import Combine

/// Drives the one-button setup screen.
///
/// Concurrency: `@MainActor`. The view reads the published state; `setUp()` starts one run task
/// on the main actor. `SetupSequence.run` awaits each step in order. At a stop, the performer awaits
/// `waitForPerson(at:)` or `askConsent(_:)`, which suspend on a checked continuation until the
/// person presses a button. Only one run and one pending question exist at a time; a second
/// `setUp()` while a run is active does nothing. Cancelling the run (`cancel()`) resumes a pending
/// question with "later", so no continuation leaks.
@MainActor
final class OneButtonSetupModel: ObservableObject {
    enum Phase: Equatable {
        case choosing
        case running(SetupPlanStep)
        case waitingForPerson(SetupPlanStep)
        case consent(SetupPlanStep, SetupConsent)
        case failed(SetupPlanStep, message: String, nextAction: String)
        case finished
    }

    @Published var chosenGoalIDs: Set<String>
    @Published private(set) var progress: SetupProgress?
    @Published private(set) var phase: Phase = .choosing
    @Published var consentDraft: SetupConsent?
    @Published private(set) var consentText: SetupConsentText = .assistant

    let goals: [SetupGoal]
    private let contributors: [any SetupStepContributor]
    private let defaults: UserDefaults
    private var runTask: Task<Void, Never>?
    private var personAnswer: CheckedContinuation<Bool, Never>?
    private var consentAnswer: CheckedContinuation<SetupConsent?, Never>?
    static let progressKey = "oneButtonSetup.progress.v1"
    static let assistantClientKey = "oneButtonSetup.assistantClient.v1"

    /// The client that the person approved in this setup, so Try Again and a relaunch continue with it.
    /// An ID only; the sign-in is never saved here.
    var assistantClientID: String? {
        get { defaults.string(forKey: Self.assistantClientKey) }
        set { defaults.set(newValue, forKey: Self.assistantClientKey) }
    }

    init(contributors: [any SetupStepContributor], defaults: UserDefaults = .standard) {
        self.contributors = contributors
        self.defaults = defaults
        goals = contributors.flatMap(\.goals)
        chosenGoalIDs = Set(goals.filter(\.isOnByDefault).map(\.id))
        if let data = defaults.data(forKey: Self.progressKey),
           let saved = try? JSONDecoder().decode(SetupProgress.self, from: data), !saved.isFinished {
            progress = saved
            chosenGoalIDs = Set(saved.plan.steps.map(\.goalID))
        }
    }

    var plannedSteps: [SetupPlanStep] {
        progress?.plan.steps ?? SetupPlan(chosenGoalIDs: chosenGoalIDs, contributors: contributors).steps
    }

    func setUp(performer: any SetupStepPerforming) {
        guard runTask == nil else { return }
        var start = progress ?? SetupProgress(plan: SetupPlan(chosenGoalIDs: chosenGoalIDs, contributors: contributors))
        if let current = start.currentStep { start.retry(current.id) }
        progress = start
        runTask = Task { [weak self] in
            guard let self else { return }
            let result = await SetupSequence.run(start, performer: performer) { [weak self] updated in
                self?.save(updated)
            }
            self.finish(result)
        }
    }

    func cancel() {
        runTask?.cancel()
        answerPerson(proceed: false)
        answerConsent(nil)
    }

    /// Called by the performer before a step that needs the person. Returns false for "Do Later".
    func waitForPerson(at step: SetupPlanStep) async -> Bool {
        phase = .waitingForPerson(step)
        return await withCheckedContinuation { personAnswer = $0 }
    }

    /// Called by the performer at a consent step. Returns nil when the person chooses Not Now.
    func askConsent(_ consent: SetupConsent, text: SetupConsentText, at step: SetupPlanStep) async -> SetupConsent? {
        consentDraft = consent
        consentText = text
        phase = .consent(step, consent)
        return await withCheckedContinuation { consentAnswer = $0 }
    }

    func markRunning(_ step: SetupPlanStep) { phase = .running(step) }

    func answerPerson(proceed: Bool) {
        personAnswer?.resume(returning: proceed)
        personAnswer = nil
    }

    func answerConsent(_ consent: SetupConsent?) {
        consentAnswer?.resume(returning: consent)
        consentAnswer = nil
        consentDraft = nil
    }

    func startOver() {
        guard runTask == nil else { return }
        defaults.removeObject(forKey: Self.progressKey)
        assistantClientID = nil
        progress = nil
        phase = .choosing
    }

    private func save(_ updated: SetupProgress) {
        progress = updated
        if let data = try? JSONEncoder().encode(updated) { defaults.set(data, forKey: Self.progressKey) }
    }

    private func finish(_ result: SetupProgress) {
        runTask = nil
        save(result)
        if result.isFinished {
            defaults.removeObject(forKey: Self.progressKey)
            assistantClientID = nil
            phase = .finished
        } else if let step = result.currentStep,
                  case let .failed(message, nextAction) = result.outcome(for: step.id) {
            phase = .failed(step, message: message, nextAction: nextAction)
        } else {
            phase = .choosing
        }
    }
}
