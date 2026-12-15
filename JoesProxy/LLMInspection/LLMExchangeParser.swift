//
//  LLMExchangeParser.swift
//  JoesProxy
//
//  Reads one captured LLM provider request and response into byte sizes and the provider's own
//  usage report. Sizes are measured from the captured wire bytes. Token figures are copied as the
//  provider reported them and are never computed here. See
//  memlog/Research/ADR-LLM-Tool-Call-Efficiency.md.
//

import Foundation

enum LLMProvider: String, Codable, Sendable, CaseIterable {
    case anthropicMessages
    case openAIChatCompletions
    case openAIResponses
    case geminiGenerateContent
}

/// Token counts exactly as one provider response reported them. Providers differ on whether
/// input includes cached tokens, so these are compared within one provider, never summed across.
struct LLMReportedUsage: Codable, Sendable, Equatable {
    var inputTokens: Int?
    var cachedInputTokens: Int?
    var cacheWriteTokens: Int?
    var outputTokens: Int?
    var reasoningTokens: Int?

    var isEmpty: Bool {
        inputTokens == nil && cachedInputTokens == nil && cacheWriteTokens == nil
            && outputTokens == nil && reasoningTokens == nil
    }

    /// Later stream events carry later, cumulative counts; a missing field keeps the earlier value.
    mutating func merge(_ newer: LLMReportedUsage) {
        inputTokens = newer.inputTokens ?? inputTokens
        cachedInputTokens = newer.cachedInputTokens ?? cachedInputTokens
        cacheWriteTokens = newer.cacheWriteTokens ?? cacheWriteTokens
        outputTokens = newer.outputTokens ?? outputTokens
        reasoningTokens = newer.reasoningTokens ?? reasoningTokens
    }
}

/// One provider request and its response. A nil field is unavailable (body missing, truncated or
/// unreadable), never zero.
struct LLMExchange: Sendable, Equatable {
    var provider: LLMProvider
    var model: String?
    var stopReason: String?
    var streamed: Bool?
    var requestBytes: Int?
    var responseBytes: Int?
    var toolDefinitionBytes: Int?
    var toolDefinitionCount: Int?
    var toolResultBytes: Int?
    var toolResultCount: Int?
    var toolCallCount: Int?
    var usage: LLMReportedUsage?
    /// Tool names called in the response. Not a calculation field.
    var toolCallNames: [String] = []

    /// Calculation fields. Byte and count fields are measured; `reported*` fields are copied.
    static let stringPointers: Set<String> = ["/provider", "/model", "/stopReason"]
    static let numericPointers: Set<String> = [
        "/requestBytes", "/responseBytes", "/toolDefinitionBytes", "/toolDefinitionCount",
        "/toolResultBytes", "/toolResultCount", "/toolCallCount",
        "/reportedInputTokens", "/reportedCachedInputTokens", "/reportedCacheWriteTokens",
        "/reportedOutputTokens", "/reportedReasoningTokens"
    ]

    var calculationRow: ArtifactJSONValue {
        var members: [(String, ArtifactJSONValue)] = [("provider", .string(provider.rawValue))]
        func string(_ key: String, _ value: String?) { if let value { members.append((key, .string(value))) } }
        func number(_ key: String, _ value: Int?) { if let value { members.append((key, .number(String(value)))) } }
        string("model", model)
        string("stopReason", stopReason)
        number("requestBytes", requestBytes)
        number("responseBytes", responseBytes)
        number("toolDefinitionBytes", toolDefinitionBytes)
        number("toolDefinitionCount", toolDefinitionCount)
        number("toolResultBytes", toolResultBytes)
        number("toolResultCount", toolResultCount)
        number("toolCallCount", toolCallCount)
        number("reportedInputTokens", usage?.inputTokens)
        number("reportedCachedInputTokens", usage?.cachedInputTokens)
        number("reportedCacheWriteTokens", usage?.cacheWriteTokens)
        number("reportedOutputTokens", usage?.outputTokens)
        number("reportedReasoningTokens", usage?.reasoningTokens)
        return .object(members)
    }
}

enum LLMExchangeParser {
    /// Bodies above this size are not parsed; their size fields are still reported.
    static let maximumParsedBodyBytes = 16 * 1_048_576

    /// Recognizes the provider from the request path alone, so gateways that keep the provider's
    /// path shape are recognized too. Cheap: reads no body.
    static func provider(method: String, path: String) -> LLMProvider? {
        guard method.caseInsensitiveCompare("POST") == .orderedSame else { return nil }
        let bare = path.prefix { $0 != "?" }
        if bare.hasSuffix("/messages") { return .anthropicMessages }
        if bare.hasSuffix("/chat/completions") { return .openAIChatCompletions }
        if bare.hasSuffix("/responses") { return .openAIResponses }
        if bare.hasSuffix(":generateContent") || bare.hasSuffix(":streamGenerateContent") { return .geminiGenerateContent }
        return nil
    }

    /// A provider-shaped path whose request is a provider request. Paths such as `/messages` and
    /// `/responses` are common outside LLM APIs, so a readable body must also have the provider's
    /// shape. A body that cannot be read (metadata-only, truncated, deferred) is given the benefit
    /// of the doubt, and its body-derived figures are unavailable.
    static func isProviderRequest(_ record: SessionRecord) -> Bool {
        guard let provider = provider(method: record.request.method, path: record.request.path) else { return false }
        guard let body = completeBody(record.request.bodyData, truncated: record.request.bodyTruncated,
                                      deferred: record.request.bodyDeferred) else { return true }
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return false }
        return hasProviderShape(json, provider: provider)
    }

    /// Keys every request of the provider's format carries.
    static func hasProviderShape(_ json: [String: Any], provider: LLMProvider) -> Bool {
        switch provider {
        case .anthropicMessages: return json["model"] is String && json["messages"] is [Any]
        case .openAIChatCompletions: return json["messages"] is [Any]
        case .openAIResponses: return json["model"] is String && json["input"] != nil
        case .geminiGenerateContent: return json["contents"] is [Any]
        }
    }

    static func parse(_ record: SessionRecord) -> LLMExchange? {
        guard let provider = provider(method: record.request.method, path: record.request.path) else { return nil }
        var exchange = LLMExchange(provider: provider)
        exchange.requestBytes = record.request.bodySize ?? record.request.bodyData?.count
        if let body = completeBody(record.request.bodyData, truncated: record.request.bodyTruncated,
                                   deferred: record.request.bodyDeferred) {
            guard readRequest(body, provider: provider, path: record.request.path, into: &exchange) else { return nil }
        }
        if let response = record.response {
            exchange.responseBytes = response.bodySize ?? response.bodyData?.count
            if let body = completeBody(response.bodyData, truncated: response.bodyTruncated, deferred: response.bodyDeferred) {
                let eventStream = response.headers.contains {
                    $0.name.caseInsensitiveCompare("content-type") == .orderedSame && $0.value.lowercased().contains("event-stream")
                }
                readResponse(body, provider: provider, eventStream: eventStream, into: &exchange)
            }
        }
        return exchange
    }

    private static func completeBody(_ data: Data?, truncated: Bool, deferred: Bool) -> Data? {
        guard let data, !data.isEmpty, !truncated, !deferred, data.count <= maximumParsedBodyBytes else { return nil }
        return data
    }

    // MARK: - Request

    /// Returns false when the body is readable but is not a request in the provider's format.
    @discardableResult
    private static func readRequest(_ body: Data, provider: LLMProvider, path: String, into exchange: inout LLMExchange) -> Bool {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              hasProviderShape(json, provider: provider) else { return false }
        exchange.model = json["model"] as? String ?? geminiModel(path: path)
        if json["stream"] as? Bool == true { exchange.streamed = true }
        let bytes = [UInt8](body)
        // Provider-shaped but too deep or large to range-scan: recognized, byte breakdown unavailable.
        guard let ranges = JSONRangeScanner.scan(bytes) else { return true }

        if let tools = ranges.member("tools") {
            exchange.toolDefinitionBytes = tools.byteCount
            let declarations = (json["tools"] as? [[String: Any]]) ?? []
            exchange.toolDefinitionCount = provider == .geminiGenerateContent
                ? declarations.reduce(0) { $0 + (($1["functionDeclarations"] as? [Any])?.count ?? 0) }
                : declarations.count
        } else {
            exchange.toolDefinitionBytes = 0
            exchange.toolDefinitionCount = 0
        }

        var resultBytes = 0, resultCount = 0
        func add(_ node: JSONRangeNode) { resultBytes += node.byteCount; resultCount += 1 }
        switch provider {
        case .anthropicMessages:
            let messages = (json["messages"] as? [Any]) ?? []
            for (index, message) in messages.enumerated() {
                guard let blocks = (message as? [String: Any])?["content"] as? [Any],
                      let blockNodes = ranges.member("messages")?.element(index)?.member("content")?.elements,
                      blockNodes.count == blocks.count else { continue }
                for (block, node) in zip(blocks, blockNodes) where (block as? [String: Any])?["type"] as? String == "tool_result" {
                    add(node)
                }
            }
        case .openAIChatCompletions:
            let messages = (json["messages"] as? [Any]) ?? []
            let nodes = ranges.member("messages")?.elements ?? []
            for (message, node) in zip(messages, nodes) {
                let role = (message as? [String: Any])?["role"] as? String
                if role == "tool" || role == "function" { add(node) }
            }
        case .openAIResponses:
            let items = (json["input"] as? [Any]) ?? []
            let nodes = ranges.member("input")?.elements ?? []
            for (item, node) in zip(items, nodes) {
                let type = (item as? [String: Any])?["type"] as? String
                if type == "function_call_output" || type == "custom_tool_call_output" { add(node) }
            }
        case .geminiGenerateContent:
            let contents = (json["contents"] as? [Any]) ?? []
            for (index, content) in contents.enumerated() {
                guard let parts = (content as? [String: Any])?["parts"] as? [Any],
                      let partNodes = ranges.member("contents")?.element(index)?.member("parts")?.elements,
                      partNodes.count == parts.count else { continue }
                for (part, node) in zip(parts, partNodes) where (part as? [String: Any])?["functionResponse"] != nil {
                    add(node)
                }
            }
        }
        exchange.toolResultBytes = resultBytes
        exchange.toolResultCount = resultCount
        return true
    }

    private static func geminiModel(path: String) -> String? {
        guard let range = path.range(of: "models/") else { return nil }
        let rest = path[range.upperBound...].prefix { $0 != ":" && $0 != "?" && $0 != "/" }
        return rest.isEmpty ? nil : String(rest)
    }

    // MARK: - Response

    private static func readResponse(_ body: Data, provider: LLMProvider, eventStream: Bool, into exchange: inout LLMExchange) {
        let prefix = String(decoding: body.prefix(16), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let isSSE = eventStream || prefix.hasPrefix("data:") || prefix.hasPrefix("event:")
        var state = ResponseState()
        if isSSE {
            exchange.streamed = true
            for event in sseEvents(body) { state.apply(event, provider: provider) }
        } else if let object = try? JSONSerialization.jsonObject(with: body) {
            if exchange.streamed == nil { exchange.streamed = false }
            if let chunks = object as? [[String: Any]] {
                // Gemini streamGenerateContent without alt=sse returns a JSON array of chunks.
                for chunk in chunks { state.apply(chunk, provider: provider) }
            } else if let single = object as? [String: Any] {
                state.applyComplete(single, provider: provider)
            }
        } else {
            return
        }
        if exchange.model == nil || state.model != nil { exchange.model = state.model ?? exchange.model }
        exchange.stopReason = state.stopReason
        exchange.toolCallCount = state.toolCallCount
        exchange.toolCallNames = state.toolCallNames
        exchange.usage = state.usage.isEmpty ? nil : state.usage
    }

    /// Joins consecutive `data:` lines into one event, per the SSE format.
    private static func sseEvents(_ body: Data) -> [[String: Any]] {
        var events: [[String: Any]] = []
        var pending: [String] = []
        func flush() {
            defer { pending.removeAll() }
            let joined = pending.joined(separator: "\n")
            guard !joined.isEmpty, joined != "[DONE]", let data = joined.data(using: .utf8),
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            events.append(object)
        }
        // Swift treats "\r\n" as one Character, so splitting on "\n" alone leaves a CRLF stream as one line.
        for line in String(decoding: body, as: UTF8.self).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            if line.isEmpty { flush(); continue }
            guard line.hasPrefix("data:") else { continue }
            var payload = line.dropFirst(5)
            if payload.first == " " { payload = payload.dropFirst() }
            pending.append(String(payload))
        }
        flush()
        return events
    }

    private struct ResponseState {
        var model: String?
        var stopReason: String?
        var usage = LLMReportedUsage()
        /// Tool names of calls in the response, in order; an unnamed call is an empty string.
        var callNames: [String] = []
        /// Chat streams spread one call over several deltas sharing an index.
        var chatCalls: [Int: String] = [:]
        var sawToolInformation = false

        var toolCallCount: Int? { sawToolInformation ? callNames.count + chatCalls.count : nil }
        var toolCallNames: [String] { callNames + chatCalls.sorted { $0.key < $1.key }.map(\.value) }

        private static func names(_ items: [[String: Any]], type: Set<String>, key: String = "name") -> [String] {
            items.filter { type.contains($0["type"] as? String ?? "") }.map { $0[key] as? String ?? "" }
        }

        /// A complete, non-streamed response body.
        mutating func applyComplete(_ object: [String: Any], provider: LLMProvider) {
            switch provider {
            case .anthropicMessages:
                model = object["model"] as? String ?? model
                stopReason = object["stop_reason"] as? String ?? stopReason
                usage.merge(Self.anthropicUsage(object["usage"]))
                if let content = object["content"] as? [[String: Any]] {
                    sawToolInformation = true
                    callNames += Self.names(content, type: ["tool_use"])
                }
            case .openAIChatCompletions:
                model = object["model"] as? String ?? model
                usage.merge(Self.chatUsage(object["usage"]))
                if let first = (object["choices"] as? [[String: Any]])?.first {
                    stopReason = first["finish_reason"] as? String ?? stopReason
                    sawToolInformation = true
                    let calls = ((first["message"] as? [String: Any])?["tool_calls"] as? [[String: Any]]) ?? []
                    callNames += calls.map { ($0["function"] as? [String: Any])?["name"] as? String ?? "" }
                }
            case .openAIResponses:
                model = object["model"] as? String ?? model
                usage.merge(Self.responsesUsage(object["usage"]))
                stopReason = ((object["incomplete_details"] as? [String: Any])?["reason"] as? String)
                    ?? object["status"] as? String ?? stopReason
                if let output = object["output"] as? [[String: Any]] {
                    sawToolInformation = true
                    callNames += Self.names(output, type: ["function_call", "custom_tool_call"])
                }
            case .geminiGenerateContent:
                apply(object, provider: provider)
            }
        }

        /// One stream event, or one chunk of a Gemini chunk array.
        mutating func apply(_ event: [String: Any], provider: LLMProvider) {
            switch provider {
            case .anthropicMessages:
                switch event["type"] as? String {
                case "message_start":
                    let message = event["message"] as? [String: Any]
                    model = message?["model"] as? String ?? model
                    usage.merge(Self.anthropicUsage(message?["usage"]))
                    sawToolInformation = true
                case "content_block_start":
                    if let block = event["content_block"] as? [String: Any], block["type"] as? String == "tool_use" {
                        callNames.append(block["name"] as? String ?? "")
                    }
                case "message_delta":
                    stopReason = (event["delta"] as? [String: Any])?["stop_reason"] as? String ?? stopReason
                    usage.merge(Self.anthropicUsage(event["usage"]))
                default:
                    break
                }
            case .openAIChatCompletions:
                model = event["model"] as? String ?? model
                usage.merge(Self.chatUsage(event["usage"]))
                if let first = (event["choices"] as? [[String: Any]])?.first {
                    sawToolInformation = true
                    stopReason = first["finish_reason"] as? String ?? stopReason
                    for call in ((first["delta"] as? [String: Any])?["tool_calls"] as? [[String: Any]]) ?? [] {
                        let index = call["index"] as? Int ?? 0
                        let name = (call["function"] as? [String: Any])?["name"] as? String
                        chatCalls[index] = name ?? chatCalls[index] ?? ""
                    }
                }
            case .openAIResponses:
                let type = event["type"] as? String
                if ["response.completed", "response.incomplete", "response.failed"].contains(type ?? ""),
                   let response = event["response"] as? [String: Any] {
                    callNames = []
                    applyComplete(response, provider: provider)
                } else if type == "response.created", let response = event["response"] as? [String: Any] {
                    model = response["model"] as? String ?? model
                }
            case .geminiGenerateContent:
                model = event["modelVersion"] as? String ?? model
                usage.merge(Self.geminiUsage(event["usageMetadata"]))
                if let first = (event["candidates"] as? [[String: Any]])?.first {
                    sawToolInformation = true
                    stopReason = first["finishReason"] as? String ?? stopReason
                    let parts = ((first["content"] as? [String: Any])?["parts"] as? [[String: Any]]) ?? []
                    callNames += parts.compactMap { $0["functionCall"] as? [String: Any] }.map { $0["name"] as? String ?? "" }
                }
            }
        }

        private static func int(_ value: Any?) -> Int? {
            guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                  number.doubleValue >= 0, number.doubleValue == Double(number.int64Value) else { return nil }
            return number.intValue
        }

        static func anthropicUsage(_ raw: Any?) -> LLMReportedUsage {
            guard let usage = raw as? [String: Any] else { return LLMReportedUsage() }
            return LLMReportedUsage(inputTokens: int(usage["input_tokens"]),
                                    cachedInputTokens: int(usage["cache_read_input_tokens"]),
                                    cacheWriteTokens: int(usage["cache_creation_input_tokens"]),
                                    outputTokens: int(usage["output_tokens"]), reasoningTokens: nil)
        }

        static func chatUsage(_ raw: Any?) -> LLMReportedUsage {
            guard let usage = raw as? [String: Any] else { return LLMReportedUsage() }
            return LLMReportedUsage(inputTokens: int(usage["prompt_tokens"]),
                                    cachedInputTokens: int((usage["prompt_tokens_details"] as? [String: Any])?["cached_tokens"]),
                                    cacheWriteTokens: nil,
                                    outputTokens: int(usage["completion_tokens"]),
                                    reasoningTokens: int((usage["completion_tokens_details"] as? [String: Any])?["reasoning_tokens"]))
        }

        static func responsesUsage(_ raw: Any?) -> LLMReportedUsage {
            guard let usage = raw as? [String: Any] else { return LLMReportedUsage() }
            let input = usage["input_tokens_details"] as? [String: Any]
            return LLMReportedUsage(inputTokens: int(usage["input_tokens"]),
                                    cachedInputTokens: int(input?["cached_tokens"]),
                                    cacheWriteTokens: int(input?["cache_write_tokens"]),
                                    outputTokens: int(usage["output_tokens"]),
                                    reasoningTokens: int((usage["output_tokens_details"] as? [String: Any])?["reasoning_tokens"]))
        }

        static func geminiUsage(_ raw: Any?) -> LLMReportedUsage {
            guard let usage = raw as? [String: Any] else { return LLMReportedUsage() }
            return LLMReportedUsage(inputTokens: int(usage["promptTokenCount"]),
                                    cachedInputTokens: int(usage["cachedContentTokenCount"]),
                                    cacheWriteTokens: nil,
                                    outputTokens: int(usage["candidatesTokenCount"]),
                                    reasoningTokens: int(usage["thoughtsTokenCount"]))
        }
    }
}

// MARK: - Byte ranges

/// The byte range of every value in a JSON document, so a segment's size is the size it had on
/// the wire rather than the size of a re-encoding.
struct JSONRangeNode: Sendable {
    enum Kind: Sendable {
        case object([(key: String, node: JSONRangeNode)])
        case array([JSONRangeNode])
        case scalar
    }
    var kind: Kind
    var range: Range<Int>
    var byteCount: Int { range.count }

    func member(_ key: String) -> JSONRangeNode? {
        guard case .object(let members) = kind else { return nil }
        return members.first { $0.key == key }?.node
    }
    var elements: [JSONRangeNode] {
        guard case .array(let elements) = kind else { return [] }
        return elements
    }
    func element(_ index: Int) -> JSONRangeNode? {
        let all = elements
        return all.indices.contains(index) ? all[index] : nil
    }
}

enum JSONRangeScanner {
    static let maximumDepth = 128
    static let maximumNodes = 500_000

    /// Returns nil for malformed JSON, trailing content, or documents past the depth or node limits.
    static func scan(_ bytes: [UInt8]) -> JSONRangeNode? {
        var scanner = Scanner(bytes: bytes)
        scanner.skipWhitespace()
        guard let root = scanner.value(depth: 0) else { return nil }
        scanner.skipWhitespace()
        return scanner.index == bytes.count ? root : nil
    }

    private struct Scanner {
        let bytes: [UInt8]
        var index = 0
        var nodes = 0

        init(bytes: [UInt8]) { self.bytes = bytes }

        mutating func skipWhitespace() {
            while index < bytes.count, [0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) { index += 1 }
        }

        mutating func value(depth: Int) -> JSONRangeNode? {
            nodes += 1
            guard depth <= JSONRangeScanner.maximumDepth, nodes <= JSONRangeScanner.maximumNodes,
                  index < bytes.count else { return nil }
            let start = index
            switch bytes[index] {
            case UInt8(ascii: "{"):
                index += 1
                var members: [(key: String, node: JSONRangeNode)] = []
                skipWhitespace()
                if index < bytes.count, bytes[index] == UInt8(ascii: "}") {
                    index += 1
                    return JSONRangeNode(kind: .object(members), range: start..<index)
                }
                while true {
                    skipWhitespace()
                    guard let keyRange = string() else { return nil }
                    skipWhitespace()
                    guard index < bytes.count, bytes[index] == UInt8(ascii: ":") else { return nil }
                    index += 1
                    skipWhitespace()
                    guard let child = value(depth: depth + 1) else { return nil }
                    members.append((key: decodeKey(keyRange), node: child))
                    skipWhitespace()
                    guard index < bytes.count else { return nil }
                    if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
                    guard bytes[index] == UInt8(ascii: "}") else { return nil }
                    index += 1
                    return JSONRangeNode(kind: .object(members), range: start..<index)
                }
            case UInt8(ascii: "["):
                index += 1
                var elements: [JSONRangeNode] = []
                skipWhitespace()
                if index < bytes.count, bytes[index] == UInt8(ascii: "]") {
                    index += 1
                    return JSONRangeNode(kind: .array(elements), range: start..<index)
                }
                while true {
                    skipWhitespace()
                    guard let child = value(depth: depth + 1) else { return nil }
                    elements.append(child)
                    skipWhitespace()
                    guard index < bytes.count else { return nil }
                    if bytes[index] == UInt8(ascii: ",") { index += 1; continue }
                    guard bytes[index] == UInt8(ascii: "]") else { return nil }
                    index += 1
                    return JSONRangeNode(kind: .array(elements), range: start..<index)
                }
            case UInt8(ascii: "\""):
                guard let range = string() else { return nil }
                return JSONRangeNode(kind: .scalar, range: range)
            default:
                // Numbers, true, false and null run to the next structural character or space.
                while index < bytes.count,
                      ![UInt8(ascii: ","), UInt8(ascii: "}"), UInt8(ascii: "]"), 0x20, 0x09, 0x0A, 0x0D].contains(bytes[index]) {
                    index += 1
                }
                guard index > start else { return nil }
                return JSONRangeNode(kind: .scalar, range: start..<index)
            }
        }

        /// Consumes a quoted string and returns its range including quotes.
        mutating func string() -> Range<Int>? {
            guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { return nil }
            let start = index
            index += 1
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: "\\"): index += 2
                case UInt8(ascii: "\""): index += 1; return start..<index
                default: index += 1
                }
            }
            return nil
        }

        func decodeKey(_ range: Range<Int>) -> String {
            let inner = bytes[(range.lowerBound + 1)..<(range.upperBound - 1)]
            if !inner.contains(UInt8(ascii: "\\")) { return String(decoding: inner, as: UTF8.self) }
            let decoded = try? JSONSerialization.jsonObject(with: Data(bytes[range]), options: .fragmentsAllowed) as? String
            return decoded ?? String(decoding: inner, as: UTF8.self)
        }
    }
}
