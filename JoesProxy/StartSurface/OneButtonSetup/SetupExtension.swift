import Foundation

/// Goals and steps that the installed module adds to the one-button setup. Shared code plans and
/// runs them without naming the module.
@MainActor
struct SetupExtension {
    typealias Handler = @MainActor (SetupPlanStep, OneButtonSetupModel) async -> SetupStepOutcome

    let contributors: [any SetupStepContributor]
    /// What each added step does, by step ID.
    let handlers: [String: Handler]
}
