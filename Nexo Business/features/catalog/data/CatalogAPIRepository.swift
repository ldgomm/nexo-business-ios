//
//  CatalogAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation

enum BusinessCatalogRoutes {
    static let items = "/api/v1/business/catalog/items"

    static func masterTemplates(organizationId: String) -> String {
        "/organizations/\(organizationId)/catalog/master/templates"
    }

    static func copyFromMaster(organizationId: String) -> String {
        "/organizations/\(organizationId)/catalog/items/copy-from-master"
    }
}

class CatalogAPIRepository: CatalogRepository, @unchecked Sendable {
    private let apiClient: APIClient
    private let revisionRegistry: BusinessRevisionRegistry

    init(
        apiClient: APIClient,
        revisionRegistry: BusinessRevisionRegistry = .shared
    ) {
        self.apiClient = apiClient
        self.revisionRegistry = revisionRegistry
    }

    func search(
        organizationId: String,
        branchId: String,
        activityId: String,
        catalogRevision: String,
        query: String,
        limit: Int = 20
    ) async throws -> CatalogSearchResponse {
        let response: CatalogSearchResponse = try await apiClient.send(
            APIRequest(
                method: .get,
                path: BusinessCatalogRoutes.items,
                queryItems: [
                    URLQueryItem(name: "branchId", value: branchId),
                    URLQueryItem(name: "activityId", value: activityId),
                    URLQueryItem(name: "q", value: query),
                    URLQueryItem(name: "limit", value: String(limit)),
                    URLQueryItem(name: "status", value: "active")
                ],
                headers: catalogHeaders(
                    organizationId: organizationId,
                    branchId: branchId,
                    activityId: activityId,
                    catalogRevision: catalogRevision
                )
            )
        )

        await revisionRegistry.observeCatalogRevision(
            organizationId: organizationId,
            branchId: branchId,
            activityId: activityId,
            catalogRevision: response.catalogRevision
        )

        return response
    }



    func searchSuggestions(
        organizationId: String,
        query: String,
        limit: Int = 20
    ) async throws -> CatalogSuggestionSearchResponse {
        try await apiClient.send(
            APIRequest(
                method: .get,
                path: BusinessCatalogRoutes.masterTemplates(organizationId: organizationId),
                queryItems: [
                    URLQueryItem(name: "query", value: query),
                    URLQueryItem(name: "limit", value: String(limit))
                ],
                headers: [BusinessHeaders.organizationId: organizationId]
            )
        )
    }

    func adoptSuggestion(
        organizationId: String,
        branchId: String?,
        activityId: String,
        template: PlatformCatalogTemplateSuggestion,
        localPrice: MoneyAmount,
        taxProfileCode: String,
        reason: String
    ) async throws -> BusinessCatalogItem {
        let request = CatalogCopyFromTemplateRequest(
            templateId: template.id,
            branchId: branchId,
            activityId: activityId,
            localPrice: localPrice,
            taxProfileCode: taxProfileCode,
            reason: reason
        )

        return try await apiClient.send(
            APIRequest<BusinessCatalogItem>.json(
                method: .post,
                path: BusinessCatalogRoutes.copyFromMaster(organizationId: organizationId),
                body: request,
                headers: [BusinessHeaders.organizationId: organizationId]
            )
        )
    }

    private func catalogHeaders(
        organizationId: String,
        branchId: String,
        activityId: String,
        catalogRevision: String
    ) -> [String: String] {
        var headers: [String: String] = [
            BusinessHeaders.organizationId: organizationId,
            BusinessHeaders.branchId: branchId,
            BusinessHeaders.activityId: activityId
        ]

        let normalizedRevision = catalogRevision.trimmingCharacters(in: .whitespacesAndNewlines)
        if !normalizedRevision.isEmpty {
            headers[BusinessHeaders.catalogRevision] = normalizedRevision
        }

        return headers
    }
}

enum Business30RPGDCatalogueRoutes {
    static let catalogue = "/api/v1/business/catalogue"

    static func item(_ id: String) -> String {
        "\(catalogue)/\(id)"
    }

    static func activation(_ id: String) -> String {
        "\(item(id))/activation-requests"
    }
}

final class Business30RPGDCatalogueAPIRepository: Business30RPGDCatalogueAuthorityRepository {
    typealias PageLoader = (String?) async throws -> Business30RPGDCataloguePage
    typealias ItemLoader = (String) async throws -> Business30RPGDCatalogueItemProjection
    typealias CommandSender = (Business30RPGDCatalogueCommand, Business30RPGDCommandIdentity) async throws -> Business30RPGDCatalogueItemProjection

    private let pageLoader: PageLoader
    private let itemLoader: ItemLoader
    private let commandSender: CommandSender

    init(pageLoader: @escaping PageLoader, itemLoader: @escaping ItemLoader, commandSender: @escaping CommandSender) {
        self.pageLoader = pageLoader
        self.itemLoader = itemLoader
        self.commandSender = commandSender
    }

    func loadPage(cursor: String?) async throws -> Business30RPGDCataloguePage {
        try await pageLoader(cursor)
    }

    func loadItem(id: String) async throws -> Business30RPGDCatalogueItemProjection {
        try await itemLoader(id)
    }

    func submit(command: Business30RPGDCatalogueCommand, identity: Business30RPGDCommandIdentity) async throws -> Business30RPGDCatalogueItemProjection {
        try await commandSender(command, identity)
    }
}
