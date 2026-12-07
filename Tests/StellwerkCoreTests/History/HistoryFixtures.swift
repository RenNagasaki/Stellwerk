import Foundation
@testable import StellwerkCore

enum HistoryFixtures {
    static func record(
        _ id: String,
        ended: TimeInterval,
        resume: String? = nil,
        folder: String = "/work/shop",
        independent: Bool = false,
        group: GroupID? = nil,
        snapshot: String? = nil
    ) -> SessionRecord {
        SessionRecord(
            id: id,
            resumeSessionID: resume,
            folder: folder,
            isIndependent: independent,
            groupID: group,
            name: id,
            outcome: .done,
            startedAt: Date(timeIntervalSince1970: ended - 60),
            endedAt: Date(timeIntervalSince1970: ended),
            baseline: snapshot.map { ChangesBaseline(snapshotID: $0, tree: "tree-\($0)", workingRoot: folder) }
        )
    }

    static func record(_ id: String, endedAt: Date, folder: String = "/work/shop", independent: Bool = false,
                       group: GroupID? = nil) -> SessionRecord {
        record(id, ended: endedAt.timeIntervalSince1970, folder: folder, independent: independent, group: group)
    }
}
