import XCTest
@testable import JoesProxy

final class OneButtonSetupTests: XCTestCase {
    private struct ScriptedPerformer: SetupStepPerforming {
        let outcomes: [String: SetupStepOutcome]
        func perform(_ step: SetupPlanStep) async -> SetupStepOutcome { outcomes[step.id] ?? .done }
    }

    private func plan(_ goals: [SetupGoal]) -> SetupPlan {
        SetupPlan(chosenGoalIDs: Set(goals.map(\.id)), contributors: [CoreSetupSteps()])
    }

    func testDefaultGoalsPlanMacSecureAndAssistantStepsWithoutDeviceSteps() {
        let defaults = CoreSetupSteps().goals.filter(\.isOnByDefault)
        let ids = plan(defaults).steps.map(\.id)
        XCTAssertEqual(ids.first, "start-proxy")
        XCTAssertTrue(ids.contains("trust-certificate-mac"))
        XCTAssertTrue(ids.contains("approve-assistant"))
        XCTAssertFalse(ids.contains("send-profile"))
    }

    func testDeviceStepsFollowCertificateAndSendTheProfileBeforeInstalling() throws {
        let ids = plan([.seeDeviceTraffic]).steps.map(\.id)
        let make = try XCTUnwrap(ids.firstIndex(of: "make-certificate"))
        let send = try XCTUnwrap(ids.firstIndex(of: "send-profile"))
        let install = try XCTUnwrap(ids.firstIndex(of: "install-profile"))
        let trust = try XCTUnwrap(ids.firstIndex(of: "trust-certificate-device"))
        XCTAssertLessThan(make, send)
        XCTAssertLessThan(send, install)
        XCTAssertLessThan(install, trust)
    }

    func testAssistantIsApprovedBeforeTheCommandToolGetsItsSignIn() throws {
        let ids = plan([.letAssistantHelp]).steps.map(\.id)
        XCTAssertLessThan(try XCTUnwrap(ids.firstIndex(of: "approve-assistant")),
                          try XCTUnwrap(ids.firstIndex(of: "connect-command-tool")))
        XCTAssertFalse(ids.contains("start-proxy"), "The assistant alone does not start recording.")
    }

    func testRepeatedStepsFromTwoContributorsAppearOnce() {
        struct Extra: SetupStepContributor {
            var goals: [SetupGoal] { [] }
            func steps(for chosen: Set<String>) -> [SetupPlanStep] { [SetupCopy.Steps.startAssistantConnection] }
        }
        let steps = SetupPlan(chosenGoalIDs: [SetupGoal.letAssistantHelp.id],
                              contributors: [CoreSetupSteps(), Extra()]).steps
        XCTAssertEqual(steps.filter { $0.id == "start-assistant-connection" }.count, 1)
    }

    func testMarkersShowEachStopAndEachTestInPlanOrder() {
        let progress = SetupProgress(plan: plan([.seeMacTraffic, .seeSecureTraffic]))
        let markers = progress.markers
        XCTAssertEqual(markers.map(\.stepID), ["trust-certificate-mac", "check-mac-traffic"])
        XCTAssertEqual(markers.first?.kind, .stop(.macOSPrompt))
        XCTAssertEqual(markers.last?.kind, .check)
        XCTAssertEqual(markers.map(\.position), markers.map(\.position).sorted())
    }

    func testRunStopsAtAFailureAndContinuesFromTheSameStepAfterRetry() async {
        let start = SetupProgress(plan: plan([.seeMacTraffic, .seeSecureTraffic]))
        let failing = ScriptedPerformer(outcomes: [
            "trust-certificate-mac": .failed(message: "macOS did not trust the certificate.",
                                             nextAction: "Click Try Again and enter your Mac password.")
        ])
        var progress = await SetupSequence.run(start, performer: failing)
        XCTAssertEqual(progress.currentStep?.id, "trust-certificate-mac")
        XCTAssertFalse(progress.isFinished)
        XCTAssertLessThan(progress.fractionComplete, 1)

        let unchanged = await SetupSequence.run(progress, performer: ScriptedPerformer(outcomes: [:]))
        XCTAssertEqual(unchanged.currentStep?.id, "trust-certificate-mac", "A failed step waits for Try Again.")

        progress.retry("trust-certificate-mac")
        let finished = await SetupSequence.run(progress, performer: ScriptedPerformer(outcomes: [:]))
        XCTAssertTrue(finished.isFinished)
        XCTAssertEqual(finished.fractionComplete, 1)
    }

    func testLeavingTheScreenDuringAStopKeepsTheStepOpen() async {
        struct CancelsAtTrust: SetupStepPerforming {
            func perform(_ step: SetupPlanStep) async -> SetupStepOutcome {
                guard step.id == "trust-certificate-mac" else { return .done }
                withUnsafeCurrentTask { $0?.cancel() }
                return .skipped(reason: "You chose to do this step later.")
            }
        }
        let start = SetupProgress(plan: plan([.seeMacTraffic, .seeSecureTraffic]))
        let progress = await Task { await SetupSequence.run(start, performer: CancelsAtTrust()) }.value
        XCTAssertNil(progress.outcome(for: "trust-certificate-mac"))
        XCTAssertEqual(progress.currentStep?.id, "trust-certificate-mac")
    }

    func testSkippedStepLetsTheSetupContinue() async {
        let start = SetupProgress(plan: plan([.letAssistantHelp]))
        let performer = ScriptedPerformer(outcomes: ["connect-assistant-app": .skipped(reason: "No AI assistant found.")])
        let finished = await SetupSequence.run(start, performer: performer)
        XCTAssertTrue(finished.isFinished)
        XCTAssertEqual(finished.outcome(for: "connect-assistant-app"), .skipped(reason: "No AI assistant found."))
    }

    func testProgressSurvivesEncodingForRelaunch() throws {
        var progress = SetupProgress(plan: plan([.seeMacTraffic]))
        progress.record(.done, for: "start-proxy")
        let decoded = try JSONDecoder().decode(SetupProgress.self, from: JSONEncoder().encode(progress))
        XCTAssertEqual(decoded, progress)
        XCTAssertEqual(decoded.currentStep?.id, "start-when-app-opens")
    }

    func testNextStopLooksAheadFromTheCurrentStep() {
        var progress = SetupProgress(plan: plan([.seeMacTraffic, .seeSecureTraffic]))
        XCTAssertEqual(progress.nextStop?.id, "trust-certificate-mac")
        for id in ["start-proxy", "start-when-app-opens", "make-certificate", "trust-certificate-mac"] {
            progress.record(.done, for: id)
        }
        XCTAssertNil(progress.nextStop)
    }

    func testConsentStartsWithDefaultsAndKeepsRequiredItemsOn() {
        var consent = SetupConsent(items: SetupCopy.Assistant.items)
        XCTAssertTrue(consent.isOn("see-list"))
        XCTAssertFalse(consent.isOn("read-content"), "Full content stays off until the person turns it on.")
        consent.set("see-list", on: false)
        XCTAssertTrue(consent.isOn("see-list"))
        consent.set("read-content", on: true)
        XCTAssertTrue(consent.allowedActionIDs.contains("bodyRead"))
        XCTAssertEqual(consent.allowedActionIDs.count, Set(consent.allowedActionIDs).count)
    }

    func testAssistantConsentNeverOffersOneUseOrDeniedActions() {
        let offered = Set(SetupCopy.Assistant.items.flatMap(\.actionIDs))
        let neverStanding: Set<String> = ["httpsRulesManage", "artifactSourceAccess", "artifactCompare",
                                          "webSocketMessageRules", "certificateExport", "certificateCleanup",
                                          "certificateIdentity", "runtimeControl", "deleteRule"]
        XCTAssertTrue(offered.isDisjoint(with: neverStanding))
    }

    func testEverySetupLineUsesPlainWords() {
        var lines: [String] = [SetupCopy.screenIntro, SetupCopy.changeLater, SetupCopy.finishedDetail,
                               SetupCopy.legendMacOS, SetupCopy.legendConsent, SetupCopy.legendDevice, SetupCopy.legendCheck, SetupCopy.savedRunLine,
                               SetupCopy.Assistant.intro, SetupCopy.Assistant.alwaysAsks, SetupCopy.Assistant.never,
                               SetupCopy.DeviceProfile.airDropNote, SetupCopy.DeviceProfile.qrCaption,
                               SetupCopy.DeviceProfile.linkNote, SetupCopy.DeviceProfile.filesNote]
        lines += CoreSetupSteps().goals.flatMap { [$0.title, $0.detail] }
        lines += SetupCopy.Steps.all.flatMap { [$0.title, $0.detail, $0.stopNotice].compactMap { $0 } }
        lines += SetupCopy.Assistant.items.flatMap { [$0.title, $0.detail] }
        for line in lines {
            XCTAssertEqual(PlainWords.problems(in: line), [], line)
        }
    }

    func testPlainWordsFindsJargonLongSentencesAndUnclearStarts() {
        XCTAssertTrue(PlainWords.problems(in: "Rotate the token.").contains(.jargon(word: "token", useInstead: "sign-in")))
        XCTAssertTrue(PlainWords.problems(in: "Rotate the key.").contains(.jargon(word: "rotate", useInstead: "refresh")))
        XCTAssertTrue(PlainWords.problems(in: "It starts later.").contains(.unclearReference(sentence: "It starts later.")))
        let long = Array(repeating: "word", count: 26).joined(separator: " ") + "."
        XCTAssertEqual(PlainWords.problems(in: long), [.tooLong(words: 26, limit: 25)])
        XCTAssertEqual(PlainWords.problems(in: "Open Settings on the iPhone."), [])
        XCTAssertEqual(PlainWords.problems(in: "The Simple Cert app."), [], "Words inside other words do not count.")
    }

    func testEveryStepHasAStopNoticeWhenItStopsForThePerson() {
        for step in SetupCopy.Steps.all where step.needsPerson {
            XCTAssertNotNil(step.stopNotice, step.id)
        }
    }
}

