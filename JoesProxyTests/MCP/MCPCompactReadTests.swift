import Foundation
import XCTest
@testable import JoesProxy

/// Tranche 5: conditional reads (A9), table rows (A7) and result handles (A8).
extension MCPResponseDisclosureIntegrationTests {
    private func structured(_ response: ToolResponse) throws -> [String: Any] {
        try XCTUnwrap(response.result?["structuredContent"] as? [String: Any], "error=\(String(describing: response.errorData))")
    }

    // MARK: A9

    func testResultDigestReturnsUnchangedOnlyForTheSameAnswer() async throws {
        let stack = try await makeStack()
        let id = stack.session.id.uuidString
        let first = try structured(await callSessionSummary(stack: stack, toolArguments: ["sessionID": id]))
        let digest = try XCTUnwrap(first["resultDigest"] as? String)
        XCTAssertEqual(digest.count, 64)

        let repeated = try await callSessionSummary(stack: stack, toolArguments: ["sessionID": id, "ifResultDigest": digest])
        let unchanged = try structured(repeated)
        XCTAssertEqual(unchanged["unchanged"] as? Bool, true)
        XCTAssertEqual(unchanged["resultDigest"] as? String, digest)
        XCTAssertEqual(unchanged.count, 2, "An unchanged answer carries nothing else")

        // A different request with the same digest gets its own full answer.
        let second = benchmarkRecords()[0]
        stack.sessionStore.append(second)
        let other = try structured(await callSessionSummary(stack: stack, toolArguments:
            ["sessionID": second.id.uuidString, "ifResultDigest": digest]))
        XCTAssertNil(other["unchanged"])

        // Changing the session changes the answer.
        var changed = stack.session
        changed.response = CapturedResponse(statusCode: 418, headers: [], bodyData: nil, bodySize: 0)
        stack.sessionStore.update(changed)
        let after = try structured(await callSessionSummary(stack: stack, toolArguments: ["sessionID": id, "ifResultDigest": digest]))
        XCTAssertNil(after["unchanged"])
        XCTAssertNotEqual(after["resultDigest"] as? String, digest)

        // Another client's digest never matches.
        let otherStack = try await makeStack()
        otherStack.sessionStore.load(sessions: [changed])
        let foreign = try structured(await callSessionSummary(stack: otherStack, toolArguments:
            ["sessionID": id, "ifResultDigest": try XCTUnwrap(after["resultDigest"] as? String)]))
        XCTAssertNil(foreign["unchanged"], "Digests are bound to the client")

        for bad: Any in ["XYZ", String(repeating: "A", count: 64), 7] {
            let response = try await callSessionSummary(stack: stack, toolArguments: ["sessionID": id, "ifResultDigest": bad])
            XCTAssertNil(response.result, "Refused: \(bad)")
        }
    }

    func testResultDigestIsStableAcrossSupportedDispatchFixtures() async throws {
        let stack = try await makeStack()
        let supported: Set<String> = ["agent_toolset_status", "approvals_list", "client_cleanup_status", "session_summary"]
        let pending: Set<String> = ["capture_status", "runtime_status", "setup_readiness", "operation_status",
                                    "approval_status", "media_summary", "media_readiness"]
        XCTAssertEqual(supported.union(pending), MCPResultDigest.tools, "New conditional tools need an explicit coverage decision")
        XCTAssertTrue(supported.isDisjoint(with: pending))
        for tool in supported.sorted() {
            let arguments: [String: Any] = tool == "session_summary" ? ["sessionID": stack.session.id.uuidString] : [:]
            let first = try await callSessionSummary(stack: stack, toolName: tool, toolArguments: arguments)
            let firstDigest = try XCTUnwrap(try structured(first)["resultDigest"] as? String, tool)
            var repeatArguments = arguments
            repeatArguments["ifResultDigest"] = firstDigest
            let second = try structured(await callSessionSummary(stack: stack, toolName: tool, toolArguments: repeatArguments))
            XCTAssertEqual(second["unchanged"] as? Bool, true, "\(tool) changed between identical calls")
            XCTAssertEqual(second.count, 2, tool)
        }
    }

    func testConditionalDigestScopeAndErrorPassThroughForDeclaredTools() throws {
        // Pure contract coverage, distinct from successful production dispatch fixtures above.
        let build: ([String: Any]) -> [String: Any] = { ["result": ["structuredContent": $0]] }
        for tool in MCPResultDigest.tools.sorted() {
            let payload: [String: Any] = ["value": 1, "coverage": "complete"]
            let digest = try XCTUnwrap(MCPResultDigest.digest(tool: tool, arguments: ["limit": 1],
                payload: payload, clientID: "owner", policyRevision: "p1"))
            let repeated = MCPResultDigest.apply(to: build(payload), requested: digest, tool: tool,
                arguments: ["limit": 1], clientID: "owner", policyRevision: "p1", build: build)
            let unchanged = try XCTUnwrap((repeated["result"] as? [String: Any])?["structuredContent"] as? [String: Any])
            XCTAssertEqual(unchanged["unchanged"] as? Bool, true, tool)
            XCTAssertEqual(unchanged.count, 2, tool)
            for variant in [
                MCPResultDigest.digest(tool: tool, arguments: ["limit": 2], payload: payload, clientID: "owner", policyRevision: "p1"),
                MCPResultDigest.digest(tool: tool, arguments: ["limit": 1], payload: payload, clientID: "other", policyRevision: "p1"),
                MCPResultDigest.digest(tool: tool, arguments: ["limit": 1], payload: payload, clientID: "owner", policyRevision: "p2"),
                MCPResultDigest.digest(tool: tool, arguments: ["limit": 1], payload: ["value": 1, "coverage": "incomplete"], clientID: "owner", policyRevision: "p1")
            ] {
                XCTAssertNotEqual(try XCTUnwrap(variant), digest, tool)
            }
            let failure: [String: Any] = ["result": ["isError": true, "structuredContent": payload]]
            let refused = MCPResultDigest.apply(to: failure, requested: digest, tool: tool,
                arguments: ["limit": 1], clientID: "owner", policyRevision: "p1", build: build)
            XCTAssertEqual(try JSONSerialization.data(withJSONObject: refused, options: [.sortedKeys]),
                           try JSONSerialization.data(withJSONObject: failure, options: [.sortedKeys]), tool)
        }
    }

    // MARK: A7

    private func stableDigest(_ stack: TestStack, tool: String, arguments: [String: Any] = [:]) async throws -> String {
        let first = try structured(await callSessionSummary(stack: stack, toolName: tool, toolArguments: arguments))
        let digest = try XCTUnwrap(first["resultDigest"] as? String, tool)
        var repeated = arguments
        repeated["ifResultDigest"] = digest
        let result = try structured(await callSessionSummary(stack: stack, toolName: tool, toolArguments: repeated))
        XCTAssertEqual(result["unchanged"] as? Bool, true, tool)
        XCTAssertEqual(result["resultDigest"] as? String, digest, tool)
        XCTAssertEqual(result.count, 2, tool)
        return digest
    }

    private func changedDigest(_ stack: TestStack, tool: String, digest: String, arguments: [String: Any] = [:]) async throws {
        var args = arguments
        args["ifResultDigest"] = digest
        let response = try structured(await callSessionSummary(stack: stack, toolName: tool, toolArguments: args))
        XCTAssertNil(response["unchanged"], tool)
        XCTAssertNotEqual(try XCTUnwrap(response["resultDigest"] as? String), digest, tool)
    }

    func testCaptureStatusConditionalReadTracksPressure() async throws {
        let stack = try await makeStack()
        let admission = CaptureAdmissionBudget()
        stack.protocolService.setCaptureStatusProvider {
            MCPCaptureStatusDTO(proxyState: "running", admission: admission.snapshot,
                perResponseByteLimit: 1_048_576, retainedBodyByteLimit: 250 * 1_048_576)
        }
        let digest = try await stableDigest(stack, tool: "capture_status")
        let reservation = try XCTUnwrap(admission.reserve(bytes: 128 * 1_024 * 1_024))
        defer { admission.release(reservation) }
        XCTAssertNil(admission.reserve(bytes: 1))
        try await changedDigest(stack, tool: "capture_status", digest: digest)
        let invalid = try await callSessionSummary(stack: stack, toolName: "capture_status",
            toolArguments: ["ifResultDigest": digest, "unexpected": true])
        XCTAssertNil(invalid.result)
        XCTAssertNotNil(invalid.errorData)
    }

    func testRuntimeAndSetupConditionalReadsTrackState() async throws {
        let stack = try await makeStack()
        var proxyState = "stopped"
        stack.protocolService.setManagedRuntimeStatusProvider {
            MCPManagedRuntimeHostStatusDTO(appState: "running", cliAutomationStartEnabled: true,
                proxyState: proxyState, proxyPort: nil)
        }
        let runtimeDigest = try await stableDigest(stack, tool: "runtime_status")
        proxyState = "running"
        try await changedDigest(stack, tool: "runtime_status", digest: runtimeDigest)
        var readiness = "action_required"
        stack.protocolService.setSetupReadinessProvider { target, _ in
            MCPSetupReadinessDTO(schemaVersion: 1, target: target, state: readiness, checks: [],
                recommendedNextActions: [], remoteTrustNotObservable: true)
        }
        let args: [String: Any] = ["target": "iOS/iPadOS"]
        let setupDigest = try await stableDigest(stack, tool: "setup_readiness", arguments: args)
        readiness = "ready"
        try await changedDigest(stack, tool: "setup_readiness", digest: setupDigest, arguments: args)
        let invalid = try await callSessionSummary(stack: stack, toolName: "setup_readiness",
            toolArguments: ["target": "phone", "ifResultDigest": setupDigest])
        XCTAssertNil(invalid.result)
        XCTAssertNotNil(invalid.errorData)
    }

    func testMediaConditionalReadsTrackMissingBodies() async throws {
        let stack = try await makeStack()
        var media = stack.session
        let body = Data("#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6,\nsegment.ts\n#EXT-X-ENDLIST\n".utf8)
        media.response = CapturedResponse(statusCode: 200,
            headers: [HTTPHeaderField(name: "Content-Type", value: "application/vnd.apple.mpegurl")],
            bodyData: body, bodySize: body.count)
        stack.sessionStore.update(media)
        let args: [String: Any] = ["sessionID": media.id.uuidString]
        let summary = try await stableDigest(stack, tool: "media_summary", arguments: args)
        let readiness = try await stableDigest(stack, tool: "media_readiness", arguments: args)
        media.response = CapturedResponse(statusCode: 200,
            headers: [HTTPHeaderField(name: "Content-Type", value: "application/vnd.apple.mpegurl")],
            bodyData: nil, bodySize: body.count)
        stack.sessionStore.update(media)
        try await changedDigest(stack, tool: "media_summary", digest: summary, arguments: args)
        try await changedDigest(stack, tool: "media_readiness", digest: readiness, arguments: args)
        stack.sessionStore.clear()
        for (tool, digest) in [("media_summary", summary), ("media_readiness", readiness)] {
            let missing = try await callSessionSummary(stack: stack, toolName: tool,
                toolArguments: ["sessionID": media.id.uuidString, "ifResultDigest": digest])
            XCTAssertNil(missing.result)
            XCTAssertNotNil(missing.errorData)
        }
    }

    func testApprovalConditionalReadTracksResolutionAndRejectsForeignClient() async throws {
        let stack = try await makeStack()
        _ = try await callSessionSummary(stack: stack, includeBody: true)
        let requestID = try XCTUnwrap(stack.approvalStore.pendingRequests.first?.requestID)
        let args: [String: Any] = ["requestID": requestID]
        let digest = try await stableDigest(stack, tool: "approval_status", arguments: args)
        let other = try stack.clientRegistry.enroll(displayName: "Other reader")
        let session = try await initializeSession(protocolService: stack.protocolService, bearer: other.plaintextCredential)
        let foreign = try await callRPC(stack: stack, method: "tools/call",
            params: ["name": "approval_status", "arguments": ["requestID": requestID, "ifResultDigest": digest]],
            session: session, bearer: other.plaintextCredential)
        XCTAssertNil(foreign.result)
        XCTAssertNotNil(foreign.errorData)
        try stack.approvalStore.deny(requestID: requestID)
        try await changedDigest(stack, tool: "approval_status", digest: digest, arguments: args)
    }

    func testResultHandlesRejectRevocationPolicyTighteningAndSessionEviction() async throws {
        for change in ["revoke", "policy", "retention"] {
          for tool in ["sessions_search", "capture_calculate", "llm_conversation_audit"] {
            let stack = try await makeStack()
            _ = try stack.grantStore.addGrant(clientID: stack.enrollment.client.id, capability: .bodyRead, mode: .untilSessionEnd)
            stack.sessionStore.load(sessions: Array(benchmarkRecords().prefix(20)))
            let retained = try summaryPayload(from: await callSessionSummary(stack: stack, toolName: "sessions_search",
                toolArguments: ["retainResult": true, "limit": 1]))
            let handle = try XCTUnwrap((retained["resultHandle"] as? [String: Any])?["id"] as? String)
            switch change {
            case "revoke": try stack.clientRegistry.revoke(clientID: stack.enrollment.client.id)
            case "policy": _ = stack.policyStore.bumpRevisionForTightening()
            default: stack.sessionStore.retentionPolicy = .keepLastSessions(1)
            }
            var arguments: [String: Any] = ["resultHandle": handle]
            if tool == "capture_calculate" {
                arguments.merge(["dataset": "sessionMetadata", "selectionPointer": "", "operation": ["kind": "rowCount"]]) { _, new in new }
            }
            if change == "revoke" {
                // Revocation fails at HTTP authentication before JSON-RPC dispatch.
                let (_, response) = try await sendRPC(stack: stack, method: "tools/call",
                    params: ["name": tool, "arguments": arguments])
                XCTAssertEqual(response.status, 401, tool)
                XCTAssertEqual(response.body, Data("Unauthorized".utf8), tool)
                continue
            }
            let rejected = try await callSessionSummary(stack: stack, toolName: tool, toolArguments: arguments)
            XCTAssertNil(rejected.result, "\(change):\(tool)")
            XCTAssertNotNil(rejected.errorData, "\(change):\(tool)")
            if change == "retention" {
                XCTAssertEqual(rejected.errorData?["mcpCode"] as? String, MCPErrorCode.staleCursor.rawValue, tool)
            }
          }
        }
    }

    func testTableRowsCarryTheSameSessionsAndFields() async throws {
        let stack = try await makeStack()
        stack.sessionStore.load(sessions: Array(benchmarkRecords().prefix(30)))
        let base: [String: Any] = ["projection": "summary", "limit": 30]
        let objects = try summaryPayload(from: await callSessionSummary(stack: stack, toolName: "sessions_search", toolArguments: base))
        var tableArguments = base
        tableArguments["rowFormat"] = "table"
        let table = try summaryPayload(from: await callSessionSummary(stack: stack, toolName: "sessions_search", toolArguments: tableArguments))
        let items = try XCTUnwrap(objects["items"] as? [[String: Any]])
        let columns = try XCTUnwrap(table["columns"] as? [String])
        let rows = try XCTUnwrap(table["rows"] as? [[Any]])
        XCTAssertNil(table["items"])
        XCTAssertEqual(table["rowFormat"] as? String, "table")
        XCTAssertEqual(columns.first, "id")
        XCTAssertEqual(rows.count, items.count)
        for (item, row) in zip(items, rows) {
            for (index, column) in columns.enumerated() {
                let cell = row[index]
                if let value = item[column] {
                    XCTAssertEqual(String(describing: value), String(describing: cell), column)
                } else {
                    XCTAssertTrue(cell is NSNull, "\(column) must be null when absent")
                }
            }
            XCTAssertEqual(Set(item.keys).subtracting(columns), [], "Every disclosed field has a column")
        }
        let bad = try await callSessionSummary(stack: stack, toolName: "sessions_search", toolArguments: ["rowFormat": "csv"])
        XCTAssertNil(bad.result)
    }

    func testCursorFromObjectRowsCannotContinueAsTable() async throws {
        let stack = try await makeStack()
        stack.sessionStore.load(sessions: Array(benchmarkRecords().prefix(30)))
        let first = try summaryPayload(from: await callSessionSummary(stack: stack, toolName: "sessions_search",
                                                                     toolArguments: ["limit": 10]))
        let cursor = try XCTUnwrap(first["nextCursor"] as? String)
        let switched = try await callSessionSummary(stack: stack, toolName: "sessions_search",
                                                    toolArguments: ["limit": 10, "cursor": cursor, "rowFormat": "table"])
        XCTAssertNil(switched.result, "A cursor is bound to its row format")
    }

    // MARK: A8

    func testResultHandleFreezesMembershipForRecountAndRefine() async throws {
        let stack = try await makeStack()
        let records = benchmarkRecords()
        stack.sessionStore.load(sessions: Array(records.prefix(100)))
        let retained = try summaryPayload(from: await callSessionSummary(stack: stack, toolName: "sessions_search",
            toolArguments: ["path": "/api/v1/items/", "retainResult": true, "limit": 1]))
        let handleInfo = try XCTUnwrap(retained["resultHandle"] as? [String: Any])
        let handle = try XCTUnwrap(handleInfo["id"] as? String)
        let expected = records.prefix(100).filter { $0.request.path.hasPrefix("/api/v1/items/") }
        XCTAssertEqual(handleInfo["matchCount"] as? Int, expected.count)

        // Later traffic on the same endpoint is not part of the frozen result.
        for record in records.dropFirst(100).prefix(40) { stack.sessionStore.append(record) }
        let count = try summaryPayload(from: await callSessionSummary(stack: stack, toolName: "capture_calculate", toolArguments: [
            "resultHandle": handle, "dataset": "sessionMetadata", "selectionPointer": "", "operation": ["kind": "rowCount"]]))
        XCTAssertEqual((count["result"] as? [String: Any])?["count"] as? Int, expected.count)
        XCTAssertEqual(count["resultHandle"] as? String, handle)

        // Refine: other filters narrow the frozen set.
        let refined = try summaryPayload(from: await callSessionSummary(stack: stack, toolName: "sessions_search",
            toolArguments: ["resultHandle": handle, "minDurationMs": 300, "limit": 100]))
        let refinedItems = try XCTUnwrap(refined["items"] as? [[String: Any]])
        let refinedIDs = Set(try refinedItems.map { try XCTUnwrap($0["id"] as? String) })
        let oracle = Set(expected.filter { ($0.timing.duration ?? 0) * 1000 >= 300 }.map(\.id.uuidString))
        XCTAssertEqual(Set(refinedIDs.map { $0.uppercased() }), Set(oracle.map { $0.uppercased() }))

        // Another client cannot use the handle, and clearing the capture retires it.
        let other = try await makeStack()
        let foreign = try await callSessionSummary(stack: other, toolName: "sessions_search", toolArguments: ["resultHandle": handle])
        XCTAssertNil(foreign.result)
        stack.sessionStore.clear()
        let cleared = try await callSessionSummary(stack: stack, toolName: "capture_calculate", toolArguments: [
            "resultHandle": handle, "dataset": "sessionMetadata", "selectionPointer": "", "operation": ["kind": "rowCount"]])
        XCTAssertNil(cleared.result, "A handle does not outlive its capture")
        XCTAssertNotNil(cleared.errorData)
    }

    func testRetainResultIsHonoredWhenTheStateTokenMatches() async throws {
        let stack = try await makeStack()
        stack.sessionStore.load(sessions: Array(benchmarkRecords().prefix(20)))
        let first = try summaryPayload(from: await callSessionSummary(stack: stack, toolName: "sessions_search",
                                                                     toolArguments: ["limit": 5]))
        let token = try XCTUnwrap(first["stateToken"] as? String)
        let repeated = try summaryPayload(from: await callSessionSummary(stack: stack, toolName: "sessions_search",
            toolArguments: ["limit": 5, "ifStateToken": token, "retainResult": true]))
        let handle = try XCTUnwrap(repeated["resultHandle"] as? [String: Any], "An unchanged capture still returns the requested handle")
        XCTAssertEqual(handle["matchCount"] as? Int, 20)
    }

    func testResultHandleRejectsReplacementEvenWhenSessionIDsAreReused() async throws {
        let stack = try await makeStack()
        let records = Array(benchmarkRecords().prefix(20))
        stack.sessionStore.load(sessions: records)
        let retained = try summaryPayload(from: await callSessionSummary(stack: stack, toolName: "sessions_search",
            toolArguments: ["retainResult": true, "limit": 1]))
        let handle = try XCTUnwrap((retained["resultHandle"] as? [String: Any])?["id"] as? String)
        stack.sessionStore.load(sessions: records)
        let result = try await callSessionSummary(stack: stack, toolName: "sessions_search",
            toolArguments: ["resultHandle": handle])
        XCTAssertNil(result.result, "Replacing a recording invalidates handles even with identical IDs")
        XCTAssertNotNil(result.errorData)
    }

    func testEmptyResultHandleDoesNotReportAnEpochWindow() async throws {
        let stack = try await makeStack()
        stack.sessionStore.load(sessions: Array(benchmarkRecords().prefix(20)))
        let retained = try summaryPayload(from: await callSessionSummary(stack: stack, toolName: "sessions_search",
            toolArguments: ["path": "/no-such-endpoint/", "retainResult": true, "limit": 1]))
        let handle = try XCTUnwrap((retained["resultHandle"] as? [String: Any])?["id"] as? String)
        let buckets = try summaryPayload(from: await callSessionSummary(stack: stack, toolName: "capture_calculate", toolArguments: [
            "resultHandle": handle, "dataset": "sessionMetadata", "selectionPointer": "",
            "operation": ["kind": "groupCount", "fieldPointer": "/startedAtBucket", "bucketSeconds": 60]]))
        let series = try XCTUnwrap((buckets["result"] as? [String: Any])?["timeBuckets"] as? [String: Any])
        XCTAssertFalse((series["firstBucketStart"] as? String ?? "").hasPrefix("1970"), "No 1970 window for an empty handle")
        XCTAssertEqual(series["counts"] as? [Int], [0])
        XCTAssertNil(buckets["historyChangedSinceWindowStart"])
    }

    func testResultHandleStoreBoundsAndExpiry() throws {
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let store = MCPResultHandleStore(now: { clock })
        let registry = MCPClientRegistry(persistenceURL: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString), credentialStore: MCPInMemoryCredentialStore())
        try registry.load()
        let client = try registry.enroll(displayName: "Handle bounds").client
        let revision = MCPPolicyRevision(rawValue: "r1")
        var handles: [String] = []
        for _ in 0..<(MCPResultHandleStore.maximumPerClient + 1) {
            handles.append(try store.retain([UUID()], client: client, policyRevision: revision, captureEpoch: .initial).handle)
        }
        XCTAssertEqual(store.count, MCPResultHandleStore.maximumPerClient)
        XCTAssertThrowsError(try store.resolve(handles[0], client: client, policyRevision: revision, captureEpoch: .initial))
        XCTAssertNoThrow(try store.resolve(handles[1], client: client, policyRevision: revision, captureEpoch: .initial))
        XCTAssertThrowsError(try store.resolve(handles[1], client: client, policyRevision: MCPPolicyRevision(rawValue: "r2"),
                                               captureEpoch: .initial))
        clock = clock.addingTimeInterval(MCPResultHandleStore.lifetime + 1)
        XCTAssertThrowsError(try store.resolve(handles[2], client: client, policyRevision: revision, captureEpoch: .initial))
        XCTAssertThrowsError(try store.retain(Set((0...MCPResultHandleStore.maximumSessions).map { _ in UUID() }),
                                              client: client, policyRevision: revision, captureEpoch: .initial))
    }

    func testResultHandleSameStoreOwnershipAndInvalidationBoundaries() throws {
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        let store = MCPResultHandleStore(now: { clock })
        let registry = MCPClientRegistry(persistenceURL: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString), credentialStore: MCPInMemoryCredentialStore())
        try registry.load()
        let owner = try registry.enroll(displayName: "Owner").client
        let other = try registry.enroll(displayName: "Other").client
        let ids: Set<UUID> = [UUID(), UUID()]
        func retain() throws -> String {
            try store.retain(ids, client: owner, policyRevision: .initial, captureEpoch: .initial).handle
        }
        let handle = try retain()
        XCTAssertThrowsError(try store.resolve(handle, client: other, policyRevision: .initial, captureEpoch: .initial)) {
            XCTAssertEqual($0 as? MCPResultHandleStore.Failure, .unknown)
        }
        XCTAssertEqual(try store.resolve(handle, client: owner, policyRevision: .initial, captureEpoch: .initial), ids,
                       "A foreign lookup must not destroy the owner's handle")
        var rotated = owner
        rotated.credentialGeneration += 1
        XCTAssertThrowsError(try store.resolve(handle, client: rotated, policyRevision: .initial, captureEpoch: .initial)) {
            XCTAssertEqual($0 as? MCPResultHandleStore.Failure, .accessChanged)
        }
        XCTAssertThrowsError(try store.resolve(handle, client: owner, policyRevision: .initial, captureEpoch: .initial)) {
            XCTAssertEqual($0 as? MCPResultHandleStore.Failure, .unknown, "Invalidated handles cannot revive")
        }
        let policyHandle = try retain()
        XCTAssertThrowsError(try store.resolve(policyHandle, client: owner,
            policyRevision: MCPPolicyRevision(rawValue: "new-policy"), captureEpoch: .initial)) {
            XCTAssertEqual($0 as? MCPResultHandleStore.Failure, .accessChanged)
        }
        let replacementHandle = try retain()
        XCTAssertThrowsError(try store.resolve(replacementHandle, client: owner,
            policyRevision: .initial, captureEpoch: MCPCaptureEpoch(rawValue: "replacement"))) {
            XCTAssertEqual($0 as? MCPResultHandleStore.Failure, .captureChanged)
        }
        let expiring = try retain()
        clock = clock.addingTimeInterval(MCPResultHandleStore.lifetime)
        XCTAssertThrowsError(try store.resolve(expiring, client: owner, policyRevision: .initial, captureEpoch: .initial)) {
            XCTAssertEqual($0 as? MCPResultHandleStore.Failure, .expired)
        }
        XCTAssertEqual(store.count, 0)
    }
}
