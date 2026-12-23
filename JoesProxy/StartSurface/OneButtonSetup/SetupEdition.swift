import Foundation

/// The setup goals and extra steps of free JoesProxy: the core steps only. Free JoesProxy has
/// no "start when JoesProxy opens" setting and cannot add itself to an AI assistant yet.
@MainActor
enum SetupEdition {
    static var contributors: [any SetupStepContributor] {
        [CoreSetupSteps(startsWhenAppOpens: false, addsAssistantApp: false)]
    }

    static var extraSteps: [String: AppSetupStepPerformer.StepHandler] { [:] }
}
