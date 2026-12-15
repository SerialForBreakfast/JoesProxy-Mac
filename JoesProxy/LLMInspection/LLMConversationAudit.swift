//
//  LLMConversationAudit.swift
//  JoesProxy
//
//  Rebuilds agent conversations from captured LLM requests and reports where their bytes go:
//  tool results resent on every later turn, tool definitions, prompt prefix changes, duplicate
//  and failed calls. Byte figures are measured from the captured requests; token figures are
//  copied from provider usage reports. See memlog/Research/ADR-LLM-Tool-Call-Efficiency.md.
//

import CryptoKit
import Foundation

enum LLMConversationAudit {
    static let maximumTurns = 2_000
    static let maximumBodyBytes = 256 * 1_048_576

    struct Options: Sendable {
        var findingLimit = 10
        var includeTimeline = false
        /// Labels an MCP endpoint for L8; nil omits endpoint labels.
        var endpointLabel: (@Sendable (SessionRecord) -> String?)?
    }

    // MARK: - Report

    struct Report: Encodable, Sendable {
        var llmRequests: Int
        var unparsedRequests: Int
        var conversations: [Conversation]
        var conversationsOmitted: Int
        var findings: [Finding]
        var findingsOmitted: Int
        var timeline: Timeline?
        var mcpEndpoints: [MCPEndpoint]
        var measurement: String
    }

    struct Conversation: Encodable, Sendable {
        var id: String
        var provider: String
        var models: [String]
        var turns: Int
        var firstSessionID: String
        var lastSessionID: String
        /// The first captured request already carried earlier turns, so history before it is missing.
        var startsMidConversation: Bool
        var requestBytes: Int
        var toolDefinitionBytes: Int
        var toolResultBytesSent: Int
        var reportedUsage: UsageTotals?
    }

    struct UsageTotals: Encodable, Sendable {
        var turnsWithReport: Int
        var reportedInputTokens: Int?
        var reportedCachedInputTokens: Int?
        var reportedCacheWriteTokens: Int?
        var reportedOutputTokens: Int?
        var reportedReasoningTokens: Int?
    }

    struct Finding: Encodable, Sendable {
        var id: String
        var rule: String
        var conversationID: String
        var bytes: Int
        var sessionIDs: [String]
        var tool: String?
        var detail: String
        /// `measured` for byte and structure findings; `heuristic` where the rule is a guess.
        var method: String
    }

    struct Timeline: Encodable, Sendable {
        var conversationID: String
        var turns: [TimelineTurn]
        var turnsOmitted: Int
    }

    struct TimelineTurn: Encodable, Sendable {
        var turn: Int
        var sessionID: String
        var requestBytes: Int
        var addedBytes: Int?
        var toolDefinitionBytes: Int
        var newToolResults: [ToolSize]
        var responseToolCalls: [String]
        var stopReason: String?
        var reportedInputTokens: Int?
        var reportedCachedInputTokens: Int?
        var reportedOutputTokens: Int?
    }

    struct ToolSize: Encodable, Sendable {
        var tool: String
        var bytes: Int
    }

    struct MCPEndpoint: Encodable, Sendable {
        var endpoint: String?
        var toolsListResponses: Int
        var toolsListBytes: Int
        var largestToolDefinitions: [ToolSize]
        var toolsCallResponses: Int
        var toolsCallResponseBytes: Int
        var largestToolCallResponses: [ToolSize]
    }

    // MARK: - Turns

    struct ToolCall: Sendable {
        var id: String?
        var name: String
        /// Index of the history message that made the call.
        var message = 0
        var argumentsDigest: String
        var argumentScalars: [String]
    }

    struct ToolResult: Sendable {
        var callID: String?
        var name: String?
        var digest: String
        var bytes: Int
        var isError: Bool
        var text: String
        /// Digest of the result content alone, without its call ID.
        var contentDigest: String
    }

    struct Turn: Sendable {
        var record: SessionRecord
        var exchange: LLMExchange
        var messageDigests: [String]
        var systemDigest: String?
        var toolsDigest: String?
        var toolDigests: [String: String]
        var toolBytes: [String: Int]
        var toolOrder: [String]
        var calls: [ToolCall]
        var results: [ToolResult]
        var parent: Int?
        var resendOf: Int?
    }

    static func makeTurn(_ record: SessionRecord, exchange parsed: LLMExchange? = nil) -> Turn? {
        guard let exchange = parsed ?? LLMExchangeParser.parse(record),
              let body = record.request.bodyData, !body.isEmpty, !record.request.bodyTruncated, !record.request.bodyDeferred,
              body.count <= LLMExchangeParser.maximumParsedBodyBytes else { return nil }
        let bytes = [UInt8](body)
        guard let ranges = JSONRangeScanner.scan(bytes),
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else { return nil }
        func digest(_ node: JSONRangeNode) -> String { digestHex(bytes[node.range]) }
        func text(_ node: JSONRangeNode) -> String { String(decoding: bytes[node.range].prefix(65_536), as: UTF8.self) }

        var turn = Turn(record: record, exchange: exchange, messageDigests: [], systemDigest: nil, toolsDigest: nil,
                        toolDigests: [:], toolBytes: [:], toolOrder: [], calls: [], results: [], parent: nil, resendOf: nil)
        let provider = exchange.provider

        // Tool definitions, per tool.
        if let tools = ranges.member("tools") {
            turn.toolsDigest = digest(tools)
            let objects = (json["tools"] as? [Any]) ?? []
            for (object, node) in zip(objects, tools.elements) {
                let tool = object as? [String: Any] ?? [:]
                if provider == .geminiGenerateContent {
                    let declarations = (tool["functionDeclarations"] as? [Any]) ?? []
                    let nodes = node.member("functionDeclarations")?.elements ?? []
                    for (declaration, declarationNode) in zip(declarations, nodes) {
                        let name = (declaration as? [String: Any])?["name"] as? String ?? "unnamed"
                        turn.toolOrder.append(name)
                        turn.toolDigests[name] = digest(declarationNode)
                        turn.toolBytes[name] = declarationNode.byteCount
                    }
                } else {
                    let name = (tool["function"] as? [String: Any])?["name"] as? String ?? tool["name"] as? String ?? "unnamed"
                    turn.toolOrder.append(name)
                    turn.toolDigests[name] = digest(node)
                    turn.toolBytes[name] = node.byteCount
                }
            }
        }

        // System prompt and message history.
        let listKey: String
        switch provider {
        case .anthropicMessages, .openAIChatCompletions: listKey = "messages"
        case .openAIResponses: listKey = "input"
        case .geminiGenerateContent: listKey = "contents"
        }
        var systemParts: [String] = []
        for key in ["system", "instructions", "systemInstruction"] {
            if let node = ranges.member(key) { systemParts.append(digest(node)) }
        }
        let items = (json[listKey] as? [Any]) ?? []
        let nodes = ranges.member(listKey)?.elements ?? []
        var leadingSystem = true
        for (item, node) in zip(items, nodes) {
            let object = item as? [String: Any] ?? [:]
            let role = object["role"] as? String
            // Leading system and developer messages are the system prompt, not history.
            if leadingSystem, role == "system" || role == "developer" {
                systemParts.append(digest(node))
                continue
            }
            leadingSystem = false
            turn.messageDigests.append(digest(node))
            collectTools(object, node: node, provider: provider, message: turn.messageDigests.count - 1, into: &turn, text: text, digest: digest)
        }
        if !systemParts.isEmpty { turn.systemDigest = digestHex(Array(systemParts.joined(separator: ",").utf8)) }
        return turn
    }

    private static func collectTools(_ object: [String: Any], node: JSONRangeNode, provider: LLMProvider, message: Int,
                                     into turn: inout Turn, text: (JSONRangeNode) -> String,
                                     digest: (JSONRangeNode) -> String) {
        let firstNewCall = turn.calls.count
        defer { for index in firstNewCall..<turn.calls.count { turn.calls[index].message = message } }
        switch provider {
        case .anthropicMessages:
            let blocks = (object["content"] as? [Any]) ?? []
            let blockNodes = node.member("content")?.elements ?? []
            for (block, blockNode) in zip(blocks, blockNodes) {
                guard let block = block as? [String: Any] else { continue }
                switch block["type"] as? String {
                case "tool_use":
                    turn.calls.append(call(id: block["id"] as? String, name: block["name"] as? String, arguments: block["input"]))
                case "tool_result":
                    turn.results.append(ToolResult(callID: block["tool_use_id"] as? String, name: nil, digest: digest(blockNode),
                                                   bytes: blockNode.byteCount, isError: block["is_error"] as? Bool == true,
                                                   text: text(blockNode), contentDigest: digest(blockNode.member("content") ?? blockNode)))
                default:
                    break
                }
            }
        case .openAIChatCompletions:
            for call in (object["tool_calls"] as? [[String: Any]]) ?? [] {
                let function = call["function"] as? [String: Any]
                turn.calls.append(self.call(id: call["id"] as? String, name: function?["name"] as? String,
                                            arguments: function?["arguments"]))
            }
            if object["role"] as? String == "tool" || object["role"] as? String == "function" {
                turn.results.append(ToolResult(callID: object["tool_call_id"] as? String, name: object["name"] as? String,
                                               digest: digest(node), bytes: node.byteCount, isError: false, text: text(node),
                                               contentDigest: digest(node.member("content") ?? node)))
            }
        case .openAIResponses:
            switch object["type"] as? String {
            case "function_call", "custom_tool_call":
                turn.calls.append(call(id: object["call_id"] as? String, name: object["name"] as? String,
                                       arguments: object["arguments"] ?? object["input"]))
            case "function_call_output", "custom_tool_call_output":
                turn.results.append(ToolResult(callID: object["call_id"] as? String, name: nil, digest: digest(node),
                                               bytes: node.byteCount, isError: false, text: text(node),
                                               contentDigest: digest(node.member("output") ?? node)))
            default:
                break
            }
        case .geminiGenerateContent:
            let parts = (object["parts"] as? [Any]) ?? []
            let partNodes = node.member("parts")?.elements ?? []
            for (part, partNode) in zip(parts, partNodes) {
                guard let part = part as? [String: Any] else { continue }
                if let functionCall = part["functionCall"] as? [String: Any] {
                    turn.calls.append(call(id: functionCall["id"] as? String, name: functionCall["name"] as? String,
                                           arguments: functionCall["args"]))
                } else if let response = part["functionResponse"] as? [String: Any] {
                    turn.results.append(ToolResult(callID: response["id"] as? String, name: response["name"] as? String,
                                                   digest: digest(partNode), bytes: partNode.byteCount, isError: false,
                                                   text: text(partNode),
                                                   contentDigest: digest(partNode.member("functionResponse")?.member("response") ?? partNode)))
                }
            }
        }
    }

    private static func call(id: String?, name: String?, arguments: Any?) -> ToolCall {
        var value = arguments
        if let string = arguments as? String, let data = string.data(using: .utf8),
           let parsed = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) {
            value = parsed
        }
        let canonical: Data
        if let value, JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]) {
            canonical = data
        } else {
            canonical = Data(String(describing: value ?? "").utf8)
        }
        var scalars: [String] = []
        func walk(_ item: Any) {
            guard scalars.count < 20 else { return }
            if let string = item as? String, string.count >= 3 { scalars.append(string) }
            else if let number = item as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { scalars.append(number.stringValue) }
            else if let array = item as? [Any] { array.forEach(walk) }
            else if let object = item as? [String: Any] { object.keys.sorted().forEach { walk(object[$0] as Any) } }
        }
        if let value { walk(value) }
        return ToolCall(id: id, name: name ?? "unnamed", argumentsDigest: digestHex([UInt8](canonical)), argumentScalars: scalars)
    }

    static func digestHex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        SHA256.hash(data: Data(bytes)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Analysis

    static func analyze(_ records: [SessionRecord], options: Options, deadline: ContinuousClock.Instant) throws -> Report {
        var turns: [Turn] = []
        var unparsed = 0
        var mcp: [String: MCPAccumulator] = [:]
        for record in records.sorted(by: { $0.timing.startedAt < $1.timing.startedAt }) {
            guard ContinuousClock.now < deadline else { throw ArtifactAnalysisFailure.deadlineExceeded }
            // A provider path whose body is not a provider request (a chat app's /messages) is not LLM traffic.
            if LLMExchangeParser.provider(method: record.request.method, path: record.request.path) != nil,
               let exchange = LLMExchangeParser.parse(record) {
                if let turn = makeTurn(record, exchange: exchange) { turns.append(turn) } else { unparsed += 1 }
                guard turns.count <= maximumTurns else { throw ArtifactAnalysisFailure.inputLimit }
            } else if let call = MCPAccumulator.Call(record) {
                let key = options.endpointLabel?(record) ?? ""
                mcp[key, default: MCPAccumulator()].add(call)
            }
        }
        link(&turns)

        // Conversations: each root and everything that continues it.
        var root: [Int] = Array(repeating: 0, count: turns.count)
        for index in turns.indices {
            if let parent = turns[index].parent ?? turns[index].resendOf { root[index] = root[parent] } else { root[index] = index }
        }
        var members: [Int: [Int]] = [:]
        for index in turns.indices { members[root[index], default: []].append(index) }

        var conversations: [Conversation] = []
        var findings: [Finding] = []
        for (rootIndex, indices) in members {
            guard ContinuousClock.now < deadline else { throw ArtifactAnalysisFailure.deadlineExceeded }
            let summary = conversationSummary(turns, indices: indices, root: rootIndex)
            conversations.append(summary)
            findings += conversationFindings(turns, indices: indices, id: summary.id)
        }
        conversations.sort { ($0.requestBytes, $1.id) > ($1.requestBytes, $0.id) }
        findings.sort { ($0.bytes, $1.conversationID, $1.id) > ($1.bytes, $0.conversationID, $0.id) }

        let limit = max(1, min(options.findingLimit, 25))
        var timeline: Timeline?
        if options.includeTimeline, let largest = conversations.first,
           let rootIndex = members.keys.first(where: { turns[$0].record.id.uuidString == largest.id }) {
            timeline = makeTimeline(turns, indices: members[rootIndex] ?? [], id: largest.id)
        }
        return Report(
            llmRequests: turns.count + unparsed,
            unparsedRequests: unparsed,
            conversations: Array(conversations.prefix(10)),
            conversationsOmitted: max(0, conversations.count - 10),
            findings: Array(findings.prefix(limit)),
            findingsOmitted: max(0, findings.count - limit),
            timeline: timeline,
            mcpEndpoints: mcp.sorted { ($0.value.totalBytes, $1.key) > ($1.value.totalBytes, $0.key) }.prefix(5)
                .map { $0.value.endpoint(label: $0.key.isEmpty ? nil : $0.key) },
            measurement: "Bytes are measured from captured request bodies. Carried bytes count a segment once for every captured request that sent it. reported* token fields are copied from provider usage reports and not verified. Findings marked heuristic are guesses.")
    }

    /// A turn continues the latest earlier turn of the same provider whose history is the longest
    /// strict prefix of its own. An identical history is a resend only while the earlier turn has
    /// not been continued yet; once it has, the same history again is a rerun of the task (an eval
    /// or retry loop) and starts its own conversation. Interleaved reruns can still chain.
    static func link(_ turns: inout [Turn]) {
        var byFirst: [String: [Int]] = [:]
        var continued = Set<Int>()
        for index in turns.indices {
            let history = turns[index].messageDigests
            guard let first = history.first else { continue }
            var parent: (index: Int, length: Int)?
            var resend: Int?
            for candidate in byFirst["\(turns[index].exchange.provider.rawValue):\(first)"] ?? [] {
                let prior = turns[candidate].messageDigests
                guard prior.count <= history.count, Array(history.prefix(prior.count)) == prior else { continue }
                if prior.count == history.count {
                    if !continued.contains(candidate) { resend = candidate }
                } else if parent == nil || prior.count >= parent!.length {
                    parent = (candidate, prior.count)
                }
            }
            // A resend follows the request it repeats. When the best parent is newer than the
            // identical request, this request continues the newer chain (a rerun reaching the
            // same point), not the old one.
            if let resend, resend > (parent?.index ?? -1) {
                turns[index].resendOf = resend
                continued.insert(resend)
            } else if let parent {
                turns[index].parent = parent.index
                continued.insert(parent.index)
            }
            byFirst["\(turns[index].exchange.provider.rawValue):\(first)", default: []].append(index)
        }
    }

    private static func conversationSummary(_ turns: [Turn], indices: [Int], root: Int) -> Conversation {
        var usage = UsageTotals(turnsWithReport: 0)
        func add(_ total: inout Int?, _ value: Int?) { if let value { total = (total ?? 0) + value } }
        var resultBytes = 0
        for index in indices {
            let exchange = turns[index].exchange
            resultBytes += turns[index].results.reduce(0) { $0 + $1.bytes }
            guard let reported = exchange.usage else { continue }
            usage.turnsWithReport += 1
            add(&usage.reportedInputTokens, reported.inputTokens)
            add(&usage.reportedCachedInputTokens, reported.cachedInputTokens)
            add(&usage.reportedCacheWriteTokens, reported.cacheWriteTokens)
            add(&usage.reportedOutputTokens, reported.outputTokens)
            add(&usage.reportedReasoningTokens, reported.reasoningTokens)
        }
        let first = turns[root]
        let hasPriorReply = first.calls.isEmpty == false || first.results.isEmpty == false || first.messageDigests.count > 1
        return Conversation(
            id: first.record.id.uuidString,
            provider: first.exchange.provider.rawValue,
            models: Array(Set(indices.compactMap { turns[$0].exchange.model })).sorted(),
            turns: indices.count,
            firstSessionID: first.record.id.uuidString,
            lastSessionID: turns[indices.last ?? root].record.id.uuidString,
            startsMidConversation: hasPriorReply,
            requestBytes: indices.reduce(0) { $0 + (turns[$1].exchange.requestBytes ?? 0) },
            toolDefinitionBytes: indices.reduce(0) { $0 + (turns[$1].exchange.toolDefinitionBytes ?? 0) },
            toolResultBytesSent: resultBytes,
            reportedUsage: usage.turnsWithReport > 0 ? usage : nil)
    }

    private static func ids(_ turns: [Turn], _ indices: [Int]) -> [String] {
        Array(indices.prefix(5)).map { turns[$0].record.id.uuidString }
    }

    private static func conversationFindings(_ turns: [Turn], indices: [Int], id: String) -> [Finding] {
        var findings: [Finding] = []
        let history = indices.max { turns[$0].messageDigests.count < turns[$1].messageDigests.count } ?? indices[0]

        // Tool names for results, from the calls that produced them.
        var callNames: [String: String] = [:]
        var allCalls: [ToolCall] = []
        var seenCalls = Set<String>()
        for index in indices {
            for call in turns[index].calls {
                // Later turns resend earlier calls. A call without an ID (Gemini) is the same call when
                // it sits at the same history position with the same name and arguments.
                let key = call.id ?? "\(call.message):\(call.name):\(call.argumentsDigest)"
                if let callID = call.id { callNames[callID] = call.name }
                if seenCalls.insert(key).inserted { allCalls.append(call) }
            }
        }
        func toolName(_ result: ToolResult) -> String { result.name ?? result.callID.flatMap { callNames[$0] } ?? "unknown" }

        // L1: a tool result resent on every later turn.
        var carried: [String: (result: ToolResult, turns: [Int])] = [:]
        for index in indices {
            for result in turns[index].results { carried[result.digest, default: (result, [])].turns.append(index) }
        }
        for (_, entry) in carried where entry.turns.count > 1 || entry.result.bytes >= 4_096 {
            findings.append(Finding(
                id: "L1", rule: "heavy_tool_result", conversationID: id, bytes: entry.result.bytes * entry.turns.count,
                sessionIDs: ids(turns, entry.turns), tool: toolName(entry.result),
                detail: "\(entry.result.bytes) bytes sent in \(entry.turns.count) requests.", method: "measured"))
        }

        // L2: tool definitions sent with every request, and tools never called.
        let definitionBytes = indices.reduce(0) { $0 + (turns[$1].exchange.toolDefinitionBytes ?? 0) }
        let requestBytes = indices.reduce(0) { $0 + (turns[$1].exchange.requestBytes ?? 0) }
        if definitionBytes > 0 {
            var called = Set(allCalls.map(\.name))
            for index in indices { called.formUnion(turns[index].exchange.toolCallNames) }
            var unusedBytes = 0
            var unused: [String] = []
            for index in indices {
                for (name, bytes) in turns[index].toolBytes where !called.contains(name) {
                    unusedBytes += bytes
                    if !unused.contains(name) { unused.append(name) }
                }
            }
            let share = requestBytes > 0 ? Int((Double(definitionBytes) / Double(requestBytes) * 100).rounded()) : 0
            findings.append(Finding(
                id: "L2", rule: "tool_definition_overhead", conversationID: id, bytes: definitionBytes,
                sessionIDs: ids(turns, indices), tool: nil,
                detail: "Tool definitions are \(share)% of request bytes across \(indices.count) requests. \(unused.count) defined tools were never called (\(unusedBytes) bytes sent): \(unused.sorted().prefix(8).joined(separator: ", ")).",
                method: "measured"))
        }

        // L3: the stable prefix changed between consecutive turns, which defeats prompt caching.
        for index in indices {
            guard let parent = turns[index].parent else { continue }
            let before = turns[parent], after = turns[index]
            var changes: [String] = []
            if before.toolsDigest != after.toolsDigest {
                let sameTools = Set(before.toolOrder) == Set(after.toolOrder) && before.toolDigests == after.toolDigests
                changes.append(sameTools ? "tool order changed" : "tool definitions changed")
            }
            if before.systemDigest != after.systemDigest { changes.append("system prompt changed") }
            let cachedBefore = before.exchange.usage?.cachedInputTokens
            let cachedAfter = after.exchange.usage?.cachedInputTokens
            let cacheFell = (cachedBefore ?? 0) > 0 && (cachedAfter ?? 0) < (cachedBefore ?? 0)
            guard !changes.isEmpty || cacheFell else { continue }
            var detail = changes.isEmpty ? "No change in tools or system prompt; reported cached input fell." : changes.joined(separator: "; ") + "."
            if let cachedBefore, let cachedAfter { detail += " Reported cached input \(cachedBefore) → \(cachedAfter) tokens." }
            let gap = after.record.timing.startedAt.timeIntervalSince(before.record.timing.startedAt)
            detail += " \(Int(gap.rounded())) s between requests."
            findings.append(Finding(
                id: "L3", rule: "prefix_change", conversationID: id, bytes: after.exchange.requestBytes ?? 0,
                sessionIDs: ids(turns, [parent, index]), tool: nil, detail: detail, method: "measured"))
        }

        // L4: the same tool called with the same arguments more than once.
        var duplicates: [String: [ToolCall]] = [:]
        for call in allCalls { duplicates["\(call.name):\(call.argumentsDigest)", default: []].append(call) }
        let resultsByCall = Dictionary(turns[history].results.compactMap { result in result.callID.map { ($0, result) } },
                                       uniquingKeysWith: { first, _ in first })
        for (_, calls) in duplicates where calls.count > 1 {
            let results = calls.compactMap { $0.id.flatMap { resultsByCall[$0] } }
            let identical = results.count == calls.count && Set(results.map(\.contentDigest)).count == 1
            let repeatBytes = results.dropFirst().reduce(0) { $0 + $1.bytes }
            findings.append(Finding(
                id: "L4", rule: "duplicate_call", conversationID: id, bytes: repeatBytes,
                sessionIDs: ids(turns, [history]), tool: calls[0].name,
                detail: "Called \(calls.count) times with the same arguments; results \(identical ? "identical" : "differ or were not all captured").",
                method: "measured"))
        }

        // L5: an error result followed by another call to the same tool.
        let historyResults = turns[history].results
        let order = allCalls.map(\.name)
        for (position, result) in historyResults.enumerated() where result.isError {
            let name = toolName(result)
            let callPosition = result.callID.flatMap { callID in allCalls.firstIndex { $0.id == callID } } ?? position
            let retried = order.dropFirst(callPosition + 1).contains(name)
            findings.append(Finding(
                id: "L5", rule: "failed_call", conversationID: id, bytes: result.bytes, sessionIDs: ids(turns, [history]),
                tool: name, detail: retried ? "Error result, then the same tool was called again." : "Error result; not retried.",
                method: "measured"))
        }

        // L6: one call per turn where the next call does not use the previous result (a guess).
        var serial = 0
        let callsByTurn = turns[history].calls
        var callsPerMessage: [Int: Int] = [:]
        for call in callsByTurn { callsPerMessage[call.message, default: 0] += 1 }
        for (previous, next) in zip(callsByTurn, callsByTurn.dropFirst()) {
            // Only single-call assistant messages in a row; calls made together are already parallel.
            guard next.message > previous.message, callsPerMessage[previous.message] == 1, callsPerMessage[next.message] == 1,
                  let result = previous.id.flatMap({ resultsByCall[$0] }) else { continue }
            if !next.argumentScalars.isEmpty, !next.argumentScalars.contains(where: { result.text.contains($0) }) { serial += 1 }
        }
        if serial > 0 {
            findings.append(Finding(
                id: "L6", rule: "serial_calls", conversationID: id, bytes: 0, sessionIDs: ids(turns, [history]), tool: nil,
                detail: "\(serial) consecutive call pairs where the later arguments contain no value from the earlier result; they might run in parallel.",
                method: "heuristic"))
        }

        // L7: output cut off by a length limit, and resends of the same history.
        let truncated = indices.filter {
            ["max_tokens", "length", "max_output_tokens", "MAX_TOKENS"].contains(turns[$0].exchange.stopReason ?? "")
        }
        let resends = indices.filter { turns[$0].resendOf != nil }
        if !truncated.isEmpty || !resends.isEmpty {
            let output = indices.compactMap { turns[$0].exchange.usage?.outputTokens }.reduce(0, +)
            let reasoning = indices.compactMap { turns[$0].exchange.usage?.reasoningTokens }.reduce(0, +)
            var detail = "\(truncated.count) responses stopped at an output limit; \(resends.count) requests resent an identical history."
            if output > 0, reasoning > 0 { detail += " Reported reasoning is \(Int((Double(reasoning) / Double(output) * 100).rounded()))% of reported output." }
            findings.append(Finding(
                id: "L7", rule: "output_pressure", conversationID: id,
                bytes: resends.reduce(0) { $0 + (turns[$1].exchange.requestBytes ?? 0) },
                sessionIDs: ids(turns, truncated + resends), tool: nil, detail: detail, method: "measured"))
        }
        return findings
    }

    private static func makeTimeline(_ turns: [Turn], indices: [Int], id: String) -> Timeline {
        var seen = Set<String>()
        var rows: [TimelineTurn] = []
        for (number, index) in indices.enumerated() {
            let turn = turns[index]
            var fresh: [ToolSize] = []
            var names: [String: String] = [:]
            for call in turn.calls { if let callID = call.id { names[callID] = call.name } }
            for result in turn.results where seen.insert(result.digest).inserted {
                fresh.append(ToolSize(tool: result.name ?? result.callID.flatMap { names[$0] } ?? "unknown", bytes: result.bytes))
            }
            let previous = turn.parent.flatMap { turns[$0].exchange.requestBytes }
            rows.append(TimelineTurn(
                turn: number + 1, sessionID: turn.record.id.uuidString, requestBytes: turn.exchange.requestBytes ?? 0,
                addedBytes: previous.map { (turn.exchange.requestBytes ?? 0) - $0 },
                toolDefinitionBytes: turn.exchange.toolDefinitionBytes ?? 0, newToolResults: fresh,
                responseToolCalls: turn.exchange.toolCallNames, stopReason: turn.exchange.stopReason,
                reportedInputTokens: turn.exchange.usage?.inputTokens,
                reportedCachedInputTokens: turn.exchange.usage?.cachedInputTokens,
                reportedOutputTokens: turn.exchange.usage?.outputTokens))
        }
        return Timeline(conversationID: id, turns: Array(rows.prefix(60)), turnsOmitted: max(0, rows.count - 60))
    }

    // MARK: - L8: MCP servers reached over HTTP

    struct MCPAccumulator: Sendable {
        struct Call: Sendable {
            var method: String
            var toolName: String?
            var responseBytes: Int
            var toolDefinitions: [ToolSize]

            init?(_ record: SessionRecord) {
                guard record.request.method.caseInsensitiveCompare("POST") == .orderedSame,
                      let body = record.request.bodyData, body.count <= 65_536, body.first == UInt8(ascii: "{"),
                      let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
                      json["jsonrpc"] as? String == "2.0", let method = json["method"] as? String,
                      method == "tools/list" || method == "tools/call" else { return nil }
                self.method = method
                toolName = (json["params"] as? [String: Any])?["name"] as? String
                let response = record.response
                responseBytes = response?.bodySize ?? response?.bodyData?.count ?? 0
                toolDefinitions = []
                if method == "tools/list", let data = response?.bodyData, response?.bodyTruncated == false,
                   data.count <= LLMExchangeParser.maximumParsedBodyBytes {
                    toolDefinitions = Self.definitions(data)
                }
            }

            /// Tool definitions in a JSON or single-event SSE tools/list response.
            private static func definitions(_ data: Data) -> [ToolSize] {
                var payload = data
                if data.first != UInt8(ascii: "{"),
                   let line = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
                    .first(where: { $0.hasPrefix("data:") }) {
                    payload = Data(line.dropFirst(5).trimmingCharacters(in: .whitespaces).utf8)
                }
                let bytes = [UInt8](payload)
                guard let ranges = JSONRangeScanner.scan(bytes),
                      let json = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
                      let tools = (json["result"] as? [String: Any])?["tools"] as? [[String: Any]] else { return [] }
                let nodes = ranges.member("result")?.member("tools")?.elements ?? []
                return zip(tools, nodes).map { ToolSize(tool: $0["name"] as? String ?? "unnamed", bytes: $1.byteCount) }
            }
        }

        var listResponses = 0
        var listBytes = 0
        var definitions: [String: Int] = [:]
        var callResponses = 0
        var callBytes = 0
        var callBytesByTool: [String: Int] = [:]

        var totalBytes: Int { listBytes + callBytes }

        mutating func add(_ call: Call) {
            if call.method == "tools/list" {
                listResponses += 1
                listBytes += call.responseBytes
                for definition in call.toolDefinitions { definitions[definition.tool] = max(definitions[definition.tool] ?? 0, definition.bytes) }
            } else {
                callResponses += 1
                callBytes += call.responseBytes
                callBytesByTool[call.toolName ?? "unnamed", default: 0] += call.responseBytes
            }
        }

        func endpoint(label: String?) -> MCPEndpoint {
            func top(_ values: [String: Int]) -> [ToolSize] {
                values.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(5).map { ToolSize(tool: $0.key, bytes: $0.value) }
            }
            return MCPEndpoint(endpoint: label, toolsListResponses: listResponses, toolsListBytes: listBytes,
                               largestToolDefinitions: top(definitions), toolsCallResponses: callResponses,
                               toolsCallResponseBytes: callBytes, largestToolCallResponses: top(callBytesByTool))
        }
    }
}
