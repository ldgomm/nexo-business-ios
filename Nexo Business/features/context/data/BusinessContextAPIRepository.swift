//
//  BusinessContextAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//
import Foundation

class BusinessContextAPIRepository: BusinessContextRepository, @unchecked Sendable {
    private let apiClient: APIClient
    private let now: @Sendable () -> Date

    init(apiClient: APIClient, now: @escaping @Sendable () -> Date = { Date() }) {
        self.apiClient = apiClient
        self.now = now
    }

    func getContext(organizationId: String) async throws -> BusinessContextResponse {
        let context: BusinessContextResponse = try await apiClient.send(
            APIRequest(
                method: .get,
                path: "/api/v1/business/context",
                headers: [BusinessHeaders.organizationId: organizationId]
            )
        )
        try Task.checkCancellation()
        guard context.organization.id == organizationId else {
            throw APIError.decodingFailed("El contexto no corresponde a la organización solicitada.")
        }
        let inventoryContext = try await discoverInventoryRead(in: context, organizationId: organizationId)
        let todayContext = try await discoverTodayRead(in: inventoryContext, organizationId: organizationId)
        let salesContext = try await discoverSalesRead(in: todayContext, organizationId: organizationId)
        let cashContext = try await discoverCashRead(in: salesContext, organizationId: organizationId)
        let receivablesContext = try await discoverReceivablesRead(in: cashContext, organizationId: organizationId)
        let catalogContext = try await discoverCatalogRead(in: receivablesContext, organizationId: organizationId)
        let documentsContext = try await discoverDocumentsRead(in: catalogContext, organizationId: organizationId)
        let payablesContext = try await discoverPayablesRead(in: documentsContext, organizationId: organizationId)
        let receiptsContext = try await discoverPurchaseReceiptsRead(in: payablesContext, organizationId: organizationId)
        let supplierDocumentsContext = try await discoverSupplierDocumentsRead(in: receiptsContext, organizationId: organizationId)
        let ordersContext = try await discoverPurchaseOrdersRead(in: supplierDocumentsContext, organizationId: organizationId)
        return try await discoverSupplierPaymentsRead(in: ordersContext, organizationId: organizationId)
    }

    private func discoverInventoryRead(
        in context: BusinessContextResponse, organizationId: String
    ) async throws -> BusinessContextResponse {
        guard !context.capabilities.inventory.canView,
              BusinessCapabilityRoutePolicy(resolution: context.resolvedCapabilityComposition).allows(.inventory)
        else { return context }

        do {
            // Reuse the authorized endpoint and discard the row after discovery.
            let _: InventoryItemsResponse = try await apiClient.send(
                APIRequest(
                    method: .get, path: BusinessInventoryRoutes.stock,
                    queryItems: [URLQueryItem(name: "limit", value: "1")],
                    headers: [BusinessHeaders.organizationId: organizationId]
                )
            )
            try Task.checkCancellation()
            return context.withVerifiedInventoryRead()
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as APIError {
            if error.isUnauthorized || error == .missingAccessToken { throw error }
            return context
        } catch {
            return context
        }
    }

    private func discoverTodayRead(
        in context: BusinessContextResponse, organizationId: String
    ) async throws -> BusinessContextResponse {
        try Task.checkCancellation()
        guard !context.capabilities.reports.canViewToday,
              BusinessCapabilityRoutePolicy(resolution: context.resolvedCapabilityComposition).allows(.today),
              let branchId = context.activeBranchId,
              !branchId.isEmpty,
              context.branches.filter({ $0.id == branchId && $0.status.lowercased() == "active" }).count == 1
        else { return context }

        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        let day = formatter.string(from: now())
        do {
            let response = try await BusinessDailyReportAPIRepository(apiClient: apiClient).dailyReport(
                organizationId: organizationId, branchId: branchId, businessDate: day
            )
            try Task.checkCancellation()
            guard response.report.branchId == branchId, response.report.businessDate == day else { return context }
            // A navigation hint for this branch; every report request is still authorized by Server.
            return context.withVerifiedTodayRead(branchId: branchId)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as APIError {
            if error.isUnauthorized || error == .missingAccessToken { throw error }
            return context
        } catch {
            return context
        }
    }

    private func discoverSalesRead(
        in context: BusinessContextResponse, organizationId: String
    ) async throws -> BusinessContextResponse {
        try Task.checkCancellation()
        guard !context.capabilities.sales.canView,
              BusinessCapabilityRoutePolicy(resolution: context.resolvedCapabilityComposition).allows(.history),
              let branchId = context.activeBranchId,
              !branchId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              context.branches.filter({ $0.id == branchId && $0.status.lowercased() == "active" }).count == 1
        else { return context }
        do {
            let response = try await SalesHistoryAPIRepository(apiClient: apiClient).searchSales(
                organizationId: organizationId,
                request: SalesHistorySearchRequest(branchId: branchId, query: nil, status: .all, date: nil, limit: 1)
            )
            try Task.checkCancellation()
            guard response.sales.count <= 1,
                  response.sales.allSatisfy({ sale in
                      !sale.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                      sale.branchId == branchId &&
                      (sale.organizationId == nil || sale.organizationId == organizationId) &&
                      (context.activeActivityId == nil || sale.activityId == context.activeActivityId)
                  }) else { return context }
            // Discard the discovery row. History and detail each perform their own authorized read.
            return context.withVerifiedSalesRead(branchId: branchId)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as APIError {
            if error.isUnauthorized || error == .missingAccessToken { throw error }
            return context
        } catch {
            return context
        }
    }

    private func discoverCashRead(
        in context: BusinessContextResponse, organizationId: String
    ) async throws -> BusinessContextResponse {
        try Task.checkCancellation()
        guard !(context.capabilities.cash.canViewCurrent && context.capabilities.cash.canViewHistory),
              BusinessCapabilityRoutePolicy(resolution: context.resolvedCapabilityComposition).allows(.cash),
              let branchId = context.activeBranchId,
              !branchId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              context.branches.filter({ $0.id == branchId && $0.status.lowercased() == "active" }).count == 1
        else { return context }
        do {
            let response = try await CashAPIRepository(apiClient: apiClient).listSessions(
                organizationId: organizationId, branchId: branchId, limit: 1)
            try Task.checkCancellation()
            guard response.sessions.count <= 1,
                  response.sessions.allSatisfy({ $0.isBoundCashRead(organizationId: organizationId, branchId: branchId) })
            else { return context }
            // Navigation evidence only. Discard rows; each screen performs a fresh authorized GET.
            return context.withVerifiedCashRead(branchId: branchId)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as APIError {
            if error.isUnauthorized || error == .missingAccessToken { throw error }
            return context
        } catch {
            return context
        }
    }

    private func discoverReceivablesRead(
        in context: BusinessContextResponse, organizationId: String
    ) async throws -> BusinessContextResponse {
        try Task.checkCancellation()
        guard !context.capabilities.receivables.canView,
              BusinessCapabilityRoutePolicy(resolution: context.resolvedCapabilityComposition).allows(.receivables),
              let branchId = context.activeBranchId,
              context.branches.filter({ $0.id == branchId && $0.status.lowercased() == "active" }).count == 1
        else { return context }
        do {
            let response = try await ReceivablesAPIRepository(apiClient: apiClient).listScoped(
                organizationId: organizationId, branchId: branchId, customerId: nil, status: nil, limit: 1)
            try Task.checkCancellation()
            guard response.isBoundReceivablesRead(organizationId: organizationId, branchId: branchId, limit: 1)
            else { return context }
            // Navigation only. Screens must perform their own fresh, authorized branch read.
            return context.withVerifiedReceivablesRead(branchId: branchId)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as APIError {
            if error.isUnauthorized || error == .missingAccessToken { throw error }
            return context
        } catch {
            return context
        }
    }

    private func discoverCatalogRead(in context: BusinessContextResponse, organizationId: String) async throws -> BusinessContextResponse {
        try Task.checkCancellation()
        guard !context.capabilities.catalog.canView,
            BusinessCapabilityRoutePolicy(resolution: context.resolvedCapabilityComposition).allows(.catalog),
            let branch = context.activeBranchId, let activity = context.activeActivityId,
            context.branches.filter({ $0.id == branch && $0.status.lowercased() == "active" }).count == 1,
            context.activities.filter({ $0.id == activity && $0.status.lowercased() == "active" }).count == 1
        else { return context }
        do {
            let response = try await ProductsAPIRepository(apiClient: apiClient).listScopedProducts(
                organizationId: organizationId, branchId: branch, activityId: activity,
                catalogRevision: context.revisions.catalogRevision, query: "", status: "all", limit: 1)
            try Task.checkCancellation()
            guard response.isBoundCatalogRead(organizationId: organizationId, branchId: branch, activityId: activity,
                query: "", status: "all", limit: 1) else { return context }
            return context.withVerifiedCatalogRead(branchId: branch, activityId: activity)
        } catch is CancellationError { throw CancellationError() }
        catch let error as APIError {
            if error.isUnauthorized || error == .missingAccessToken { throw error }
            return context
        } catch { return context }
    }

    private func discoverDocumentsRead(in context: BusinessContextResponse, organizationId: String) async throws -> BusinessContextResponse {
        try Task.checkCancellation()
        guard !context.capabilities.documents.canView,
            BusinessCapabilityRoutePolicy(resolution: context.resolvedCapabilityComposition).allows(.documents),
            let branch = context.activeBranchId, let activity = context.activeActivityId,
            context.branches.filter({ $0.id == branch && $0.status.lowercased() == "active" }).count == 1,
            context.activities.filter({ $0.id == activity && $0.status.lowercased() == "active" }).count == 1
        else { return context }
        do {
            let response = try await BusinessDocumentsAPIRepository(apiClient: apiClient).listScopedDocuments(
                organizationId: organizationId, branchId: branch, activityId: activity, saleId: nil, limit: 1)
            try Task.checkCancellation()
            guard response.matches(organizationId: organizationId, branchId: branch, activityId: activity,
                saleId: nil, limit: 1) else { return context }
            return context.withVerifiedDocumentsRead(branchId: branch, activityId: activity)
        } catch is CancellationError { throw CancellationError() }
        catch let error as APIError {
            if error.isUnauthorized || error == .missingAccessToken { throw error }
            return context
        } catch { return context }
    }

    private func discoverPayablesRead(in context: BusinessContextResponse, organizationId: String) async throws -> BusinessContextResponse {
        try Task.checkCancellation()
        let policy = BusinessProcurementAccessPolicy(activeModules: context.activeModules, effectivePermissions: context.effectivePermissions)
        guard policy.isModuleActive, !policy.allows(BusinessProcurementPermission.payablesView),
            let branch = context.activeBranchId, BusinessPayablesReadContract.identifier(branch),
            context.branches.filter({ $0.id == branch && $0.status.lowercased() == "active" }).count == 1
        else { return context }
        do {
            _ = try await BusinessProcurementAPIRepository(apiClient: apiClient).listScopedPayables(
                organizationId: organizationId, branchId: branch, filters: .init(branchId: branch, limit: 1))
            try Task.checkCancellation()
            return context.withVerifiedPayablesRead(branchId: branch)
        } catch is CancellationError { throw CancellationError() }
        catch let error as APIError {
            if error.isUnauthorized || error == .missingAccessToken { throw error }
            return context
        } catch { return context }
    }

    private func discoverPurchaseReceiptsRead(in context: BusinessContextResponse, organizationId: String) async throws -> BusinessContextResponse {
        try Task.checkCancellation()
        let policy = BusinessProcurementAccessPolicy(activeModules: context.activeModules, effectivePermissions: context.effectivePermissions)
        guard policy.isModuleActive, !policy.allows(BusinessProcurementPermission.purchaseReceiptsView),
            let branch = context.activeBranchId, BusinessPurchaseReadsContract.identifier(branch),
            context.branches.filter({ $0.id == branch && $0.status.lowercased() == "active" }).count == 1
        else { return context }
        do {
            _ = try await BusinessProcurementAPIRepository(apiClient: apiClient).listScopedPurchaseReceipts(
                organizationId: organizationId, branchId: branch, filters: .init(branchId: branch, limit: 1))
            try Task.checkCancellation()
            return context.withVerifiedPurchaseReceiptsRead(branchId: branch)
        } catch is CancellationError { throw CancellationError() }
        catch let error as APIError {
            if error.isUnauthorized || error == .missingAccessToken { throw error }
            return context
        } catch { return context }
    }

    private func discoverSupplierDocumentsRead(in context: BusinessContextResponse, organizationId: String) async throws -> BusinessContextResponse {
        try Task.checkCancellation()
        let policy = BusinessProcurementAccessPolicy(activeModules: context.activeModules, effectivePermissions: context.effectivePermissions)
        guard policy.isModuleActive, !policy.allows(BusinessProcurementPermission.supplierDocumentsView),
            let branch = context.activeBranchId, BusinessPurchaseReadsContract.identifier(branch),
            context.branches.filter({ $0.id == branch && $0.status.lowercased() == "active" }).count == 1
        else { return context }
        do {
            _ = try await BusinessProcurementAPIRepository(apiClient: apiClient).listScopedSupplierDocuments(
                organizationId: organizationId, branchId: branch, filters: .init(branchId: branch, limit: 1))
            try Task.checkCancellation()
            return context.withVerifiedSupplierDocumentsRead(branchId: branch)
        } catch is CancellationError { throw CancellationError() }
        catch let error as APIError {
            if error.isUnauthorized || error == .missingAccessToken { throw error }
            return context
        } catch { return context }
    }

    private func discoverPurchaseOrdersRead(in context: BusinessContextResponse, organizationId: String) async throws -> BusinessContextResponse {
        try Task.checkCancellation()
        let policy = BusinessProcurementAccessPolicy(activeModules: context.activeModules, effectivePermissions: context.effectivePermissions)
        guard policy.isModuleActive, !policy.allows(BusinessProcurementPermission.purchaseOrdersView),
            let branch = context.activeBranchId, BusinessPurchaseReadsContract.identifier(branch),
            context.branches.filter({ $0.id == branch && $0.status.lowercased() == "active" }).count == 1
        else { return context }
        do {
            _ = try await BusinessProcurementAPIRepository(apiClient: apiClient).listScopedPurchaseOrders(
                organizationId: organizationId, branchId: branch, filters: .init(branchId: branch, limit: 1))
            try Task.checkCancellation()
            return context.withVerifiedPurchaseOrdersRead(branchId: branch)
        } catch is CancellationError { throw CancellationError() }
        catch let error as APIError {
            if error.isUnauthorized || error == .missingAccessToken { throw error }
            return context
        } catch { return context }
    }

    private func discoverSupplierPaymentsRead(in context: BusinessContextResponse, organizationId: String) async throws -> BusinessContextResponse {
        try Task.checkCancellation()
        let policy = BusinessProcurementAccessPolicy(activeModules: context.activeModules, effectivePermissions: context.effectivePermissions)
        guard policy.isModuleActive, !policy.allows(BusinessProcurementPermission.supplierPaymentsView),
            let branch = context.activeBranchId, BusinessPurchaseReadsContract.identifier(branch),
            context.branches.filter({ $0.id == branch && $0.status.lowercased() == "active" }).count == 1
        else { return context }
        do {
            _ = try await BusinessProcurementAPIRepository(apiClient: apiClient).listScopedSupplierPayments(
                organizationId: organizationId, branchId: branch, filters: .init(branchId: branch, limit: 1))
            try Task.checkCancellation()
            return context.withVerifiedSupplierPaymentsRead(branchId: branch)
        } catch is CancellationError { throw CancellationError() }
        catch let error as APIError {
            if error.isUnauthorized || error == .missingAccessToken { throw error }
            return context
        } catch { return context }
    }

}
