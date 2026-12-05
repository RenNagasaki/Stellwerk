import Darwin
import Foundation

/// Replaces the wrapper process with the user's status line command, fed with the same stdin bytes, so Claude
/// Code's cancellation reaches the user's script directly.
public enum StatusLineExec {
    public struct Prepared: Sendable {
        public let argv: [String]
        /// Unlinked temp file holding the stdin bytes, positioned at offset 0. Owned by the caller.
        public let stdinFD: Int32
    }

    public static let shellPath = "/bin/sh"

    /// Nil when the command is Stellwerk's own wrapper.
    public static func prepare(
        command: String,
        stdin: Data,
        directory: String = NSTemporaryDirectory()
    ) throws -> Prepared? {
        guard !StatusLineSetting.isWrapper(command) else { return nil }
        var template = Array((directory as NSString).appendingPathComponent("stellwerk-statusline.XXXXXX").utf8CString)
        let fd = template.withUnsafeMutableBufferPointer { mkstemp($0.baseAddress!) }
        guard fd >= 0 else { throw BridgeSocketError.system(call: "mkstemp", errno: errno) }
        let path = String(decoding: template.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
        unlink(path)
        do {
            try writeAll(fd, stdin)
        } catch {
            close(fd)
            throw error
        }
        guard lseek(fd, 0, SEEK_SET) == 0 else {
            let code = errno
            close(fd)
            throw BridgeSocketError.system(call: "lseek", errno: code)
        }
        return Prepared(argv: ["sh", "-c", command], stdinFD: fd)
    }

    /// Only returns when `execv` fails.
    public static func exec(_ prepared: Prepared) -> Int32 {
        guard dup2(prepared.stdinFD, STDIN_FILENO) >= 0 else { return errno }
        close(prepared.stdinFD)
        var arguments = prepared.argv.map { strdup($0) }
        arguments.append(nil)
        execv(shellPath, arguments)
        return errno
    }

    private static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { (buffer: UnsafeRawBufferPointer) in
            var offset = 0
            while offset < buffer.count {
                let written = write(fd, buffer.baseAddress! + offset, buffer.count - offset)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw BridgeSocketError.system(call: "write", errno: errno)
                }
                offset += written
            }
        }
    }
}
