import Foundation

public enum LayoutSource: Hashable, Sendable {
    case allOpen
    case group(GroupID)
    /// Project sessions without a group.
    case ungrouped
    /// Independent sessions without a group.
    case independent
    case waitingOnly
}

extension LayoutSource: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, group
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try? c.decodeIfPresent(String.self, forKey: .kind) {
        case "group":
            if let id = try? c.decodeIfPresent(GroupID.self, forKey: .group) {
                self = .group(id)
            } else {
                self = .allOpen
            }
        case "ungrouped":
            self = .ungrouped
        case "independent":
            self = .independent
        case "waitingOnly":
            self = .waitingOnly
        default:
            self = .allOpen
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .allOpen:
            try c.encode("allOpen", forKey: .kind)
        case .group(let id):
            try c.encode("group", forKey: .kind)
            try c.encode(id, forKey: .group)
        case .ungrouped:
            try c.encode("ungrouped", forKey: .kind)
        case .independent:
            try c.encode("independent", forKey: .kind)
        case .waitingOnly:
            try c.encode("waitingOnly", forKey: .kind)
        }
    }
}

public struct SavedLayout: Equatable, Sendable, Identifiable {
    public static let maxColumns = 12
    public static let maxRows = 3
    public static let maxPanesPerPage = 12

    public let id: LayoutID
    public var name: String
    public var source: LayoutSource
    public var columns: Int {
        didSet { clamp() }
    }
    public var rows: Int {
        didSet { clamp() }
    }
    public var equalWidths: Bool

    public init(
        id: LayoutID = LayoutID(),
        name: String,
        source: LayoutSource = .allOpen,
        columns: Int = 2,
        rows: Int = 1,
        equalWidths: Bool = true
    ) {
        self.id = id
        self.name = name
        self.source = source
        self.columns = columns
        self.rows = rows
        self.equalWidths = equalWidths
        clamp()
    }

    public var panesPerPage: Int { columns * rows }

    /// Columns win over rows: 12 columns with 3 rows become 12 x 1.
    private mutating func clamp() {
        let c = min(max(columns, 1), Self.maxColumns)
        let r = min(max(rows, 1), Self.maxRows, max(Self.maxPanesPerPage / c, 1))
        if c != columns { columns = c }
        if r != rows { rows = r }
    }
}

extension SavedLayout: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, name, source, columns, rows, equalWidths
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decodeIfPresent(LayoutID.self, forKey: .id) ?? LayoutID(),
            name: try c.decodeIfPresent(String.self, forKey: .name) ?? "",
            source: try c.decodeIfPresent(LayoutSource.self, forKey: .source) ?? .allOpen,
            columns: try c.decodeIfPresent(Int.self, forKey: .columns) ?? 2,
            rows: try c.decodeIfPresent(Int.self, forKey: .rows) ?? 1,
            equalWidths: try c.decodeIfPresent(Bool.self, forKey: .equalWidths) ?? true
        )
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(source, forKey: .source)
        try c.encode(columns, forKey: .columns)
        try c.encode(rows, forKey: .rows)
        try c.encode(equalWidths, forKey: .equalWidths)
    }
}
