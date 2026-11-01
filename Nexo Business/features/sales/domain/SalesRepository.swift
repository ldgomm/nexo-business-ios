//
//  SalesRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation

protocol SalesRepository: Sendable {
    @MainActor var commandOutcomeStore: SaleCommandOutcomeStore? { get }

    func preview(
        organizationId: String,
        revisions: BusinessRevisions,
        request: SalesPreviewRequest
    ) async throws -> SalesPreviewResponse

    func quickSale(
        organizationId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: QuickSaleRequest
    ) async throws -> QuickSaleResponse

    func bulkAddItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkAddSaleItemsRequest
    ) async throws -> QuickSaleResponse

    func bulkUpdateItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkUpdateSaleItemsRequest
    ) async throws -> QuickSaleResponse

    func bulkRemoveItems(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: BulkRemoveSaleItemsRequest
    ) async throws -> QuickSaleResponse

    func updateCustomer(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: UpdateSaleCustomerRequest
    ) async throws -> QuickSaleResponse

    func getSale(
        organizationId: String,
        saleId: String
    ) async throws -> BusinessSaleDetailResponse

    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: ConfirmSaleRequest
    ) async throws -> ConfirmSaleResponse

    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: ConfirmSaleRequest,
        context: SaleConfirmationContext
    ) async throws -> ConfirmSaleResponse

    func cancel(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: CancelSaleRequest
    ) async throws -> CancelSaleResponse
}

struct SaleConfirmationContext: Sendable {
    let organizationId: String
    let saleId: String
    let branchId: String
    let activityId: String?
    private let isCurrent: @MainActor @Sendable () -> Bool
    private let onDispatch: @MainActor @Sendable () throws -> Void

    init(organizationId: String, saleId: String, branchId: String, activityId: String?,
         onDispatch: @escaping @MainActor @Sendable () throws -> Void = {},
         isCurrent: @escaping @MainActor @Sendable () -> Bool) {
        self.organizationId = organizationId
        self.saleId = saleId
        self.branchId = branchId
        self.activityId = activityId
        self.isCurrent = isCurrent
        self.onDispatch = onDispatch
    }

    func validateRequest(organizationId: String, saleId: String) throws {
        guard self.organizationId == organizationId, self.saleId == saleId,
              [organizationId, saleId, branchId].allSatisfy(Self.validIdentifier),
              activityId.map(Self.validIdentifier) ?? true else {
            throw APIError.encodingFailed("No se pudo preparar el contexto de confirmación de la venta.")
        }
    }

    func validateSale(_ sale: BusinessSale) throws {
        guard sale.id == saleId,
              sale.organizationId == nil || sale.organizationId == organizationId,
              sale.branchId == branchId, sale.activityId == activityId else {
            throw APIError.decodingFailed("El contexto de la venta cambió. Actualiza antes de confirmarla.")
        }
    }

    func requireCurrent() async throws {
        try Task.checkCancellation()
        guard await isCurrent() else { throw CancellationError() }
        try Task.checkCancellation()
    }

    // The marker and owner check run together before handing the write to transport.
    // Once marked, cancellation does not prove that the server rejected the command.
    @MainActor
    func prepareDispatch() throws {
        try Task.checkCancellation()
        guard isCurrent() else { throw CancellationError() }
        try onDispatch()
    }

    private static func validIdentifier(_ value: String) -> Bool {
        !value.isEmpty && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && value.rangeOfCharacter(from: .controlCharacters) == nil
    }
}

extension SalesRepository {
    @MainActor var commandOutcomeStore: SaleCommandOutcomeStore? { nil }

    // Existing injected repositories keep their entry contract. The HTTP
    // repository also verifies this context after its GET and before its POST.
    func confirm(
        organizationId: String,
        saleId: String,
        revisions: BusinessRevisions,
        idempotencyKey: IdempotencyKey,
        request: ConfirmSaleRequest,
        context: SaleConfirmationContext
    ) async throws -> ConfirmSaleResponse {
        try context.validateRequest(organizationId: organizationId, saleId: saleId)
        // An injected legacy repository is opaque: treat its invocation as potentially sent.
        try await context.prepareDispatch()
        return try await confirm(organizationId: organizationId, saleId: saleId,
            revisions: revisions, idempotencyKey: idempotencyKey, request: request)
    }
}
