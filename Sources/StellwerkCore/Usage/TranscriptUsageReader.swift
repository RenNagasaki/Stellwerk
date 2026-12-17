import Foundation

/// Collects the usage of assistant entries from appended bytes of a Claude Code transcript (JSON lines, an
/// undocumented format: docs/m0-spike.md > Session usage from transcripts).
public struct TranscriptUsageReader: Sendable {
    public static let defaultMaxLineBytes = 64 << 20

    /// Usage per `message.id`; a repeated id replaces the earlier entry.
    public private(set) var usages: [String: TokenUsage] = [:]
    private var pending = Data()
    private var skippingOversizeLine = false
    private let maxLineBytes: Int

    public init(maxLineBytes: Int = TranscriptUsageReader.defaultMaxLineBytes) {
        self.maxLineBytes = maxLineBytes
    }

    public var hasData: Bool { !usages.isEmpty }

    public var total: TokenUsage { usages.values.reduce(.zero, +) }

    public mutating func consume(_ data: Data) {
        var start = data.startIndex
        while let newline = data[start...].firstIndex(of: 0x0A) {
            let piece = data[start..<newline]
            if skippingOversizeLine {
                skippingOversizeLine = false
            } else if pending.count + piece.count <= maxLineBytes {
                pending.append(piece)
                handle(line: pending)
            }
            pending.removeAll(keepingCapacity: true)
            start = data.index(after: newline)
        }
        guard !skippingOversizeLine else { return }
        let rest = data[start...]
        if pending.count + rest.count > maxLineBytes {
            pending.removeAll()
            skippingOversizeLine = true
        } else {
            pending.append(rest)
        }
    }

    private static let assistantMarker = Data("\"assistant\"".utf8)

    private mutating func handle(line: Data) {
        guard line.range(of: Self.assistantMarker) != nil,
              let entry = try? JSONDecoder().decode(Entry.self, from: line),
              entry.type == "assistant",
              let id = entry.message?.id, !id.isEmpty,
              let usage = entry.message?.usage
        else { return }
        usages[id] = TokenUsage(
            input: usage.input_tokens ?? 0,
            output: usage.output_tokens ?? 0,
            cacheWrite: usage.cache_creation_input_tokens ?? 0,
            cacheRead: usage.cache_read_input_tokens ?? 0
        )
    }

    private struct Entry: Decodable {
        struct Message: Decodable {
            let id: String?
            let usage: Usage?
        }
        struct Usage: Decodable {
            let input_tokens: Int?
            let output_tokens: Int?
            let cache_creation_input_tokens: Int?
            let cache_read_input_tokens: Int?
        }
        let type: String?
        let message: Message?
    }
}
