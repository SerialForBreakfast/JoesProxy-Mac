import Foundation

struct ArtifactCalculation: Sendable {
    enum Kind: String, Sendable, CaseIterable, Codable {
        case rowCount, fieldStats, distinctCount, numericSummary, groupCount, topRows
    }

    struct Predicate: Sendable, Equatable {
        enum Operator: String, Sendable, CaseIterable, Codable {
            case eq, neq, gt, gte, lt, lte, isNull, isMissing, contains
        }

        let fieldPointer: String
        let parsedPointer: [String]
        let op: Operator
        let expectedScalar: Scalar?
        let expectedDecimal: Int64?

        init(_ raw: Any) throws {
            guard let dict = raw as? [String: Any],
                  let fieldPointer = dict["fieldPointer"] as? String else {
                throw ArtifactAnalysisFailure.malformedRequest
            }
            let opKey: String
            if dict["op"] != nil && dict["operator"] == nil {
                opKey = "op"
            } else if dict["operator"] != nil && dict["op"] == nil {
                opKey = "operator"
            } else {
                throw ArtifactAnalysisFailure.malformedRequest
            }
            guard let opName = dict[opKey] as? String,
                  let op = Operator(rawValue: opName) else {
                throw ArtifactAnalysisFailure.malformedRequest
            }
            let parsed = try ArtifactJSONValue.pointer(fieldPointer)
            self.fieldPointer = fieldPointer
            self.parsedPointer = parsed
            self.op = op

            switch op {
            case .isNull, .isMissing:
                guard Set(dict.keys) == ["fieldPointer", opKey] else {
                    throw ArtifactAnalysisFailure.malformedRequest
                }
                self.expectedScalar = nil
                self.expectedDecimal = nil
            case .contains:
                guard Set(dict.keys) == ["fieldPointer", opKey, "value"],
                      let text = dict["value"] as? String,
                      !text.isEmpty, text.utf8.count <= 256 else {
                    throw ArtifactAnalysisFailure.malformedRequest
                }
                self.expectedScalar = Scalar(type: "string", value: text)
                self.expectedDecimal = nil
            case .gt, .gte, .lt, .lte:
                guard Set(dict.keys) == ["fieldPointer", opKey, "value"],
                      let rawValue = dict["value"] else {
                    throw ArtifactAnalysisFailure.malformedRequest
                }
                let lexeme: String
                if let text = rawValue as? String {
                    lexeme = text
                } else if let num = rawValue as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
                    lexeme = num.stringValue
                } else {
                    throw ArtifactAnalysisFailure.malformedRequest
                }
                let dec = try ArtifactDecimal(lexeme: lexeme)
                self.expectedScalar = Scalar(type: "number", value: dec.text)
                self.expectedDecimal = dec.coefficient
            case .eq, .neq:
                guard Set(dict.keys) == ["fieldPointer", opKey, "value"],
                      let rawValue = dict["value"] else {
                    throw ArtifactAnalysisFailure.malformedRequest
                }
                if let text = rawValue as? String {
                    guard text.utf8.count <= 256 else { throw ArtifactAnalysisFailure.inputLimit }
                    self.expectedScalar = Scalar(type: "string", value: text)
                    self.expectedDecimal = (try? ArtifactDecimal(lexeme: text))?.coefficient
                } else if let num = rawValue as? NSNumber {
                    if CFGetTypeID(num) == CFBooleanGetTypeID() {
                        self.expectedScalar = Scalar(type: "boolean", value: num.boolValue ? "true" : "false")
                        self.expectedDecimal = nil
                    } else {
                        let dec = try ArtifactDecimal(lexeme: num.stringValue)
                        self.expectedScalar = Scalar(type: "number", value: dec.text)
                        self.expectedDecimal = dec.coefficient
                    }
                } else {
                    throw ArtifactAnalysisFailure.malformedRequest
                }
            }
        }

        func matches(_ row: ArtifactJSONValue) throws -> Bool {
            let value = row.selected(by: parsedPointer)
            switch op {
            case .isMissing:
                return value == nil
            case .isNull:
                if case .null? = value { return true }
                return false
            case .contains:
                guard case .string(let text)? = value, let needle = expectedScalar?.value else {
                    return false
                }
                return text.contains(needle)
            case .gt, .gte, .lt, .lte:
                guard let target = expectedDecimal else { return false }
                guard let value else { return false }
                if case .null = value { return false }
                guard case .number(let lexeme) = value else {
                    throw ArtifactAnalysisFailure.invalidOperand
                }
                let actual = try ArtifactDecimal(lexeme: lexeme).coefficient
                switch op {
                case .gt: return actual > target
                case .gte: return actual >= target
                case .lt: return actual < target
                case .lte: return actual <= target
                default: return false
                }
            case .eq, .neq:
                guard let expected = expectedScalar else { return false }
                let isEqual: Bool
                switch value {
                case nil, .null?:
                    isEqual = false
                case .boolean(let flag)?:
                    isEqual = expected.type == "boolean" && expected.value == (flag ? "true" : "false")
                case .number(let lexeme)?:
                    let actualDec = try ArtifactDecimal(lexeme: lexeme)
                    if expected.type == "number" {
                        isEqual = actualDec.text == expected.value
                    } else if let expCoeff = expectedDecimal {
                        isEqual = actualDec.coefficient == expCoeff
                    } else {
                        isEqual = false
                    }
                case .string(let text)?:
                    isEqual = expected.type == "string" && expected.value == text
                case .array?, .object?:
                    isEqual = false
                }
                return op == .eq ? isEqual : !isEqual
            }
        }
    }

    struct Query: Sendable {
        let kind: Kind
        let selectionPointer: String
        let fieldPointer: String
        let limit: Int
        let descending: Bool
        let predicate: Predicate?
        /// Exact nearest-rank percentiles requested on `numericSummary`, ascending; nil when absent.
        let percentiles: [Int]?

        static let supportedPercentiles: Set<Int> = [50, 90, 95, 99]

        init(selectionPointer: String, operation: [String: Any]) throws {
            guard let name = operation["kind"] as? String, let kind = Kind(rawValue: name) else {
                throw ArtifactAnalysisFailure.malformedRequest
            }
            var allowed: Set<String> = ["kind", "where"]
            if kind != .rowCount { allowed.insert("fieldPointer") }
            if kind == .groupCount || kind == .topRows { allowed.insert("limit") }
            if kind == .topRows { allowed.insert("order") }
            if kind == .numericSummary { allowed.insert("percentiles") }
            guard Set(operation.keys).isSubset(of: allowed) else { throw ArtifactAnalysisFailure.malformedRequest }
            let field: String
            if kind == .rowCount { field = "" }
            else {
                guard let supplied = operation["fieldPointer"] as? String else { throw ArtifactAnalysisFailure.malformedRequest }
                field = supplied
            }
            _ = try ArtifactJSONValue.pointer(selectionPointer)
            _ = try ArtifactJSONValue.pointer(field)
            var limit = kind == .topRows ? 10 : 20
            if let supplied = operation["limit"] {
                guard let number = supplied as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                      number.doubleValue == Double(number.intValue), (1...20).contains(number.intValue) else {
                    throw ArtifactAnalysisFailure.malformedRequest
                }
                limit = number.intValue
            }
            let order = operation["order"] as? String ?? "desc"
            guard operation["order"] == nil || operation["order"] is String,
                  order == "asc" || order == "desc" else { throw ArtifactAnalysisFailure.malformedRequest }
            if let rawWhere = operation["where"] {
                self.predicate = try Predicate(rawWhere)
            } else {
                self.predicate = nil
            }
            if let rawPercentiles = operation["percentiles"] {
                guard let list = rawPercentiles as? [NSNumber], !list.isEmpty, list.count <= Self.supportedPercentiles.count,
                      list.allSatisfy({ CFGetTypeID($0) != CFBooleanGetTypeID() && $0.doubleValue == Double($0.intValue) })
                else { throw ArtifactAnalysisFailure.malformedRequest }
                let values = list.map(\.intValue)
                guard Set(values).count == values.count, Set(values).isSubset(of: Self.supportedPercentiles) else {
                    throw ArtifactAnalysisFailure.malformedRequest
                }
                self.percentiles = values.sorted()
            } else {
                self.percentiles = nil
            }
            self.kind = kind
            self.selectionPointer = selectionPointer
            self.fieldPointer = field
            self.limit = limit
            self.descending = order == "desc"
        }
    }

    struct Scalar: Codable, Equatable, Sendable {
        var type: String
        var value: String?
    }
    struct Group: Codable, Sendable {
        var key: Scalar
        var count: Int
    }
    struct Row: Codable, Sendable {
        var rowIndex: Int
        var value: String
    }
    struct Mean: Codable, Sendable {
        var numerator: String
        var denominator: Int
        var decimal: String
        var exact: Bool
    }
    /// One exact nearest-rank percentile: the value at rank ceil(percentile / 100 × count).
    struct Percentile: Codable, Sendable, Equatable {
        var percentile: Int
        var value: String
    }
    /// Dense per-bucket counts over a time window. `counts[i]` covers
    /// [firstBucketStart + i × bucketSeconds, firstBucketStart + (i + 1) × bucketSeconds).
    struct TimeBuckets: Codable, Sendable, Equatable {
        var bucketSeconds: Int
        /// UTC ISO 8601 start of the first bucket, aligned to a multiple of bucketSeconds.
        var firstBucketStart: String
        var bucketCount: Int
        var emptyBuckets: Int
        var counts: [Int]
    }
    struct Result: Codable, Sendable {
        var count: Int?
        var missing: Int?
        var null: Int?
        var fieldTypes: [String: Int]?
        var distinctCount: Int?
        var sum: String?
        var min: String?
        var max: String?
        var mean: Mean?
        var percentiles: [Percentile]?
        var timeBuckets: TimeBuckets?
        var groups: [Group]?
        var totalGroups: Int?
        var omittedGroups: Int?
        var rows: [Row]?
        var eligibleRows: Int?
        var rowsNotReturned: Int?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(count, forKey: .count)
            try container.encodeIfPresent(missing, forKey: .missing)
            try container.encodeIfPresent(null, forKey: .null)
            try container.encodeIfPresent(fieldTypes, forKey: .fieldTypes)
            try container.encodeIfPresent(distinctCount, forKey: .distinctCount)
            if let sum {
                try container.encode(sum, forKey: .sum)
                try container.encode(min, forKey: .min)
                try container.encode(max, forKey: .max)
                try container.encode(mean, forKey: .mean)
            }
            try container.encodeIfPresent(percentiles, forKey: .percentiles)
            try container.encodeIfPresent(timeBuckets, forKey: .timeBuckets)
            try container.encodeIfPresent(groups, forKey: .groups)
            try container.encodeIfPresent(totalGroups, forKey: .totalGroups)
            try container.encodeIfPresent(omittedGroups, forKey: .omittedGroups)
            try container.encodeIfPresent(rows, forKey: .rows)
            try container.encodeIfPresent(eligibleRows, forKey: .eligibleRows)
            try container.encodeIfPresent(rowsNotReturned, forKey: .rowsNotReturned)
        }
    }
    struct Report: Codable, Sendable {
        var analyzerVersion = "artifact-calculation-v1"
        var status = "complete"
        var selectionCoverage = "complete"
        var operation: Kind
        var selectionPointer: String
        var fieldPointer: String?
        var rows: Int
        var filteredRows: Int? = nil
        var result: Result
        var analysisReused = false
    }

    struct BatchReport: Codable, Sendable {
        var analyzerVersion = "artifact-calculation-v1"
        var status = "complete"
        var selectionCoverage = "complete"
        var selectionPointer: String
        var rows: Int
        var results: [Report]
        var analysisReused = false
    }

    static func analyze(data: Data, query: Query, deadline: ContinuousClock.Instant) throws -> Report {
        var reader = try ArtifactJSONReader(data: data, deadline: deadline)
        let root = try reader.read()
        guard let collection = root.selected(by: try ArtifactJSONValue.pointer(query.selectionPointer)),
              case .array(let rows) = collection else { throw ArtifactAnalysisFailure.selectionUnavailable }
        return try analyze(rows: rows, query: query, deadline: deadline)
    }

    static func analyzeBatch(data: Data, selectionPointer: String, queries: [Query], deadline: ContinuousClock.Instant) throws -> BatchReport {
        guard (1...4).contains(queries.count) else { throw ArtifactAnalysisFailure.malformedRequest }
        var reader = try ArtifactJSONReader(data: data, deadline: deadline)
        let root = try reader.read()
        guard let collection = root.selected(by: try ArtifactJSONValue.pointer(selectionPointer)),
              case .array(let rows) = collection else { throw ArtifactAnalysisFailure.selectionUnavailable }
        return try analyzeBatch(rows: rows, selectionPointer: selectionPointer, queries: queries, deadline: deadline)
    }

    static func analyzeBatch(rows: [ArtifactJSONValue], selectionPointer: String, queries: [Query], deadline: ContinuousClock.Instant) throws -> BatchReport {
        guard (1...4).contains(queries.count) else { throw ArtifactAnalysisFailure.malformedRequest }
        var reports: [Report] = []
        reports.reserveCapacity(queries.count)
        for query in queries {
            reports.append(try analyze(rows: rows, query: query, deadline: deadline))
        }
        let overallStatus = reports.contains(where: { $0.status == "output_limited" }) ? "output_limited" : "complete"
        let batch = BatchReport(
            status: overallStatus,
            selectionPointer: selectionPointer,
            rows: rows.count,
            results: reports
        )
        guard try JSONEncoder().encode(batch).count <= 16_384 else { throw ArtifactAnalysisFailure.outputLimit }
        return batch
    }

    static func analyze(rows: [ArtifactJSONValue], query: Query, deadline: ContinuousClock.Instant) throws -> Report {
        try ArtifactSnapshotReader.check(deadline)
        guard rows.count <= 10_000 else { throw ArtifactAnalysisFailure.inputLimit }
        if query.kind == .rowCount, query.predicate == nil {
            return Report(operation: .rowCount, selectionPointer: query.selectionPointer, rows: rows.count,
                          result: Result(count: rows.count))
        }
        return try analyze(source: rows, query: query, deadline: deadline) { $0 }
    }

    /// Projects and consumes one source item at a time on the analysis worker. Nil excludes an item
    /// from the selection. Checking every source batch also bounds scans with no matching records.
    static func analyze<Element>(source: [Element], query: Query, deadline: ContinuousClock.Instant,
                                 project: (Element) throws -> ArtifactJSONValue?) throws -> Report {
        let pointer = try ArtifactJSONValue.pointer(query.fieldPointer)
        var result = Result()
        var report = Report(operation: query.kind, selectionPointer: query.selectionPointer,
            fieldPointer: query.kind == .rowCount ? nil : query.fieldPointer, rows: 0, result: result)
        var matchedRowCount = 0
        var missing = 0
        var null = 0
        var types = Dictionary(uniqueKeysWithValues: ["missing", "null", "boolean", "number", "string", "array", "object"].map { ($0, 0) })
        var identities: [Data: (Scalar, Int)] = [:]
        var positive: Int64 = 0
        var negative: Int64 = 0
        var numericCount = 0
        var minimum: Int64?
        var maximum: Int64?
        var top: [(Int, Int64)] = []
        var percentileValues: [Int64] = []
        let collectPercentiles = query.kind == .numericSummary && query.percentiles != nil

        for (index, element) in source.enumerated() {
            if index % 256 == 0 {
                guard !Task.isCancelled else { throw ArtifactAnalysisFailure.cancelled }
                guard ContinuousClock.now < deadline else { throw ArtifactAnalysisFailure.deadlineExceeded }
            }
            guard let row = try project(element) else { continue }
            report.rows += 1
            if let predicate = query.predicate {
                guard try predicate.matches(row) else { continue }
            }
            matchedRowCount += 1
            if query.kind == .rowCount { continue }
            let value = row.selected(by: pointer)
            let type: String
            switch value {
            case nil: type = "missing"; missing += 1
            case .null?: type = "null"; null += 1
            case .boolean?: type = "boolean"
            case .number?: type = "number"
            case .string?: type = "string"
            case .array?: type = "array"
            case .object?: type = "object"
            }
            types[type, default: 0] += 1
            if query.kind == .fieldStats { continue }
            if query.kind == .distinctCount || query.kind == .groupCount {
                if query.kind == .distinctCount && (type == "missing" || type == "null") { continue }
                let scalar = try scalar(value)
                let identity = Data((scalar.type + ":" + (scalar.value ?? "")).utf8)
                if let entry = identities[identity] { identities[identity] = (entry.0, entry.1 + 1) }
                else {
                    guard identities.count < 256 else { throw ArtifactAnalysisFailure.inputLimit }
                    identities[identity] = (scalar, 1)
                }
                continue
            }
            if type == "missing" || type == "null" { continue }
            guard case .number(let lexeme)? = value else { throw ArtifactAnalysisFailure.invalidOperand }
            let number = try ArtifactDecimal(lexeme: lexeme).coefficient
            numericCount += 1
            minimum = min(minimum ?? number, number)
            maximum = max(maximum ?? number, number)
            if query.kind == .numericSummary {
                if collectPercentiles { percentileValues.append(number) }
                if number >= 0 {
                    let addition = positive.addingReportingOverflow(number)
                    guard !addition.overflow else { throw ArtifactAnalysisFailure.numericOverflow }
                    positive = addition.partialValue
                } else {
                    let addition = negative.addingReportingOverflow(-number)
                    guard !addition.overflow else { throw ArtifactAnalysisFailure.numericOverflow }
                    negative = addition.partialValue
                }
            } else {
                top.append((index, number))
                top.sort {
                    if $0.1 == $1.1 { return $0.0 < $1.0 }
                    return query.descending ? $0.1 > $1.1 : $0.1 < $1.1
                }
                if top.count > query.limit { top.removeLast() }
            }
        }
        if query.predicate != nil {
            report.filteredRows = matchedRowCount
        }
        if query.kind == .rowCount {
            result.count = matchedRowCount
            report.result = result
            guard !Task.isCancelled else { throw ArtifactAnalysisFailure.cancelled }
            guard ContinuousClock.now < deadline else { throw ArtifactAnalysisFailure.deadlineExceeded }
            guard try JSONEncoder().encode(report).count <= 16_384 else { throw ArtifactAnalysisFailure.outputLimit }
            return report
        }
        result.missing = missing
        result.null = null
        switch query.kind {
        case .rowCount: break
        case .fieldStats: result.fieldTypes = types
        case .distinctCount: result.distinctCount = identities.count
        case .groupCount:
            let groups = identities.values.sorted {
                $0.1 == $1.1 ? scalarLess($0.0, $1.0) : $0.1 > $1.1
            }
            result.groups = groups.prefix(query.limit).map { Group(key: $0.0, count: $0.1) }
            result.totalGroups = groups.count
            result.omittedGroups = max(0, groups.count - query.limit)
            if groups.count > query.limit { report.status = "output_limited" }
        case .numericSummary:
            let sum = positive - negative
            result.count = numericCount
            result.sum = ArtifactDecimal(coefficient: sum).text
            result.min = minimum.map { ArtifactDecimal(coefficient: $0).text }
            result.max = maximum.map { ArtifactDecimal(coefficient: $0).text }
            if numericCount > 0 {
                let divisor = Int64(numericCount)
                var quotient = sum / divisor
                let remainder = sum % divisor
                let twice = remainder.magnitude * 2
                if twice > UInt64(divisor) || (twice == UInt64(divisor) && quotient % 2 != 0) {
                    quotient += sum < 0 ? -1 : 1
                }
                result.mean = Mean(numerator: ArtifactDecimal(coefficient: sum).text,
                    denominator: numericCount, decimal: ArtifactDecimal(coefficient: quotient).text,
                    exact: remainder == 0)
            }
            if let requested = query.percentiles {
                percentileValues.sort()
                result.percentiles = percentileValues.isEmpty ? [] : requested.map { percentile in
                    let rank = (percentile * percentileValues.count + 99) / 100
                    return Percentile(percentile: percentile,
                                      value: ArtifactDecimal(coefficient: percentileValues[max(rank, 1) - 1]).text)
                }
            }
        case .topRows:
            result.rows = top.map { Row(rowIndex: $0.0, value: ArtifactDecimal(coefficient: $0.1).text) }
            result.eligibleRows = numericCount
            result.rowsNotReturned = numericCount - top.count
        }
        report.result = result
        guard !Task.isCancelled else { throw ArtifactAnalysisFailure.cancelled }
        guard ContinuousClock.now < deadline else { throw ArtifactAnalysisFailure.deadlineExceeded }
        guard try JSONEncoder().encode(report).count <= 16_384 else { throw ArtifactAnalysisFailure.outputLimit }
        return report
    }

    static let maximumTimeBuckets = 500

    /// Number of aligned buckets that cover [start, end]; buckets start on UTC multiples of bucketSeconds.
    static func timeBucketLayout(start: Date, end: Date, bucketSeconds: Int) -> (origin: Int64, count: Int)? {
        guard bucketSeconds > 0, start <= end else { return nil }
        let width = Int64(bucketSeconds)
        let first = Int64(start.timeIntervalSince1970.rounded(.down))
        let last = Int64(end.timeIntervalSince1970.rounded(.down))
        let origin = first >= 0 ? first / width * width : ((first - width + 1) / width) * width
        let count = (last - origin) / width + 1
        guard count > 0, count <= Int64(Int.max) else { return nil }
        return (origin, Int(count))
    }

    /// Counts matching items per aligned time bucket. `project` returns nil to exclude an item, else
    /// its timestamp and the row a `where` predicate is evaluated against. Items outside the window
    /// are excluded. Rows report every projected item; filteredRows reports predicate matches.
    static func timeBuckets<Element>(source: [Element], query: Query, start: Date, end: Date, bucketSeconds: Int,
                                     deadline: ContinuousClock.Instant,
                                     project: (Element) throws -> (Date, ArtifactJSONValue)?) throws -> Report {
        guard query.kind == .groupCount,
              let layout = timeBucketLayout(start: start, end: end, bucketSeconds: bucketSeconds) else {
            throw ArtifactAnalysisFailure.malformedRequest
        }
        guard layout.count <= maximumTimeBuckets else { throw ArtifactAnalysisFailure.outputLimit }
        var counts = Array(repeating: 0, count: layout.count)
        var report = Report(operation: .groupCount, selectionPointer: query.selectionPointer,
                            fieldPointer: query.fieldPointer, rows: 0, result: Result())
        var matched = 0
        for (index, element) in source.enumerated() {
            if index % 256 == 0 {
                guard !Task.isCancelled else { throw ArtifactAnalysisFailure.cancelled }
                guard ContinuousClock.now < deadline else { throw ArtifactAnalysisFailure.deadlineExceeded }
            }
            guard let (timestamp, row) = try project(element), timestamp >= start, timestamp <= end else { continue }
            report.rows += 1
            if let predicate = query.predicate { guard try predicate.matches(row) else { continue } }
            let offset = Int64(timestamp.timeIntervalSince1970.rounded(.down)) - layout.origin
            let bucket = Int(offset / Int64(bucketSeconds))
            guard counts.indices.contains(bucket) else { continue }
            counts[bucket] += 1
            matched += 1
        }
        if query.predicate != nil { report.filteredRows = matched }
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        report.result.timeBuckets = TimeBuckets(
            bucketSeconds: bucketSeconds,
            firstBucketStart: formatter.string(from: Date(timeIntervalSince1970: TimeInterval(layout.origin))),
            bucketCount: layout.count,
            emptyBuckets: counts.lazy.filter { $0 == 0 }.count,
            counts: counts
        )
        report.result.count = matched
        guard ContinuousClock.now < deadline else { throw ArtifactAnalysisFailure.deadlineExceeded }
        guard try JSONEncoder().encode(report).count <= 16_384 else { throw ArtifactAnalysisFailure.outputLimit }
        return report
    }

    private static func scalar(_ value: ArtifactJSONValue?) throws -> Scalar {
        switch value {
        case nil: return Scalar(type: "missing")
        case .null?: return Scalar(type: "null")
        case .boolean(let flag)?: return Scalar(type: "boolean", value: flag ? "true" : "false")
        case .number(let lexeme)?: return Scalar(type: "number", value: try ArtifactDecimal(lexeme: lexeme).text)
        case .string(let text)?:
            guard text.utf8.count <= 256 else { throw ArtifactAnalysisFailure.inputLimit }
            return Scalar(type: "string", value: text)
        default: throw ArtifactAnalysisFailure.invalidOperand
        }
    }

    private static func scalarLess(_ lhs: Scalar, _ rhs: Scalar) -> Bool {
        let order = ["missing", "null", "boolean", "number", "string"]
        if lhs.type != rhs.type { return (order.firstIndex(of: lhs.type) ?? 0) < (order.firstIndex(of: rhs.type) ?? 0) }
        if lhs.type == "number", let left = try? ArtifactDecimal(lexeme: lhs.value ?? ""),
           let right = try? ArtifactDecimal(lexeme: rhs.value ?? "") { return left < right }
        return (lhs.value ?? "").utf8.lexicographicallyPrecedes((rhs.value ?? "").utf8)
    }
}

/// One admission slot for both live calculations and saved-source preparation. A cancelled caller
/// keeps the slot until its underlying detached worker has actually exited.
@MainActor
final class ArtifactAnalysisWorker {
    private(set) var busy = false
    private let beforeWork: (@Sendable () -> Void)?

    init(beforeWork: (@Sendable () -> Void)? = nil) { self.beforeWork = beforeWork }

    func perform<T: Sendable>(_ operation: @escaping @Sendable () throws -> T) async throws -> T {
        guard !busy else { throw ArtifactAnalysisFailure.busy }
        busy = true
        defer { busy = false }
        let beforeWork = self.beforeWork
        let work = Task.detached(priority: .utility) {
            beforeWork?()
            return try operation()
        }
        return try await withTaskCancellationHandler {
            let result = try await work.value
            guard !Task.isCancelled else { throw ArtifactAnalysisFailure.cancelled }
            return result
        } onCancel: { work.cancel() }
    }
}
