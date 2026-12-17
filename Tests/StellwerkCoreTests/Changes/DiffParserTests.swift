import Foundation
import StellwerkCore
import Testing

@Suite struct NumstatParserTests {
    private static let zero40 = String(repeating: "0", count: 40)
    private static let one40 = String(repeating: "1", count: 40)

    private func raw(_ old: String, _ new: String, _ status: String) -> String {
        ":\(old) \(new) \(Self.one40) \(Self.zero40) \(status)"
    }

    @Test func rawAndNumstatGiveKindsAndCounts() {
        let records = [
            raw("100644", "100644", "M"), "m.txt",
            raw("000000", "100644", "A"), "new file.txt",
            raw("100644", "000000", "D"), "gone.txt",
            raw("100644", "100644", "R087"), "old\tname.txt", "Übersicht.txt",
            raw("100644", "100644", "M"), "bin.dat",
            raw("160000", "160000", "M"), "sub",
            raw("100644", "120000", "T"), "link",
            "2\t1\tm.txt", "3\t0\tnew file.txt", "0\t1\tgone.txt", "1\t1\t", "old\tname.txt", "Übersicht.txt",
            "-\t-\tbin.dat", "1\t1\tsub", "1\t1\tlink",
        ]
        let data = Data((records.joined(separator: "\0") + "\0").utf8)

        #expect(NumstatParser.parse(data) == [
            FileChange(path: "m.txt", change: .modified, added: 2, deleted: 1),
            FileChange(path: "new file.txt", change: .added, added: 3, deleted: 0),
            FileChange(path: "gone.txt", change: .deleted, added: 0, deleted: 1),
            FileChange(path: "Übersicht.txt", oldPath: "old\tname.txt", change: .renamed, added: 1, deleted: 1),
            FileChange(path: "bin.dat", change: .modified, isBinary: true, added: 0, deleted: 0),
            FileChange(path: "sub", change: .modified, added: 1, deleted: 1),
            FileChange(path: "link", change: .modified, added: 1, deleted: 1),
        ])
    }

    @Test func plainNumstatWithoutRawRecords() {
        let data = Data("4\t2\ta b.txt\0-\t-\timg.png\0" .utf8) + Data("0\t0\t\0from.txt\0to.txt\0".utf8)

        #expect(NumstatParser.parse(data) == [
            FileChange(path: "a b.txt", change: .modified, added: 4, deleted: 2),
            FileChange(path: "img.png", change: .modified, isBinary: true, added: 0, deleted: 0),
            FileChange(path: "to.txt", oldPath: "from.txt", change: .renamed, added: 0, deleted: 0),
        ])
    }

    @Test func emptyOutputHasNoChanges() {
        #expect(NumstatParser.parse(Data()) == [])
    }
}

@Suite struct UnifiedDiffTests {
    @Test func twoHunksWithLineNumbersAndCounts() {
        let text = """
        diff --git a/src/main.swift b/src/main.swift
        index 1111111..2222222 100644
        --- a/src/main.swift
        +++ b/src/main.swift
        @@ -1,3 +1,3 @@ func main()
         let a = 1
        -let b = 2
        +let b = 3
         let c = 4
        @@ -10,2 +10,3 @@
         x
        +y
         z
        \\ No newline at end of file

        """

        let diff = UnifiedDiff.parse(text)

        #expect(diff.change == FileChange(path: "src/main.swift", change: .modified, added: 2, deleted: 1))
        #expect(diff.truncated == false)
        #expect(diff.hunks.map(\.header) == ["@@ -1,3 +1,3 @@ func main()", "@@ -10,2 +10,3 @@"])
        #expect(diff.hunks.map { [$0.oldStart, $0.oldCount, $0.newStart, $0.newCount] } == [[1, 3, 1, 3], [10, 2, 10, 3]])
        #expect(diff.hunks[1].lines == [
            DiffLine(kind: .context, text: "x", oldLine: 10, newLine: 10),
            DiffLine(kind: .added, text: "y", oldLine: nil, newLine: 11),
            DiffLine(kind: .context, text: "z", oldLine: 11, newLine: 12),
            DiffLine(kind: .noNewline, text: " No newline at end of file", oldLine: nil, newLine: nil),
        ])
    }

    @Test func newFileWithAQuotedTabName() {
        let text = """
        diff --git "a/tab\\there.txt" "b/tab\\there.txt"
        new file mode 100644
        index 0000000..1111111
        --- /dev/null
        +++ "b/tab\\there.txt"
        @@ -0,0 +1 @@
        +hello

        """

        let diff = UnifiedDiff.parse(text)

        #expect(diff.change == FileChange(path: "tab\there.txt", change: .added, added: 1, deleted: 0))
        #expect(diff.hunks.first?.lines == [DiffLine(kind: .added, text: "hello", oldLine: nil, newLine: 1)])
    }

    @Test func deletedFileWithSpaceAndNonASCIIName() {
        let text = "diff --git a/my notes ä.txt b/my notes ä.txt\ndeleted file mode 100644\nindex 1..0\n"
            + "--- a/my notes ä.txt\t\n+++ /dev/null\n@@ -1,2 +0,0 @@\n-one\n-two\n"

        #expect(UnifiedDiff.parse(text).change == FileChange(path: "my notes ä.txt", change: .deleted, added: 0, deleted: 2))
    }

    @Test func octalEscapesDecodeToUTF8() {
        let text = "diff --git \"a/caf\\303\\251.txt\" \"b/caf\\303\\251.txt\"\nnew file mode 100644\n"
            + "--- /dev/null\n+++ \"b/caf\\303\\251.txt\"\n@@ -0,0 +1 @@\n+x\n"

        #expect(UnifiedDiff.parse(text).change.path == "café.txt")
    }

    @Test func pureRenameHasNoHunks() {
        let text = """
        diff --git a/old name.txt b/new name.txt
        similarity index 100%
        rename from old name.txt
        rename to new name.txt

        """

        #expect(UnifiedDiff.parse(text) == FileDiff(
            change: FileChange(path: "new name.txt", oldPath: "old name.txt", change: .renamed, added: 0, deleted: 0),
            hunks: [], truncated: false
        ))
    }

    @Test func binaryFilesAreFlagged() {
        let added = "diff --git a/img one.png b/img one.png\nnew file mode 100644\nindex 0..1\n"
            + "Binary files /dev/null and b/img one.png differ\n"
        let modified = "diff --git a/x.bin b/x.bin\nindex 1..2 100644\nBinary files a/x.bin and b/x.bin differ\n"

        #expect(UnifiedDiff.parse(added).change == FileChange(path: "img one.png", change: .added, isBinary: true,
                                                              added: 0, deleted: 0))
        #expect(UnifiedDiff.parse(modified).change == FileChange(path: "x.bin", change: .modified, isBinary: true,
                                                                 added: 0, deleted: 0))
    }

    @Test func gitlinkShowsBothCommits() {
        let old = String(repeating: "a", count: 40)
        let new = String(repeating: "b", count: 40)
        let text = "diff --git a/sub b/sub\nindex aaaaaaa..bbbbbbb 160000\n--- a/sub\n+++ b/sub\n@@ -1 +1 @@\n"
            + "-Subproject commit \(old)\n+Subproject commit \(new)\n"

        let diff = UnifiedDiff.parse(text)

        #expect(diff.change == FileChange(path: "sub", change: .modified, added: 1, deleted: 1))
        #expect(diff.hunks.first?.lines.map(\.text) == ["Subproject commit \(old)", "Subproject commit \(new)"])
    }

    @Test func linesBeyondTheCapAreCountedButNotKept() {
        let body = (1...3500).map { "+line \($0)" }.joined(separator: "\n")
        let text = "diff --git a/big.txt b/big.txt\nnew file mode 100644\n--- /dev/null\n+++ b/big.txt\n"
            + "@@ -0,0 +1,3500 @@\n" + body + "\n"

        let diff = UnifiedDiff.parse(text)
        let atCap = UnifiedDiff.parse(text, maxLines: 3500)

        #expect(diff.truncated)
        #expect(diff.hunks.flatMap(\.lines).count == 3000)
        #expect(diff.hunks.flatMap(\.lines).last?.text == "line 3000")
        #expect(diff.change.added == 3500)
        #expect(atCap.truncated == false)
        #expect(atCap.hunks.flatMap(\.lines).count == 3500)
    }

    @Test func emptyContextLineInsideAHunk() {
        let text = "diff --git a/a b/a\n--- a/a\n+++ b/a\n@@ -1,3 +1,3 @@\n x\n\n-y\n+z\n"

        let lines = UnifiedDiff.parse(text).hunks.first?.lines

        #expect(lines?.map(\.kind) == [.context, .context, .deleted, .added])
        #expect(lines?[1] == DiffLine(kind: .context, text: "", oldLine: 2, newLine: 2))
    }
}
