import XCTest
@testable import JoesProxy

@MainActor
final class MCPEndpointGroupPercentileTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    func testEndpointGroupsReportExactNearestRankDurationPercentiles() throws {
        // 200 sessions on one endpoint, durations 10, 20, …, 2000 ms in shuffled order, plus one
        // still-pending session with no duration. Percentiles must cover only the 200 timed ones.
        var durationsMs = Array(1...200).map { $0 * 10 }
        var generator = SeededGenerator(seed: 7)
        durationsMs.shuffle(using: &generator)
        var items = durationsMs.enumerated().map { index, ms in
            indexed(path: "/v1/items/\(index)", durationMs: ms, sequence: UInt64(index))
        }
        items.append(indexed(path: "/v1/items/9999", durationMs: nil, sequence: 999))
        items.append(indexed(path: "/v1/health", durationMs: 40, sequence: 1000))

        let groups = MCPSessionSnapshotService.deduplicateEndpoints(
            items: items, profile: try profile(), disclosure: MCPDisclosureSerializer())
        let group = try XCTUnwrap(groups.first { $0.normalizedPath == "/v1/items/:id" })
        XCTAssertEqual(group.count, 201)
        XCTAssertEqual(group.durationCount, 200)
        // Oracle: the exact recorded durations, sorted independently of the implementation.
        let oracle = items.prefix(200).compactMap(\.record.timing.duration).sorted()
        XCTAssertEqual(oracle.count, 200)
        XCTAssertEqual(group.durationP50Seconds, oracle[99], "rank ceil(0.50 × 200) = 100")
        XCTAssertEqual(group.durationP95Seconds, oracle[189], "rank ceil(0.95 × 200) = 190")
        XCTAssertEqual(group.durationP99Seconds, oracle[197], "rank ceil(0.99 × 200) = 198")
        XCTAssertEqual(try XCTUnwrap(group.durationP50Seconds), 1.0, accuracy: 0.000_001)
        XCTAssertEqual(try XCTUnwrap(group.durationP95Seconds), 1.9, accuracy: 0.000_001)
        XCTAssertEqual(group.maxDurationSeconds, oracle.last)

        let single = try XCTUnwrap(groups.first { $0.normalizedPath == "/v1/health" })
        XCTAssertEqual(single.durationCount, 1)
        XCTAssertEqual(single.durationP50Seconds, single.maxDurationSeconds)
        XCTAssertEqual(single.durationP99Seconds, single.maxDurationSeconds)
    }

    func testEndpointGroupsOmitDurationFieldsWhenDurationIsNotDisclosed() throws {
        var restricted = try profile()
        restricted.allowedFieldClasses.remove(.duration)
        let items = (0..<5).map { indexed(path: "/v1/items/\($0)", durationMs: 100 * ($0 + 1), sequence: UInt64($0)) }
        let groups = MCPSessionSnapshotService.deduplicateEndpoints(
            items: items, profile: restricted, disclosure: MCPDisclosureSerializer())
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.count, 5)
        XCTAssertNil(group.durationCount)
        XCTAssertNil(group.durationP50Seconds)
        XCTAssertNil(group.durationP95Seconds)
        XCTAssertNil(group.durationP99Seconds)
        XCTAssertNil(group.maxDurationSeconds)
        let encoded = String(decoding: try JSONEncoder().encode(group), as: UTF8.self)
        XCTAssertFalse(encoded.contains("duration"), "Undisclosed duration leaves no field behind")
    }

    func testNearestRankEdges() {
        XCTAssertNil(MCPSessionSnapshotService.nearestRank(50, in: []))
        XCTAssertNil(MCPSessionSnapshotService.nearestRank(0, in: [1]))
        XCTAssertEqual(MCPSessionSnapshotService.nearestRank(100, in: [1, 2, 3]), 3)
        XCTAssertEqual(MCPSessionSnapshotService.nearestRank(1, in: [1, 2, 3]), 1)
        XCTAssertEqual(MCPSessionSnapshotService.nearestRank(50, in: [1, 2, 3, 4]), 2)
    }

    private func profile() throws -> MCPDisclosureProfileDocument {
        let store = MCPPolicyStore(
            persistenceURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        store.load()
        return try store.resolvedProfile(for: .shareable)
    }

    private func indexed(path: String, durationMs: Int?, sequence: UInt64) -> MCPSessionSnapshotService.IndexedSession {
        let started = base.addingTimeInterval(Double(sequence))
        let record = SessionRecord(
            request: CapturedRequest(method: "GET", scheme: .https, host: "api.example.test", port: 443,
                                     path: path, headers: [], bodyData: nil, bodySize: nil),
            response: durationMs == nil ? nil
                : CapturedResponse(statusCode: 200, headers: [], bodyData: nil, bodySize: nil),
            state: durationMs == nil ? .pending : .completed,
            timing: SessionTiming(startedAt: started,
                                  completedAt: durationMs.map { started.addingTimeInterval(Double($0) / 1000) })
        )
        return .init(record: record, captureSequence: sequence)
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state
    }
}
