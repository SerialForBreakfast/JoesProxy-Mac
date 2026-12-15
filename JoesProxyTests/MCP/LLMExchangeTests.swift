import Foundation
import XCTest
@testable import JoesProxy

/// LLM tool-call efficiency, slice 1: byte sizes from captured bodies and provider-reported usage.
/// Every fixture is synthetic; usage blocks are written by hand, not recorded from an account.
final class LLMExchangeParserTests: XCTestCase {
    static func record(path: String, request: String?, response: String?, eventStream: Bool = false,
                       requestTruncatedSize: Int? = nil, startedAt: TimeInterval = 0) -> SessionRecord {
        let requestData = request.map { Data($0.utf8) }
        let captured = CapturedRequest(
            method: "POST", scheme: .https, host: "llm.example.test", port: 443, path: path,
            headers: [HTTPHeaderField(name: "Content-Type", value: "application/json")],
            bodyData: requestTruncatedSize == nil ? requestData : requestData?.prefix(10),
            bodySize: requestTruncatedSize ?? requestData?.count,
            bodyTruncated: requestTruncatedSize != nil)
        let responseData = response.map { Data($0.utf8) }
        let reply = response.map { _ in
            CapturedResponse(statusCode: 200,
                headers: [HTTPHeaderField(name: "Content-Type", value: eventStream ? "text/event-stream" : "application/json")],
                bodyData: responseData, bodySize: responseData?.count)
        }
        return SessionRecord(request: captured, response: reply, state: .completed,
                             timing: SessionTiming(startedAt: Date(timeIntervalSince1970: startedAt),
                                                   completedAt: Date(timeIntervalSince1970: startedAt + 0.5)))
    }

    // Anthropic Messages request with two tools and one tool result whose text contains quotes and braces.
    static let anthropicTools = #"[{"name":"lookup_order","description":"Find an order","input_schema":{"type":"object","properties":{"id":{"type":"string"}}}},{"name":"refund","description":"Refund","input_schema":{"type":"object"}}]"#
    static let anthropicToolResult = #"{"type":"tool_result","tool_use_id":"toolu_1","content":"order 42 shipped \"fast\" {not json}"}"#
    static let anthropicRequest = #"{"model":"synthetic-model-a","max_tokens":256,"tools": "# + anthropicTools
        + #","messages":[{"role":"user","content":"Where is order 42?"},{"role":"assistant","content":[{"type":"tool_use","id":"toolu_1","name":"lookup_order","input":{"id":"42"}}]},{"role":"user","content":["#
        + anthropicToolResult + "]}]}"
    static let anthropicResponse = #"{"id":"msg_1","type":"message","model":"synthetic-model-a","stop_reason":"tool_use","content":[{"type":"text","text":"Checking"},{"type":"tool_use","id":"toolu_2","name":"refund","input":{}}],"usage":{"input_tokens":120,"output_tokens":30,"cache_read_input_tokens":800,"cache_creation_input_tokens":40}}"#

    static let chatTool = #"{"role":"tool","tool_call_id":"call_0","content":"{\"status\":\"ok\"}"}"#
    static let chatTools = #"[{"type":"function","function":{"name":"lookup_order","parameters":{"type":"object"}}}]"#
    static let chatRequest = #"{"model":"synthetic-model-b","stream":true,"tools":"# + chatTools
        + #","messages":[{"role":"user","content":"hi"},"# + chatTool + "]}"
    static let chatStream = """
        data: {"model":"synthetic-model-b","choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"id":"call_a","function":{"name":"lookup_order","arguments":""}}]}}]}

        data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\\"id\\":1}"}}]}}]}

        data: {"choices":[{"index":0,"delta":{"tool_calls":[{"index":1,"id":"call_b","function":{"name":"refund","arguments":"{}"}}]}}]}

        data: {"choices":[{"index":0,"delta":{},"finish_reason":"tool_calls"}]}

        data: {"choices":[],"usage":{"prompt_tokens":300,"completion_tokens":25,"prompt_tokens_details":{"cached_tokens":256},"completion_tokens_details":{"reasoning_tokens":0}}}

        data: [DONE]

        """

    func testAnthropicRequestBytesAreTheWireSizesOfToolsAndToolResults() throws {
        let exchange = try XCTUnwrap(LLMExchangeParser.parse(Self.record(path: "/v1/messages",
            request: Self.anthropicRequest, response: Self.anthropicResponse)))
        XCTAssertEqual(exchange.provider, .anthropicMessages)
        XCTAssertEqual(exchange.model, "synthetic-model-a")
        XCTAssertEqual(exchange.requestBytes, Self.anthropicRequest.utf8.count)
        XCTAssertEqual(exchange.toolDefinitionBytes, Self.anthropicTools.utf8.count)
        XCTAssertEqual(exchange.toolDefinitionCount, 2)
        XCTAssertEqual(exchange.toolResultBytes, Self.anthropicToolResult.utf8.count)
        XCTAssertEqual(exchange.toolResultCount, 1)
        XCTAssertEqual(exchange.toolCallCount, 1)
        XCTAssertEqual(exchange.stopReason, "tool_use")
        XCTAssertEqual(exchange.streamed, false)
        XCTAssertEqual(exchange.usage, LLMReportedUsage(inputTokens: 120, cachedInputTokens: 800, cacheWriteTokens: 40,
                                                        outputTokens: 30, reasoningTokens: nil))
    }

    func testAnthropicStreamKeepsTheLatestReportedCounts() throws {
        let stream = """
            event: message_start
            data: {"type":"message_start","message":{"model":"synthetic-model-a","usage":{"input_tokens":10,"cache_read_input_tokens":500,"output_tokens":1}}}

            event: content_block_start
            data: {"type":"content_block_start","index":0,"content_block":{"type":"tool_use","id":"toolu_3","name":"lookup_order","input":{}}}

            event: message_delta
            data: {"type":"message_delta","delta":{"stop_reason":"tool_use"},"usage":{"output_tokens":42}}

            event: message_stop
            data: {"type":"message_stop"}

            """
        let exchange = try XCTUnwrap(LLMExchangeParser.parse(Self.record(path: "/v1/messages",
            request: Self.anthropicRequest, response: stream, eventStream: true)))
        XCTAssertEqual(exchange.streamed, true)
        XCTAssertEqual(exchange.toolCallCount, 1)
        XCTAssertEqual(exchange.stopReason, "tool_use")
        XCTAssertEqual(exchange.usage?.inputTokens, 10)
        XCTAssertEqual(exchange.usage?.cachedInputTokens, 500)
        XCTAssertEqual(exchange.usage?.outputTokens, 42, "message_delta carries the final output count")
    }

    func testCRLFStreamParsesLikeLF() throws {
        let crlf = Self.chatStream.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertTrue(crlf.contains("\r\n\r\n"))
        let lf = try XCTUnwrap(LLMExchangeParser.parse(Self.record(path: "/v1/chat/completions",
            request: Self.chatRequest, response: Self.chatStream, eventStream: true)))
        let windows = try XCTUnwrap(LLMExchangeParser.parse(Self.record(path: "/v1/chat/completions",
            request: Self.chatRequest, response: crlf, eventStream: true)))
        XCTAssertEqual(windows.usage, lf.usage)
        XCTAssertNotNil(windows.usage, "CRLF line endings are allowed by the SSE format")
        XCTAssertEqual(windows.toolCallCount, 2)
        XCTAssertEqual(windows.stopReason, "tool_calls")
    }

    func testProviderPathWithoutProviderBodyIsNotLLMTraffic() throws {
        // A chat or mail API that happens to POST to .../messages or .../responses.
        let chatApp = Self.record(path: "/v1/conversations/7/messages", request: #"{"text":"hello","channel":"general"}"#,
                                  response: #"{"ok":true}"#)
        XCTAssertNil(LLMExchangeParser.parse(chatApp))
        XCTAssertFalse(LLMExchangeParser.isProviderRequest(chatApp))
        let survey = Self.record(path: "/api/forms/3/responses", request: #"{"answers":[1,2]}"#, response: nil)
        XCTAssertNil(LLMExchangeParser.parse(survey))

        // An unreadable body keeps the benefit of the doubt; a provider body is recognized.
        let truncated = Self.record(path: "/v1/messages", request: Self.anthropicRequest, response: nil, requestTruncatedSize: 5_000)
        XCTAssertTrue(LLMExchangeParser.isProviderRequest(truncated))
        XCTAssertTrue(LLMExchangeParser.isProviderRequest(Self.record(path: "/v1/messages", request: Self.anthropicRequest, response: nil)))

        let report = try LLMConversationAudit.analyze([chatApp, survey], options: .init(findingLimit: 5, includeTimeline: false),
                                                      deadline: ContinuousClock.now.advanced(by: .seconds(5)))
        XCTAssertEqual(report.llmRequests, 0)
        XCTAssertEqual(report.unparsedRequests, 0)
    }

    func testOpenAIChatStreamCountsDistinctToolCallsAndFinalUsage() throws {
        let exchange = try XCTUnwrap(LLMExchangeParser.parse(Self.record(path: "/v1/chat/completions",
            request: Self.chatRequest, response: Self.chatStream, eventStream: true)))
        XCTAssertEqual(exchange.provider, .openAIChatCompletions)
        XCTAssertEqual(exchange.toolDefinitionBytes, Self.chatTools.utf8.count)
        XCTAssertEqual(exchange.toolResultBytes, Self.chatTool.utf8.count)
        XCTAssertEqual(exchange.toolCallCount, 2, "Two indices across four deltas")
        XCTAssertEqual(exchange.stopReason, "tool_calls")
        XCTAssertEqual(exchange.usage, LLMReportedUsage(inputTokens: 300, cachedInputTokens: 256, cacheWriteTokens: nil,
                                                        outputTokens: 25, reasoningTokens: 0))
    }

    func testOpenAIResponsesReadsIncompleteReasonAndReasoningTokens() throws {
        let output = #"{"type":"function_call_output","call_id":"call_1","output":"42 rows"}"#
        let request = #"{"model":"synthetic-model-c","input":[{"role":"user","content":"count"},"# + output + "]}"
        let response = #"{"model":"synthetic-model-c","status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output":[{"type":"function_call","name":"x","arguments":"{}","call_id":"c2"},{"type":"message","content":[]}],"usage":{"input_tokens":900,"input_tokens_details":{"cached_tokens":700},"output_tokens":64,"output_tokens_details":{"reasoning_tokens":48}}}"#
        let exchange = try XCTUnwrap(LLMExchangeParser.parse(Self.record(path: "/v1/responses", request: request, response: response)))
        XCTAssertEqual(exchange.provider, .openAIResponses)
        XCTAssertEqual(exchange.toolDefinitionBytes, 0, "No tool list is a measured zero")
        XCTAssertEqual(exchange.toolResultBytes, output.utf8.count)
        XCTAssertEqual(exchange.toolCallCount, 1)
        XCTAssertEqual(exchange.stopReason, "max_output_tokens")
        XCTAssertEqual(exchange.usage?.reasoningTokens, 48)
        XCTAssertEqual(exchange.usage?.cachedInputTokens, 700)

        let stream = """
            event: response.created
            data: {"type":"response.created","response":{"model":"synthetic-model-c","status":"in_progress"}}

            event: response.completed
            data: {"type":"response.completed","response":{"model":"synthetic-model-c","status":"completed","output":[{"type":"function_call","name":"x","arguments":"{}","call_id":"c3"}],"usage":{"input_tokens":5,"output_tokens":2}}}

            """
        let streamed = try XCTUnwrap(LLMExchangeParser.parse(Self.record(path: "/v1/responses", request: request,
            response: stream, eventStream: true)))
        XCTAssertEqual(streamed.stopReason, "completed")
        XCTAssertEqual(streamed.toolCallCount, 1)
        XCTAssertEqual(streamed.usage?.outputTokens, 2)
    }

    func testGeminiChunkArrayAndModelFromPath() throws {
        let part = #"{"functionResponse":{"name":"a","response":{"rows":3}}}"#
        let tools = #"[{"functionDeclarations":[{"name":"a"},{"name":"b"}]}]"#
        let request = #"{"tools":"# + tools + #","contents":[{"role":"user","parts":[{"text":"go"}]},{"role":"function","parts":["# + part + "]}]}"
        let response = #"[{"candidates":[{"content":{"parts":[{"functionCall":{"name":"a","args":{}}}]}}]},{"candidates":[{"content":{"parts":[{"text":"done"}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":50,"candidatesTokenCount":5,"cachedContentTokenCount":20,"thoughtsTokenCount":3}}]"#
        let exchange = try XCTUnwrap(LLMExchangeParser.parse(Self.record(
            path: "/v1beta/models/synthetic-model-d:streamGenerateContent", request: request, response: response)))
        XCTAssertEqual(exchange.provider, .geminiGenerateContent)
        XCTAssertEqual(exchange.model, "synthetic-model-d")
        XCTAssertEqual(exchange.toolDefinitionBytes, tools.utf8.count)
        XCTAssertEqual(exchange.toolDefinitionCount, 2, "Function declarations, not tool groups")
        XCTAssertEqual(exchange.toolResultBytes, part.utf8.count)
        XCTAssertEqual(exchange.toolCallCount, 1)
        XCTAssertEqual(exchange.stopReason, "STOP")
        XCTAssertEqual(exchange.usage, LLMReportedUsage(inputTokens: 50, cachedInputTokens: 20, cacheWriteTokens: nil,
                                                        outputTokens: 5, reasoningTokens: 3))
    }

    func testUnavailableBodiesLeaveFieldsMissingNotZero() throws {
        let exchange = try XCTUnwrap(LLMExchangeParser.parse(Self.record(path: "/v1/messages",
            request: Self.anthropicRequest, response: nil, requestTruncatedSize: 5_000)))
        XCTAssertEqual(exchange.requestBytes, 5_000, "The captured size is still known")
        XCTAssertNil(exchange.toolDefinitionBytes)
        XCTAssertNil(exchange.toolResultBytes)
        XCTAssertNil(exchange.responseBytes)
        XCTAssertNil(exchange.usage)
        guard case .object(let members) = exchange.calculationRow else { return XCTFail("row must be an object") }
        XCTAssertEqual(Set(members.map(\.0)), ["provider", "requestBytes"])
    }

    func testOnlyProviderRequestPathsAreRecognized() {
        XCTAssertNil(LLMExchangeParser.provider(method: "GET", path: "/v1/messages"))
        XCTAssertNil(LLMExchangeParser.provider(method: "POST", path: "/v1/messages/count_tokens"))
        XCTAssertNil(LLMExchangeParser.provider(method: "POST", path: "/api/orders"))
        XCTAssertEqual(LLMExchangeParser.provider(method: "post", path: "/v1/chat/completions?x=1"), .openAIChatCompletions)
    }

    func testRangeScannerMeasuresValuesWithoutSurroundingWhitespace() throws {
        let value = #"{"a" : [1, "x\"]", {"b":null}] }"#
        let document = "{ \"k\" :  " + value + " , \"z\":true }"
        let root = try XCTUnwrap(JSONRangeScanner.scan(Array(document.utf8)))
        XCTAssertEqual(root.member("k")?.byteCount, value.utf8.count)
        XCTAssertEqual(root.member("k")?.member("a")?.elements.count, 3)
        XCTAssertNil(JSONRangeScanner.scan(Array("{\"a\":1} trailing".utf8)))
        XCTAssertNil(JSONRangeScanner.scan(Array("{\"a\":\"unterminated}".utf8)))
    }
}

extension MCPResponseDisclosureIntegrationTests {
    func testLLMExchangesCalculationNeedsBodyApprovalAndAggregatesMeasuredBytes() async throws {
        let stack = try await makeStack()
        let make = LLMExchangeParserTests.record
        let anthropicA = make("/v1/messages", LLMExchangeParserTests.anthropicRequest,
                              LLMExchangeParserTests.anthropicResponse, false, nil, 1)
        let anthropicB = make("/v1/messages", LLMExchangeParserTests.anthropicRequest,
                              LLMExchangeParserTests.anthropicResponse, false, nil, 2)
        let chat = make("/v1/chat/completions", LLMExchangeParserTests.chatRequest,
                        LLMExchangeParserTests.chatStream, true, nil, 3)
        stack.sessionStore.load(sessions: [anthropicA, anthropicB, chat, stack.session])
        let window = ["startedAfter": "1970-01-01T00:00:00Z", "startedBefore": "1970-01-01T00:00:10Z"]
        func calculate(_ operation: [String: Any]) async throws -> ToolResponse {
            try await callSessionSummary(stack: stack, toolName: "capture_calculate", toolArguments: [
                "filter": window, "dataset": "llmExchanges", "selectionPointer": "", "operation": operation])
        }

        // Body-derived rows go through the body-read approval path; a profile without body reads is refused.
        let restricted = try await makeStack(profile: .metadataOnly)
        restricted.sessionStore.load(sessions: [anthropicA, chat])
        let refused = try await callSessionSummary(stack: restricted, toolName: "capture_calculate", toolArguments: [
            "filter": window, "dataset": "llmExchanges", "selectionPointer": "", "operation": ["kind": "rowCount"]])
        XCTAssertNil(refused.result?["structuredContent"], "A metadata-only client cannot read LLM bodies")
        XCTAssertNotNil(refused.errorData)

        _ = try stack.grantStore.addGrant(clientID: stack.enrollment.client.id, capability: .bodyRead, mode: .untilSessionEnd)
        let rows = try summaryPayload(from: await calculate(["kind": "rowCount"]))
        XCTAssertEqual(rows["rows"] as? Int, 3, "Only provider requests are rows")
        XCTAssertEqual(rows["dataset"] as? String, "llmExchanges")
        XCTAssertNotNil(rows["measurement"])

        let byModel = try summaryPayload(from: await calculate(["kind": "groupCount", "fieldPointer": "/model"]))
        let groups = try XCTUnwrap((byModel["result"] as? [String: Any])?["groups"] as? [[String: Any]])
        var counts: [String: Int] = [:]
        for group in groups {
            counts[(group["key"] as? [String: String])?["value"] ?? "?"] = group["count"] as? Int
        }
        XCTAssertEqual(counts, ["synthetic-model-a": 2, "synthetic-model-b": 1])

        let tools = try summaryPayload(from: await calculate(["kind": "numericSummary", "fieldPointer": "/toolDefinitionBytes"]))
        let expected = 2 * LLMExchangeParserTests.anthropicTools.utf8.count + LLMExchangeParserTests.chatTools.utf8.count
        XCTAssertEqual((tools["result"] as? [String: Any])?["sum"] as? String, String(expected))

        let output = try summaryPayload(from: await calculate([
            "kind": "numericSummary", "fieldPointer": "/reportedOutputTokens",
            "where": ["fieldPointer": "/provider", "op": "eq", "value": "anthropicMessages"]]))
        XCTAssertEqual((output["result"] as? [String: Any])?["sum"] as? String, "60")

        let explicit = try await callSessionSummary(stack: stack, toolName: "capture_calculate", toolArguments: [
            "sessionIDs": [chat.id.uuidString], "dataset": "llmExchanges", "selectionPointer": "",
            "operation": ["kind": "rowCount"]])
        XCTAssertNotNil(explicit.errorData, "llmExchanges takes a window or a result handle")
        // A session-metadata field is not an llmExchanges field; the calculation is refused as unavailable.
        let unknownField = try await calculate(["kind": "numericSummary", "fieldPointer": "/statusCode"])
        let refusedAnswer = unknownField.result?["structuredContent"] as? [String: Any]
        XCTAssertTrue(unknownField.errorData != nil || refusedAnswer?["result"] is NSNull,
                      "unexpected answer: \(String(describing: refusedAnswer))")
    }
}
