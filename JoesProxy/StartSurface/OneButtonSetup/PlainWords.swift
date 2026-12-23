import Foundation

/// The word list and checks for text that people read during setup and consent.
/// Based on a subset of ASD-STE100 Simplified Technical English, adapted to read naturally.
/// The writing guide is in `memlog/Research/Setup-Writing-Guide.md`.
enum PlainWords {
    /// A word that a person new to proxies may not know, and the words to use in its place.
    struct Replacement: Hashable, Sendable {
        let jargon: String
        let plain: String
    }

    static let replacements: [Replacement] = [
        Replacement(jargon: "MCP", plain: "AI connection"),
        Replacement(jargon: "CLI", plain: "command tool"),
        Replacement(jargon: "joesproxyctl", plain: "the JoesProxy command tool"),
        Replacement(jargon: "token", plain: "sign-in"),
        Replacement(jargon: "bearer", plain: "sign-in"),
        Replacement(jargon: "credential", plain: "sign-in"),
        Replacement(jargon: "credentials", plain: "sign-in"),
        Replacement(jargon: "API key", plain: "sign-in"),
        Replacement(jargon: "verifier", plain: "sign-in check"),
        Replacement(jargon: "rotate", plain: "refresh"),
        Replacement(jargon: "rotation", plain: "refresh"),
        Replacement(jargon: "revoke", plain: "disconnect"),
        Replacement(jargon: "revoked", plain: "disconnected"),
        Replacement(jargon: "enroll", plain: "connect"),
        Replacement(jargon: "enrollment", plain: "connection"),
        Replacement(jargon: "root CA", plain: "JoesProxy certificate"),
        Replacement(jargon: "certificate authority", plain: "JoesProxy certificate"),
        Replacement(jargon: "scope", plain: "what it can do"),
        Replacement(jargon: "grant", plain: "permission"),
        Replacement(jargon: "grants", plain: "permissions"),
        Replacement(jargon: "standing approval", plain: "permission"),
        Replacement(jargon: "capability", plain: "action"),
        Replacement(jargon: "capabilities", plain: "actions"),
        Replacement(jargon: "disclosure profile", plain: "how much it can see"),
        Replacement(jargon: "loopback", plain: "this Mac only"),
        Replacement(jargon: "localhost", plain: "this Mac only"),
        Replacement(jargon: "stdio", plain: "helper program"),
        Replacement(jargon: "socket", plain: "private connection on this Mac"),
        Replacement(jargon: "TTY", plain: "Terminal"),
        Replacement(jargon: "TOML", plain: "settings file"),
        Replacement(jargon: "config", plain: "settings"),
        Replacement(jargon: "payload", plain: "content"),
        Replacement(jargon: "request body", plain: "full content of a request"),
        Replacement(jargon: "MITM", plain: "read secure traffic"),
        Replacement(jargon: "intercept", plain: "read"),
        Replacement(jargon: "TLS", plain: "secure (HTTPS)"),
        Replacement(jargon: "SSL", plain: "secure (HTTPS)"),
        Replacement(jargon: "authenticate", plain: "sign in"),
        Replacement(jargon: "authorization", plain: "permission"),
        Replacement(jargon: "entitlement", plain: "permission"),
        Replacement(jargon: "provision", plain: "set up"),
        Replacement(jargon: "daemon", plain: "helper program"),
        Replacement(jargon: "endpoint", plain: "address")
    ]

    enum Problem: Hashable, Sendable, CustomStringConvertible {
        case jargon(word: String, useInstead: String)
        case tooLong(words: Int, limit: Int)
        /// The sentence starts with "it", "this", "that", "these" or "those", so the reader must guess what it refers to.
        case unclearReference(sentence: String)

        var description: String {
            switch self {
            case let .jargon(word, plain): return "Uses \"\(word)\". Use \"\(plain)\"."
            case let .tooLong(words, limit): return "Sentence has \(words) words. The limit is \(limit)."
            case let .unclearReference(sentence): return "Starts with an unclear word: \"\(sentence)\""
            }
        }
    }

    /// STE limits sentences in instructions to 20 words and in descriptions to 25 words.
    static let instructionWordLimit = 20
    static let descriptionWordLimit = 25

    static func problems(in text: String, wordLimit: Int = descriptionWordLimit) -> [Problem] {
        var problems: [Problem] = []
        for replacement in replacements where contains(replacement.jargon, in: text) {
            problems.append(.jargon(word: replacement.jargon, useInstead: replacement.plain))
        }
        for sentence in sentences(in: text) {
            let words = sentence.split(whereSeparator: \.isWhitespace)
            if words.count > wordLimit { problems.append(.tooLong(words: words.count, limit: wordLimit)) }
            if let first = words.first?.lowercased().trimmingCharacters(in: .punctuationCharacters),
               ["it", "this", "that", "these", "those"].contains(first) {
                problems.append(.unclearReference(sentence: sentence))
            }
        }
        return problems
    }

    /// Splits after ".", "?" or "!" when a space or the end of the text follows. Works the same on
    /// macOS and Linux, unlike sentence enumeration in Foundation.
    static func sentences(in text: String) -> [String] {
        var sentences: [String] = []
        var current = ""
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            current.append(character)
            let next = index + 1 < characters.count ? characters[index + 1] : nil
            if ".?!".contains(character), next.map(\.isWhitespace) ?? true {
                appendTrimmed(current, to: &sentences)
                current = ""
            }
        }
        appendTrimmed(current, to: &sentences)
        return sentences
    }

    private static func appendTrimmed(_ sentence: String, to sentences: inout [String]) {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { sentences.append(trimmed) }
    }

    private static func contains(_ word: String, in text: String) -> Bool {
        let pattern = "(?<![A-Za-z0-9-])" + NSRegularExpression.escapedPattern(for: word) + "(?![A-Za-z0-9-])"
        let caseSensitive = word == word.uppercased()
        let options: NSRegularExpression.Options = caseSensitive ? [] : [.caseInsensitive]
        guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return false }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
