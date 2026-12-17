import Foundation
import Testing
@testable import StellwerkCore

@Suite struct TranscriptUsageReaderTests {
    @Test func sumsTheFourKindsAndCountsEachMessageOnce() {
        var reader = TranscriptUsageReader()
        reader.consume(Data(TranscriptFixtures.main.utf8))
        #expect(reader.total == TranscriptFixtures.mainUsage)
        #expect(reader.usages.count == 3)
    }

    @Test func aRepeatedIdReplacesTheEarlierUsage() {
        var reader = TranscriptUsageReader()
        reader.consume(Data((TranscriptFixtures.assistant("a", output: 5) + TranscriptFixtures.assistant("a", output: 9)).utf8))
        #expect(reader.total == TokenUsage(input: 1, output: 9, cacheWrite: 0, cacheRead: 0))
    }

    @Test func aLineOverThreeReadsCountsOnceItIsComplete() {
        let line = Data(TranscriptFixtures.assistant("a", input: 7, output: 3).utf8)
        let third = line.count / 3
        var reader = TranscriptUsageReader()
        reader.consume(line.prefix(third))
        reader.consume(line.dropFirst(third).prefix(third))
        #expect(!reader.hasData)
        reader.consume(line.dropFirst(2 * third))
        #expect(reader.total == TokenUsage(input: 7, output: 3, cacheWrite: 0, cacheRead: 0))
    }

    @Test func aCharacterSplitAtAChunkBorderStillDecodes() {
        let text = "{\"type\":\"assistant\",\"message\":{\"id\":\"ä-1\",\"content\":\"Grüße\",\"usage\":{\"input_tokens\":4}}}\n"
        let bytes = Data(text.utf8)
        let split = bytes.firstIndex(of: 0xC3)! + 1
        var reader = TranscriptUsageReader()
        reader.consume(bytes.prefix(split))
        reader.consume(bytes.dropFirst(split))
        #expect(reader.usages["ä-1"] == TokenUsage(input: 4, output: 0, cacheWrite: 0, cacheRead: 0))
    }

    @Test func ignoresInvalidLinesAndOtherEntries() {
        let text = "not json\n{\"type\":\"user\",\"message\":{\"id\":\"u\",\"usage\":{\"input_tokens\":50}}}\n"
            + "{\"type\":\"system\",\"subtype\":\"compact_boundary\"}\n{\"type\":\"assistant\"\n"
            + TranscriptFixtures.assistant("a", input: 2, output: 3)
        var reader = TranscriptUsageReader()
        reader.consume(Data(text.utf8))
        #expect(reader.total == TokenUsage(input: 2, output: 3, cacheWrite: 0, cacheRead: 0))
    }

    @Test func assistantLinesWithoutUsageGiveNoData() {
        var reader = TranscriptUsageReader()
        reader.consume(Data("{\"type\":\"assistant\",\"message\":{\"id\":\"a\",\"content\":\"hi\"}}\n".utf8))
        #expect(!reader.hasData)
        #expect(reader.total == .zero)
    }

    @Test func emptyInputGivesNoData() {
        var reader = TranscriptUsageReader()
        reader.consume(Data())
        #expect(!reader.hasData)
    }

    @Test func skipsAnOversizeLineAndCountsTheNext() {
        let oversize = "{\"type\":\"assistant\",\"message\":{\"id\":\"big\",\"content\":\"" + String(repeating: "x", count: 300)
            + "\",\"usage\":{\"input_tokens\":100}}}\n"
        let bytes = Data((oversize + TranscriptFixtures.assistant("small", input: 2)).utf8)
        var reader = TranscriptUsageReader(maxLineBytes: 200)
        reader.consume(bytes.prefix(120))
        reader.consume(bytes.dropFirst(120).prefix(120))
        reader.consume(bytes.dropFirst(240))
        #expect(reader.usages.keys.sorted() == ["small"])
    }
}
