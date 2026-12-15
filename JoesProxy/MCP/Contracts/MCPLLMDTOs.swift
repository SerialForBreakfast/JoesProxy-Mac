//
//  MCPLLMDTOs.swift
//  JoesProxy
//
//  Data Transfer Objects (DTOs) for MCP LLM streaming wire inspection,
//  token jitter, and stream fault sandbox tools.
//

import Foundation

struct MCPLLMTokenDeltaDTO: Codable, Sendable, Equatable {
    var index: Int
    var text: String
    var role: String?
    var toolCallDelta: String?
    var relativeTimestampMs: Double
}

struct MCPLLMToolCallDTO: Codable, Sendable, Equatable {
    var id: String
    var name: String
    /// Present only in the `full` projection.
    var argumentsJSON: String?
    var argumentsBytes: Int
    var isComplete: Bool
}

/// Token counts copied from the provider's usage report in the captured response. Not verified;
/// providers count cached input differently.
struct MCPLLMReportedUsageDTO: Codable, Sendable, Equatable {
    var provider: String
    var reportedInputTokens: Int?
    var reportedCachedInputTokens: Int?
    var reportedCacheWriteTokens: Int?
    var reportedOutputTokens: Int?
    var reportedReasoningTokens: Int?
}

struct MCPLLMStreamReportDTO: Codable, Sendable, Equatable {
    var sessionID: String
    var projection: String
    var modelName: String?
    var format: String
    /// Number of content and tool-call deltas in the stream. Not a token count.
    var deltaCount: Int
    /// Deprecated alias of `deltaCount`, kept for one capability revision.
    var totalTokens: Int
    var totalChunks: Int
    /// How the timing fields were derived.
    var timingMethod: String
    var timeToFirstTokenMs: Double
    var totalStreamDurationMs: Double
    var tokensPerSecond: Double
    var interTokenJitterMs: Double
    var finishReason: String?
    var requestBytes: Int?
    var responseBytes: Int?
    var reportedUsage: MCPLLMReportedUsageDTO?
    /// Present only in the `full` projection.
    var tokens: [MCPLLMTokenDeltaDTO]?
    /// Present only in the `full` projection.
    var assembledText: String?
    var toolCalls: [MCPLLMToolCallDTO]
    var canaryViolations: [String]
    var qualityScore: Double
    var disclosure: MCPMediaDisclosureContextDTO
}

struct MCPLLMStreamFaultProposalDTO: Codable, Sendable, Equatable {
    var ruleID: String
    var name: String
    var urlPattern: String
    var faultKindDescription: String
    var isEnabled: Bool
    var status: String
    var disclosure: MCPMediaDisclosureContextDTO
}
