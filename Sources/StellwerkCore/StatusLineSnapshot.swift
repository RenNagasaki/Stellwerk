import Foundation

public struct RateLimitWindow: Equatable, Sendable {
    public let usedPercentage: Double
    public let resetsAt: Date

    public init(usedPercentage: Double, resetsAt: Date) {
        self.usedPercentage = usedPercentage
        self.resetsAt = resetsAt
    }
}

/// The JSON Claude Code passes to a status line command on every refresh.
public struct StatusLineSnapshot: Equatable, Sendable {
    public let sessionID: String
    public let modelID: String?
    public let modelDisplayName: String?
    public let totalCostUSD: Double?
    public let totalInputTokens: Int?
    public let totalOutputTokens: Int?
    public let contextUsedPercentage: Double?
    /// Only present for subscription accounts and only after the first API response.
    public let fiveHour: RateLimitWindow?
    public let sevenDay: RateLimitWindow?
    /// The conversation's transcript file; a new one after `/clear`, the same one after `--resume`.
    public var transcriptPath: String? = nil

    public static func decode(_ data: Data) throws -> StatusLineSnapshot {
        let raw: RawStatusLine
        do {
            raw = try JSONDecoder().decode(RawStatusLine.self, from: data)
        } catch {
            throw HookEventError.invalidJSON
        }
        guard let sessionID = raw.session_id, !sessionID.isEmpty else {
            throw HookEventError.missingField("session_id")
        }
        return StatusLineSnapshot(
            sessionID: sessionID,
            modelID: raw.model?.id,
            modelDisplayName: raw.model?.display_name,
            totalCostUSD: raw.cost?.total_cost_usd,
            totalInputTokens: raw.context_window?.total_input_tokens,
            totalOutputTokens: raw.context_window?.total_output_tokens,
            contextUsedPercentage: raw.context_window?.used_percentage,
            fiveHour: raw.rate_limits?.five_hour?.window,
            sevenDay: raw.rate_limits?.seven_day?.window,
            transcriptPath: raw.transcript_path
        )
    }
}

private struct RawStatusLine: Decodable {
    struct Model: Decodable {
        let id: String?
        let display_name: String?
    }
    struct Cost: Decodable {
        let total_cost_usd: Double?
    }
    struct ContextWindow: Decodable {
        let total_input_tokens: Int?
        let total_output_tokens: Int?
        let used_percentage: Double?
    }
    struct Window: Decodable {
        let used_percentage: Double?
        let resets_at: Double?

        var window: RateLimitWindow? {
            guard let used_percentage, let resets_at else { return nil }
            return RateLimitWindow(usedPercentage: used_percentage, resetsAt: Date(timeIntervalSince1970: resets_at))
        }
    }
    struct RateLimits: Decodable {
        let five_hour: Window?
        let seven_day: Window?
    }

    let session_id: String?
    let transcript_path: String?
    let model: Model?
    let cost: Cost?
    let context_window: ContextWindow?
    let rate_limits: RateLimits?
}
