import Foundation

#if canImport(SwiftUI)
import SwiftUI
#endif

public enum PhaseXMBusinessOperation: String, CaseIterable, Hashable, Sendable {
    case create
    case review
    case approve
    case execute
    case close
    case report
}

public struct PhaseXMBusinessRuntimeItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let permission: String
    public let canonicalOwner: String
    public let contractPath: String
    public let operations: Set<PhaseXMBusinessOperation>
    public let actorScopeRequired: Bool
    public let sensitiveReview: Bool
    public let idempotencyRequired: Bool

    public init(
        id: String,
        title: String,
        permission: String,
        canonicalOwner: String,
        contractPath: String,
        operations: Set<PhaseXMBusinessOperation>,
        actorScopeRequired: Bool = true,
        sensitiveReview: Bool = false,
        idempotencyRequired: Bool = true
    ) {
        self.id = id
        self.title = title
        self.permission = permission
        self.canonicalOwner = canonicalOwner
        self.contractPath = contractPath
        self.operations = operations
        self.actorScopeRequired = actorScopeRequired
        self.sensitiveReview = sensitiveReview
        self.idempotencyRequired = idempotencyRequired
    }
}

public struct PhaseXMBusinessActorContext: Hashable, Sendable {
    public let organisationID: String
    public let actorID: String
    public let scopes: Set<String>
    public let permissions: Set<String>

    public init(
        organisationID: String,
        actorID: String,
        scopes: Set<String>,
        permissions: Set<String>
    ) {
        self.organisationID = organisationID
        self.actorID = actorID
        self.scopes = scopes
        self.permissions = permissions
    }
}

public struct PhaseXMBackendRuntimeSnapshot: Decodable, Hashable, Sendable {
    public let state: String
    public let version: Int
    public let authoritativeTotal: String?
    public let currencyCode: String?
    public let workflowStatus: String?
    public let reservationStatus: String?
    public let jobStatus: String?
    public let importStatus: String?
}

public enum PhaseXMMinimumBusinessRuntime {
    public static let catalogue: [PhaseXMBusinessRuntimeItem] = [
        .init(
            id: "M.B01", title: "Orders and fulfilment",
            permission: "orders.operate", canonicalOwner: "commerce.sales",
            contractPath: "/business/runtime/orders",
            operations: [.create, .review, .approve, .execute, .close, .report]
        ),
        .init(
            id: "M.B02", title: "Petty cash",
            permission: "petty_cash.actor.operate", canonicalOwner: "treasury.petty_cash",
            contractPath: "/business/runtime/petty-cash",
            operations: [.create, .review, .approve, .execute, .close, .report]
        ),
        .init(
            id: "M.B03", title: "Attendance and leave",
            permission: "workforce.self_service", canonicalOwner: "workforce.attendance_leave",
            contractPath: "/business/runtime/workforce",
            operations: [.create, .review, .approve, .report]
        ),
        .init(
            id: "M.B04", title: "Restricted payroll review",
            permission: "payroll.frozen_result.review", canonicalOwner: "payroll.frozen_results",
            contractPath: "/business/runtime/payroll-review",
            operations: [.review, .report], sensitiveReview: true
        ),
        .init(
            id: "M.B05", title: "Warehouse execution",
            permission: "logistics.execution", canonicalOwner: "logistics.fulfilment",
            contractPath: "/business/runtime/warehouse",
            operations: [.review, .execute, .close, .report]
        ),
        .init(
            id: "M.B06", title: "Commercial import receipt",
            permission: "commercial_import.receipt.review", canonicalOwner: "commercial_import",
            contractPath: "/business/runtime/import-receipt",
            operations: [.review, .approve, .execute, .close, .report]
        ),
        .init(
            id: "M.B07", title: "Production execution",
            permission: "production.execution", canonicalOwner: "production_costing",
            contractPath: "/business/runtime/production",
            operations: [.create, .review, .execute, .close, .report]
        ),
        .init(
            id: "M.B08", title: "Operational reports",
            permission: "reporting.operational.read", canonicalOwner: "reporting.read_models",
            contractPath: "/business/runtime/reports",
            operations: [.review, .report], idempotencyRequired: false
        ),
        .init(
            id: "M.B09", title: "Foundation status",
            permission: "foundation.status.read", canonicalOwner: "foundation.runtime_status",
            contractPath: "/business/runtime/foundation-status",
            operations: [.review, .report], idempotencyRequired: false
        )
    ]

    public static func item(id: String) -> PhaseXMBusinessRuntimeItem? {
        catalogue.first { $0.id == id }
    }

    public static func isAuthorised(
        item: PhaseXMBusinessRuntimeItem,
        operation: PhaseXMBusinessOperation,
        context: PhaseXMBusinessActorContext,
        requiredScope: String
    ) -> Bool {
        guard item.operations.contains(operation) else { return false }
        guard context.permissions.contains(item.permission) else { return false }
        guard !item.actorScopeRequired || context.scopes.contains(requiredScope) else { return false }
        return true
    }

    public static var readsBackendAuthoritativeFactsOnly: Bool { true }
    public static var calculatesAccountingLocally: Bool { false }
    public static var calculatesPayrollLocally: Bool { false }
    public static var calculatesStockLocally: Bool { false }
    public static var ownsWorkflowTransitionsLocally: Bool { false }
}

#if canImport(SwiftUI)
@available(iOS 16.0, macOS 13.0, *)
public struct PhaseXMMinimumBusinessRuntimeView: View {
    private let visibleItems: [PhaseXMBusinessRuntimeItem]
    private let open: (PhaseXMBusinessRuntimeItem) -> Void

    public init(
        visibleItems: [PhaseXMBusinessRuntimeItem],
        open: @escaping (PhaseXMBusinessRuntimeItem) -> Void
    ) {
        self.visibleItems = visibleItems
        self.open = open
    }

    public var body: some View {
        List(visibleItems) { item in
            Button {
                open(item)
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.title)
                    Text(item.canonicalOwner)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("phase-x-m-business-\(item.id)")
        }
        .navigationTitle("Operación ERP")
    }
}
#endif
