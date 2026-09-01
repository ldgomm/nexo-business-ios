import Foundation

struct Business30RPGGAccessContext: Equatable {
    let tenantId: String
    let actorId: String
    let activeCapabilities: Set<String>
    let permissions: Set<String>
    let assignedQueueKinds: Set<Business30RPGGQueueKind>
}

enum Business30RPGGAccessPolicy {
    static func requiredCapability(for queue: Business30RPGGQueueKind) -> String {
        switch queue {
        case .approvals: return "f01.workflow"
        case .reservations: return "f03.reservations"
        case .jobs: return "f04.jobs"
        case .events: return "f05.events"
        case .reconciliation: return "f06.reconciliation"
        case .evidenceFields: return "f08.evidence"
        case .retention: return "f11.retention"
        }
    }

    static func readPermission(for queue: Business30RPGGQueueKind) -> String {
        "foundation.\(queue.rawValue.lowercased()).read"
    }

    static func recoveryPermission(for queue: Business30RPGGQueueKind) -> String {
        "foundation.\(queue.rawValue.lowercased()).recover"
    }

    static func canRead(_ queue: Business30RPGGQueueKind, context: Business30RPGGAccessContext) -> Bool {
        guard !context.tenantId.isEmpty, !context.actorId.isEmpty else { return false }
        guard context.activeCapabilities.contains(requiredCapability(for: queue)) else { return false }
        guard context.permissions.contains(readPermission(for: queue)) else { return false }
        guard context.assignedQueueKinds.contains(queue) else { return false }
        if queue == .events && !context.permissions.contains("foundation.events.diagnostics") { return false }
        return true
    }

    static func accepts(_ item: Business30RPGGQueueItem, context: Business30RPGGAccessContext) -> Bool {
        item.tenantId == context.tenantId
            && item.actorId == context.actorId
            && item.assignedToActor
            && item.state.isKnown
            && canRead(item.queue, context: context)
            && !item.typedFields.contains(where: { $0.critical && !$0.kind.isKnown })
            && (!item.evidence.contains(where: { $0.sensitive }) || context.permissions.contains("foundation.sensitive-evidence.read"))
    }

    static func accepts(_ snapshot: Business30RPGGQueueSnapshot, context: Business30RPGGAccessContext) -> Bool {
        snapshot.tenantId == context.tenantId
            && snapshot.actorId == context.actorId
            && snapshot.items.allSatisfy {
                $0.tenantId == snapshot.tenantId
                    && $0.actorId == snapshot.actorId
                    && $0.state.isKnown
                    && !$0.typedFields.contains(where: { $0.critical && !$0.kind.isKnown })
            }
    }

    static func canRecover(_ item: Business30RPGGQueueItem, action: String, context: Business30RPGGAccessContext) -> Bool {
        accepts(item, context: context)
            && item.state.isRecoverable
            && item.recoveryActions.contains(action)
            && context.permissions.contains(recoveryPermission(for: item.queue))
    }
}
