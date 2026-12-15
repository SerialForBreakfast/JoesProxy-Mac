import Foundation
import XCTest
@testable import JoesProxy

/// tool_find: deterministic keyword discovery over policy-available tools only.
extension MCPResponseDisclosureIntegrationTests {
    private func findTools(_ stack: TestStack, _ arguments: [String: Any]) async throws -> [String: Any] {
        try summaryPayload(from: await callSessionSummary(stack: stack, toolName: "tool_find", toolArguments: arguments))
    }

    private func names(_ payload: [String: Any]) -> [String] {
        (payload["items"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
    }

    func testToolFindRanksNameMatchesFirstAndIsDeterministic() async throws {
        let stack = try await makeStack()
        let toolset = try await findTools(stack, ["query": "toolset"])
        XCTAssertEqual(Array(names(toolset).prefix(2)), ["agent_toolset_select", "agent_toolset_status"],
                       "Name matches first, ties by name")
        let histogram = try await findTools(stack, ["query": "status histogram"])
        XCTAssertEqual(names(histogram).first, "capture_calculate", "Every keyword must match; ties order by name")
        let again = try await findTools(stack, ["query": "status histogram"])
        XCTAssertEqual(names(again), names(histogram))

        let limited = try await findTools(stack, ["query": "session", "limit": 1])
        XCTAssertEqual(names(limited).count, 1)
        XCTAssertEqual(limited["truncated"] as? Bool, true)
        XCTAssertGreaterThan(limited["matchCount"] as? Int ?? 0, 1)

        let none = try await findTools(stack, ["query": "zzqx-no-such-tool"])
        XCTAssertEqual(names(none), [])
        XCTAssertNotNil(none["recommendedAction"])
    }

    func testToolFindReturnsOnlyPermittedToolsWithoutSchemas() async throws {
        for profile in [MCPDisclosureProfileID.shareable, .metadataOnly] {
            let stack = try await makeStack(profile: profile)
            _ = try await callSessionSummary(stack: stack, toolName: "agent_toolset_select", toolArguments: ["toolset": "all"])
            let listed = try await callRPC(stack: stack, method: "tools/list", params: [:])
            let permitted = Set((listed.result?["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String })
            _ = try await callSessionSummary(stack: stack, toolName: "agent_toolset_select", toolArguments: ["toolset": "core"])
            for query in ["session", "https", "media", "bundle", "rule"] {
                let payload = try await findTools(stack, ["query": query, "limit": 10])
                for item in payload["items"] as? [[String: Any]] ?? [] {
                    let name = try XCTUnwrap(item["name"] as? String)
                    XCTAssertTrue(permitted.contains(name), "\(profile) \(query): \(name) is not policy-available")
                    XCTAssertNil(item["inputSchema"], "Schemas stay in tools/list")
                    XCTAssertEqual(item["inCurrentToolset"] as? Bool, MCPToolset.core.includes(toolName: name))
                }
            }
        }
    }

    func testToolFindFiltersByToolsetAndRejectsBadArguments() async throws {
        let stack = try await makeStack()
        let media = try await findTools(stack, ["query": "media", "toolset": "media", "limit": 10])
        XCTAssertFalse(names(media).isEmpty)
        for item in media["items"] as? [[String: Any]] ?? [] {
            XCTAssertTrue((item["toolsets"] as? [String] ?? []).contains("media"))
        }
        for arguments: [String: Any] in [["query": ""], ["query": "   "], ["query": String(repeating: "a", count: 201)],
                                         ["query": "x", "limit": 0], ["query": "x", "limit": 11], ["query": "x", "toolset": "nope"],
                                         ["query": "x", "extra": true], [:]] {
            let response = try await callSessionSummary(stack: stack, toolName: "tool_find", toolArguments: arguments)
            XCTAssertNil(response.result, "Refused: \(arguments)")
        }
        let batch = try await callSessionSummary(stack: stack, toolName: "read_batch", toolArguments: [
            "requests": [["name": "tool_find", "arguments": ["query": "session"]]]])
        XCTAssertNil(batch.result, "tool_find is not a read_batch tool")
    }
}
