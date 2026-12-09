import Foundation

/// Declaration order is the sort and count order.
public enum StatusCategory: Int, CaseIterable, Comparable, Sendable {
    case waiting
    case error
    case limit
    case running
    case done
    case paused
    case ended

    public init(_ status: SessionStatus) {
        switch status {
        case .waiting: self = .waiting
        case .error: self = .error
        case .limit: self = .limit
        case .running: self = .running
        case .done: self = .done
        case .paused: self = .paused
        case .ended: self = .ended
        }
    }

    public static func < (lhs: StatusCategory, rhs: StatusCategory) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public struct StatusCounts: Equatable, Sendable {
    private var values: [StatusCategory: Int] = [:]

    public init() {}

    public init(_ statuses: some Sequence<SessionStatus>) {
        for status in statuses { values[StatusCategory(status), default: 0] += 1 }
    }

    public init(summaries: some Sequence<SessionSummary>) {
        self.init(summaries.map(\.status))
    }

    public subscript(category: StatusCategory) -> Int {
        values[category, default: 0]
    }

    public var total: Int {
        values.values.reduce(0, +)
    }

    /// Categories with at least one session, in category order.
    public var nonEmpty: [(category: StatusCategory, count: Int)] {
        StatusCategory.allCases.compactMap { category in
            let count = self[category]
            return count > 0 ? (category, count) : nil
        }
    }
}
