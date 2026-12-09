import Testing
@testable import StellwerkCore

struct DroppedPathsTests {
    @Test(arguments: [
        ("/tmp/shot.png", "/tmp/shot.png "),
        ("/tmp/Screen Shot 1.png", #"/tmp/Screen\ Shot\ 1.png "#),
        ("/tmp/it's.png", #"/tmp/it\'s.png "#),
        ("/tmp/say \"hi\".png", #"/tmp/say\ \"hi\".png "#),
        ("/tmp/$HOME&(x)!*.png", #"/tmp/\$HOME\&\(x\)\!\*.png "#),
        ("/tmp/a`b`.png", #"/tmp/a\`b\`.png "#),
        ("/tmp/a\\b.png", #"/tmp/a\\b.png "#),
        ("/tmp/semi;pipe|<>?~#.png", ##"/tmp/semi\;pipe\|\<\>\?\~\#.png "##),
        ("/tmp/v1+2,a@b:c%d=e.png", "/tmp/v1+2,a@b:c%d=e.png "),
        ("/tmp/B\u{00E4}r.png", "/tmp/B\u{00E4}r.png "),
        ("/tmp/Ba\u{0308}r.png", "/tmp/Ba\u{0308}r.png "),
        ("/tmp/\u{65E5}\u{672C}.png", "/tmp/\u{65E5}\u{672C}.png "),
    ])
    func escapesOnePath(path: String, expected: String) {
        #expect(DroppedPaths.text(for: [path]) == expected)
    }

    @Test func joinsSeveralPathsInOrder() {
        #expect(DroppedPaths.text(for: ["/b c.png", "/a.png"]) == #"/b\ c.png /a.png "#)
    }

    @Test func leavesOutPathsWithControlCharacters() {
        let paths = ["/tmp/line\nbreak.png", "/ok.png", "/tmp/esc\u{1B}[201~.png", "/tmp/tab\t.png", "/tmp/del\u{7F}"]
        #expect(DroppedPaths.text(for: paths) == "/ok.png ")
    }

    @Test func leavesOutC1ControlCharacters() {
        #expect(DroppedPaths.text(for: ["/tmp/c1\u{9B}x.png"]) == nil)
    }

    @Test func nothingLeftGivesNil() {
        #expect(DroppedPaths.text(for: []) == nil)
        #expect(DroppedPaths.text(for: ["/a\nb", ""]) == nil)
    }
}
