import Foundation

public enum DesignLinkWriteFailure: Equatable, Sendable {
    case folderMissing
    case claudeFolderBlocked
    case notWritable
    case excludeNotWritable
    case io(Int32)
}

public enum DesignLinkWriteResult: Equatable, Sendable {
    case written(URL)
    case alreadyExists
    case invalidURL
    case failed(DesignLinkWriteFailure)
}

/// Creates `.claude/design.json` once; an existing entry is never touched, missing parents are never recreated.
public enum DesignLinkWriter {
    public static func write(_ text: String, to location: DesignLinkLocation) -> DesignLinkWriteResult {
        guard let url = DesignLink.artifactURL(text) else { return .invalidURL }
        let link = text.trimmingCharacters(in: .whitespacesAndNewlines)

        var info = stat()
        guard stat(location.root, &info) == 0, info.st_mode & S_IFMT == S_IFDIR else {
            return .failed(.folderMissing)
        }
        let claudeFolder = location.claudeFolder
        let claudeFolderExists: Bool
        if lstat(claudeFolder, &info) == 0 {
            guard info.st_mode & S_IFMT == S_IFDIR else { return .failed(.claudeFolderBlocked) }
            claudeFolderExists = true
        } else if errno == ENOENT {
            claudeFolderExists = false
        } else {
            return .failed(failure(errno))
        }
        if claudeFolderExists {
            if lstat(location.linkFile, &info) == 0 { return .alreadyExists }
            guard errno == ENOENT else { return .failed(failure(errno)) }
        }

        if let excludeFile = location.excludeFile, !addExcludeLine(to: excludeFile) {
            return .failed(.excludeNotWritable)
        }

        if !claudeFolderExists, mkdir(claudeFolder, 0o755) != 0, errno != EEXIST {
            return .failed(failure(errno))
        }
        let fd = open(location.linkFile, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else {
            return errno == EEXIST ? .alreadyExists : .failed(failure(errno))
        }
        let bytes = Array(#"{"url": "#.utf8) + jsonStringLiteral(link) + Array("}\n".utf8)
        let error = writeAll(fd, bytes)
        close(fd)
        if let error {
            unlink(location.linkFile)
            return .failed(failure(error))
        }
        return .written(url)
    }

    /// True when the exclude file holds the line afterwards.
    private static func addExcludeLine(to excludeFile: String) -> Bool {
        let existing: Data
        if FileManager.default.fileExists(atPath: excludeFile) {
            guard let data = FileManager.default.contents(atPath: excludeFile) else { return false }
            existing = data
        } else {
            let infoFolder = (excludeFile as NSString).deletingLastPathComponent
            if mkdir(infoFolder, 0o755) != 0, errno != EEXIST { return false }
            existing = Data()
        }
        let lines = String(decoding: existing, as: UTF8.self).split(whereSeparator: \.isNewline)
        if lines.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines) == DesignLink.excludeLine }) {
            return true
        }
        let separator = existing.last.map { $0 == UInt8(ascii: "\n") ? "" : "\n" } ?? ""
        let fd = open(excludeFile, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o644)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        return writeAll(fd, Array((separator + DesignLink.excludeLine + "\n").utf8)) == nil
    }

    /// The errno of a failed write, nil when every byte was written.
    private static func writeAll(_ fd: Int32, _ bytes: [UInt8]) -> Int32? {
        var offset = 0
        while offset < bytes.count {
            let count = bytes[offset...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if count < 0 {
                if errno == EINTR { continue }
                return errno
            }
            offset += count
        }
        return nil
    }

    private static func failure(_ code: Int32) -> DesignLinkWriteFailure {
        switch code {
        case EACCES, EPERM, EROFS: .notWritable
        case ENOENT: .folderMissing
        default: .io(code)
        }
    }

    /// `"` and `\` escaped, control characters as escapes, `/` and non-ASCII unescaped.
    static func jsonStringLiteral(_ text: String) -> [UInt8] {
        var out: [UInt8] = [UInt8(ascii: "\"")]
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "\""): out += Array(#"\""#.utf8)
            case UInt8(ascii: "\\"): out += Array(#"\\"#.utf8)
            case 0x08: out += Array(#"\b"#.utf8)
            case 0x09: out += Array(#"\t"#.utf8)
            case 0x0A: out += Array(#"\n"#.utf8)
            case 0x0C: out += Array(#"\f"#.utf8)
            case 0x0D: out += Array(#"\r"#.utf8)
            case 0..<0x20: out += Array(String(format: "\\u%04x", byte).utf8)
            default: out.append(byte)
            }
        }
        out.append(UInt8(ascii: "\""))
        return out
    }
}
