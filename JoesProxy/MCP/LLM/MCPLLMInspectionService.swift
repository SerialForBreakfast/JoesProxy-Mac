//
//  MCPLLMInspectionService.swift
//  JoesProxy
//
//  MCP tool endpoints for LLM streaming inspection, token jitter profiling,
//  and in-flight stream fault sandboxing.
//

import Foundation

@MainActor
final class MCPLLMInspectionService {
    private let sessionStore: any SessionStore
    private let snapshotService: MCPSessionSnapshotService

    init(
        sessionStore: any SessionStore,
        snapshotService: MCPSessionSnapshotService
    ) {
        self.sessionStore = sessionStore
        self.snapshotService = snapshotService
    }

    // MARK: - LLM Stream Inspection

    enum Projection: String, CaseIterable, Sendable {
        /// Sizes, counts, timing, tool names and provider-reported usage; no streamed content.
        case summary
        /// Adds every delta, the assembled text and tool-call arguments.
        case full
    }

    /// The auditor does not read arrival times; it assumes 25 ms between chunks.
    nonisolated static let timingMethod = "assumed_25ms_per_chunk; not measured arrival times"

    func llmStreamInspection(
        sessionIDs: [UUID] = [],
        configuredCanaries: [String] = [],
        projection: Projection = .summary,
        policyRevision: MCPPolicyRevision
    ) throws -> [MCPLLMStreamReportDTO] {
        Self.reports(for: streamCandidates(sessionIDs: sessionIDs), configuredCanaries: configuredCanaries,
                     projection: projection, disclosure: disclosure(policyRevision: policyRevision))
    }

    /// Sessions to inspect; read on the main actor so the parsing can run elsewhere.
    func streamCandidates(sessionIDs: [UUID]) -> [SessionRecord] {
        if sessionIDs.isEmpty { return sessionStore.sessions }
        let wanted = Set(sessionIDs)
        return sessionStore.sessions.filter { wanted.contains($0.id) }
    }

    /// Parses stream bodies and builds reports. Reads no shared state, so it runs on the analysis
    /// worker rather than the main actor.
    nonisolated static func reports(
        for candidates: [SessionRecord],
        configuredCanaries: [String],
        projection: Projection,
        disclosure: MCPMediaDisclosureContextDTO
    ) -> [MCPLLMStreamReportDTO] {
        var reports: [MCPLLMStreamReportDTO] = []
        let full = projection == .full

        for session in candidates {
            if let report = LLMStreamAuditorEngine.auditSession(session: session, configuredCanaryTokens: configuredCanaries) {
                let tokenDTOs = report.tokens.map { t in
                    MCPLLMTokenDeltaDTO(
                        index: t.index,
                        text: t.text,
                        role: t.role,
                        toolCallDelta: t.toolCallDelta,
                        relativeTimestampMs: t.relativeTimestampMs
                    )
                }

                // The auditor returns calls in stream order.
                let toolDTOs = report.toolCalls.map { tc in
                    MCPLLMToolCallDTO(
                        id: tc.id,
                        name: tc.name,
                        argumentsJSON: full ? tc.argumentsJSON : nil,
                        argumentsBytes: tc.argumentsJSON.utf8.count,
                        isComplete: tc.isComplete
                    )
                }
                let exchange = LLMExchangeParser.parse(session)
                let usage = exchange?.usage.map { usage in
                    MCPLLMReportedUsageDTO(
                        provider: exchange?.provider.rawValue ?? "unknown",
                        reportedInputTokens: usage.inputTokens,
                        reportedCachedInputTokens: usage.cachedInputTokens,
                        reportedCacheWriteTokens: usage.cacheWriteTokens,
                        reportedOutputTokens: usage.outputTokens,
                        reportedReasoningTokens: usage.reasoningTokens
                    )
                }

                reports.append(
                    MCPLLMStreamReportDTO(
                        sessionID: report.sessionID.uuidString,
                        projection: projection.rawValue,
                        modelName: report.modelName,
                        format: report.format.rawValue,
                        deltaCount: report.totalTokens,
                        totalTokens: report.totalTokens,
                        totalChunks: report.totalChunks,
                        timingMethod: Self.timingMethod,
                        timeToFirstTokenMs: report.timeToFirstTokenMs,
                        totalStreamDurationMs: report.totalStreamDurationMs,
                        tokensPerSecond: report.tokensPerSecond,
                        interTokenJitterMs: report.interTokenJitterMs,
                        finishReason: report.finishReason,
                        requestBytes: session.request.bodySize ?? session.request.bodyData?.count,
                        responseBytes: session.response.flatMap { $0.bodySize ?? $0.bodyData?.count },
                        reportedUsage: usage,
                        tokens: full ? tokenDTOs : nil,
                        assembledText: full ? report.assembledText : nil,
                        toolCalls: toolDTOs,
                        canaryViolations: report.canaryViolations,
                        qualityScore: report.qualityScore,
                        disclosure: disclosure
                    )
                )
            }
        }

        return reports
    }

    // MARK: - Propose LLM Stream Fault

    func proposeLLMStreamFault(
        name: String,
        urlPattern: String,
        faultKind: String,
        delayMs: Int? = nil,
        targetTokenIndex: Int? = nil,
        policyRevision: MCPPolicyRevision
    ) throws -> MCPLLMStreamFaultProposalDTO {
        let kind: LLMStreamFaultKind
        let clean = faultKind.lowercased()

        if clean.contains("stall") || clean.contains("delay") {
            kind = .tokenStall(delayMs: delayMs ?? 500, atTokenIndex: targetTokenIndex ?? 5)
        } else if clean.contains("tool") || clean.contains("corrupt") {
            kind = .corruptToolCallArguments(toolName: "any_tool")
        } else if clean.contains("truncat") {
            kind = .truncatedStream(atTokenIndex: targetTokenIndex ?? 10)
        } else {
            kind = .injectedErrorEnvelope(code: "server_error", message: "Injected artificial stream error")
        }

        let rule = LLMStreamFaultRule(
            name: name,
            urlPattern: urlPattern,
            faultKind: kind,
            isEnabled: true
        )

        LLMStreamFaultInjector.shared.registerRule(rule)

        return MCPLLMStreamFaultProposalDTO(
            ruleID: rule.id.uuidString,
            name: rule.name,
            urlPattern: rule.urlPattern,
            faultKindDescription: rule.faultKind.description,
            isEnabled: rule.isEnabled,
            status: "Active LLM stream fault rule registered on proxy wire",
            disclosure: disclosure(policyRevision: policyRevision)
        )
    }

    // MARK: - Helpers

    func disclosure(policyRevision: MCPPolicyRevision) -> MCPMediaDisclosureContextDTO {
        MCPMediaDisclosureContextDTO(
            captureEpoch: snapshotService.captureEpoch,
            policyRevision: policyRevision,
            generatedAt: Date(),
            removedFields: [],
            partialResultReason: nil,
            truncated: false
        )
    }
}
