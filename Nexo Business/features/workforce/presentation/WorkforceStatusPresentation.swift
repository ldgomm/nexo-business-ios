import Foundation

enum WorkforceStatusPresentation {
    static func label(for lifecycle: BusinessWorkforceLifecycle) -> String {
        switch lifecycle {
        case .scheduled: return "Scheduled"
        case .clockedIn: return "Clocked in"
        case .clockedOut: return "Clocked out"
        case .exceptionPending: return "Exception pending"
        case .approved: return "Approved"
        case .rejected: return "Rejected"
        case .cancelled: return "Cancelled"
        case .unknown(let value): return "Unknown (\(value))"
        }
    }

    static func allowsDecision(for lifecycle: BusinessWorkforceLifecycle) -> Bool {
        lifecycle == .exceptionPending
    }
}
