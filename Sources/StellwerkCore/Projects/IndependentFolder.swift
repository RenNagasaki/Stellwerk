import Foundation

public enum IndependentFolderError: Error, Equatable {
    case noFreeName(String)
}

/// Folder of an independent session: `<root>/<yyyy-MM-dd>-<slug>`, created exclusively.
public enum IndependentFolder {
    public static let maxSlugLength = 40
    static let maxAttempts = 10_000

    /// Lowercase ASCII letters and digits joined by single `-`; empty results become `session`.
    public static func slug(_ name: String) -> String {
        let folded = name.lowercased()
            .replacingOccurrences(of: "\u{00DF}", with: "ss")
            .folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        var slug = ""
        var pendingDash = false
        for scalar in folded.unicodeScalars {
            if ("a"..."z").contains(scalar) || ("0"..."9").contains(scalar) {
                if pendingDash, !slug.isEmpty { slug.append("-") }
                pendingDash = false
                slug.unicodeScalars.append(scalar)
            } else {
                pendingDash = true
            }
        }
        if slug.count > maxSlugLength {
            slug = String(slug.prefix(maxSlugLength))
            while slug.hasSuffix("-") { slug.removeLast() }
        }
        return slug.isEmpty ? "session" : slug
    }

    /// The day of `date` in `timeZone`, Gregorian, as `yyyy-MM-dd`.
    public static func datePrefix(_ date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Creates `root` if needed and a new session folder in it; an existing name moves on to `-2`, `-3`, ...
    public static func create(root: URL, name: String, date: Date, timeZone: TimeZone) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        let base = "\(datePrefix(date, timeZone: timeZone))-\(slug(name))"
        for attempt in 1...maxAttempts {
            let folder = root.appendingPathComponent(attempt == 1 ? base : "\(base)-\(attempt)", isDirectory: true)
            do {
                // Without intermediates mkdir fails on an existing folder, so two starts never share one.
                try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
                return URL(fileURLWithPath: ProjectPath.standardize(folder.path), isDirectory: true)
            } catch CocoaError.fileWriteFileExists {
                continue
            }
        }
        throw IndependentFolderError.noFreeName(base)
    }
}
