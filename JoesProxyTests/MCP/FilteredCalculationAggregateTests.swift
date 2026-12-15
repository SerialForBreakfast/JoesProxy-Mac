import Foundation
import XCTest
@testable import JoesProxy

/// Whole-window time buckets and duration/size summaries in filtered capture_calculate.
extension MCPResponseDisclosureIntegrationTests {
    /// 120 sessions over 10 minutes: one every 5 s, durations 1…120 ms, body sizes 100…12000 bytes,
    /// every seventh a 503. Minute 7 is left empty so the bucket series has a known gap.
    func aggregateWindowRecords(request: CapturedRequest) -> [SessionRecord] {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        return (0..<120).compactMap { i -> SessionRecord? in
            let offset = Double(i * 5)
            guard !(420..<480).contains(offset) else { return nil }
            let started = start.addingTimeInterval(offset)
            return SessionRecord(
                request: request,
                response: CapturedResponse(statusCode: i % 7 == 0 ? 503 : 200, headers: [], bodyData: nil, bodySize: (i + 1) * 100),
                state: .completed,
                timing: SessionTiming(startedAt: started, completedAt: started.addingTimeInterval(Double(i + 1) / 1000)))
        }
    }

    private var aggregateScope: [String: String] {
        ["startedAfter": "2027-01-15T08:00:00Z", "startedBefore": "2027-01-15T08:09:59Z"]
    }

    private func filteredCalculation(_ stack: TestStack, _ operation: [String: Any],
                                     scope: [String: String]? = nil) async throws -> ToolResponse {
        try await callSessionSummary(stack: stack, toolName: "capture_calculate", toolArguments: [
            "filter": scope ?? aggregateScope, "dataset": "sessionMetadata", "selectionPointer": "", "operation": operation])
    }

    func testFilteredTimeBucketsAreDenseOrderedAndCountGaps() async throws {
        let stack = try await makeStack()
        _ = try stack.grantStore.addGrant(clientID: stack.enrollment.client.id, capability: .bodyRead, mode: .untilSessionEnd)
        let records = aggregateWindowRecords(request: stack.session.request)
        stack.sessionStore.load(sessions: records)

        let payload = try summaryPayload(from: await filteredCalculation(stack,
            ["kind": "groupCount", "fieldPointer": "/startedAtBucket", "bucketSeconds": 60]))
        let buckets = try XCTUnwrap((payload["result"] as? [String: Any])?["timeBuckets"] as? [String: Any])
        XCTAssertEqual(buckets["firstBucketStart"] as? String, "2027-01-15T08:00:00Z", "UTC, aligned to the minute")
        XCTAssertEqual(buckets["bucketCount"] as? Int, 10)
        let counts = try XCTUnwrap(buckets["counts"] as? [Int])
        XCTAssertEqual(counts, [12, 12, 12, 12, 12, 12, 12, 0, 12, 12], "Oracle: 12 sessions a minute, minute 7 empty")
        XCTAssertEqual(buckets["emptyBuckets"] as? Int, 1)
        XCTAssertEqual(payload["rows"] as? Int, records.count)

        // Errors over time in the same single call: 503s per bucket.
        let errors = try summaryPayload(from: await filteredCalculation(stack, ["kind": "groupCount",
            "fieldPointer": "/startedAtBucket", "bucketSeconds": 300,
            "where": ["fieldPointer": "/statusCode", "op": "gte", "value": 500]]))
        let errorBuckets = try XCTUnwrap((errors["result"] as? [String: Any])?["timeBuckets"] as? [String: Any])
        let expected = [0, 1].map { half in
            records.filter { ($0.response?.statusCode ?? 0) >= 500
                && Int($0.timing.startedAt.timeIntervalSince1970 - 1_800_000_000) / 300 == half }.count
        }
        XCTAssertEqual(errorBuckets["counts"] as? [Int], expected)
        XCTAssertEqual(errors["filteredRows"] as? Int, expected.reduce(0, +))
    }

    func testFilteredTimeBucketsRefuseOversizedOrMalformedRequests() async throws {
        let stack = try await makeStack()
        _ = try stack.grantStore.addGrant(clientID: stack.enrollment.client.id, capability: .bodyRead, mode: .untilSessionEnd)
        stack.sessionStore.load(sessions: aggregateWindowRecords(request: stack.session.request))

        let tooMany = try await filteredCalculation(stack, ["kind": "groupCount", "fieldPointer": "/startedAtBucket", "bucketSeconds": 1])
        XCTAssertNil(tooMany.result, "600 one-second buckets exceed the 500-bucket limit")
        let message = String(describing: tooMany.errorData ?? [:])
        XCTAssertTrue(message.contains("bucketSeconds"), "The refusal tells the caller how to widen buckets: \(message)")
        // The suggested width is accepted as given.
        let details = (tooMany.errorData?["details"] as? [String: Any]) ?? [:]
        let suggested = try XCTUnwrap((details["minimumBucketSeconds"] as? String).flatMap(Int.init), message)
        let retried = try summaryPayload(from: await filteredCalculation(stack,
            ["kind": "groupCount", "fieldPointer": "/startedAtBucket", "bucketSeconds": suggested]))
        XCTAssertNotNil((retried["result"] as? [String: Any])?["timeBuckets"], "bucketSeconds \(suggested) must fit")

        // A window too long for even hour buckets never suggests a width above the 3600 maximum.
        let month = try await filteredCalculation(stack, ["kind": "groupCount", "fieldPointer": "/startedAtBucket", "bucketSeconds": 3600],
            scope: ["startedAfter": "2027-01-01T00:00:00Z", "startedBefore": "2027-01-31T00:00:00Z"])
        XCTAssertNil(month.result)
        let monthDetails = (month.errorData?["details"] as? [String: Any]) ?? [:]
        XCTAssertNil(monthDetails["minimumBucketSeconds"])
        XCTAssertTrue(String(describing: month.errorData ?? [:]).contains("Narrow the window"))

        for operation: [String: Any] in [
            ["kind": "groupCount", "fieldPointer": "/startedAtBucket"],
            ["kind": "groupCount", "fieldPointer": "/statusCode", "bucketSeconds": 60],
            ["kind": "groupCount", "fieldPointer": "/startedAtBucket", "bucketSeconds": 0],
            ["kind": "groupCount", "fieldPointer": "/startedAtBucket", "bucketSeconds": 3601],
            ["kind": "groupCount", "fieldPointer": "/startedAtBucket", "bucketSeconds": 1.5],
            ["kind": "numericSummary", "fieldPointer": "/requestBytes"],
            ["kind": "numericSummary", "fieldPointer": "/durationMs", "percentiles": [75]],
            ["kind": "numericSummary", "fieldPointer": "/durationMs", "percentiles": [50, 50]]
        ] {
            let response = try await filteredCalculation(stack, operation)
            let status: String? = response.result == nil ? nil : (try? summaryPayload(from: response))?["status"] as? String
            XCTAssertTrue(response.result == nil || status == "unavailable",
                          "Refused: \(operation)")
        }
    }

    func testFilteredDurationAndSizeSummariesMatchComputedOracle() async throws {
        let stack = try await makeStack()
        _ = try stack.grantStore.addGrant(clientID: stack.enrollment.client.id, capability: .bodyRead, mode: .untilSessionEnd)
        let records = aggregateWindowRecords(request: stack.session.request)
        stack.sessionStore.load(sessions: records)

        func nearestRank(_ p: Int, _ sorted: [Int]) -> Int { sorted[(p * sorted.count + 99) / 100 - 1] }
        let durations = records.compactMap { $0.timing.duration.map { Int(($0 * 1000).rounded()) } }.sorted()
        let sizes = records.compactMap { $0.response?.bodySize }.sorted()

        for (pointer, oracle) in [("/durationMs", durations), ("/responseBytes", sizes)] {
            let payload = try summaryPayload(from: await filteredCalculation(stack,
                ["kind": "numericSummary", "fieldPointer": pointer, "percentiles": [99, 50, 95]]))
            let result = try XCTUnwrap(payload["result"] as? [String: Any], pointer)
            XCTAssertEqual(result["count"] as? Int, oracle.count, pointer)
            XCTAssertEqual(result["sum"] as? String, String(oracle.reduce(0, +)), pointer)
            XCTAssertEqual(result["min"] as? String, String(oracle.first ?? -1), pointer)
            XCTAssertEqual(result["max"] as? String, String(oracle.last ?? -1), pointer)
            let percentiles = try XCTUnwrap(result["percentiles"] as? [[String: Any]], pointer)
            XCTAssertEqual(percentiles.compactMap { $0["percentile"] as? Int }, [50, 95, 99], "Ascending order")
            XCTAssertEqual(percentiles.compactMap { $0["value"] as? String },
                           [50, 95, 99].map { String(nearestRank($0, oracle)) }, pointer)
        }

        // Without the key, the existing summary shape is unchanged.
        let plain = try summaryPayload(from: await filteredCalculation(stack, ["kind": "numericSummary", "fieldPointer": "/durationMs"]))
        XCTAssertNil((plain["result"] as? [String: Any])?["percentiles"])
    }

    func testFilteredSummariesRequireTheFieldClassThatDisclosesTheValue() async throws {
        let stack = try await makeStack(profile: .metadataOnly)
        _ = try stack.grantStore.addGrant(clientID: stack.enrollment.client.id, capability: .bodyRead, mode: .untilSessionEnd)
        stack.sessionStore.load(sessions: aggregateWindowRecords(request: stack.session.request))

        let size = try await filteredCalculation(stack, ["kind": "numericSummary", "fieldPointer": "/responseBytes"])
        XCTAssertNil(size.result, "Metadata-only clients are not shown Content-Length, so cannot summarize size")
        XCTAssertNotNil(size.errorData)

        let duration = try summaryPayload(from: await filteredCalculation(stack, ["kind": "numericSummary", "fieldPointer": "/durationMs"]))
        XCTAssertNotNil((duration["result"] as? [String: Any])?["sum"], "Duration is disclosed to metadata-only clients")
        let buckets = try summaryPayload(from: await filteredCalculation(stack,
            ["kind": "groupCount", "fieldPointer": "/startedAtBucket", "bucketSeconds": 60]))
        XCTAssertNotNil((buckets["result"] as? [String: Any])?["timeBuckets"], "Timestamps are disclosed to metadata-only clients")
    }

    func testTimeBucketLayoutAlignsToUTCMultiples() {
        let start = Date(timeIntervalSince1970: 1_800_000_037)
        let layout = ArtifactCalculation.timeBucketLayout(start: start, end: start.addingTimeInterval(120), bucketSeconds: 60)
        XCTAssertEqual(layout?.origin, 1_800_000_000)
        XCTAssertEqual(layout?.count, 3)
        XCTAssertEqual(ArtifactCalculation.timeBucketLayout(start: start, end: start, bucketSeconds: 3600)?.count, 1)
        XCTAssertNil(ArtifactCalculation.timeBucketLayout(start: start, end: start.addingTimeInterval(-1), bucketSeconds: 60))
    }
}
