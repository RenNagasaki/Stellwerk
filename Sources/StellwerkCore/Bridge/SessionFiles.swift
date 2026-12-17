import Darwin
import Foundation

/// The app's temp folder: `<pid>.sock` and `<pid>-<token>.settings.json` per running app instance.
public struct SessionFiles: Equatable, Sendable {
    public static var defaultDirectory: String {
        (NSTemporaryDirectory() as NSString).appendingPathComponent("stellwerk")
    }

    public let directory: String
    public let pid: Int32

    public init(directory: String = SessionFiles.defaultDirectory, pid: Int32 = getpid()) {
        self.directory = directory
        self.pid = pid
    }

    public var socketPath: String { path("\(pid).sock") }

    public func settingsPath(token: String) -> String { path("\(pid)-\(token).settings.json") }

    /// Creates the folder with mode 0700, or tightens an existing one to 0700.
    public func prepareDirectory() throws {
        try FileManager.default.createDirectory(
            atPath: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory)
    }

    /// Writes the settings file with mode 0600 and returns its path.
    @discardableResult
    public func writeSettings(_ data: Data, token: String) throws -> String {
        let path = settingsPath(token: token)
        guard FileManager.default.createFile(atPath: path, contents: data, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: path])
        }
        return path
    }

    public func removeSettings(token: String) {
        unlink(settingsPath(token: token))
    }

    /// Removes the files of this pid (socket and settings files).
    public func removeOwnFiles() {
        for name in entries() where Self.pid(of: name) == pid {
            unlink(path(name))
        }
    }

    /// Removes files whose pid is not alive; returns the removed names, sorted.
    @discardableResult
    public func removeStale(isAlive: (Int32) -> Bool = SessionFiles.processIsAlive) -> [String] {
        var removed: [String] = []
        for name in entries() {
            guard let owner = Self.pid(of: name), owner != pid, !isAlive(owner) else { continue }
            if unlink(path(name)) == 0 { removed.append(name) }
        }
        return removed.sorted()
    }

    public static func processIsAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    static func pid(of name: String) -> Int32? {
        let digits = name.prefix(while: \.isASCIIDigit)
        guard !digits.isEmpty, name.dropFirst(digits.count).first.map({ $0 == "." || $0 == "-" }) == true else {
            return nil
        }
        return Int32(digits)
    }

    private func entries() -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
    }

    private func path(_ name: String) -> String {
        (directory as NSString).appendingPathComponent(name)
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
