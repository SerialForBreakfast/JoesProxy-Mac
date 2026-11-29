import AVFoundation
import XCTest
@testable import JoesProxy

/// Opt-in host acceptance: run through host_ui_test.sh with
/// TEST_RUNNER_JOESPROXY_CAPTION_PLAYER_ACCEPTANCE=1. Ordinary Policy runs skip playback.
@MainActor
final class CaptionPlayerAcceptanceTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        executionTimeAllowance = 120
    }

    private var directory: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/HLS/multilingual-text-vod-v1")
    }

    private func assetCycleSeconds() throws -> TimeInterval {
        let descriptor = try JSONDecoder().decode(HLSFixtureProfileDescriptor.self,
            from: Data(contentsOf: directory.appendingPathComponent("profile.json")))
        let specification = try XCTUnwrap(descriptor.textFixture)
        XCTAssertGreaterThan(specification.durationMilliseconds, 0)
        return Double(specification.durationMilliseconds) / 1000
    }

    func testDiscoversUnambiguousLanguageAndRoleMetadata() async throws {
        try requireHostOptIn()
        var configuration = HLSPlaybackConfiguration.conformant
        configuration.presentationMode = .vodStatic
        try await withPlayer(configuration: configuration) { _, _, group, _, _ in
            let authored = self.authoredOptions(in: group)
            XCTAssertEqual(authored.count, 7)
            for (language, role) in [("en", "subtitles"), ("es", "subtitles"), ("fr", "subtitles"),
                                     ("en", "sdh"), ("en", "forced"), ("ar", "subtitles"), ("ja", "subtitles")] {
                _ = try self.option(in: group, language: language, role: role)
            }
            self.attach("Seven unambiguous authored language/role options discovered; \(group.options.count - authored.count) machine-generated options excluded. No playback/decoding claim.",
                        name: "caption-discovery-receipt")
        }
    }

    func testDecodesOneEnglishCue() async throws {
        try requireHostOptIn()
        var configuration = HLSPlaybackConfiguration.conformant
        configuration.presentationMode = .vodStatic
        try await withPlayer(configuration: configuration) { player, item, group, cues, _ in
            item.select(try self.option(in: group, language: "en", role: "subtitles"), in: group)
            await self.seek(player, to: 0)
            cues.reset()
            player.play()
            try await self.waitFor("first English cue", timeout: 12) { cues.contains("English caption test.") }
            player.pause()
            self.attach(cues.snapshot().joined(separator: "\n"), name: "caption-one-cue-receipt")
        }
    }

    func testVODExplicitLanguageRoleSwitchingAndOff() async throws {
        try requireHostOptIn()
        var configuration = HLSPlaybackConfiguration.conformant
        configuration.presentationMode = .vodStatic
        try await withPlayer(configuration: configuration) { player, item, group, cues, _ in
            item.select(nil, in: group)
            XCTAssertNil(item.currentMediaSelection.selectedMediaOption(in: group))
            let expected: [(String, String, String, Double)] = [
                ("en", "subtitles", "English caption test.", 0),
                ("es", "subtitles", "Prueba de subtítulos en español.", 0),
                ("fr", "subtitles", "Test de sous-titres en français.", 0),
                ("en", "sdh", "[Steady synthetic tone; no speech]", 0),
                ("en", "forced", "Forced-only diagnostic marker", 16),
                ("ar", "subtitles", "اختبار الترجمة العربية 123", 0),
                ("ja", "subtitles", "日本語字幕のテスト。", 0)
            ]
            var receipts: [String] = []
            for (language, role, text, seekTime) in expected {
                let name = "\(language)/\(role)"
                player.pause()
                let option = try self.option(in: group, language: language, role: role)
                item.select(option, in: group)
                XCTAssertEqual(item.currentMediaSelection.selectedMediaOption(in: group), option)
                await self.seek(player, to: seekTime)
                cues.reset()
                player.play()
                try await waitFor("decoded cue for \(name)", timeout: 12) { cues.contains(text) }
                player.pause()
                receipts.append("\(name): selected; decoder produced \(cues.snapshot())")
            }
            item.select(nil, in: group)
            XCTAssertNil(item.currentMediaSelection.selectedMediaOption(in: group))
            await self.seek(player, to: 0)
            cues.reset()
            player.play()
            try await waitFor("Off playback advances", timeout: 10) { player.currentTime().seconds >= 3 }
            player.pause()
            XCTAssertTrue(cues.snapshot().isEmpty, "Explicit Off emitted text: \(cues.snapshot())")
            self.attach(receipts.joined(separator: "\n") + "\nOff: no nonempty decoded cue through 3 seconds.\nDecoder evidence is not a visual/VoiceOver or automatic-selection claim.", name: "caption-vod-player-receipt")
            // Keep switching/Off receipts even if the separate authored-inventory check fails.
            XCTAssertEqual(self.authoredOptions(in: group).count, 7)
        }
    }

    func testLiveDVRSeekAcrossLoopAndCompletion() async throws {
        try requireHostOptIn()
        let cycle = try assetCycleSeconds()
        var configuration = HLSPlaybackConfiguration.conformant
        configuration.presentationMode = .liveLoop
        configuration.timeShiftMode = .warmDVR
        configuration.windowSegmentCount = 12
        try await withPlayer(configuration: configuration) { player, item, group, cues, server in
            let option = try self.option(in: group, language: "es", role: "subtitles")
            item.select(option, in: group)
            // Selection is asynchronous. Decode the selected rendition before seeking so a
            // late selection completion cannot silently move playback back to the live edge.
            player.play()
            try await waitFor("selected live Spanish rendition", timeout: 15) { cues.contains("[es · subtitles") }
            player.pause()
            self.attach("time=\(player.currentTime().seconds); cues=\(cues.snapshot())", name: "live-selection-ready")
            try await waitFor("live seekable range", timeout: 15) { !item.seekableTimeRanges.isEmpty }
            let range = try XCTUnwrap(item.seekableTimeRanges.first?.timeRangeValue)
            let start = range.start.seconds
            XCTAssertTrue(start.isFinite)
            await self.seek(player, to: start)
            self.attach("requested=\(start); actual=\(player.currentTime().seconds)", name: "live-dvr-seek-completion")
            cues.reset()
            player.play()
            try await waitFor("live Spanish cue", timeout: 15, diagnostics: {
                "seekStart=\(start); time=\(player.currentTime().seconds); status=\(item.status.rawValue); " +
                "control=\(player.timeControlStatus.rawValue); ranges=\(item.seekableTimeRanges); cues=\(cues.snapshot()); " +
                "error=\(String(describing: item.error)); log=\(item.errorLog()?.events.description ?? "none")"
            }) { cues.contains("[es · subtitles", from: start, through: start + 6) }
            player.pause()
            let first = cues.snapshot()
            let end = CMTimeRangeGetEnd(range).seconds
            let boundary = (floor(start / cycle) + 1) * cycle
            XCTAssertLessThan(boundary + 3, end, "Warm DVR must contain a loop boundary for this probe")
            await self.seek(player, to: boundary - 1)
            cues.reset()
            player.play()
            try await waitFor("caption after loop discontinuity", timeout: 15) {
                cues.contains("Prueba de subtítulos en español.", from: boundary, through: boundary + 3)
            }
            // Allow one complete asset cycle plus the usual 15-second delivery allowance.
            try await waitFor("caption after second loop discontinuity", timeout: cycle + 15) {
                cues.contains("Prueba de subtítulos en español.", from: boundary + cycle, through: boundary + cycle + 3)
            }
            player.pause()
            try server.completeLive()
            let (data, _) = try await URLSession.shared.data(from: try XCTUnwrap(server.baseURL)
                .appendingPathComponent("text/es/stream.m3u8"))
            XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("#EXT-X-ENDLIST"))
            self.attach("Live seek range: \(start)...\(end)\nInitial cue: \(first)\nPost-loop cues across two boundaries: \(cues.snapshot())\nServer completed with ENDLIST. Player end-of-stream and visible rendering remain separate acceptance.", name: "caption-live-player-receipt")
        }
    }

    func testDecodedVideoSeekingAndLiveLoopContinuity() async throws {
        try requireHostOptIn()
        let cycle = try assetCycleSeconds()
        var configuration = HLSPlaybackConfiguration.conformant
        configuration.presentationMode = .liveLoop
        configuration.timeShiftMode = .warmDVR
        configuration.windowSegmentCount = 12
        try await withPlayer(configuration: configuration) { player, item, _, _, _ in
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
            item.add(output)
            defer { item.remove(output) }
            try await self.waitFor("video seekable range", timeout: 15) { !item.seekableTimeRanges.isEmpty }
            let range = try XCTUnwrap(item.seekableTimeRanges.first?.timeRangeValue)
            let start = range.start.seconds
            let end = CMTimeRangeGetEnd(range).seconds
            let boundary = (floor(start / cycle) + 1) * cycle
            XCTAssertLessThan(boundary + 3, end)
            var receipts: [String] = []
            for target in [start + 2, boundary + 2, start + 4, boundary - 1] {
                player.pause()
                let landed = await self.seek(player, to: target)
                var dimensions = ""
                player.play()
                let finish = target == boundary - 1 ? boundary + 2 : target + 0.2
                try await self.waitFor("decoded video after seek \(target)", timeout: 15, diagnostics: {
                    "time=\(player.currentTime().seconds); control=\(player.timeControlStatus.rawValue); error=\(String(describing: item.error))"
                }) {
                    guard player.currentTime().seconds >= finish,
                          let buffer = output.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil) else { return false }
                    dimensions = "\(CVPixelBufferGetWidth(buffer))x\(CVPixelBufferGetHeight(buffer))"
                    return true
                }
                receipts.append("requested=\(target); landed=\(landed); decodedAt=\(player.currentTime().seconds); pixels=\(dimensions)")
                self.attach(receipts.joined(separator: "\n"), name: "video-seek-loop-progress")
            }
            player.pause()
        }
    }

    func testDecodedVideoQualitySwitchingDuringLivePlayback() async throws {
        try requireHostOptIn()
        var configuration = HLSPlaybackConfiguration.conformant
        configuration.presentationMode = .liveLoop
        configuration.timeShiftMode = .warmDVR
        configuration.windowSegmentCount = 12
        try await withPlayer(configuration: configuration) { player, item, _, _, _ in
            let output = AVPlayerItemVideoOutput(pixelBufferAttributes: nil)
            item.add(output)
            defer { item.remove(output) }
            item.preferredForwardBufferDuration = 1
            item.preferredMaximumResolution = CGSize(width: 640, height: 360)
            player.play()
            var lastWidth = 0
            var receipts: [String] = []
            for low in [true, false, true] {
                item.preferredMaximumResolution = low ? CGSize(width: 640, height: 360) : .zero
                let beganAt = player.currentTime().seconds
                try await self.waitFor(low ? "decoded low rendition" : "decoded higher rendition", timeout: 25, diagnostics: {
                    "lastWidth=\(lastWidth); beganAt=\(beganAt); time=\(player.currentTime().seconds); " +
                    "control=\(player.timeControlStatus.rawValue); prior=\(receipts); error=\(String(describing: item.error))"
                }) {
                    guard player.currentTime().seconds > beganAt + 0.2,
                          let buffer = output.copyPixelBuffer(forItemTime: player.currentTime(), itemTimeForDisplay: nil) else { return false }
                    lastWidth = CVPixelBufferGetWidth(buffer)
                    return low ? lastWidth == 640 : lastWidth > 640
                }
                receipts.append("cap=\(low ? "640x360" : "unrestricted"); time=\(player.currentTime().seconds); decodedWidth=\(lastWidth)")
                self.attach(receipts.joined(separator: "\n"), name: "video-quality-switch-progress")
            }
            player.pause()
        }
    }

    private func requireHostOptIn() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["JOESPROXY_CAPTION_PLAYER_ACCEPTANCE"] == "1",
            "Requires explicit host approval and the serial host wrapper; no playback in Policy.")
    }

    private func option(in group: AVMediaSelectionGroup, language: String, role: String) throws -> AVMediaSelectionOption {
        let matches = authoredOptions(in: group).filter {
            $0.extendedLanguageTag == language &&
            $0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) == (role == "forced") &&
            $0.hasMediaCharacteristic(.describesMusicAndSoundForAccessibility) == (role == "sdh")
        }
        XCTAssertEqual(matches.count, 1, "Expected an unambiguous \(language)/\(role) track; offered \(group.options.map(\.displayName))")
        return try XCTUnwrap(matches.first)
    }

    private func authoredOptions(in group: AVMediaSelectionGroup) -> [AVMediaSelectionOption] {
        if #available(macOS 26.0, *) {
            return group.options.filter { !$0.hasMediaCharacteristic(.machineGenerated) }
        }
        return group.options
    }

    private func withPlayer(
        configuration: HLSPlaybackConfiguration,
        body: (AVPlayer, AVPlayerItem, AVMediaSelectionGroup, CaptionCueCollector, HLSFixtureServer) async throws -> Void
    ) async throws {
        let server = try await HLSFixtureServer.make(profileDirectory: directory, playbackConfiguration: configuration)
        do {
            try await server.start()
            let asset = AVURLAsset(url: try XCTUnwrap(server.baseURL).appendingPathComponent("master.m3u8"))
            let item = AVPlayerItem(asset: asset)
            let cues = CaptionCueCollector()
            let output = AVPlayerItemLegibleOutput()
            output.setDelegate(cues, queue: .main)
            item.add(output)
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.appliesMediaSelectionCriteriaAutomatically = false
            defer { player.pause(); player.replaceCurrentItem(with: nil); output.setDelegate(nil, queue: nil) }
            try await waitFor("player readiness", timeout: 20) { item.status != .unknown }
            XCTAssertEqual(item.status, .readyToPlay, item.error?.localizedDescription ?? "No player error")
            let loadedGroup = try await asset.loadMediaSelectionGroup(for: .legible)
            let group = try XCTUnwrap(loadedGroup)
            self.attach(group.options.map {
                "name=\($0.displayName); language=\($0.extendedLanguageTag ?? "nil"); type=\($0.mediaType.rawValue); forced=\($0.hasMediaCharacteristic(.containsOnlyForcedSubtitles)); sdh=\($0.hasMediaCharacteristic(.describesMusicAndSoundForAccessibility))"
            }.joined(separator: "\n"), name: "player-text-option-inventory")
            try await body(player, item, group, cues, server)
        } catch {
            await server.stop()
            throw error
        }
        await server.stop()
        XCTAssertFalse(server.isRunning)
    }

    @discardableResult
    private func seek(_ player: AVPlayer, to seconds: Double) async -> Double {
        let finished = await player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                                        toleranceBefore: .zero, toleranceAfter: .zero)
        XCTAssertTrue(finished, "Player seek was interrupted")
        let landed = player.currentTime().seconds
        XCTAssertEqual(landed, seconds, accuracy: 0.25,
                       "Seek requested \(seconds), landed \(landed); a clamped seek is not target-position evidence")
        return landed
    }

    private func waitFor(_ description: String, timeout: TimeInterval, diagnostics: (() -> String)? = nil, condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        guard condition() else {
            if let details = diagnostics?(), !details.isEmpty {
                attach(details, name: "player-timeout-diagnostics")
            }
            XCTFail("Timed out: \(description)")
            throw AcceptanceFailure.timeout(description)
        }
    }

    private func attach(_ text: String, name: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private enum AcceptanceFailure: Error { case timeout(String) }
}

/// Delegate calls and test reads synchronize through one lock; storage never exceeds 64 cues.
private final class CaptionCueCollector: NSObject, AVPlayerItemLegibleOutputPushDelegate {
    private let lock = NSLock()
    private struct Cue {
        let time: Double
        let text: String
    }
    private var values: [Cue] = []

    func legibleOutput(_ output: AVPlayerItemLegibleOutput, didOutputAttributedStrings strings: [NSAttributedString],
                       nativeSampleBuffers: [Any], forItemTime itemTime: CMTime) {
        let text = strings.map(\.string).filter { !$0.isEmpty }.joined(separator: "\n")
        guard !text.isEmpty else { return }
        lock.lock()
        if values.count == 64 { values.removeFirst() }
        values.append(Cue(time: itemTime.seconds, text: String(text.prefix(1024))))
        lock.unlock()
    }

    func reset() { lock.lock(); values.removeAll(keepingCapacity: true); lock.unlock() }
    func snapshot() -> [String] { lock.lock(); defer { lock.unlock() }; return values.map { "\($0.time): \($0.text)" } }
    func contains(_ text: String) -> Bool { snapshot().contains { $0.contains(text) } }
    func contains(_ text: String, from start: Double, through end: Double) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return values.contains { $0.time >= start && $0.time <= end && $0.text.contains(text) }
    }
}
