import Foundation

/// The portable export keeps its legacy filename while reading the shared catalog source.
enum MCPSetupGuideContent {
    /// Shared with Help and the offline CLI guide; never includes enrollment credentials.
    static var agentSetupPrompt: String? { agentSetupPrompt(in: markdown) }

    static func agentSetupPrompt(in guide: String) -> String? {
        let begin = "<!-- agent-setup-prompt:start -->"
        let end = "<!-- agent-setup-prompt:end -->"
        let parts = guide.components(separatedBy: begin)
        guard parts.count == 2 else { return nil }
        let tail = parts[1].components(separatedBy: end)
        guard tail.count == 2 else { return nil }
        let prompt = tail[0].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, prompt.utf8.count <= 8_000 else { return nil }
        return prompt
    }
    static let resourceName = "doc-setup"

    static var markdown: String {
        guard let directory = try? DocumentationCatalog.bundledDirectory(),
              let value = try? String(contentsOf: directory.appendingPathComponent(resourceName + ".md"), encoding: .utf8),
              !value.isEmpty else {
            return "# Documentation unavailable\n\nReopen a complete JoesProxy installation. The setup guide was not substituted."
        }
        return value
    }
}
