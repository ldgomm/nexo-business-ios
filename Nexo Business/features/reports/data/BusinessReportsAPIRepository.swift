//
//  BusinessReportsAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

final class BusinessReportsAPIRepository: BusinessReportsRepository, @unchecked Sendable {
    private let baseURL: URL
    private let transport: BusinessReportsTransport
    private let accessPolicy: BusinessReportAccessPolicy
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(
        baseURL: URL,
        transport: @escaping BusinessReportsTransport,
        accessPolicy: BusinessReportAccessPolicy = BusinessReportAccessPolicy()
    ) {
        self.baseURL = baseURL
        self.transport = transport
        self.accessPolicy = accessPolicy
        self.encoder = JSONEncoder()
        self.decoder = JSONDecoder()
    }

    func fetchCatalogue(
        context: BusinessReportSecurityContext,
        cursor: String?,
        pageSize: Int
    ) async throws -> BusinessReportCatalogue {
        try accessPolicy.authoriseRead(context: context)
        let bounded = try accessPolicy.boundedPageSize(pageSize)
        var query = [URLQueryItem(name: "page_size", value: String(bounded))]
        if let cursor, !cursor.isEmpty {
            query.append(URLQueryItem(name: "cursor", value: cursor))
        }
        return try await execute(
            method: .get,
            components: ["api", "v1", "reports", "catalogue"],
            query: query,
            body: nil,
            extraHeaders: [:],
            context: context,
            as: BusinessReportCatalogue.self
        )
    }

    func fetchSnapshot(
        reportDefinitionId: String,
        parameters: [String: String],
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportSnapshot {
        try accessPolicy.authoriseRead(context: context)
        let identifier = try accessPolicy.validatedIdentifier(reportDefinitionId)
        let body = try encoder.encode(SnapshotRequest(parameters: parameters))
        return try await execute(
            method: .post,
            components: ["api", "v1", "reports", "definitions", identifier, "snapshots"],
            query: [],
            body: body,
            extraHeaders: [:],
            context: context,
            as: BusinessReportSnapshot.self
        )
    }

    func fetchDailyFinance(
        businessDate: String,
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportSnapshot {
        try accessPolicy.authoriseRead(context: context)
        guard !businessDate.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BusinessReportsAccessError.invalidIdentifier
        }
        return try await execute(
            method: .get,
            components: ["api", "v1", "reports", "daily-finance"],
            query: [URLQueryItem(name: "business_date", value: businessDate)],
            body: nil,
            extraHeaders: [:],
            context: context,
            as: BusinessReportSnapshot.self
        )
    }

    func fetchDrillDown(
        snapshotId: String,
        lineId: String,
        cursor: String?,
        pageSize: Int,
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportDrillDown {
        try accessPolicy.authoriseDrillDown(context: context)
        let snapshot = try accessPolicy.validatedIdentifier(snapshotId)
        let line = try accessPolicy.validatedIdentifier(lineId)
        let bounded = try accessPolicy.boundedPageSize(pageSize)
        var query = [URLQueryItem(name: "page_size", value: String(bounded))]
        if let cursor, !cursor.isEmpty {
            query.append(URLQueryItem(name: "cursor", value: cursor))
        }
        return try await execute(
            method: .get,
            components: ["api", "v1", "reports", "snapshots", snapshot, "lines", line, "drill-down"],
            query: query,
            body: nil,
            extraHeaders: [:],
            context: context,
            as: BusinessReportDrillDown.self
        )
    }

    func requestExport(
        _ request: BusinessReportExportRequest,
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportExportJob {
        try accessPolicy.authoriseExport(context: context, formulaSafe: request.formulaSafeRequired)
        _ = try accessPolicy.validatedIdentifier(request.logicalIntentId)
        _ = try accessPolicy.validatedIdentifier(request.reportDefinitionId)
        _ = try accessPolicy.validatedIdentifier(request.snapshotId)
        let body = try encoder.encode(request)
        return try await execute(
            method: .post,
            components: ["api", "v1", "report-exports"],
            query: [],
            body: body,
            extraHeaders: ["Idempotency-Key": BusinessReportExportIdentity.idempotencyKey(context: context, request: request)],
            context: context,
            as: BusinessReportExportJob.self
        )
    }

    func fetchExportJob(
        id: String,
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportExportJob {
        try accessPolicy.authoriseExport(context: context, formulaSafe: true)
        let identifier = try accessPolicy.validatedIdentifier(id)
        return try await execute(
            method: .get,
            components: ["api", "v1", "report-exports", identifier],
            query: [],
            body: nil,
            extraHeaders: [:],
            context: context,
            as: BusinessReportExportJob.self
        )
    }

    private func execute<Payload>(
        method: BusinessReportsHTTPMethod,
        components: [String],
        query: [URLQueryItem],
        body: Data?,
        extraHeaders: [String: String],
        context: BusinessReportSecurityContext,
        as type: Payload.Type
    ) async throws -> Payload where Payload: Codable & Equatable & Sendable {
        var url = baseURL
        for component in components {
            url.appendPathComponent(component)
        }
        if !query.isEmpty {
            guard var urlComponents = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                throw BusinessReportsAccessError.invalidIdentifier
            }
            urlComponents.queryItems = query
            guard let resolved = urlComponents.url else {
                throw BusinessReportsAccessError.invalidIdentifier
            }
            url = resolved
        }
        var headers = [
            "Accept": "application/json",
            "Content-Type": "application/json",
            "Authorization": "Bearer \(context.accessToken)",
            "X-Nexo-Tenant-ID": context.tenantId,
            "X-Nexo-Actor-ID": context.actorId,
            "X-Nexo-Session-ID": context.sessionId,
            "X-Nexo-Security-Revision": context.securityRevision
        ]
        for (key, value) in extraHeaders { headers[key] = value }
        let request = BusinessReportsTransportRequest(method: method, url: url, headers: headers, body: body)
        let response: BusinessReportsTransportResponse
        do {
            response = try await transport(request)
        } catch let error as BusinessReportsAccessError {
            throw error
        } catch {
            throw BusinessReportsAccessError.transport(String(describing: error))
        }
        guard (200..<300).contains(response.statusCode) else {
            throw BusinessReportsAccessError.backendRejected(response.statusCode)
        }
        let envelope: BusinessReportAuthorityEnvelope<Payload>
        do {
            envelope = try decoder.decode(BusinessReportAuthorityEnvelope<Payload>.self, from: response.data)
        } catch {
            throw BusinessReportsAccessError.malformedResponse
        }
        try accessPolicy.validateResponseScope(envelope, context: context)
        return envelope.payload
    }
}

private struct SnapshotRequest: Codable, Equatable, Sendable {
    let parameters: [String: String]
}
