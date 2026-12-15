import Foundation
import XCTest
@testable import JoesProxy

/// A synthetic Anthropic-format agent loop. Every request resends the whole history, as agents do.
/// Step 1's tool result is heavy; steps 2 and 3 call the same tool with the same arguments; step 4
/// returns an error and step 5 calls the tool again; the tool order changes at turn 4 while the
/// reported cached input falls. Only `lookup_order` is ever called.
enum AgentLoopFixture {
    static let tools = #"[{"name":"lookup_order","description":"Find an order by id","input_schema":{"type":"object","properties":{"id":{"type":"integer"}}}},{"name":"refund","description":"Refund an order","input_schema":{"type":"object"}},{"name":"search_docs","description":"Search help articles","input_schema":{"type":"object","properties":{"q":{"type":"string"}}}}]"#
    /// The same three definitions with `refund` first.
    static let reorderedTools = #"[{"name":"refund","description":"Refund an order","input_schema":{"type":"object"}},{"name":"lookup_order","description":"Find an order by id","input_schema":{"type":"object","properties":{"id":{"type":"integer"}}}},{"name":"search_docs","description":"Search help articles","input_schema":{"type":"object","properties":{"q":{"type":"string"}}}}]"#
    static let toolOrderChangesAtTurn = 4

    static func argument(_ step: Int) -> Int { step == 3 ? 2 : step }

    static func toolUse(_ step: Int) -> String {
        #"{"type":"tool_use","id":"call_\#(step)","name":"lookup_order","input":{"id":\#(argument(step))}}"#
    }

    static func toolResult(_ step: Int) -> String {
        let content = step == 1 ? String(repeating: "row ", count: 2_000) : "order \(argument(step)) ok"
        let error = step == 4 ? #","is_error":true"# : ""
        return #"{"type":"tool_result","tool_use_id":"call_\#(step)","content":"\#(content)"\#(error)}"#
    }

    static func request(turn: Int, opening: String) -> String {
        var messages = [#"{"role":"user","content":"\#(opening)"}"#]
        for step in 1..<turn {
            messages.append(#"{"role":"assistant","content":[\#(toolUse(step))]}"#)
            messages.append(#"{"role":"user","content":[\#(toolResult(step))]}"#)
        }
        let list = turn >= toolOrderChangesAtTurn ? reorderedTools : tools
        return #"{"model":"synthetic-model-a","max_tokens":512,"tools":\#(list),"messages":[\#(messages.joined(separator: ","))]}"#
    }

    static func cachedTokens(turn: Int) -> Int { turn == toolOrderChangesAtTurn ? 0 : 1_000 * turn }

    static func response(turn: Int, last: Bool) -> String {
        let usage = #""usage":{"input_tokens":50,"output_tokens":20,"cache_read_input_tokens":\#(cachedTokens(turn: turn))}"#
        if last {
            return #"{"type":"message","model":"synthetic-model-a","stop_reason":"end_turn","content":[{"type":"text","text":"Done"}],\#(usage)}"#
        }
        return #"{"type":"message","model":"synthetic-model-a","stop_reason":"tool_use","content":[{"type":"tool_use","id":"call_\#(turn)","name":"lookup_order","input":{}}],\#(usage)}"#
    }

    static let start = Date(timeIntervalSince1970: 1_800_000_000)
    static let window = ["startedAfter": "2027-01-15T08:00:00Z", "startedBefore": "2027-01-15T08:09:59Z", "path": "/v1/messages"]

    /// One conversation of `turns` requests. `conversation` makes IDs, start times and the opening
    /// message distinct, so separate conversations never chain together.
    static func records(conversation: Int = 0, turns: Int = 8) -> [SessionRecord] {
        (1...turns).map { turn in
            let index = conversation * 100 + turn
            let body = Data(request(turn: turn, opening: "Where are my orders? #\(conversation)").utf8)
            let reply = Data(response(turn: turn, last: turn == turns).utf8)
            let started = start.addingTimeInterval(Double(conversation * 60 + turn * 2))
            return SessionRecord(
                id: UUID(uuidString: String(format: "93000000-0000-4000-8000-%012d", index))!,
                request: CapturedRequest(method: "POST", scheme: .https, host: "llm.example.test", port: 443,
                                         path: "/v1/messages", headers: [HTTPHeaderField(name: "Content-Type", value: "application/json")],
                                         bodyData: body, bodySize: body.count),
                response: CapturedResponse(statusCode: 200, headers: [HTTPHeaderField(name: "Content-Type", value: "application/json")],
                                           bodyData: reply, bodySize: reply.count),
                state: .completed,
                timing: SessionTiming(startedAt: started, completedAt: started.addingTimeInterval(1)))
        }
    }

    /// Requests that sent step 1's result: every turn after the first.
    static func heavyResultCarriedBytes(turns: Int = 8) -> Int { toolResult(1).utf8.count * (turns - 1) }
}

final class LLMConversationAuditTests: XCTestCase {
    private func audit(_ records: [SessionRecord], limit: Int = 25, timeline: Bool = false) throws -> LLMConversationAudit.Report {
        try LLMConversationAudit.analyze(records, options: .init(findingLimit: limit, includeTimeline: timeline),
                                         deadline: ContinuousClock.now.advanced(by: .seconds(10)))
    }

    func testRebuildsOneConversationAndRanksTheHeavyResultByCarriedBytes() throws {
        let report = try audit(AgentLoopFixture.records())
        XCTAssertEqual(report.llmRequests, 8)
        XCTAssertEqual(report.conversations.count, 1)
        let conversation = try XCTUnwrap(report.conversations.first)
        XCTAssertEqual(conversation.turns, 8)
        XCTAssertFalse(conversation.startsMidConversation)
        XCTAssertEqual(conversation.models, ["synthetic-model-a"])
        XCTAssertEqual(conversation.reportedUsage?.reportedOutputTokens, 160)

        let heavy = try XCTUnwrap(report.findings.first { $0.id == "L1" })
        XCTAssertEqual(heavy.bytes, AgentLoopFixture.heavyResultCarriedBytes(), "The largest L1 is step 1's result × 7 requests")
        XCTAssertEqual(heavy.tool, "lookup_order")
        XCTAssertEqual(heavy.method, "measured")
        XCTAssertEqual(report.findings.map(\.bytes), report.findings.map(\.bytes).sorted(by: >), "Ranked by bytes")
    }

    func testToolDefinitionsPrefixChangeDuplicatesAndFailures() throws {
        let records = AgentLoopFixture.records()
        let findings = try audit(records).findings

        let overhead = try XCTUnwrap(findings.first { $0.id == "L2" })
        let definitionBytes = (1...8).reduce(0) {
            $0 + ($1 >= AgentLoopFixture.toolOrderChangesAtTurn ? AgentLoopFixture.reorderedTools : AgentLoopFixture.tools).utf8.count
        }
        XCTAssertEqual(overhead.bytes, definitionBytes)
        XCTAssertTrue(overhead.detail.contains("2 defined tools were never called"), overhead.detail)
        XCTAssertTrue(overhead.detail.contains("refund, search_docs"), overhead.detail)

        let prefix = try XCTUnwrap(findings.first { $0.id == "L3" })
        XCTAssertTrue(prefix.detail.contains("tool order changed"), prefix.detail)
        XCTAssertTrue(prefix.detail.contains("3000 → 0"), prefix.detail)
        XCTAssertEqual(prefix.sessionIDs, [records[2].id.uuidString, records[3].id.uuidString])

        let duplicate = try XCTUnwrap(findings.first { $0.id == "L4" })
        XCTAssertTrue(duplicate.detail.contains("Called 2 times"), duplicate.detail)
        XCTAssertTrue(duplicate.detail.contains("identical"), duplicate.detail)
        XCTAssertEqual(duplicate.bytes, AgentLoopFixture.toolResult(3).utf8.count)

        let failure = try XCTUnwrap(findings.first { $0.id == "L5" })
        XCTAssertTrue(failure.detail.contains("called again"), failure.detail)
        XCTAssertEqual(findings.filter { $0.id == "L6" }.allSatisfy { $0.method == "heuristic" }, true)
    }

    func testSeparateConversationsResendsAndMissingHistory() throws {
        var records = AgentLoopFixture.records(conversation: 0) + AgentLoopFixture.records(conversation: 1, turns: 4)
        XCTAssertEqual(try audit(records).conversations.map(\.turns).sorted(), [4, 8])

        // The latest request sent again, before anything continued it, is a resend in the same conversation.
        let original = records[7]
        records.append(SessionRecord(request: original.request, response: original.response, state: .completed,
                                     timing: SessionTiming(startedAt: AgentLoopFixture.start.addingTimeInterval(500))))
        let withResend = try audit(records)
        XCTAssertEqual(withResend.conversations.map(\.turns).sorted(), [4, 9])
        XCTAssertTrue(withResend.findings.contains { $0.id == "L7" && $0.detail.contains("1 requests resent") })

        // Capture that starts mid-loop is reported, not treated as a fresh conversation.
        let late = try audit(Array(AgentLoopFixture.records().dropFirst(3)))
        XCTAssertEqual(late.conversations.first?.startsMidConversation, true)
    }

    func testRerunOfTheSameTaskIsItsOwnConversation() throws {
        // An eval loop runs the identical task twice; every request of run 2 matches one of run 1.
        let first = AgentLoopFixture.records(conversation: 0)
        let rerun = first.map { record in
            SessionRecord(request: record.request, response: record.response, state: .completed,
                          timing: SessionTiming(startedAt: record.timing.startedAt.addingTimeInterval(600),
                                                completedAt: record.timing.startedAt.addingTimeInterval(601)))
        }
        let report = try audit(first + rerun)
        XCTAssertEqual(report.conversations.map(\.turns), [8, 8], "Two runs, not one conversation with resends")
        XCTAssertFalse(report.findings.contains { $0.id == "L7" }, "A rerun is not a resend")
        XCTAssertTrue(report.conversations.allSatisfy { !$0.startsMidConversation })
    }

    func testGeminiCallsWithoutIDsAreNotDuplicatedByHistory() throws {
        // Gemini function calls carry no ID. Turn N resends the calls of turns 1…N-1.
        func request(turn: Int) -> String {
            var contents = [#"{"role":"user","parts":[{"text":"Look up orders"}]}"#]
            for step in 1..<turn {
                contents.append(#"{"role":"model","parts":[{"functionCall":{"name":"lookup_order","args":{"id":\#(step)}}}]}"#)
                contents.append(#"{"role":"function","parts":[{"functionResponse":{"name":"lookup_order","response":{"order":\#(step)}}}]}"#)
            }
            return #"{"tools":[{"functionDeclarations":[{"name":"lookup_order"}]}],"contents":[\#(contents.joined(separator: ","))]}"#
        }
        let records = (1...5).map { turn in
            LLMExchangeParserTests.record(path: "/v1beta/models/synthetic-model-d:generateContent", request: request(turn: turn),
                response: #"{"candidates":[{"content":{"parts":[{"functionCall":{"name":"lookup_order","args":{}}}]},"finishReason":"STOP"}]}"#,
                startedAt: Double(turn))
        }
        let report = try audit(records)
        XCTAssertEqual(report.conversations.map(\.turns), [5])
        XCTAssertFalse(report.findings.contains { $0.id == "L4" }, "Each call was made once: \(report.findings.map(\.detail))")
    }

    func testTimelineAndNoContentInTheReport() throws {
        let report = try audit(AgentLoopFixture.records(), timeline: true)
        let timeline = try XCTUnwrap(report.timeline)
        XCTAssertEqual(timeline.turns.count, 8)
        XCTAssertEqual(timeline.turns[1].newToolResults.first?.bytes, AgentLoopFixture.toolResult(1).utf8.count)
        XCTAssertEqual(timeline.turns[1].addedBytes,
                       AgentLoopFixture.request(turn: 2, opening: "Where are my orders? #0").utf8.count
                       - AgentLoopFixture.request(turn: 1, opening: "Where are my orders? #0").utf8.count)
        let encoded = String(decoding: try JSONEncoder().encode(report), as: UTF8.self)
        XCTAssertFalse(encoded.contains("row row"), "Tool result content is never returned")
        XCTAssertFalse(encoded.contains("Where are my orders"), "Prompt text is never returned")
    }

    func testMCPServerCatalogAndCallSizes() throws {
        func rpc(_ body: String, response: String, at offset: Double) -> SessionRecord {
            SessionRecord(
                request: CapturedRequest(method: "POST", scheme: .https, host: "mcp.example.test", port: 443, path: "/mcp",
                                         headers: [], bodyData: Data(body.utf8), bodySize: body.utf8.count),
                response: CapturedResponse(statusCode: 200, headers: [], bodyData: Data(response.utf8), bodySize: response.utf8.count),
                state: .completed, timing: SessionTiming(startedAt: AgentLoopFixture.start.addingTimeInterval(offset)))
        }
        let big = #"{"name":"big","description":"\#(String(repeating: "d", count: 300))","inputSchema":{"type":"object"}}"#
        let small = #"{"name":"small","inputSchema":{"type":"object"}}"#
        let list = rpc(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#,
                       response: #"{"jsonrpc":"2.0","id":1,"result":{"tools":[\#(small),\#(big)]}}"#, at: 1)
        let callResponse = #"{"jsonrpc":"2.0","id":2,"result":{"content":[{"type":"text","text":"\#(String(repeating: "x", count: 900))"}]}}"#
        let call = rpc(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"big","arguments":{}}}"#,
                       response: callResponse, at: 2)
        let report = try LLMConversationAudit.analyze([list, call], options: .init(endpointLabel: { _ in "mcp.example.test/mcp" }),
                                                      deadline: ContinuousClock.now.advanced(by: .seconds(5)))
        let endpoint = try XCTUnwrap(report.mcpEndpoints.first)
        XCTAssertEqual(endpoint.endpoint, "mcp.example.test/mcp")
        XCTAssertEqual(endpoint.toolsListResponses, 1)
        XCTAssertEqual(endpoint.largestToolDefinitions.first?.tool, "big")
        XCTAssertEqual(endpoint.largestToolDefinitions.first?.bytes, big.utf8.count)
        XCTAssertEqual(endpoint.toolsCallResponseBytes, callResponse.utf8.count)
        XCTAssertEqual(endpoint.largestToolCallResponses.first?.tool, "big")
    }
}

/// Task benchmark rows for LLM traffic (slice 1 and the conversation audit). Same rules as
/// `testTaskBenchmarkCallsAndBytes`: fresh stack per arm, both arms must agree.
extension MCPResponseDisclosureIntegrationTests {
    /// Recorded after-arm totals plus 2% (2026-11-25, capability revision 36).
    static let llmTaskByteCeilings: [String: Int] = [
        "llm-tool-definition-bytes": 1_401, "llm-heaviest-tool-result": 4_318
    ]

    private func llmBenchStack() async throws -> TestStack {
        let stack = try await makeStack()
        _ = try stack.grantStore.addGrant(clientID: stack.enrollment.client.id, capability: .bodyRead, mode: .untilSessionEnd)
        stack.sessionStore.load(sessions: (0..<3).flatMap { AgentLoopFixture.records(conversation: $0) })
        return stack
    }

    /// Without the new tools an agent finds the LLM requests, then reads each request body.
    private func readEveryRequestBody(_ stack: TestStack, arm: inout BenchArm) async throws -> [Data] {
        var search: [String: Any] = AgentLoopFixture.window
        search["limit"] = MCPResourceBudget.maxPageSize
        search["projection"] = "minimal"
        var ids: [String] = []
        repeat {
            let response = try await callSessionSummary(stack: stack, toolName: "sessions_search", toolArguments: search)
            arm.record(response)
            let page = try summaryPayload(from: response)
            ids += (page["items"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
            search["cursor"] = page["nextCursor"] as? String
        } while search["cursor"] != nil && arm.calls < 20
        var bodies: [Data] = []
        for id in ids {
            let response = try await callSessionSummary(stack: stack, includeBody: true,
                                                         toolArguments: ["sessionID": id, "bodySource": "request"])
            arm.record(response)
            let summary = try summaryPayload(from: response)
            XCTAssertNotEqual(summary["bodyExcerptTruncated"] as? Bool, true, "The before arm needs whole bodies")
            bodies.append(Data((summary["bodyExcerpt"] as? String ?? "").utf8))
        }
        return bodies
    }

    private func llmReport(_ task: String, before: BenchArm, after: BenchArm) {
        print("EFFICIENCY_METRIC task-bench-v1 task=\(task) arm=before calls=\(before.calls) totalBytes=\(before.total)")
        print("EFFICIENCY_METRIC task-bench-v1 task=\(task) arm=after calls=\(after.calls) totalBytes=\(after.total)")
        XCTAssertLessThanOrEqual(after.calls, before.calls, task)
        XCTAssertLessThanOrEqual(after.total, before.total, task)
        if let ceiling = Self.llmTaskByteCeilings[task] { XCTAssertLessThanOrEqual(after.total, ceiling, task) }
    }

    func testLLMTaskBenchmarkCallsAndBytes() async throws {
        // 1. Total bytes of tool definitions sent in the window (llmExchanges).
        do {
            var before = BenchArm(), after = BenchArm()
            let bodies = try await readEveryRequestBody(try await llmBenchStack(), arm: &before)
            let local = bodies.reduce(0) { total, body in
                total + (JSONRangeScanner.scan([UInt8](body))?.member("tools")?.byteCount ?? 0)
            }
            let stack = try await llmBenchStack()
            var filter = AgentLoopFixture.window
            filter.removeValue(forKey: "path")
            let response = try await callSessionSummary(stack: stack, toolName: "capture_calculate", toolArguments: [
                "filter": filter, "dataset": "llmExchanges", "selectionPointer": "",
                "operation": ["kind": "numericSummary", "fieldPointer": "/toolDefinitionBytes"]])
            after.record(response)
            let remote = (try summaryPayload(from: response)["result"] as? [String: Any])?["sum"] as? String
            XCTAssertEqual(bodies.count, 24)
            XCTAssertEqual(remote, String(local), "llm-tool-definition-bytes answers differ")
            llmReport("llm-tool-definition-bytes", before: before, after: after)
        }

        // 2. Which tool result costs the most bytes over its conversation (llm_conversation_audit).
        do {
            var before = BenchArm(), after = BenchArm()
            let bodies = try await readEveryRequestBody(try await llmBenchStack(), arm: &before)
            var carried: [String: (bytes: Int, count: Int)] = [:]
            for body in bodies {
                let bytes = [UInt8](body)
                guard let root = JSONRangeScanner.scan(bytes) else { continue }
                let messages = root.member("messages")?.elements ?? []
                // The opening message identifies the conversation; identical results in different
                // conversations are counted separately.
                let opening = messages.first.map { String(decoding: bytes[$0.range], as: UTF8.self) } ?? ""
                for message in messages {
                    for block in message.member("content")?.elements ?? [] {
                        let text = String(decoding: bytes[block.range], as: UTF8.self)
                        guard text.contains(#""type":"tool_result""#) else { continue }
                        carried[opening + text, default: (block.byteCount, 0)].count += 1
                    }
                }
            }
            let local = carried.values.map { $0.bytes * $0.count }.max() ?? 0
            let stack = try await llmBenchStack()
            let response = try await callSessionSummary(stack: stack, toolName: "llm_conversation_audit", toolArguments: [
                "filter": AgentLoopFixture.window, "findingLimit": 5])
            after.record(response)
            let findings = try summaryPayload(from: response)["findings"] as? [[String: Any]] ?? []
            let heaviest = findings.first { $0["id"] as? String == "L1" }
            XCTAssertEqual(local, AgentLoopFixture.heavyResultCarriedBytes())
            XCTAssertEqual(heaviest?["bytes"] as? Int, local, "llm-heaviest-tool-result answers differ")
            XCTAssertEqual(heaviest?["tool"] as? String, "lookup_order")
            llmReport("llm-heaviest-tool-result", before: before, after: after)
        }
    }
}
