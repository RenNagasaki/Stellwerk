import Foundation
@testable import StellwerkCore

/// Trimmed from transcripts recorded with Claude Code 2.1.340 (docs/m0-spike.md > Session usage from
/// transcripts): every usage, duplicate id and entry type kept, content and ids anonymized.
enum TranscriptFixtures {
    static let main = """
    {"type":"user","isSidechain":false,"message":{"role":"user","content":"Reply with the word pong."}}
    {"type":"assistant","isSidechain":false,"message":{"id":"msg_0001","model":"claude-haiku-5-5","role":"assistant","usage":{"input_tokens":2,"cache_creation_input_tokens":30646,"cache_read_input_tokens":21316,"output_tokens":273}}}
    {"type":"assistant","isSidechain":false,"message":{"id":"msg_0001","model":"claude-haiku-5-5","role":"assistant","usage":{"input_tokens":2,"cache_creation_input_tokens":30646,"cache_read_input_tokens":21316,"output_tokens":273}}}
    {"type":"assistant","isSidechain":false,"message":{"id":"msg_0002","model":"claude-haiku-5-5","role":"assistant","usage":{"input_tokens":2,"cache_creation_input_tokens":699,"cache_read_input_tokens":51962,"output_tokens":218}}}
    {"type":"assistant","isSidechain":false,"message":{"id":"msg_0002","model":"claude-haiku-5-5","role":"assistant","usage":{"input_tokens":2,"cache_creation_input_tokens":699,"cache_read_input_tokens":51962,"output_tokens":218}}}
    {"type":"system","subtype":"compact_boundary","isSidechain":false}
    {"type":"assistant","isSidechain":false,"message":{"id":"msg_0003","model":"claude-haiku-5-5","role":"assistant","usage":{"input_tokens":2,"cache_creation_input_tokens":32260,"cache_read_input_tokens":21316,"output_tokens":407}}}
    {"type":"assistant","isSidechain":false,"message":{"id":"msg_0003","model":"claude-haiku-5-5","role":"assistant","usage":{"input_tokens":2,"cache_creation_input_tokens":32260,"cache_read_input_tokens":21316,"output_tokens":407}}}

    """

    static let mainUsage = TokenUsage(input: 6, output: 898, cacheWrite: 63605, cacheRead: 94594)

    static let subagent = """
    {"type":"user","isSidechain":true,"message":{"role":"user","content":"Reply with the word pong."}}
    {"type":"assistant","isSidechain":true,"message":{"id":"msg_0101","model":"claude-haiku-5-5","role":"assistant","usage":{"input_tokens":2,"cache_creation_input_tokens":32450,"cache_read_input_tokens":0,"output_tokens":88}}}
    {"type":"assistant","isSidechain":true,"message":{"id":"msg_0102","model":"claude-haiku-5-5","role":"assistant","usage":{"input_tokens":2,"cache_creation_input_tokens":7017,"cache_read_input_tokens":32450,"output_tokens":281}}}
    {"type":"assistant","isSidechain":true,"message":{"id":"msg_0102","model":"claude-haiku-5-5","role":"assistant","usage":{"input_tokens":2,"cache_creation_input_tokens":7017,"cache_read_input_tokens":32450,"output_tokens":281}}}

    """

    static let subagentUsage = TokenUsage(input: 4, output: 369, cacheWrite: 39467, cacheRead: 32450)

    static func assistant(_ id: String, input: Int = 1, output: Int = 1, cacheWrite: Int = 0, cacheRead: Int = 0) -> String {
        "{\"type\":\"assistant\",\"message\":{\"id\":\"\(id)\",\"usage\":{\"input_tokens\":\(input),"
            + "\"cache_creation_input_tokens\":\(cacheWrite),\"cache_read_input_tokens\":\(cacheRead),"
            + "\"output_tokens\":\(output)}}}\n"
    }
}
