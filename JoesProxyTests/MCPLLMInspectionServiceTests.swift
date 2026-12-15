//
//  MCPLLMInspectionServiceTests.swift
//  JoesProxyTests
//
//  Unit tests for MCP LLM streaming inspection and fault sandbox service.
//

import XCTest
@testable import JoesProxy

@MainActor
final class MCPLLMInspectionServiceTests: XCTestCase {

    func testMCPLLMStreamInspectionAndFaultProposal() throws {
        let store = InMemorySessionStore()
        let snapshot = MCPSessionSnapshotService(sessionStore: store)
        let service = MCPLLMInspectionService(sessionStore: store, snapshotService: snapshot)

        // Populate session
        let sseBody = """
        data: {"model": "gpt-4o-mini", "choices": [{"delta": {"role": "assistant", "content": "AI Output Stream"}}]}
        data: {"choices": [{"delta": {}, "finish_reason": "stop"}]}
        data: [DONE]
        """
        let req = CapturedRequest(
            method: "POST",
            scheme: .https,
            host: "api.openai.com",
            port: 443,
            path: "/v1/chat/completions",
            headers: [HTTPHeaderField(name: "Content-Type", value: "application/json")],
            bodyData: nil,
            bodySize: nil
        )
        let resp = CapturedResponse(
            statusCode: 200,
            headers: [HTTPHeaderField(name: "Content-Type", value: "text/event-stream")],
            bodyData: sseBody.data(using: .utf8),
            bodySize: sseBody.data(using: .utf8)?.count
        )
        let session = SessionRecord(
            request: req,
            response: resp,
            state: .completed,
            timing: SessionTiming(startedAt: Date())
        )
        store.append(session)

        // 1. Inspect Stream via MCP
        let reports = try service.llmStreamInspection(policyRevision: .initial)
        XCTAssertEqual(reports.count, 1)
        XCTAssertEqual(reports.first?.modelName, "gpt-4o-mini")
        // Summary is the default: no streamed content.
        XCTAssertEqual(reports.first?.projection, "summary")
        XCTAssertNil(reports.first?.assembledText)
        XCTAssertNil(reports.first?.tokens)
        XCTAssertEqual(reports.first?.deltaCount, 1)
        XCTAssertTrue(reports.first?.timingMethod.contains("assumed") == true)
        let full = try service.llmStreamInspection(projection: .full, policyRevision: .initial)
        XCTAssertEqual(full.first?.assembledText, "AI Output Stream")
        XCTAssertEqual(full.first?.tokens?.count, 1)

        // 2. Propose Fault via MCP
        let proposal = try service.proposeLLMStreamFault(
            name: "Test Stream Stall",
            urlPattern: "*/v1/chat/completions*",
            faultKind: "tokenStall",
            delayMs: 750,
            targetTokenIndex: 3,
            policyRevision: .initial
        )

        XCTAssertTrue(proposal.isEnabled)
        XCTAssertTrue(proposal.faultKindDescription.contains("750ms"))
    }

    func testToolCallsKeepStreamOrder() throws {
        // call_2 streams before call_10; sorting by ID text would put call_10 first.
        let body = """
        data: {"model":"synthetic-model-b","choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_2","function":{"name":"first","arguments":"{}"}}]}}]}
        data: {"choices":[{"delta":{"tool_calls":[{"index":1,"id":"call_10","function":{"name":"second","arguments":"{}"}}]}}]}
        data: {"choices":[{"delta":{},"finish_reason":"tool_calls"}]}
        data: [DONE]
        """
        let session = SessionRecord(
            request: CapturedRequest(method: "POST", scheme: .https, host: "llm.example.test", port: 443,
                                     path: "/v1/chat/completions", headers: [], bodyData: nil, bodySize: nil),
            response: CapturedResponse(statusCode: 200, headers: [HTTPHeaderField(name: "Content-Type", value: "text/event-stream")],
                                       bodyData: Data(body.utf8), bodySize: body.utf8.count),
            state: .completed, timing: SessionTiming(startedAt: Date()))
        for _ in 0..<5 {
            let reports = MCPLLMInspectionService.reports(for: [session], configuredCanaries: [], projection: .summary,
                disclosure: MCPMediaDisclosureContextDTO(captureEpoch: .initial, policyRevision: .initial, generatedAt: Date(),
                                                         removedFields: [], partialResultReason: nil, truncated: false))
            XCTAssertEqual(reports.first?.toolCalls.map(\.name), ["first", "second"])
        }
    }
}
