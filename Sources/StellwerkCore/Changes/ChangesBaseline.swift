import Foundation

/// The snapshot tree of a session's working tree at its start; its objects live in Stellwerk's own snapshot folder.
public struct ChangesBaseline: Equatable, Codable, Sendable {
    /// Name of the folder under the snapshots root that holds the tree's objects.
    public let snapshotID: String
    public let tree: String
    public let workingRoot: String
    /// When the snapshot was taken; nil in records written before it was kept.
    public let takenAt: Date?

    public init(snapshotID: String, tree: String, workingRoot: String, takenAt: Date? = nil) {
        self.snapshotID = snapshotID
        self.tree = tree
        self.workingRoot = workingRoot
        self.takenAt = takenAt
    }

    private enum CodingKeys: String, CodingKey {
        case snapshotID, tree, workingRoot, takenAt
    }

    /// An unreadable `takenAt` only drops the time, never the baseline.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        snapshotID = try c.decode(String.self, forKey: .snapshotID)
        tree = try c.decode(String.self, forKey: .tree)
        workingRoot = try c.decode(String.self, forKey: .workingRoot)
        takenAt = (try? c.decodeIfPresent(Date.self, forKey: .takenAt)) ?? nil
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(snapshotID, forKey: .snapshotID)
        try c.encode(tree, forKey: .tree)
        try c.encode(workingRoot, forKey: .workingRoot)
        try c.encodeIfPresent(takenAt, forKey: .takenAt)
    }
}
