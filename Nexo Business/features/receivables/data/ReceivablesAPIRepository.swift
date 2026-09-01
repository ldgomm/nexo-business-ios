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

class ReceivablesAPIRepository: ReceivablesRepository, @unchecked Sendable {
    private let apiClient: APIClient

    init(apiClient: APIClient) {
        self.apiClient = apiClient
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
                ]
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
                ]
            )
        )
    }
}

enum Business30RPGDReceivablesRoutes {
    static let receivables = "/api/v1/business/receivables"

    static func receivable(_ id: String) -> String { "\(receivables)/\(id)" }
    static func collections(_ id: String) -> String { "\(receivable(id))/collections" }
}

final class Business30RPGDReceivablesAPIRepository: Business30RPGDReceivablesAuthorityRepository {
    typealias ListLoader = () async throws -> [Business30RPGDReceivableProjection]
    typealias ItemLoader = (String) async throws -> Business30RPGDReceivableProjection
    typealias CollectionSender = (Business30RPGDReceivableCollectionIntent, Business30RPGDCommandIdentity) async throws -> Business30RPGDReceivableCollectionOutcome

    private let listLoader: ListLoader
    private let itemLoader: ItemLoader
    private let collectionSender: CollectionSender

    init(listLoader: @escaping ListLoader, itemLoader: @escaping ItemLoader, collectionSender: @escaping CollectionSender) {
        self.listLoader = listLoader
        self.itemLoader = itemLoader
        self.collectionSender = collectionSender
    }

    func loadReceivables() async throws -> [Business30RPGDReceivableProjection] { try await listLoader() }
    func loadReceivable(id: String) async throws -> Business30RPGDReceivableProjection { try await itemLoader(id) }
    func submitCollection(_ intent: Business30RPGDReceivableCollectionIntent, identity: Business30RPGDCommandIdentity) async throws -> Business30RPGDReceivableCollectionOutcome {
        try await collectionSender(intent, identity)
    }
}
extension ReceivablesAPIRepository: BusinessCommandSecurityParticipant {
    static let commandSecurityBinding = BusinessCommandSecurityBinding(
        feature: "receivables",
        requirement: .init(permission: "receivables.mutate", capability: "receivables"),
        supportsMutation: true
    )
}
