import Foundation

/// Conditional reads for read tools that agents poll. Each answer carries `resultDigest`; a caller
/// that sends it back as `ifResultDigest` gets `{unchanged: true, resultDigest}` while the answer
/// is the same, instead of the full payload.
///
/// The digest covers the tool, its arguments, the client and the policy revision as well as the
/// payload, so a digest from one query or client never matches another. It only describes an answer
/// the same client would receive in full, so a match discloses nothing new.
enum MCPResultDigest {
    /// Read tools whose answers are stable between calls when nothing changed.
    static let tools: Set<String> = [
        "capture_status", "runtime_status", "setup_readiness", "operation_status",
        "approval_status", "approvals_list", "client_cleanup_status", "session_summary",
        "media_summary", "media_readiness", "agent_toolset_status"
    ]

    /// Clock readings that change on every call without the answer changing.
    static let volatileKeys: Set<String> = ["generatedAt", "evaluatedAt", "resultDigest", "unchanged"]

    static let argumentKey = "ifResultDigest"

    static func digest(tool: String, arguments: [String: Any], payload: [String: Any],
                       clientID: String, policyRevision: String) -> String? {
        let scope: [String: Any] = ["tool": tool, "client": clientID, "policy": policyRevision,
                                    "arguments": stripped(arguments), "payload": stripped(payload)]
        guard JSONSerialization.isValidJSONObject(scope),
              let data = try? JSONSerialization.data(withJSONObject: scope, options: [.sortedKeys]) else { return nil }
        return ArtifactSnapshotReader.hash(data)
    }

    /// Adds `resultDigest` to a successful structured answer, or replaces the answer with an
    /// unchanged marker when it matches `requested`. Errors and unstructured answers pass through.
    static func apply(to response: [String: Any], requested: String?, tool: String, arguments: [String: Any],
                      clientID: String, policyRevision: String,
                      build: ([String: Any]) -> [String: Any]) -> [String: Any] {
        guard let result = response["result"] as? [String: Any], result["isError"] as? Bool != true,
              var payload = result["structuredContent"] as? [String: Any],
              let digest = digest(tool: tool, arguments: arguments, payload: payload,
                                  clientID: clientID, policyRevision: policyRevision) else { return response }
        if requested == digest {
            return build(["unchanged": true, "resultDigest": digest])
        }
        payload["resultDigest"] = digest
        return build(payload)
    }

    private static func stripped(_ value: Any) -> Any {
        if let object = value as? [String: Any] {
            var copy: [String: Any] = [:]
            for (key, nested) in object where !volatileKeys.contains(key) { copy[key] = stripped(nested) }
            return copy
        }
        if let array = value as? [Any] { return array.map(stripped) }
        return value
    }
}
