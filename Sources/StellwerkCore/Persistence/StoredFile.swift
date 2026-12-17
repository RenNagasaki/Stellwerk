import Foundation

enum StoredFile {
    /// Renames an undecodable file to `<name>.broken-<yyyyMMdd-HHmmss>` (with `-2`, `-3` on a collision) in its
    /// folder. Returns false when the file could not be moved; the caller must then never overwrite it.
    static func moveAsideBroken(_ fileURL: URL, timeZone: TimeZone, now: Date) -> Bool {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let directory = fileURL.deletingLastPathComponent()
        let base = "\(fileURL.lastPathComponent).broken-\(formatter.string(from: now))"
        let fileManager = FileManager.default
        var target = directory.appendingPathComponent(base)
        var suffix = 2
        while fileManager.fileExists(atPath: target.path) {
            target = directory.appendingPathComponent("\(base)-\(suffix)")
            suffix += 1
        }
        return (try? fileManager.moveItem(at: fileURL, to: target)) != nil
    }
}

/// The `version` key of a stored file; a missing or malformed value reads as nil.
struct StoredVersionHeader: Decodable {
    let version: Int?

    private enum CodingKeys: String, CodingKey {
        case version
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try? c.decodeIfPresent(Int.self, forKey: .version)
    }
}
