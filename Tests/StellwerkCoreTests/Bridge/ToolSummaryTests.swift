import Foundation
import Testing
@testable import StellwerkCore

private func input(_ json: String) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
}

@Suite struct ToolSummaryTests {
    @Test(arguments: [
        ("Bash", #"{"command":"touch marker.txt","description":"Create marker"}"#, "touch marker.txt"),
        ("Read", #"{"file_path":"/Users/example/demo/a.swift"}"#, "/Users/example/demo/a.swift"),
        ("Edit", #"{"file_path":"/Users/example/demo/b.swift","old_string":"x","new_string":"y"}"#, "/Users/example/demo/b.swift"),
        ("Write", #"{"file_path":"/Users/example/demo/c.md","content":"Title"}"#, "/Users/example/demo/c.md"),
        ("NotebookEdit", #"{"notebook_path":"/Users/example/demo/n.ipynb","new_source":"x"}"#, "/Users/example/demo/n.ipynb"),
        ("Grep", #"{"pattern":"func main","path":"/Users/example"}"#, "func main"),
        ("Glob", #"{"pattern":"**/*.swift"}"#, "**/*.swift"),
        ("WebFetch", #"{"url":"https://example.org/docs","prompt":"Summarize"}"#, "https://example.org/docs"),
        ("Task", #"{"description":"Find call sites","prompt":"..."}"#, "Find call sites"),
        ("Agent", #"{"description":"Review the diff","prompt":"..."}"#, "Review the diff"),
    ])
    func eachToolUsesItsField(tool: String, json: String, expected: String) throws {
        #expect(ToolSummary.make(toolName: tool, toolInput: try input(json)) == expected)
    }

    @Test func askUserQuestionUsesTheFirstQuestion() throws {
        let json = #"{"questions":[{"question":"Möchtest du lieber Tee oder Kaffee?","header":"Getränk"},{"question":"Second?"}]}"#
        #expect(ToolSummary.make(toolName: "AskUserQuestion", toolInput: try input(json)) == "Möchtest du lieber Tee oder Kaffee?")
    }

    @Test func askUserQuestionWithoutQuestionsIsNil() throws {
        #expect(ToolSummary.make(toolName: "AskUserQuestion", toolInput: try input(#"{"questions":[]}"#)) == nil)
        #expect(ToolSummary.make(toolName: "AskUserQuestion", toolInput: try input(#"{"questions":"x"}"#)) == nil)
    }

    @Test func multiLineCommandGivesTheFirstNonEmptyLineTrimmed() throws {
        let json = #"{"command":"\n   \n  cd /tmp && ls  \nrm -rf build\n"}"#
        #expect(ToolSummary.make(toolName: "Bash", toolInput: try input(json)) == "cd /tmp && ls")
    }

    @Test func cutsAt120BytesWithoutSplittingAMultiByteCharacter() {
        let command = String(repeating: "a", count: 119) + "ä" + "tail"
        let summary = ToolSummary.make(toolName: "Bash", toolInput: ["command": command])
        #expect(summary == String(repeating: "a", count: 119))
        #expect(summary?.utf8.count == 119)
    }

    @Test func exactly120BytesIsKept() {
        let command = String(repeating: "b", count: 118) + "é"
        #expect(ToolSummary.make(toolName: "Bash", toolInput: ["command": command]) == command)
    }

    @Test func unknownToolIsNil() throws {
        #expect(ToolSummary.make(toolName: "TodoWrite", toolInput: try input(#"{"command":"x"}"#)) == nil)
    }

    @Test func missingWrongTypedOrBlankFieldIsNil() {
        #expect(ToolSummary.make(toolName: "Bash", toolInput: ["description": "no command"]) == nil)
        #expect(ToolSummary.make(toolName: "Read", toolInput: ["file_path": 42]) == nil)
        #expect(ToolSummary.make(toolName: "Bash", toolInput: ["command": " \n\t\n"]) == nil)
        #expect(ToolSummary.make(toolName: "Bash", toolInput: nil) == nil)
    }
}
