import Foundation

/// One step of the one-button setup. Text is plain words; `PlainWordsCheck` tests every step.
struct SetupPlanStep: Hashable, Codable, Sendable, Identifiable {
    /// Where the setup stops for the person. The progress bar shows a marker for each stop.
    enum Stop: String, Codable, Sendable {
        /// The app does the step without asking.
        case none
        /// macOS shows its own window (for example, a password request). The app tells the person before it appears.
        case macOSPrompt
        /// JoesProxy asks one question, with a choice for each item.
        case consent
        /// The person does something on another device.
        case onDevice
    }

    let id: String
    let goalID: String
    let title: String
    /// What the app does, in one or two sentences.
    let detail: String
    let stop: Stop
    /// True when the step tests that earlier steps work. The progress bar marks it.
    let isCheck: Bool
    /// What the person will see at the stop and why. Shown before macOS or the device asks.
    let stopNotice: String?

    init(id: String, goalID: String, title: String, detail: String,
         stop: Stop = .none, isCheck: Bool = false, stopNotice: String? = nil) {
        self.id = id
        self.goalID = goalID
        self.title = title
        self.detail = detail
        self.stop = stop
        self.isCheck = isCheck
        self.stopNotice = stopNotice
    }

    var needsPerson: Bool { stop != .none }
}

/// What happened when the app tried a step.
enum SetupStepOutcome: Hashable, Codable, Sendable {
    case done
    /// The step was not needed, for example because the setting was already on.
    case alreadyDone
    /// The person said no, or chose to do the step later. The setup continues.
    case skipped(reason: String)
    /// The step did not work. `nextAction` tells the person what to do, in plain words.
    case failed(message: String, nextAction: String)

    var letsSetupContinue: Bool {
        switch self {
        case .done, .alreadyDone, .skipped: return true
        case .failed: return false
        }
    }
}
