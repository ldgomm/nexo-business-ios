//
//  BusinessReportsRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

enum BusinessReportsHTTPMethod: String, Equatable, Sendable {
    case get = "GET"
    case post = "POST"
}

struct BusinessReportsTransportRequest: Equatable, Sendable {
    let method: BusinessReportsHTTPMethod
    let url: URL
    let headers: [String: String]
    let body: Data?
}

struct BusinessReportsTransportResponse: Equatable, Sendable {
    let statusCode: Int
    let headers: [String: String]
    let data: Data
}

typealias BusinessReportsTransport = @Sendable (BusinessReportsTransportRequest) async throws -> BusinessReportsTransportResponse

protocol BusinessReportsRepository: Sendable {
    func fetchCatalogue(
        context: BusinessReportSecurityContext,
        cursor: String?,
        pageSize: Int
    ) async throws -> BusinessReportCatalogue

    func fetchSnapshot(
        reportDefinitionId: String,
        parameters: [String: String],
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportSnapshot

    func fetchDailyFinance(
        businessDate: String,
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportSnapshot

    func fetchDrillDown(
        snapshotId: String,
        lineId: String,
        cursor: String?,
        pageSize: Int,
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportDrillDown

    func requestExport(
        _ request: BusinessReportExportRequest,
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportExportJob

    func fetchExportJob(
        id: String,
        context: BusinessReportSecurityContext
    ) async throws -> BusinessReportExportJob
}

enum BusinessReportExportIdentity {
    static func idempotencyKey(
        context: BusinessReportSecurityContext,
        request: BusinessReportExportRequest
    ) -> String {
        let parameters = request.parameters
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "&")
        let canonical = [
            context.tenantId,
            context.actorId,
            request.logicalIntentId,
            request.reportDefinitionId,
            request.snapshotId,
            request.format.rawValue,
            parameters
        ].joined(separator: "|")
        var hash: UInt64 = 14695981039346656037
        for byte in canonical.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return String(format: "report-export-%016llx", hash)
    }
}
