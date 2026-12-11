import Foundation
@testable import Stellwerk
import SwiftUI
import Testing

@Suite("Accessibility")
struct AccessibilityTests {
    private static let appSources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/StellwerkApp", isDirectory: true)

    /// "file:line: text" of every animation call; `withAnimation` also without a parenthesis (trailing closure).
    static func animationCalls(in text: String, file: String) -> [String] {
        let calls = [
            "withAnimation", ".animation(", ".transition(", "phaseAnimator", "keyframeAnimator", "repeatForever",
            "withTransaction", ".transaction(", ".transaction {", "TimelineView(.animation",
        ]
        return text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().compactMap { index, line in
            calls.contains { line.contains($0) } ? "\(file):\(index + 1): \(line.trimmingCharacters(in: .whitespaces))" : nil
        }
    }

    @Test func scanFindsEachAnimationCall() {
        let source = """
        Text("a").animation(.default, value: x)
        withAnimation { x = 1 }
        Text("b").transition(.opacity)
        Text("c").motionAnimation(.default, value: x)
        Text("d").phaseAnimator([0, 1]) { $0.opacity($1) }
        Text("e").keyframeAnimator(initialValue: 0) { $0.opacity($1) } keyframes: { _ in }
        let pulse = Animation.easeIn.repeatForever()
        withTransaction(Transaction()) { x = 2 }
        Text("f").transaction { $0.animation = nil }
        TimelineView(.animation) { _ in Text("g") }
        """
        #expect(Self.animationCalls(in: source, file: "View.swift").count == 9)
    }

    @Test func noAnimationOutsideMotion() throws {
        let files = try FileManager.default.contentsOfDirectory(at: Self.appSources, includingPropertiesForKeys: nil)
        let swift = files.filter { $0.pathExtension == "swift" }
        #expect(swift.contains { $0.lastPathComponent == "Motion.swift" })
        var hits: [String] = []
        for file in swift where file.lastPathComponent != "Motion.swift" {
            hits += Self.animationCalls(in: try String(contentsOf: file, encoding: .utf8), file: file.lastPathComponent)
        }
        #expect(hits == [])
    }

    @Test func reduceMotionDropsTheAnimation() {
        #expect(Motion.animation(.easeInOut, reduceMotion: true) == nil)
        #expect(Motion.animation(.easeInOut, reduceMotion: false) == .easeInOut)
    }
}
