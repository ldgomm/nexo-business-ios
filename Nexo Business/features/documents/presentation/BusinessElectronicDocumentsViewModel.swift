//
//  BusinessElectronicDocumentsViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 11/6/26.
//
import Foundation
import Observation

@MainActor
@Observable
class BusinessElectronicDocumentsViewModel {
    private var readAccess = BusinessReadAccessState()
    private var documentReadGeneration: UInt64 = 0
    var isAccessDenied: Bool { readAccess.isDenied }
    var accessGeneration: UInt64 { readAccess.generation }
    private(set) var documents: [BusinessDocument] = []
    private(set) var isLoading = false
    private(set) var isRetryingDocumentId: String?
    var statusFilter = ""
    var environmentFilter = ""
    var saleIdFilter = ""
    var errorMessage: String?
    var infoMessage: String?

    let organizationId: String
    let effectivePermissions: Set<String>
    private let repository: BusinessDocumentsRepository

    init(
        organizationId: String,
        effectivePermissions: Set<String>,
        documentsRepository: BusinessDocumentsRepository
    ) {
        self.organizationId = organizationId
        self.effectivePermissions = effectivePermissions
        self.repository = documentsRepository
    }

    var shouldLoadOnAppear: Bool {
        documents.isEmpty && !isLoading
    }

    var canList: Bool {
        hasPermission([
            "documents.electronic_invoice.list",
            "documents.electronic_invoice.view",
            "business.documents.view",
            "documents.view"
        ])
    }

    var activeFiltersDescription: String {
        var parts: [String] = []
        if !normalized(statusFilter).isEmpty { parts.append("Estado: \(normalized(statusFilter))") }
        if !normalized(environmentFilter).isEmpty { parts.append("Ambiente: \(normalized(environmentFilter))") }
        if !normalized(saleIdFilter).isEmpty { parts.append("Venta: \(normalized(saleIdFilter))") }
        return parts.isEmpty ? "Sin filtros" : parts.joined(separator: " · ")
    }

    func load() async {
        guard canList else {
            restrictAccess()
            errorMessage = "No tienes permiso para consultar comprobantes electrónicos."
            return
        }

        guard !isLoading else { return }

        documentReadGeneration &+= 1
        isLoading = true
        let generation = accessGeneration
        errorMessage = nil
        infoMessage = nil

        defer { isLoading = false }

        do {
            let response = try await repository.listElectronicDocuments(
                organizationId: organizationId,
                filters: BusinessElectronicDocumentFilters(
                    saleId: emptyToNil(saleIdFilter),
                    status: emptyToNil(statusFilter),
                    environment: emptyToNil(environmentFilter),
                    limit: 100
                )
            )
            guard readAccess.acceptRead(generation) else { return }
            documents = BusinessDocument.mergeUniquePreferBest(response.documents)
            infoMessage = response.documents.isEmpty ? "No hay comprobantes electrónicos para mostrar." : nil
        } catch {
            guard readAccess.isCurrent(generation) else { return }
            if !recordAccessFailure(error) {
                if let apiError = error as? APIError {
                    handle(apiError: apiError)
                } else {
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    func makeDetailViewModel(for document: BusinessDocument) -> BusinessElectronicDocumentDetailViewModel? {
        guard !isAccessDenied, documents.contains(where: { $0.documentId == document.documentId }) else { return nil }
        let generation = accessGeneration
        let documentGeneration = documentReadGeneration
        return BusinessElectronicDocumentDetailViewModel(
            organizationId: organizationId,
            documentId: document.documentId,
            effectivePermissions: effectivePermissions,
            documentsRepository: repository,
            isContextCurrent: { [weak self] in
                guard let self else { return false }
                return self.readAccess.acceptsUpdate(generation) && !self.isLoading
                    && self.documentReadGeneration == documentGeneration
                    && self.documents.contains(where: { $0.documentId == document.documentId })
            },
            onDocumentMutated: { [weak self] in
                guard let self, self.readAccess.acceptsUpdate(generation) else { return }
                await self.load()
            },
            onAccessDenied: { [weak self] error in
                guard let self, self.readAccess.acceptsUpdate(generation) else { return }
                self.recordAccessFailure(error)
            }
        )
    }

    func canPresentResult(from generation: UInt64) -> Bool {
        readAccess.acceptsUpdate(generation)
    }

    @discardableResult
    func recordAccessFailure(_ error: Error) -> Bool {
        guard BusinessReadAccessState.isDenial(error) else { return false }
        restrictAccess()
        return true
    }

    private func restrictAccess() {
        readAccess.deny()
        documents = []
        isRetryingDocumentId = nil
        saleIdFilter = ""
        infoMessage = nil
        errorMessage = BusinessReadAccessState.restrictedMessage
    }

    func clearFiltersAndReload() async {
        statusFilter = ""
        environmentFilter = ""
        saleIdFilter = ""
        await load()
    }

    func resetMessages() {
        errorMessage = nil
        infoMessage = nil
    }

    private func sortDocuments(_ lhs: BusinessDocument, _ rhs: BusinessDocument) -> Bool {
        BusinessDocument.businessSort(lhs, rhs)
    }

    private func handle(apiError: APIError) {
        errorMessage = apiError.userMessage
        if apiError.statusCode == 409 || apiError.statusCode == 428 {
            infoMessage = "Actualiza el contexto del negocio antes de continuar."
        }
    }

    private func hasPermission(_ candidates: [String]) -> Bool {
        effectivePermissions.contains("*") || candidates.contains { effectivePermissions.contains($0) }
    }

    private func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func emptyToNil(_ value: String) -> String? {
        let value = normalized(value)
        return value.isEmpty ? nil : value
    }
}
