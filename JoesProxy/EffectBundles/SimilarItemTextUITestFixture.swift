import Foundation

enum SimilarItemTextUITestFixture {
#if AGW4_AGENT_TARGET
    private static let isGuidedMockAuthoring = false
#else
    private static var isGuidedMockAuthoring: Bool { UITestLaunchConfiguration.current?.fixture == .guidedMockAuthoring }
#endif

    static func makeService(gate: LocalMockInferenceGate) -> LocalSimilarItemTextGenerator {
        guard isGuidedMockAuthoring,
              ProcessInfo.processInfo.arguments.contains("--ui-text-suggestions") else {
            return LocalSimilarItemTextGenerator(gate: gate)
        }
        return LocalSimilarItemTextGenerator(gate: gate) { projection in
            if ProcessInfo.processInfo.arguments.contains("--ui-text-unavailable") {
                throw LocalSimilarItemTextGenerator.Failure.unavailable
            }
            if ProcessInfo.processInfo.arguments.contains("--ui-text-slow") {
                try? await Task.sleep(for: .seconds(30))
            }
            guard let object = try JSONSerialization.jsonObject(with: Data(projection.utf8)) as? [String: String] else {
                throw LocalSimilarItemTextGenerator.Failure.invalidOutput
            }
            return object.mapValues { _ in "Synthetic coast walk" }
        }
    }
}
