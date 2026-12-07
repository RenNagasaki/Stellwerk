import Foundation
@testable import StellwerkCore

enum WorkspaceFixtures {
    static let start = Date(timeIntervalSince1970: 1_800_000_000)

    static func groupID(_ n: Int) -> GroupID {
        GroupID(UUID(uuidString: String(format: "00000000-0000-4000-8000-%012d", n))!)
    }

    static func layoutID(_ n: Int) -> LayoutID {
        LayoutID(UUID(uuidString: String(format: "10000000-0000-4000-8000-%012d", n))!)
    }

    static func summary(
        _ token: String,
        name: String? = nil,
        project: String = "/Users/example/code/demo",
        status: SessionStatus = .running,
        independent: Bool = false
    ) -> SessionSummary {
        SessionSummary(
            token: token,
            name: name ?? token,
            projectPath: project,
            status: status,
            isLive: true,
            statusSince: start,
            isIndependent: independent
        )
    }
}
