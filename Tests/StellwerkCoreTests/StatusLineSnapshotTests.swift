import Foundation
import Testing
@testable import StellwerkCore

// Shape recorded from Claude Code 2.1.337 (M0 spike), paths anonymized.
private let fullPayload = """
{"session_id":"fb53599c-c175-4317-9431-1af00553009b","cwd":"/Users/example/code/demo",
 "model":{"id":"claude-haiku-5-5","display_name":"Haiku 5.5"},"version":"2.1.337",
 "cost":{"total_cost_usd":2.4134,"total_duration_ms":16550,"total_api_duration_ms":3174,
         "total_lines_added":41,"total_lines_removed":17},
 "context_window":{"total_input_tokens":180000,"total_output_tokens":4123,"context_window_size":1000000,
                   "current_usage":{"input_tokens":2,"output_tokens":4},"used_percentage":62,"remaining_percentage":38},
 "rate_limits":{"five_hour":{"used_percentage":57,"resets_at":1796521800},
                "seven_day":{"used_percentage":64.5,"resets_at":1796864400}},
 "workspace":{"current_dir":"/Users/example/code/demo"}}
"""

@Suite struct StatusLineSnapshotTests {
    @Test func decodesCostTokensContextAndLimits() throws {
        let s = try StatusLineSnapshot.decode(Data(fullPayload.utf8))
        #expect(s.sessionID == "fb53599c-c175-4317-9431-1af00553009b")
        #expect(s.modelID == "claude-haiku-5-5")
        #expect(s.modelDisplayName == "Haiku 5.5")
        #expect(s.totalCostUSD == 2.4134)
        #expect(s.totalInputTokens == 180_000)
        #expect(s.totalOutputTokens == 4123)
        #expect(s.contextUsedPercentage == 62)
        #expect(s.fiveHour == RateLimitWindow(usedPercentage: 57, resetsAt: Date(timeIntervalSince1970: 1_796_521_800)))
        #expect(s.sevenDay == RateLimitWindow(usedPercentage: 64.5, resetsAt: Date(timeIntervalSince1970: 1_796_864_400)))
    }

    @Test func apiKeyAccountHasNoRateLimits() throws {
        let s = try StatusLineSnapshot.decode(Data("""
        {"session_id":"a","cost":{"total_cost_usd":0.5},"context_window":{"total_input_tokens":10,"total_output_tokens":2}}
        """.utf8))
        #expect(s.fiveHour == nil)
        #expect(s.sevenDay == nil)
        #expect(s.totalInputTokens == 10)
        #expect(s.totalOutputTokens == 2)
    }

    @Test func eachWindowMayBeAbsentIndependently() throws {
        let s = try StatusLineSnapshot.decode(Data("""
        {"session_id":"a","rate_limits":{"seven_day":{"used_percentage":70,"resets_at":1796864400}}}
        """.utf8))
        #expect(s.fiveHour == nil)
        #expect(s.sevenDay?.usedPercentage == 70)
    }

    @Test func windowWithoutResetTimeIsIgnored() throws {
        let s = try StatusLineSnapshot.decode(Data("""
        {"session_id":"a","rate_limits":{"five_hour":{"used_percentage":12}}}
        """.utf8))
        #expect(s.fiveHour == nil)
    }

    @Test func beforeFirstResponseThereAreNoTokens() throws {
        let s = try StatusLineSnapshot.decode(Data(#"{"session_id":"a"}"#.utf8))
        #expect(s.totalInputTokens == nil)
        #expect(s.totalCostUSD == nil)
    }

    @Test func missingSessionIDIsRejected() {
        #expect(throws: HookEventError.missingField("session_id")) {
            try StatusLineSnapshot.decode(Data(#"{"cost":{"total_cost_usd":1}}"#.utf8))
        }
    }

    @Test func malformedJSONIsRejected() {
        #expect(throws: HookEventError.invalidJSON) {
            try StatusLineSnapshot.decode(Data("[]".utf8))
        }
    }
}
