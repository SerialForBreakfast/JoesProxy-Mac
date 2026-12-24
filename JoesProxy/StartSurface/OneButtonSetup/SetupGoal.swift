import Foundation

/// One thing the person wants JoesProxy to do. The person picks goals; the app plans the steps.
/// Editions add goals with a `SetupStepContributor`, so the core never names an edition feature.
struct SetupGoal: Hashable, Codable, Sendable, Identifiable {
    let id: String
    let title: String
    let detail: String
    let isOnByDefault: Bool

    static let seeMacTraffic = SetupGoal(
        id: "mac-traffic",
        title: "See the traffic from apps on this Mac",
        detail: "JoesProxy starts when you open it and records the requests that apps on this Mac send.",
        isOnByDefault: true)

    static let seeSecureTraffic = SetupGoal(
        id: "secure-traffic",
        title: "Read secure (HTTPS) traffic",
        detail: "JoesProxy makes its own certificate. Your Mac must trust the certificate before JoesProxy can read secure traffic.",
        isOnByDefault: true)

    static let seeDeviceTraffic = SetupGoal(
        id: "device-traffic",
        title: "See the traffic from an iPhone or iPad",
        detail: "JoesProxy sends a settings file to the device. You install the file and change one Wi-Fi setting on the device.",
        isOnByDefault: false)

    static let letAssistantHelp = SetupGoal(
        id: "assistant",
        title: "Let your AI assistant use JoesProxy",
        detail: "Your AI assistant can read recordings and run tests for you. You choose what it can do. JoesProxy asks you one time.",
        isOnByDefault: true)
}
