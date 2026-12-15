import Foundation

/// Frozen search results that an agent can refine or re-aggregate without re-sending session IDs.
///
/// A handle holds only the matched session IDs. It is bound to the client, its credential
/// generation, the policy revision and the capture epoch, so a handle never outlives the access or
/// the capture it was made under. Reads re-check the caller's current access; the handle grants
/// nothing beyond the search permission that created it.
@MainActor
final class MCPResultHandleStore {
    struct Entry {
        var clientID: String
        var credentialGeneration: Int
        var policyRevision: MCPPolicyRevision
        var captureEpoch: MCPCaptureEpoch
        var sessionIDs: Set<UUID>
        var expiresAt: Date
    }

    enum Failure: Error, Equatable {
        case unknown, expired, accessChanged, captureChanged, tooLarge
    }

    static let lifetime: TimeInterval = 900
    static let maximumPerClient = 8
    static let maximumSessions = 50_000

    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    private let now: () -> Date

    init(now: @escaping () -> Date = Date.init) { self.now = now }

    /// Retains `sessionIDs` and returns a new handle. The client's oldest handle is dropped past
    /// the per-client limit.
    func retain(_ sessionIDs: Set<UUID>, client: MCPClientRecord, policyRevision: MCPPolicyRevision,
                captureEpoch: MCPCaptureEpoch) throws -> (handle: String, expiresAt: Date) {
        guard sessionIDs.count <= Self.maximumSessions else { throw Failure.tooLarge }
        prune()
        let owned = order.filter { entries[$0]?.clientID == client.id }
        if owned.count >= Self.maximumPerClient, let oldest = owned.first { remove(oldest) }
        let handle = "rh_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let expiresAt = now().addingTimeInterval(Self.lifetime)
        entries[handle] = Entry(clientID: client.id, credentialGeneration: client.credentialGeneration,
                                policyRevision: policyRevision, captureEpoch: captureEpoch,
                                sessionIDs: sessionIDs, expiresAt: expiresAt)
        order.append(handle)
        return (handle, expiresAt)
    }

    /// Returns the frozen session IDs when the handle belongs to this client and nothing it was
    /// bound to has changed. Another client's handle reports `unknown`, never its existence.
    func resolve(_ handle: String, client: MCPClientRecord, policyRevision: MCPPolicyRevision,
                 captureEpoch: MCPCaptureEpoch) throws -> Set<UUID> {
        guard let entry = entries[handle], entry.clientID == client.id else { throw Failure.unknown }
        guard entry.expiresAt > now() else { remove(handle); throw Failure.expired }
        guard entry.credentialGeneration == client.credentialGeneration,
              entry.policyRevision == policyRevision else { remove(handle); throw Failure.accessChanged }
        guard entry.captureEpoch == captureEpoch else { remove(handle); throw Failure.captureChanged }
        return entry.sessionIDs
    }

    var count: Int { entries.count }

    /// Permanently retire a handle whose evidence was removed after it was retained.
    func invalidate(_ handle: String) { remove(handle) }

    private func prune() {
        let current = now()
        for handle in order where (entries[handle]?.expiresAt ?? current) <= current { remove(handle) }
    }

    private func remove(_ handle: String) {
        entries.removeValue(forKey: handle)
        order.removeAll { $0 == handle }
    }

    static func structuredError(_ failure: Failure) -> MCPStructuredError {
        let reason: String
        switch failure {
        case .unknown: reason = "The result handle is unknown to this client."
        case .expired: reason = "The result handle expired."
        case .accessChanged: reason = "Access changed since the result handle was created."
        case .captureChanged: reason = "The capture was replaced or retained evidence was removed since the result handle was created."
        case .tooLarge: reason = "The result has more than \(maximumSessions) sessions; narrow the search."
        }
        return MCPStructuredError(code: .staleCursor, message: reason,
            details: ["recommendedAction": "Run sessions_search again with retainResult: true."])
    }
}
