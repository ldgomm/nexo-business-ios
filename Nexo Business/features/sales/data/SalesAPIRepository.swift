//
//  SalesAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation

enum BusinessSalesRoutes {
    static let preview = "/api/v1/business/sales/preview"
    static let quickSale = "/api/v1/business/sales/quick"

    static func detail(saleId: String) -> String {
        "/api/v1/business/sales/\(saleId)"
    }

    static func confirm(saleId: String) -> String {
        "/api/v1/business/sales/\(saleId)/confirm"
    }

    static func cancel(saleId: String) -> String {
        "/api/v1/business/sales/\(saleId)/cancel"
    }

    static func updateCustomer(saleId: String) -> String {
        "/api/v1/business/sales/\(saleId)/customer"
    }

    static func updateServiceType(saleId: String) -> String {
        "/api/v1/business/sales/\(saleId)/service-type"
    }

    static func bulkAdd(saleId: String) -> String {
        "/api/v1/business/sales/\(saleId)/items/bulk-add"
    }

    static func bulkUpdate(saleId: String) -> String {
        "/api/v1/business/sales/\(saleId)/items/bulk-update"
    }

    static func bulkRemove(saleId: String) -> String {
        "/api/v1/business/sales/\(saleId)/items/bulk-remove"
    }

}

class SalesAPIRepository: SalesRepository, @unchecked Sendable {
    private let apiClient: APIClient
    @MainActor let commandOutcomeStore: SaleCommandOutcomeStore?

    init(
        apiClient: APIClient,
        revisionRegistry _: BusinessRevisionRegistry = .shared,
        commandOutcomeStore: SaleCommandOutcomeStore? = nil
    ) {
        self.apiClient = apiClient
        self.commandOutcomeStore = commandOutcomeStore
    }

    func preview(
        organizationId: String,
        revisions: BusinessRevisions,
        request body: SalesPreviewRequest
    ) async throws -> SalesPreviewResponse {
        let resolvedRevisions = try checkedRevisions(
            revisions,
            catalogRevision: body.catalogRevision,
            taxConfigurationRevision: body.taxConfigurationRevision
        )

        let resolvedBody = SalesPreviewRequest(
            branchId: body.branchId,
            activityId: body.activityId,
            customerId: body.customerId,
            customerSnapshot: body.customerSnapshot,
            catalogRevision: resolvedRevisions.catalogRevision,
            taxConfigurationRevision: resolvedRevisions.taxConfigurationRevision,
            items: body.items
        )

        return try await apiClient.send(
            try APIRequest<SalesPreviewResponse>.json(
                method: .post,
                path: BusinessSalesRoutes.preview,
                body: resolvedBody,
                headers: contextHeaders(
                    organizationId: organizationId,
                    branchId: body.branchId,
                    activityId: body.activityId,
                    revisions: resolvedRevisions
                )
            )
        )
    }

    func quickSale(
        organizationId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request body: QuickSaleRequest
    ) async throws -> QuickSaleResponse {
        let resolvedRevisions = try checkedRevisions(
            revisions,
            catalogRevision: body.catalogRevision,
            taxConfigurationRevision: body.taxConfigurationRevision
        )

        let resolvedBody = QuickSaleRequest(
            requestId: body.requestId,
            branchId: body.branchId,
            activityId: body.activityId,
            customerId: body.customerId,
            customerSnapshot: body.customerSnapshot,
            cashSessionId: body.cashSessionId,
            autoConfirm: body.autoConfirm,
            catalogRevision: resolvedRevisions.catalogRevision,
            taxConfigurationRevision: resolvedRevisions.taxConfigurationRevision,
            items: body.items,
            notes: body.notes
        )

        return try await apiClient.send(
            try APIRequest<QuickSaleResponse>.json(
                method: .post,
                path: BusinessSalesRoutes.quickSale,
                body: resolvedBody,
                headers: mutationHeaders(
                    organizationId: organizationId,
                    branchId: body.branchId,
                    activityId: body.activityId,
                    revisions: resolvedRevisions,
                    idempotencyKey: idempotencyKey
                ),
                allowsAutomaticRetry: false
            )
        )
    }

    func bulkAddItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request body: BulkAddSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        let resolvedRevisions = try checkedRevisions(
            revisions,
            catalogRevision: body.catalogRevision,
            taxConfigurationRevision: body.taxConfigurationRevision
        )
        let resolvedBody = BulkAddSaleItemsRequest(
            requestId: body.requestId,
            catalogRevision: resolvedRevisions.catalogRevision,
            taxConfigurationRevision: resolvedRevisions.taxConfigurationRevision,
            items: body.items
        )

        return try await sendBulkAddItems(
            organizationId: organizationId,
            saleId: saleId,
            revisions: resolvedRevisions,
            idempotencyKey: idempotencyKey,
            body: resolvedBody
        )
    }

    func bulkUpdateItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request body: BulkUpdateSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        let resolvedRevisions = try checkedRevisions(
            revisions,
            catalogRevision: body.catalogRevision,
            taxConfigurationRevision: body.taxConfigurationRevision
        )
        let resolvedBody = BulkUpdateSaleItemsRequest(
            requestId: body.requestId,
            reason: body.reason,
            catalogRevision: resolvedRevisions.catalogRevision,
            taxConfigurationRevision: resolvedRevisions.taxConfigurationRevision,
            items: body.items
        )

        return try await sendBulkUpdateItems(
            organizationId: organizationId,
            saleId: saleId,
            revisions: resolvedRevisions,
            idempotencyKey: idempotencyKey,
            body: resolvedBody
        )
    }

    func bulkRemoveItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request body: BulkRemoveSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        let resolvedRevisions = try checkedRevisions(
            revisions,
            catalogRevision: body.catalogRevision,
            taxConfigurationRevision: body.taxConfigurationRevision
        )
        let resolvedBody = BulkRemoveSaleItemsRequest(
            requestId: body.requestId,
            reason: body.reason,
            catalogRevision: resolvedRevisions.catalogRevision,
            taxConfigurationRevision: resolvedRevisions.taxConfigurationRevision,
            saleItemIds: body.saleItemIds
        )

        return try await sendBulkRemoveItems(
            organizationId: organizationId,
            saleId: saleId,
            revisions: resolvedRevisions,
            idempotencyKey: idempotencyKey,
            body: resolvedBody
        )
    }

    func updateCustomer(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request body: UpdateSaleCustomerRequest
    ) async throws -> QuickSaleResponse {
        return try await sendUpdateCustomer(
            organizationId: organizationId,
            saleId: saleId,
            revisions: revisions,
            idempotencyKey: idempotencyKey,
            body: body
        )
    }

    func getSale(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessSaleDetailResponse {
        try await apiClient.send(
            APIRequest(
                method: .get,
                path: BusinessSalesRoutes.detail(saleId: saleId),
                headers: [
                    BusinessHeaders.organizationId: organizationId
                ]
            )
        )
    }

    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request body: ConfirmSaleRequest,
        context: SaleConfirmationContext
    ) async throws -> ConfirmSaleResponse {
        try context.validateRequest(organizationId: organizationId, saleId: saleId)
        try await context.requireCurrent()
        let saleContext = try await getSale(organizationId: organizationId, saleId: saleId).sale
        try Task.checkCancellation()
        try context.validateSale(saleContext)
        return try await sendConfirm(organizationId: organizationId, saleId: saleId,
            branchId: context.branchId, activityId: context.activityId, revisions: revisions,
            idempotencyKey: idempotencyKey, body: body, context: context)
    }

    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request body: ConfirmSaleRequest
    ) async throws -> ConfirmSaleResponse {
        try Task.checkCancellation()
        guard validConfirmationScopeIdentifier(organizationId), validConfirmationScopeIdentifier(saleId) else {
            throw APIError.encodingFailed("No se pudo preparar la confirmación de la venta.")
        }
        let saleContext = try await getSale(
            organizationId: organizationId,
            saleId: saleId
        ).sale
        try Task.checkCancellation()
        guard saleContext.id == saleId,
              (saleContext.organizationId == nil || saleContext.organizationId == organizationId),
              validConfirmationScopeIdentifier(saleContext.branchId),
              (saleContext.activityId == nil || validConfirmationScopeIdentifier(saleContext.activityId ?? "")) else {
            throw APIError.decodingFailed("No se pudo verificar el contexto de la venta para confirmarla.")
        }

        let resolvedRevisions = revisions

        return try await sendConfirm(
            organizationId: organizationId,
            saleId: saleId,
            branchId: saleContext.branchId,
            activityId: saleContext.activityId,
            revisions: resolvedRevisions,
            idempotencyKey: idempotencyKey,
            body: body
        )
    }

    func cancel(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request body: CancelSaleRequest
    ) async throws -> CancelSaleResponse {
        return try await apiClient.send(
            try APIRequest<CancelSaleResponse>.json(
                method: .post,
                path: BusinessSalesRoutes.cancel(saleId: saleId),
                body: body,
                headers: mutationHeaders(
                    organizationId: organizationId,
                    branchId: nil,
                    activityId: nil,
                    revisions: revisions,
                    idempotencyKey: idempotencyKey
                ),
                allowsAutomaticRetry: false
            )
        )
    }

    private func contextHeaders(
        organizationId: String,
        branchId: String?,
        activityId: String?,
        revisions: BusinessRevisions
    ) -> [String: String] {
        var headers = revisions.headers
        headers[BusinessHeaders.organizationId] = organizationId

        if let branchId = branchId?.trimmingCharacters(in: .whitespacesAndNewlines), !branchId.isEmpty {
            headers[BusinessHeaders.branchId] = branchId
        }

        if let activityId = activityId?.trimmingCharacters(in: .whitespacesAndNewlines), !activityId.isEmpty {
            headers[BusinessHeaders.activityId] = activityId
        }

        return headers
    }

    private func sendBulkAddItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        body: BulkAddSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        try await apiClient.send(
            try APIRequest<QuickSaleResponse>.json(
                method: .post,
                path: BusinessSalesRoutes.bulkAdd(saleId: saleId),
                body: body,
                headers: mutationHeaders(
                    organizationId: organizationId,
                    branchId: nil,
                    activityId: nil,
                    revisions: revisions,
                    idempotencyKey: idempotencyKey
                ),
                allowsAutomaticRetry: false
            )
        )
    }

    private func sendBulkUpdateItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        body: BulkUpdateSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        try await apiClient.send(
            try APIRequest<QuickSaleResponse>.json(
                method: .put,
                path: BusinessSalesRoutes.bulkUpdate(saleId: saleId),
                body: body,
                headers: mutationHeaders(
                    organizationId: organizationId,
                    branchId: nil,
                    activityId: nil,
                    revisions: revisions,
                    idempotencyKey: idempotencyKey
                ),
                allowsAutomaticRetry: false
            )
        )
    }

    private func sendBulkRemoveItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        body: BulkRemoveSaleItemsRequest
    ) async throws -> QuickSaleResponse {
        try await apiClient.send(
            try APIRequest<QuickSaleResponse>.json(
                method: .post,
                path: BusinessSalesRoutes.bulkRemove(saleId: saleId),
                body: body,
                headers: mutationHeaders(
                    organizationId: organizationId,
                    branchId: nil,
                    activityId: nil,
                    revisions: revisions,
                    idempotencyKey: idempotencyKey
                ),
                allowsAutomaticRetry: false
            )
        )
    }

    private func sendUpdateCustomer(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        body: UpdateSaleCustomerRequest
    ) async throws -> QuickSaleResponse {
        try await apiClient.send(
            try APIRequest<QuickSaleResponse>.json(
                method: .put,
                path: BusinessSalesRoutes.updateCustomer(saleId: saleId),
                body: body,
                headers: mutationHeaders(
                    organizationId: organizationId,
                    branchId: nil,
                    activityId: nil,
                    revisions: revisions,
                    idempotencyKey: idempotencyKey
                ),
                allowsAutomaticRetry: false
            )
        )
    }

    private func sendConfirm(
        organizationId: String,
        saleId: String,
        branchId: String?,
        activityId: String?,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        body: ConfirmSaleRequest,
        context: SaleConfirmationContext? = nil
    ) async throws -> ConfirmSaleResponse {
        let request = try APIRequest<ConfirmSaleResponse>.json(
            method: .post,
            path: BusinessSalesRoutes.confirm(saleId: saleId),
            body: body,
            headers: mutationHeaders(
                organizationId: organizationId,
                branchId: branchId,
                activityId: activityId,
                revisions: revisions,
                idempotencyKey: idempotencyKey
            ),
            allowsAutomaticRetry: false
        )
        if let context { try await context.prepareDispatch() }
        return try await apiClient.send(request)
    }

    private func validConfirmationScopeIdentifier(_ value: String) -> Bool {
        !value.isEmpty && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && value.rangeOfCharacter(from: .controlCharacters) == nil
    }

    private func checkedRevisions(
        _ revisions: BusinessRevisions,
        catalogRevision: String?,
        taxConfigurationRevision: String?
    ) throws -> BusinessRevisions {
        guard (catalogRevision == nil || catalogRevision == revisions.catalogRevision),
              (taxConfigurationRevision == nil || taxConfigurationRevision == revisions.taxConfigurationRevision) else {
            throw APIError.encodingFailed("Las revisiones de la solicitud no coinciden con su contexto.")
        }
        return revisions
    }

    private func mutationHeaders(
        organizationId: String,
        branchId: String?,
        activityId: String?,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey
    ) -> [String: String] {
        var headers = contextHeaders(
            organizationId: organizationId,
            branchId: branchId,
            activityId: activityId,
            revisions: revisions
        )
        headers[BusinessHeaders.idempotencyKey] = idempotencyKey.rawValue
        return headers
    }
}

extension SalesAPIRepository: BusinessCommandSecurityParticipant {
    static let commandSecurityBinding = BusinessCommandSecurityBinding(
        feature: "sales_fulfilment",
        requirement: .init(permission: "sales.mutate", capability: "sales"),
        supportsMutation: true
    )
}
