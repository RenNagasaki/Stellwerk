import Darwin
import Foundation
@testable import StellwerkCore

/// A fresh folder under /tmp: the per-user temp folder can be too long for a Unix socket path (104 bytes).
final class TempFolder {
    let path: String

    init() {
        var template = Array("/tmp/swt.XXXXXX".utf8CString)
        let result = template.withUnsafeMutableBufferPointer { mkdtemp($0.baseAddress!) }
        precondition(result != nil, "mkdtemp failed")
        let created = String(decoding: template.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
        path = (created as NSString).resolvingSymlinksInPath
    }

    deinit {
        try? FileManager.default.removeItem(atPath: path)
    }

    func url(_ relative: String) -> String {
        (path as NSString).appendingPathComponent(relative)
    }

    @discardableResult
    func makeDirectory(_ relative: String) -> String {
        let target = url(relative)
        try! FileManager.default.createDirectory(atPath: target, withIntermediateDirectories: true)
        return target
    }

    @discardableResult
    func write(_ relative: String, _ text: String, mode: Int = 0o644) -> String {
        let target = url(relative)
        try! FileManager.default.createDirectory(
            atPath: (target as NSString).deletingLastPathComponent, withIntermediateDirectories: true
        )
        FileManager.default.createFile(atPath: target, contents: Data(text.utf8), attributes: [.posixPermissions: mode])
        return target
    }

    func exists(_ relative: String) -> Bool {
        FileManager.default.fileExists(atPath: url(relative))
    }
}

/// Collects `count` messages, or what arrived when `limit` runs out.
func collect(_ stream: AsyncStream<RoutedMessage>, count: Int, within limit: Duration = .seconds(5)) async -> [RoutedMessage] {
    let received = Received()
    await withTaskGroup(of: Void.self) { group in
        group.addTask {
            for await message in stream {
                if received.append(message) >= count { return }
            }
        }
        group.addTask {
            try? await Task.sleep(for: limit)
        }
        await group.next()
        group.cancelAll()
    }
    return received.all
}

private final class Received: @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [RoutedMessage] = []

    func append(_ message: RoutedMessage) -> Int {
        lock.withLock {
            messages.append(message)
            return messages.count
        }
    }

    var all: [RoutedMessage] { lock.withLock { messages } }
}
