import Foundation

/// The group a known project asked for.
public enum ProjectGroupChoice: Hashable, Sendable {
    /// Never chosen: the group is resolved from the folder.
    case unset
    /// The user chose "No group".
    case noGroup
    case group(GroupID)
}

extension ProjectGroupChoice: Codable {
    private enum CodingKeys: String, CodingKey {
        case kind, group
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try? c.decodeIfPresent(String.self, forKey: .kind) {
        case "none":
            self = .noGroup
        case "group":
            if let id = try? c.decodeIfPresent(GroupID.self, forKey: .group) {
                self = .group(id)
            } else {
                self = .unset
            }
        default:
            self = .unset
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .unset:
            try c.encode("unset", forKey: .kind)
        case .noGroup:
            try c.encode("none", forKey: .kind)
        case .group(let id):
            try c.encode("group", forKey: .kind)
            try c.encode(id, forKey: .group)
        }
    }
}

/// A project folder remembered for the plus menu. `path` is standardized.
public struct KnownProject: Equatable, Sendable {
    public var path: String
    public var group: ProjectGroupChoice
    public var lastUsed: Date

    public init(path: String, group: ProjectGroupChoice = .unset, lastUsed: Date) {
        self.path = path
        self.group = group
        self.lastUsed = lastUsed
    }
}

extension KnownProject: Codable {
    private enum CodingKeys: String, CodingKey {
        case path, group, lastUsed
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let path = try c.decode(String.self, forKey: .path)
        guard !path.isEmpty else {
            throw DecodingError.dataCorruptedError(forKey: .path, in: c, debugDescription: "empty path")
        }
        self.init(
            path: path,
            group: (try? c.decodeIfPresent(ProjectGroupChoice.self, forKey: .group)) ?? .unset,
            lastUsed: (try? c.decodeIfPresent(Date.self, forKey: .lastUsed)) ?? Date(timeIntervalSince1970: 0)
        )
    }
}

/// Decodes an element or swallows its error, so one bad entry drops only itself.
struct Lenient<Value: Decodable>: Decodable {
    let value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}
