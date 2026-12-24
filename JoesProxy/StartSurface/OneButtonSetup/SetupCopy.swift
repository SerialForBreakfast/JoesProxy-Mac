import Foundation

/// Every line that a person reads in the one-button setup. Written to the setup writing guide
/// (`memlog/Research/Setup-Writing-Guide.md`). `PlainWordsCheck` tests each line.
enum SetupCopy {
    static let screenTitle = "Set up JoesProxy"
    static let screenIntro = "Choose what you want to do. JoesProxy does the setup and stops only when it needs you."
    static let setUpButton = "Set Up"
    static let continueButton = "Continue"
    static let doLaterButton = "Do Later"
    static let tryAgainButton = "Try Again"
    static let stepByStepButton = "Set Up Step by Step Instead"
    static let startOverButton = "Start Over"
    static let savedRunLine = "JoesProxy saved your last setup. Click Set Up to continue, or click Start Over to choose again."
    static let changeLater = "You can change each choice later in Settings."
    static let finishedTitle = "JoesProxy is ready"
    static let finishedDetail = "All the steps you chose are done. You can change each choice later in Settings."
    static let legendMacOS = "macOS asks you."
    static let legendConsent = "JoesProxy asks you."
    static let legendDevice = "You do a step on the device."
    static let legendCheck = "JoesProxy tests the setup here."

    static func progressLine(finished: Int, total: Int) -> String {
        "Step \(min(finished + 1, total)) of \(total)"
    }

    static func nextStopLine(_ step: SetupPlanStep) -> String {
        "Next stop for you: \(step.title)."
    }

    enum Steps {
        static let startProxy = SetupPlanStep(
            id: "start-proxy", goalID: SetupGoal.seeMacTraffic.id,
            title: "Start recording traffic",
            detail: "JoesProxy starts the proxy on this Mac. Apps send their traffic through JoesProxy, and JoesProxy records the traffic.")

        static let startWhenAppOpens = SetupPlanStep(
            id: "start-when-app-opens", goalID: SetupGoal.seeMacTraffic.id,
            title: "Start each time JoesProxy opens",
            detail: "JoesProxy turns on the setting that starts recording when you open JoesProxy.")

        static let makeCertificate = SetupPlanStep(
            id: "make-certificate", goalID: SetupGoal.seeSecureTraffic.id,
            title: "Make the JoesProxy certificate",
            detail: "JoesProxy makes a certificate for this Mac. The certificate lets JoesProxy read secure (HTTPS) traffic.")

        static let trustCertificateOnMac = SetupPlanStep(
            id: "trust-certificate-mac", goalID: SetupGoal.seeSecureTraffic.id,
            title: "Trust the certificate on this Mac",
            detail: "Your Mac must trust the JoesProxy certificate. Only you can approve the change.",
            stop: .macOSPrompt,
            stopNotice: "macOS asks for your Mac password. Enter the password to trust the JoesProxy certificate. JoesProxy does not see your password.")

        static let checkMacTraffic = SetupPlanStep(
            id: "check-mac-traffic", goalID: SetupGoal.seeMacTraffic.id,
            title: "Test the recording on this Mac",
            detail: "JoesProxy sends one test request and makes sure that the request appears in the list.",
            isCheck: true)

        static let sendProfileToDevice = SetupPlanStep(
            id: "send-profile", goalID: SetupGoal.seeDeviceTraffic.id,
            title: "Send the settings file to your iPhone or iPad",
            detail: "JoesProxy opens AirDrop with the settings file. Choose your device in the AirDrop window.",
            stop: .onDevice,
            stopNotice: "On the iPhone or iPad, tap Accept. If AirDrop does not show your device, use the QR code or the link instead.")

        static let installProfileOnDevice = SetupPlanStep(
            id: "install-profile", goalID: SetupGoal.seeDeviceTraffic.id,
            title: "Install the settings file on the device",
            detail: "On the device, open Settings and tap Profile Downloaded. Tap Install, enter the device passcode, then tap Install again.",
            stop: .onDevice,
            stopNotice: "Install the file within 8 minutes. After 8 minutes, the device deletes the file and you must send the file again.")

        static let trustCertificateOnDevice = SetupPlanStep(
            id: "trust-certificate-device", goalID: SetupGoal.seeDeviceTraffic.id,
            title: "Trust the certificate on the device",
            detail: "On the device, open Settings > General > About > Certificate Trust Settings. Turn on the switch for JoesProxy.",
            stop: .onDevice,
            stopNotice: "Without the switch on, the device does not let JoesProxy read secure (HTTPS) traffic.")

        static let setDeviceWiFiProxy = SetupPlanStep(
            id: "set-device-wifi-proxy", goalID: SetupGoal.seeDeviceTraffic.id,
            title: "Send the device traffic to this Mac",
            detail: "On the device, open Settings > Wi-Fi and tap the info button next to your network. Set Configure Proxy to Manual. Type the Server and Port that JoesProxy shows.",
            stop: .onDevice,
            stopNotice: "Use the same Wi-Fi network on the device and on this Mac.")

        static let checkDeviceTraffic = SetupPlanStep(
            id: "check-device-traffic", goalID: SetupGoal.seeDeviceTraffic.id,
            title: "Test the recording from the device",
            detail: "Open a web page on the device. JoesProxy waits for the first request from the device.",
            isCheck: true)

        static let startAssistantConnection = SetupPlanStep(
            id: "start-assistant-connection", goalID: SetupGoal.letAssistantHelp.id,
            title: "Turn on the AI connection",
            detail: "JoesProxy turns on the connection that AI assistants use. The connection works only on this Mac. JoesProxy turns the connection on each time JoesProxy opens.")

        static let approveAssistant = SetupPlanStep(
            id: "approve-assistant", goalID: SetupGoal.letAssistantHelp.id,
            title: "Choose what your AI assistant can do",
            detail: "JoesProxy shows a list of actions. Each action has a check box. The boxes start with the settings that most testers need.",
            stop: .consent,
            stopNotice: "JoesProxy asks you one time. JoesProxy remembers your choice after a restart.")

        static let connectCommandTool = SetupPlanStep(
            id: "connect-command-tool", goalID: SetupGoal.letAssistantHelp.id,
            title: "Connect the JoesProxy command tool",
            detail: "Your AI assistant uses a small command tool inside JoesProxy. JoesProxy signs in the command tool for you. You do not need Terminal.",
            stop: .macOSPrompt,
            stopNotice: "macOS can ask to let the JoesProxy command tool use your keychain. The keychain is where your Mac keeps passwords. Click Always Allow.")

        static let connectAssistantApp = SetupPlanStep(
            id: "connect-assistant-app", goalID: SetupGoal.letAssistantHelp.id,
            title: "Add JoesProxy to your AI assistant",
            detail: "JoesProxy finds the AI assistants on this Mac and adds JoesProxy to each assistant that you choose. JoesProxy does not put a password in any file.")

        static let checkAssistant = SetupPlanStep(
            id: "check-assistant", goalID: SetupGoal.letAssistantHelp.id,
            title: "Test the AI connection",
            detail: "The command tool asks JoesProxy for its status. If JoesProxy answers, the connection works.",
            isCheck: true)

        static let all: [SetupPlanStep] = [
            startProxy, startWhenAppOpens, makeCertificate, trustCertificateOnMac, checkMacTraffic,
            sendProfileToDevice, installProfileOnDevice, trustCertificateOnDevice, setDeviceWiFiProxy,
            checkDeviceTraffic, startAssistantConnection, approveAssistant, connectCommandTool,
            connectAssistantApp, checkAssistant
        ]
    }

    /// The consent screen for an AI assistant. Internal action names are `MCPCapabilityID` raw values;
    /// a JoesProxyTests case checks that each name exists.
    enum Assistant {
        static let title = "Choose what your AI assistant can do"
        static let intro = "Your AI assistant can use JoesProxy on this Mac only. Turn off each action that you do not want. You can change the choices later in Settings."
        static let alwaysAsks = "JoesProxy always asks you before your AI assistant changes secure-traffic rules or opens files on your Mac."
        static let never = "Your AI assistant can never export or delete the JoesProxy certificate. Your AI assistant can never change the network settings of your Mac."
        static let allowButton = "Allow"
        static let cancelButton = "Not Now"

        static let items: [SetupConsentItem] = [
            SetupConsentItem(
                id: "see-list", title: "See the list of recorded requests",
                detail: "The addresses, times and results of each request.",
                isOnByDefault: true, isRequired: true,
                actionIDs: ["serverResource", "captureResource", "healthResource", "sessionList",
                            "sessionSearch", "sessionSummary", "structuralDiscovery", "setupReadiness"]),
            SetupConsentItem(
                id: "read-details", title: "Read the details of recorded requests",
                detail: "The headers and the web address of each request.",
                isOnByDefault: true, isRequired: false,
                actionIDs: ["headerRead", "queryRead"]),
            SetupConsentItem(
                id: "read-content", title: "Read the full content of recorded requests",
                detail: "The text and data that apps send and receive. The content can include passwords and personal data.",
                isOnByDefault: false, isRequired: false,
                actionIDs: ["bodyRead", "responseContext", "responseTextSearch"]),
            SetupConsentItem(
                id: "test-network", title: "Make the network slow or unreliable for a test",
                detail: "JoesProxy can slow down the network or drop requests. Return to Normal turns the effect off.",
                isOnByDefault: true, isRequired: false,
                actionIDs: ["changeThrottle", "returnToNormal"]),
            SetupConsentItem(
                id: "run-test-servers", title: "Run test streams and test servers",
                detail: "Start and stop sample video streams, sample web services and media checks.",
                isOnByDefault: true, isRequired: false,
                actionIDs: ["hlsFixtureInspect", "hlsFixtureLifecycle", "openAPIMockInspect", "openAPIMockLifecycle",
                            "mediaSummary", "mediaInspection", "liveMediaProbe", "diagnosticRunInspect",
                            "diagnosticRunLifecycle", "scenarioLifecycle"]),
            SetupConsentItem(
                id: "change-rules", title: "Make and use rules that change traffic",
                detail: "Make new rules turned off, and turn rules on or off. You can see each rule in JoesProxy.",
                isOnByDefault: false, isRequired: false,
                actionIDs: ["createDisabledMapLocal", "enableRule", "disableRule"])
        ]
    }

    /// Lines for the paths that send the settings file to an iPhone or iPad.
    enum DeviceProfile {
        static let airDropButton = "Send with AirDrop"
        static let airDropNote = "AirDrop works with each browser. On the device, tap Accept."
        static let qrCaption = "Or scan the code with the Camera. If the page tells you, open the page in Safari."
        static let linkNote = "Or open the link in Safari on the device. Other browsers only save the file."
        static let filesNote = "If the file is in the Files app, tap the file. Then open Settings and tap Profile Downloaded."
    }
}
