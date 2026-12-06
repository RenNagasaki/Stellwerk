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

public struct SessionGroup: Equatable, Sendable, Identifiable {
    public let id: GroupID
    public var name: String
    public var color: GroupColor

    public init(id: GroupID = GroupID(), name: String, color: GroupColor) {
        self.id = id
        self.name = name
        self.color = color
    }
}

extension SessionGroup: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, color
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(GroupID.self, forKey: .id) ?? GroupID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        color = c.decodeLenient(GroupColor.self, forKey: .color, default: .blue)
    }
}
