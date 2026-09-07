//
//  BusinessFoundationOperationsAccessPolicy.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

struct FoundationOperationsAccessContext: Equatable {
    let tenantId: String
    let branchId: String
    let actorId: String
    let activeCapabilities: Set<String>
    let permissions: Set<String>
    let assignedQueueKinds: Set<FoundationQueueKind>
}

enum FoundationOperationsAccessPolicy {
    static func requiredCapability(for queue: FoundationQueueKind) -> String {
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

    static func readPermission(for queue: FoundationQueueKind) -> String {
        "foundation.\(queue.rawValue.lowercased()).read"
    }

    static func recoveryPermission(for queue: FoundationQueueKind) -> String {
        "foundation.\(queue.rawValue.lowercased()).recover"
    }

    static func canRead(_ queue: FoundationQueueKind, context: FoundationOperationsAccessContext) -> Bool {
        guard !context.tenantId.isEmpty, !context.branchId.isEmpty, !context.actorId.isEmpty else { return false }
        guard hasCapability(requiredCapability(for: queue), context: context) else { return false }
        guard hasPermission(readPermission(for: queue), context: context) else { return false }
        guard context.assignedQueueKinds.contains(queue) else { return false }
        if queue == .events && !hasPermission("foundation.events.diagnostics", context: context) { return false }
        return true
    }

    static func accepts(_ item: FoundationQueueItem, context: FoundationOperationsAccessContext) -> Bool {
        item.tenantId == context.tenantId
            && item.branchId == context.branchId
            && item.actorId == context.actorId
            && item.assignedToActor
            && item.state.isKnown
            && canRead(item.queue, context: context)
            && !item.typedFields.contains(where: { $0.critical && !$0.kind.isKnown })
            && (!item.evidence.contains(where: { $0.sensitive }) || hasPermission("foundation.sensitive-evidence.read", context: context))
    }

    static func accepts(_ snapshot: FoundationQueueSnapshot, context: FoundationOperationsAccessContext) -> Bool {
        snapshot.tenantId == context.tenantId
            && snapshot.branchId == context.branchId
            && snapshot.actorId == context.actorId
            && snapshot.items.allSatisfy {
                $0.tenantId == snapshot.tenantId
                    && $0.branchId == snapshot.branchId
                    && $0.actorId == snapshot.actorId
                    && $0.state.isKnown
                    && !$0.typedFields.contains(where: { $0.critical && !$0.kind.isKnown })
            }
    }

    static func canRecover(_ item: FoundationQueueItem, action: String, context: FoundationOperationsAccessContext) -> Bool {
        accepts(item, context: context)
            && item.state.isRecoverable
            && item.recoveryActions.contains(action)
            && hasPermission(recoveryPermission(for: item.queue), context: context)
    }

    private static func hasCapability(_ capability: String, context: FoundationOperationsAccessContext) -> Bool {
        context.activeCapabilities.contains("*") || context.activeCapabilities.contains(capability)
    }

    private static func hasPermission(_ permission: String, context: FoundationOperationsAccessContext) -> Bool {
        context.permissions.contains("*")
            || context.permissions.contains("business.full_access")
            || context.permissions.contains(permission)
    }
}
