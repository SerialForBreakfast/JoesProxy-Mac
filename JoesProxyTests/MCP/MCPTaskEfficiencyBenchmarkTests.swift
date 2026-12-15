import Foundation
import XCTest
@testable import JoesProxy

/// Task benchmark: the calls and bytes an agent spends to answer a fixed set of questions about one
/// synthetic capture. "before" uses only tools available at capability revision 33 (paging
/// sessions_search and computing locally); "after" uses the current tools. Both arms must produce
/// the same answer, so a byte saving never comes from a wrong or partial result.
///
/// Deterministic: synthetic sessions, no model calls, no provider tokens. Each arm runs on a fresh
/// stack (its own client) so rate limits and caches cannot favour either arm.
extension MCPResponseDisclosureIntegrationTests {
    struct BenchArm {
        var calls = 0
        var requestBytes = 0
        var responseBytes = 0
        var total: Int { requestBytes + responseBytes }

        mutating func record(_ response: ToolResponse) {
            calls += 1
            requestBytes += response.requestBytes
            responseBytes += response.wireBytes
        }
    }

    /// 600 sessions over ten minutes (one a second) on four endpoints. Durations, sizes and
    /// statuses follow fixed formulas so every answer has an independent oracle.
    func benchmarkRecords() -> [SessionRecord] {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        // Numeric IDs normalize to :id, so the capture has exactly four endpoints.
        let paths = ["/api/v1/catalog/", "/api/v1/items/", "/api/v1/user/profile", "/media/segment/"]
        return (0..<600).map { i in
            let path = paths[i % 4].hasSuffix("/") ? paths[i % 4] + String(1000 + i) : paths[i % 4]
            let status = i % 37 == 0 ? 503 : (i % 23 == 0 ? 404 : 200)
            let durationMs = 20 + (i * 7919) % 480 + (i % 4) * 100
            let started = start.addingTimeInterval(Double(i))
            return SessionRecord(
                id: UUID(uuidString: String(format: "92000000-0000-4000-8000-%012d", i))!,
                request: CapturedRequest(method: "GET", scheme: .https, host: "api.example.test", port: 443,
                                         path: path, headers: [], bodyData: nil, bodySize: 0),
                response: CapturedResponse(statusCode: status, headers: [], bodyData: nil, bodySize: 200 + (i * 31) % 9000),
                state: .completed,
                timing: SessionTiming(startedAt: started, completedAt: started.addingTimeInterval(Double(durationMs) / 1000)))
        }
    }

    private var benchmarkWindow: [String: String] {
        ["startedAfter": "2027-01-15T08:00:00Z", "startedBefore": "2027-01-15T08:09:59Z"]
    }

    private func benchmarkStack() async throws -> TestStack {
        let stack = try await makeStack()
        _ = try stack.grantStore.addGrant(clientID: stack.enrollment.client.id, capability: .bodyRead, mode: .untilSessionEnd)
        stack.sessionStore.load(sessions: benchmarkRecords())
        return stack
    }

    /// Pages sessions_search to the end, as an agent without aggregate tools must.
    private func pageAll(_ stack: TestStack, _ arguments: [String: Any], arm: inout BenchArm) async throws -> [[String: Any]] {
        var search = arguments
        search["limit"] = MCPResourceBudget.maxPageSize
        var items: [[String: Any]] = []
        repeat {
            let response = try await callSessionSummary(stack: stack, toolName: "sessions_search", toolArguments: search)
            arm.record(response)
            let page = try summaryPayload(from: response)
            items += page["items"] as? [[String: Any]] ?? []
            search["cursor"] = page["nextCursor"] as? String
        } while search["cursor"] != nil && arm.calls < 50
        return items
    }

    private func nearestRank(_ p: Int, _ sorted: [Int]) -> Int { sorted[(p * sorted.count + 99) / 100 - 1] }

    private func report(_ task: String, before: BenchArm, after: BenchArm) -> String {
        for (name, arm) in [("before", before), ("after", after)] {
            print("EFFICIENCY_METRIC task-bench-v1 task=\(task) arm=\(name) calls=\(arm.calls) requestBytes=\(arm.requestBytes) responseBytes=\(arm.responseBytes) totalBytes=\(arm.total)")
        }
        XCTAssertLessThanOrEqual(after.calls, before.calls, "\(task): more calls than before")
        XCTAssertLessThanOrEqual(after.total, before.total, "\(task): more bytes than before")
        if let ceiling = Self.taskByteCeilings[task] {
            XCTAssertLessThanOrEqual(after.total, ceiling, "\(task): exceeded its recorded byte ceiling")
        }
        return "| \(task) | \(before.calls) | \(before.total) | \(after.calls) | \(after.total) |"
    }

    /// Recorded after-arm totals plus 2% (2026-11-24, capability revision 34; report:
    /// memlog/Research/Task-Benchmark-v1.md). Raise only with a measured reason.
    static let taskByteCeilings: [String: Int] = [
        "status-histogram": 1_942, "errors-per-minute": 1_861, "latency-percentiles": 2_020,
        "latency-by-endpoint": 3_746, "find-tool": 1_088,
        // Revision 35 (tranche 5): table rows, conditional reads, result handles.
        "list-window": 196_434, "poll-unchanged": 4_619, "recount-found-set": 3_402
    ]

    func testTaskBenchmarkCallsAndBytes() async throws {
        var rows: [String] = []
        let records = benchmarkRecords()

        // 1. Status histogram for the window. Control row: filtered capture_calculate already
        // answered this at revision 33, so "before" is that same call, not paging. The local
        // oracle pages separately and is not counted in either arm.
        do {
            var before = BenchArm(), after = BenchArm(), oracle = BenchArm()
            let stackO = try await benchmarkStack()
            let items = try await pageAll(stackO, benchmarkWindow.merging(["projection": "minimal"]) { $1 }, arm: &oracle)
            var local: [Int: Int] = [:]
            for item in items { local[item["statusCode"] as? Int ?? 0, default: 0] += 1 }
            let stackA = try await benchmarkStack()
            before.record(try await callSessionSummary(stack: stackA, toolName: "capture_calculate", toolArguments: [
                "filter": benchmarkWindow, "dataset": "sessionMetadata", "selectionPointer": "",
                "operation": ["kind": "groupCount", "fieldPointer": "/statusCode"]]))
            let stackB = try await benchmarkStack()
            let response = try await callSessionSummary(stack: stackB, toolName: "capture_calculate", toolArguments: [
                "filter": benchmarkWindow, "dataset": "sessionMetadata", "selectionPointer": "",
                "operation": ["kind": "groupCount", "fieldPointer": "/statusCode"]])
            after.record(response)
            let groups = (try summaryPayload(from: response)["result"] as? [String: Any])?["groups"] as? [[String: Any]] ?? []
            var remote: [Int: Int] = [:]
            for group in groups {
                let key = Int((group["key"] as? [String: Any])?["value"] as? String ?? "") ?? 0
                remote[key] = group["count"] as? Int
            }
            XCTAssertEqual(local, remote, "status-histogram answers differ")
            rows.append(report("status-histogram", before: before, after: after))
        }

        // 2. 5xx errors per minute.
        do {
            var before = BenchArm(), after = BenchArm()
            let stackA = try await benchmarkStack()
            let items = try await pageAll(stackA, benchmarkWindow.merging(["statusClass": "5xx", "projection": "summary"]) { $1 }, arm: &before)
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var local = Array(repeating: 0, count: 10)
            for item in items {
                let text = item["startedAt"] as? String ?? ""
                let date = formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
                let minute = Int((try XCTUnwrap(date).timeIntervalSince1970 - 1_800_000_000) / 60)
                local[minute] += 1
            }
            let stackB = try await benchmarkStack()
            let response = try await callSessionSummary(stack: stackB, toolName: "capture_calculate", toolArguments: [
                "filter": benchmarkWindow, "dataset": "sessionMetadata", "selectionPointer": "",
                "operation": ["kind": "groupCount", "fieldPointer": "/startedAtBucket", "bucketSeconds": 60,
                              "where": ["fieldPointer": "/statusCode", "op": "gte", "value": 500]]])
            after.record(response)
            let buckets = (try summaryPayload(from: response)["result"] as? [String: Any])?["timeBuckets"] as? [String: Any]
            XCTAssertEqual(buckets?["counts"] as? [Int], local, "errors-per-minute answers differ")
            rows.append(report("errors-per-minute", before: before, after: after))
        }

        // 3. Window latency p50/p95/p99.
        do {
            var before = BenchArm(), after = BenchArm()
            let stackA = try await benchmarkStack()
            let items = try await pageAll(stackA, benchmarkWindow.merging(["projection": "summary"]) { $1 }, arm: &before)
            let local = items.compactMap { ($0["durationSeconds"] as? Double).map { Int(($0 * 1000).rounded()) } }.sorted()
            let stackB = try await benchmarkStack()
            let response = try await callSessionSummary(stack: stackB, toolName: "capture_calculate", toolArguments: [
                "filter": benchmarkWindow, "dataset": "sessionMetadata", "selectionPointer": "",
                "operation": ["kind": "numericSummary", "fieldPointer": "/durationMs", "percentiles": [50, 95, 99]]])
            after.record(response)
            let percentiles = (try summaryPayload(from: response)["result"] as? [String: Any])?["percentiles"] as? [[String: Any]] ?? []
            let remote = percentiles.compactMap { ($0["value"] as? String).flatMap(Int.init) }
            XCTAssertEqual(local.count, records.count)
            XCTAssertEqual(remote, [50, 95, 99].map { nearestRank($0, local) }, "latency-percentiles answers differ")
            rows.append(report("latency-percentiles", before: before, after: after))
        }

        // 4. p95 latency per endpoint.
        do {
            var before = BenchArm(), after = BenchArm()
            let stackA = try await benchmarkStack()
            let items = try await pageAll(stackA, benchmarkWindow.merging(["projection": "summary"]) { $1 }, arm: &before)
            var byEndpoint: [String: [Double]] = [:]
            for item in items {
                let path = MCPSessionSnapshotService.normalizeEndpointPath(item["sanitizedPath"] as? String ?? "")
                byEndpoint[path, default: []].append(item["durationSeconds"] as? Double ?? -1)
            }
            let local = byEndpoint.mapValues { values -> Double in
                let sorted = values.sorted()
                return sorted[(95 * sorted.count + 99) / 100 - 1]
            }
            let stackB = try await benchmarkStack()
            var grouped: [String: Any] = benchmarkWindow
            grouped["deduplicateBy"] = "endpoint"
            grouped["limit"] = 1
            grouped["projection"] = "minimal"
            let response = try await callSessionSummary(stack: stackB, toolName: "sessions_search", toolArguments: grouped)
            after.record(response)
            let groups = try summaryPayload(from: response)["endpointGroups"] as? [[String: Any]] ?? []
            var remote: [String: Double] = [:]
            for group in groups { remote[group["normalizedPath"] as? String ?? ""] = group["durationP95Seconds"] as? Double }
            XCTAssertEqual(Set(remote.keys), Set(local.keys), "latency-by-endpoint endpoints differ")
            for (path, value) in local { XCTAssertEqual(remote[path] ?? -1, value, accuracy: 0.001, "latency-by-endpoint \(path)") }
            rows.append(report("latency-by-endpoint", before: before, after: after))
        }

        // 5. Find a tool outside the core toolset (a capture marker tool).
        do {
            var before = BenchArm(), after = BenchArm()
            let stackA = try await benchmarkStack()
            _ = try await callSessionSummary(stack: stackA, toolName: "agent_toolset_select", toolArguments: ["toolset": "all"])
            let listed = try await callRPC(stack: stackA, method: "tools/list", params: [:])
            before.record(listed)
            let catalog = (listed.result?["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            let stackB = try await benchmarkStack()
            let found = try await callSessionSummary(stack: stackB, toolName: "tool_find", toolArguments: ["query": "marker", "limit": 3])
            after.record(found)
            let names = (try summaryPayload(from: found)["items"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            XCTAssertFalse(names.isEmpty, "tool_find found nothing")
            XCTAssertTrue(names.contains { !MCPToolset.core.includes(toolName: $0) }, "find-tool must reach beyond core")
            XCTAssertTrue(Set(names).isSubset(of: Set(catalog)), "find-tool answers outside the permitted catalog")
            rows.append(report("find-tool", before: before, after: after))
        }

        // 6. List every session in the window with path, status and duration (A7 table rows).
        do {
            var before = BenchArm(), after = BenchArm()
            let stackA = try await benchmarkStack()
            let objects = try await pageAll(stackA, benchmarkWindow.merging(["projection": "summary"]) { $1 }, arm: &before)
            let stackB = try await benchmarkStack()
            var search: [String: Any] = benchmarkWindow
            search["projection"] = "summary"
            search["rowFormat"] = "table"
            search["limit"] = MCPResourceBudget.maxPageSize
            var tableIDs: [String] = []
            repeat {
                let response = try await callSessionSummary(stack: stackB, toolName: "sessions_search", toolArguments: search)
                after.record(response)
                let page = try summaryPayload(from: response)
                let columns = page["columns"] as? [String] ?? []
                let idColumn = try XCTUnwrap(columns.firstIndex(of: "id"))
                tableIDs += (page["rows"] as? [[Any]] ?? []).compactMap { $0[idColumn] as? String }
                search["cursor"] = page["nextCursor"] as? String
            } while search["cursor"] != nil && after.calls < 50
            XCTAssertEqual(tableIDs, objects.compactMap { $0["id"] as? String }, "list-window answers differ")
            rows.append(report("list-window", before: before, after: after))
        }

        // 7. Poll one session five times while nothing changes (A9 conditional reads).
        do {
            var before = BenchArm(), after = BenchArm()
            let sessionID = records[0].id.uuidString
            let stackA = try await benchmarkStack()
            var first: [String: Any] = [:]
            for poll in 0..<5 {
                let response = try await callSessionSummary(stack: stackA, toolArguments: ["sessionID": sessionID])
                before.record(response)
                if poll == 0 { first = try summaryPayload(from: response) }
            }
            let stackB = try await benchmarkStack()
            var digest: String?
            var unchangedCount = 0
            for _ in 0..<5 {
                var arguments: [String: Any] = ["sessionID": sessionID]
                if let digest { arguments["ifResultDigest"] = digest }
                let response = try await callSessionSummary(stack: stackB, toolArguments: arguments)
                after.record(response)
                let structured = try XCTUnwrap(response.result?["structuredContent"] as? [String: Any])
                if structured["unchanged"] as? Bool == true { unchangedCount += 1 }
                digest = structured["resultDigest"] as? String
            }
            XCTAssertEqual(unchangedCount, 4, "poll-unchanged: the four repeat polls must be unchanged")
            XCTAssertFalse(first.isEmpty)
            rows.append(report("poll-unchanged", before: before, after: after))
        }

        // 8. Find slow item requests, then get the status histogram of exactly that set (A8 handles).
        do {
            var before = BenchArm(), after = BenchArm()
            var slow: [String: Any] = benchmarkWindow
            slow["path"] = "/api/v1/items/"
            slow["minDurationMs"] = 300
            let stackA = try await benchmarkStack()
            let found = try await pageAll(stackA, slow.merging(["projection": "minimal"]) { $1 }, arm: &before)
            let ids = found.compactMap { $0["id"] as? String }
            var local: [String: Int] = [:]
            for offset in stride(from: 0, to: ids.count, by: 192) {
                let response = try await callSessionSummary(stack: stackA, toolName: "capture_calculate", toolArguments: [
                    "sessionIDs": Array(ids.dropFirst(offset).prefix(192)), "dataset": "sessionMetadata", "selectionPointer": "",
                    "operation": ["kind": "groupCount", "fieldPointer": "/statusCode"]])
                before.record(response)
                for group in (try summaryPayload(from: response)["result"] as? [String: Any])?["groups"] as? [[String: Any]] ?? [] {
                    local[(group["key"] as? [String: Any])?["value"] as? String ?? "", default: 0] += group["count"] as? Int ?? 0
                }
            }
            let stackB = try await benchmarkStack()
            var retain = slow
            retain["retainResult"] = true
            retain["limit"] = 1
            retain["projection"] = "minimal"
            let search = try await callSessionSummary(stack: stackB, toolName: "sessions_search", toolArguments: retain)
            after.record(search)
            let handle = try XCTUnwrap((try summaryPayload(from: search)["resultHandle"] as? [String: Any])?["id"] as? String)
            let calculation = try await callSessionSummary(stack: stackB, toolName: "capture_calculate", toolArguments: [
                "resultHandle": handle, "dataset": "sessionMetadata", "selectionPointer": "",
                "operation": ["kind": "groupCount", "fieldPointer": "/statusCode"]])
            after.record(calculation)
            var remote: [String: Int] = [:]
            for group in (try summaryPayload(from: calculation)["result"] as? [String: Any])?["groups"] as? [[String: Any]] ?? [] {
                remote[(group["key"] as? [String: Any])?["value"] as? String ?? ""] = group["count"] as? Int
            }
            XCTAssertFalse(local.isEmpty)
            XCTAssertEqual(local, remote, "recount-found-set answers differ")
            rows.append(report("recount-found-set", before: before, after: after))
        }

        print("TASK_BENCH_TABLE\n| Task | Calls before | Bytes before | Calls after | Bytes after |\n|---|---|---|---|---|\n" + rows.joined(separator: "\n"))
    }
}
