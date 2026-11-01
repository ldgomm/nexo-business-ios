//
//  ReceivablesAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation

enum BusinessReceivablesRoutes {
    static let list = "/api/v1/business/receivables"
    static let create = "/api/v1/business/receivables"
    static let collect = "/api/v1/business/receivables/collect"
}

class ReceivablesAPIRepository: ReceivablesRepository, ReceivablesScopedReadRepository, @unchecked Sendable {
    private let apiClient: APIClient

    @MainActor let commandOutcomeStore: SaleCommandOutcomeStore?

    init(apiClient: APIClient, commandOutcomeStore: SaleCommandOutcomeStore? = nil) {
        self.apiClient = apiClient
        self.commandOutcomeStore = commandOutcomeStore
    }

    func list(
        organizationId: String,
        customerId: String?,
        status: String?,
        limit: Int
    ) async throws -> ReceivablesListResponse {
        var queryItems = [
            URLQueryItem(name: "limit", value: String(limit))
        ]

        if let customerId = customerId?.trimmingCharacters(in: .whitespacesAndNewlines), !customerId.isEmpty {
            queryItems.append(URLQueryItem(name: "customerId", value: customerId))
        }

        if let status = status?.trimmingCharacters(in: .whitespacesAndNewlines), !status.isEmpty {
            queryItems.append(URLQueryItem(name: "status", value: status))
        }

        return try await apiClient.send(
            APIRequest(
                method: .get,
                path: BusinessReceivablesRoutes.list,
                queryItems: queryItems,
                headers: [
                    BusinessHeaders.organizationId: organizationId
                ]
            )
        )
    }

    func listScoped(
        organizationId: String, branchId: String, customerId: String?, status: String?, limit: Int
    ) async throws -> ReceivablesListResponse {
        try Task.checkCancellation()
        guard ReceivablesReadContract.identifier(organizationId), ReceivablesReadContract.identifier(branchId),
              customerId == nil || ReceivablesReadContract.identifier(customerId!),
              ReceivablesReadContract.statuses(status) != nil, (1...250).contains(limit) else {
            throw APIError.invalidURL
        }
        var query = [URLQueryItem(name: "branchId", value: branchId), URLQueryItem(name: "limit", value: String(limit))]
        if let customerId { query.append(URLQueryItem(name: "customerId", value: customerId)) }
        if let status { query.append(URLQueryItem(name: "status", value: status)) }
        let response: ReceivablesListResponse = try await apiClient.send(APIRequest(
            method: .get, path: BusinessReceivablesRoutes.list, queryItems: query,
            headers: [BusinessHeaders.organizationId: organizationId, BusinessHeaders.branchId: branchId,
                      "Cache-Control": "no-cache"], allowsAutomaticRetry: false))
        try Task.checkCancellation()
        guard response.isBoundReceivablesRead(organizationId: organizationId, branchId: branchId,
            customerId: customerId, status: status, limit: limit) else {
            throw APIError.decodingFailed("La respuesta no corresponde a las cuentas solicitadas.")
        }
        return response
    }

    func create(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request body: CreateReceivableRequest
    ) async throws -> ReceivableResponse {
        try await apiClient.send(
            try APIRequest<ReceivableResponse>.json(
                method: .post,
                path: BusinessReceivablesRoutes.create,
                body: body,
                headers: [
                    BusinessHeaders.organizationId: organizationId,
                    BusinessHeaders.idempotencyKey: idempotencyKey.rawValue
                ],
                allowsAutomaticRetry: false
            )
        )
    }

    func collect(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request body: CollectReceivableRequest
    ) async throws -> ReceivableCollectionResponse {
        try await apiClient.send(
            try APIRequest<ReceivableCollectionResponse>.json(
                method: .post,
                path: BusinessReceivablesRoutes.collect,
                body: body,
                headers: [
                    BusinessHeaders.organizationId: organizationId,
                    BusinessHeaders.idempotencyKey: idempotencyKey.rawValue
                ],
                allowsAutomaticRetry: false
            )
        )
    }
}

extension ReceivablesAPIRepository: BusinessCommandSecurityParticipant {
    static let commandSecurityBinding = BusinessCommandSecurityBinding(
        feature: "receivables",
        requirement: .init(permission: "receivables.mutate", capability: "receivables"),
        supportsMutation: true
    )
}
