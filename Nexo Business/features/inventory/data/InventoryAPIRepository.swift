//
//  InventoryAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation

enum BusinessInventoryRoutes {
    static let stock = "/api/v1/business/inventory/stock"
    static let adjustments = "/api/v1/business/inventory/adjustments"

    static func stockItem(itemId: String) -> String {
        "/api/v1/business/inventory/stock/\(itemId)"
    }

    static func movements(itemId: String) -> String {
        "/api/v1/business/inventory/stock/\(itemId)/movements"
    }

    static func inventorySettings(productId: String) -> String {
        "/api/v1/business/products/\(productId)/inventory-settings"
    }
}

class InventoryAPIRepository: InventoryRepository, @unchecked Sendable {
    private let apiClient: APIClient

    init(apiClient: APIClient) {
        self.apiClient = apiClient
    }

    func listItems(
        organizationId: String,
        branchId: String,
        activityId: String,
        catalogRevision: String,
        query: String,
        stockStatus: InventoryItemStockStatus,
        limit: Int = 50
    ) async throws -> InventoryItemsResponse {
        try await listItems(
            organizationId: organizationId,
            branchId: branchId,
            activityId: activityId,
            catalogRevision: catalogRevision,
            query: query,
            stockStatus: stockStatus,
            cursor: nil,
            limit: limit
        )
    }

    func listItems(
        organizationId: String,
        branchId: String,
        activityId: String,
        catalogRevision: String,
        query: String,
        stockStatus: InventoryItemStockStatus,
        cursor: String? = nil,
        limit: Int = 50
    ) async throws -> InventoryItemsResponse {
        var queryItems = [
            URLQueryItem(name: "branchId", value: branchId),
            URLQueryItem(name: "activityId", value: activityId),
            URLQueryItem(name: "limit", value: String(limit))
        ]

        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedQuery.isEmpty {
            queryItems.append(URLQueryItem(name: "q", value: trimmedQuery))
        }

        if let stockStatus = stockStatus.queryValue {
            queryItems.append(URLQueryItem(name: "stockStatus", value: stockStatus))
        }

        if let cursor, !cursor.isEmpty {
            queryItems.append(URLQueryItem(name: "cursor", value: cursor))
        }

        return try await apiClient.send(
            APIRequest(
                method: .get,
                path: BusinessInventoryRoutes.stock,
                queryItems: queryItems,
                headers: [
                    BusinessHeaders.organizationId: organizationId,
                    BusinessHeaders.catalogRevision: catalogRevision
                ]
            )
        )
    }

    func listMovements(
        organizationId: String,
        branchId: String,
        catalogItemId: String,
        limit: Int = 30
    ) async throws -> InventoryMovementsResponse {
        try await apiClient.send(
            APIRequest(
                method: .get,
                path: BusinessInventoryRoutes.movements(itemId: catalogItemId),
                queryItems: [
                    URLQueryItem(name: "branchId", value: branchId),
                    URLQueryItem(name: "limit", value: String(limit))
                ],
                headers: [
                    BusinessHeaders.organizationId: organizationId
                ]
            )
        )
    }

    func stockItem(
        organizationId: String,
        itemId: String,
        catalogRevision: String
    ) async throws -> InventoryStockItemResponse {
        try await apiClient.send(
            APIRequest(
                method: .get,
                path: BusinessInventoryRoutes.stockItem(itemId: itemId),
                headers: [
                    BusinessHeaders.organizationId: organizationId,
                    BusinessHeaders.catalogRevision: catalogRevision
                ]
            )
        )
    }

    func lookupStock(
        organizationId: String,
        branchId: String,
        itemId: String,
        catalogRevision: String
    ) async throws -> InventoryStockLookupResponse {
        try await apiClient.send(
            APIRequest(
                method: .get,
                path: BusinessInventoryRoutes.stockItem(itemId: itemId),
                queryItems: [
                    URLQueryItem(name: "branchId", value: branchId)
                ],
                headers: [
                    BusinessHeaders.organizationId: organizationId,
                    BusinessHeaders.catalogRevision: catalogRevision
                ]
            )
        )
    }

    func adjust(
        organizationId: String,
        branchId: String,
        catalogItemId: String,
        catalogRevision: String,
        idempotencyKey: IdempotencyKey,
        request body: InventoryAdjustmentRequest
    ) async throws -> InventoryAdjustmentResponse {
        try await apiClient.send(
            try APIRequest<InventoryAdjustmentResponse>.json(
                method: .post,
                path: BusinessInventoryRoutes.adjustments,
                body: body.withContext(branchId: branchId, catalogItemId: catalogItemId),
                headers: [
                    BusinessHeaders.organizationId: organizationId,
                    BusinessHeaders.catalogRevision: catalogRevision,
                    BusinessHeaders.idempotencyKey: idempotencyKey.rawValue
                ]
            )
        )
    }
}

enum Business30RPGDInventoryRoutes {
    static let warehouses = "/api/v1/business/inventory/warehouses"
    static let inventory = "/api/v1/business/inventory/items"
    static let counts = "/api/v1/business/inventory/counts"
    static let adjustments = "/api/v1/business/inventory/adjustments"
    static let transfers = "/api/v1/business/inventory/transfers"
}

final class Business30RPGDInventoryAPIRepository: Business30RPGDInventoryAuthorityRepository {
    typealias WarehousesLoader = () async throws -> [Business30RPGDWarehouseProjection]
    typealias InventoryLoader = (String) async throws -> [Business30RPGDInventoryItemProjection]
    typealias ItemLoader = (String, String) async throws -> Business30RPGDInventoryItemProjection
    typealias CommandSender = (Business30RPGDInventoryCommand, Business30RPGDCommandIdentity) async throws -> Business30RPGDInventoryCommandOutcome

    private let warehousesLoader: WarehousesLoader
    private let inventoryLoader: InventoryLoader
    private let itemLoader: ItemLoader
    private let commandSender: CommandSender

    init(
        warehousesLoader: @escaping WarehousesLoader,
        inventoryLoader: @escaping InventoryLoader,
        itemLoader: @escaping ItemLoader,
        commandSender: @escaping CommandSender
    ) {
        self.warehousesLoader = warehousesLoader
        self.inventoryLoader = inventoryLoader
        self.itemLoader = itemLoader
        self.commandSender = commandSender
    }

    func loadWarehouses() async throws -> [Business30RPGDWarehouseProjection] { try await warehousesLoader() }
    func loadInventory(warehouseId: String) async throws -> [Business30RPGDInventoryItemProjection] { try await inventoryLoader(warehouseId) }
    func loadItem(id: String, warehouseId: String) async throws -> Business30RPGDInventoryItemProjection { try await itemLoader(id, warehouseId) }
    func submit(command: Business30RPGDInventoryCommand, identity: Business30RPGDCommandIdentity) async throws -> Business30RPGDInventoryCommandOutcome {
        try await commandSender(command, identity)
    }
}
