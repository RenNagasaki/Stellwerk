import Foundation

public enum GroupColor: String, CaseIterable, Codable, Sendable {
    case blue
    case amber
    case green
    case red
    case violet
    case grey

    /// 0xRRGGBB
    public var rgb: UInt32 {
        switch self {
        case .blue: 0x7DB3FF
        case .amber: 0xF5A623
        case .green: 0x6FCF97
        case .red: 0xFF8A80
        case .violet: 0xB39DFF
        case .grey: 0x9AA3B2
        }
    }

    /// The least used palette colour, earliest in palette order on a tie, so colours wrap after six groups.
    public static func nextUnused(in groups: [SessionGroup]) -> GroupColor {
        var uses: [GroupColor: Int] = [:]
        for group in groups { uses[group.color, default: 0] += 1 }
        return allCases.min { uses[$0, default: 0] < uses[$1, default: 0] } ?? .blue
    }
}

/// Where a group comes from. A manual group made from a folder group keeps that folder, so detecting the
/// folder again turns it back instead of adding a duplicate.
public enum GroupOrigin: Hashable, Sendable {
    case manual(formerFolder: String?)
    /// `customName` is set once the user renamed the group; the scan then leaves the name alone.
    case folder(path: String, repoCount: Int, customName: Bool)

    public static let plain = GroupOrigin.manual(formerFolder: nil)
}

extension GroupOrigin: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, path, repoCount, customName, formerFolder
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try? c.decodeIfPresent(String.self, forKey: .kind)
        if kind == "folder", let path = try? c.decodeIfPresent(String.self, forKey: .path), !path.isEmpty {
            self = .folder(
                path: path,
                repoCount: (try? c.decodeIfPresent(Int.self, forKey: .repoCount)) ?? 0,
                customName: (try? c.decodeIfPresent(Bool.self, forKey: .customName)) ?? false
            )
            return
        }
        let former = try? c.decodeIfPresent(String.self, forKey: .formerFolder)
        self = .manual(formerFolder: former?.isEmpty == false ? former : nil)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .manual(let formerFolder):
            try c.encode("manual", forKey: .kind)
            try c.encodeIfPresent(formerFolder, forKey: .formerFolder)
        case let .folder(path, repoCount, customName):
            try c.encode("folder", forKey: .kind)
            try c.encode(path, forKey: .path)
            try c.encode(repoCount, forKey: .repoCount)
            try c.encode(customName, forKey: .customName)
        }
    }
}

public struct SessionGroup: Equatable, Sendable, Identifiable {
    public let id: GroupID
    public var name: String
    public var color: GroupColor
    public var origin: GroupOrigin

    public init(id: GroupID = GroupID(), name: String, color: GroupColor, origin: GroupOrigin = .plain) {
        self.id = id
        self.name = name
        self.color = color
        self.origin = origin
    }

    /// The detected folder of a folder group; nil for manual groups.
    public var folderPath: String? {
        if case .folder(let path, _, _) = origin { return path }
        return nil
    }

    public var isFolderGroup: Bool { folderPath != nil }
}

extension SessionGroup: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, color, origin
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(GroupID.self, forKey: .id) ?? GroupID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        color = c.decodeLenient(GroupColor.self, forKey: .color, default: .blue)
        origin = (try? c.decodeIfPresent(GroupOrigin.self, forKey: .origin)) ?? .plain
    }
}
