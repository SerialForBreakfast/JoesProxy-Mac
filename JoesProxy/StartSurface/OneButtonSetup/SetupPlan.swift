import Foundation

/// Adds steps for the goals it knows. The core adds the shared steps; an edition adds its own
/// contributor without changing the core.
protocol SetupStepContributor: Sendable {
    var goals: [SetupGoal] { get }
    func steps(for chosenGoalIDs: Set<String>) -> [SetupPlanStep]
}

/// The ordered steps for the goals the person chose. Steps with the same ID appear one time,
/// in the position where they first appear.
struct SetupPlan: Hashable, Codable, Sendable {
    let steps: [SetupPlanStep]

    init(steps: [SetupPlanStep]) {
        var seen: Set<String> = []
        self.steps = steps.filter { seen.insert($0.id).inserted }
    }

    init(chosenGoalIDs: Set<String>, contributors: [any SetupStepContributor]) {
        self.init(steps: contributors.flatMap { $0.steps(for: chosenGoalIDs) })
    }

    var stops: [SetupPlanStep] { steps.filter(\.needsPerson) }
}

/// The steps that both editions share. An edition turns off a step that it cannot do yet.
struct CoreSetupSteps: SetupStepContributor {
    var startsWhenAppOpens = true
    var addsAssistantApp = true

    var goals: [SetupGoal] { [.seeMacTraffic, .seeSecureTraffic, .seeDeviceTraffic, .letAssistantHelp] }

    func steps(for chosen: Set<String>) -> [SetupPlanStep] {
        var steps: [SetupPlanStep] = []
        let wantsSecure = chosen.contains(SetupGoal.seeSecureTraffic.id)
        let wantsDevice = chosen.contains(SetupGoal.seeDeviceTraffic.id)
        let wantsMac = chosen.contains(SetupGoal.seeMacTraffic.id)
        if wantsMac || wantsSecure || wantsDevice {
            steps.append(SetupCopy.Steps.startProxy)
            if startsWhenAppOpens { steps.append(SetupCopy.Steps.startWhenAppOpens) }
        }
        if wantsSecure || wantsDevice {
            steps.append(SetupCopy.Steps.makeCertificate)
            steps.append(SetupCopy.Steps.trustCertificateOnMac)
        }
        if wantsMac {
            steps.append(SetupCopy.Steps.checkMacTraffic)
        }
        if wantsDevice {
            steps.append(SetupCopy.Steps.sendProfileToDevice)
            steps.append(SetupCopy.Steps.installProfileOnDevice)
            steps.append(SetupCopy.Steps.trustCertificateOnDevice)
            steps.append(SetupCopy.Steps.setDeviceWiFiProxy)
            steps.append(SetupCopy.Steps.checkDeviceTraffic)
        }
        if chosen.contains(SetupGoal.letAssistantHelp.id) {
            steps.append(SetupCopy.Steps.startAssistantConnection)
            steps.append(SetupCopy.Steps.approveAssistant)
            steps.append(SetupCopy.Steps.connectCommandTool)
            if addsAssistantApp { steps.append(SetupCopy.Steps.connectAssistantApp) }
            steps.append(SetupCopy.Steps.checkAssistant)
        }
        return steps
    }
}
