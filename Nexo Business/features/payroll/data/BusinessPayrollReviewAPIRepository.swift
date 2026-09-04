//
//  BusinessPayrollReviewAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Foundation

struct BusinessPayrollReviewTransportRequest: Equatable {
    let method: String
    let path: String
    let headers: [String: String]
}

final class BusinessPayrollReviewAPIRepository: BusinessPayrollReviewRepository {
    typealias Transport = (BusinessPayrollReviewTransportRequest) async throws -> Data

    private let transport: Transport
    private let decoder: JSONDecoder

    init(transport: @escaping Transport, decoder: JSONDecoder = JSONDecoder()) {
        self.transport = transport
        self.decoder = decoder
    }

    func loadPayrollRuns() async throws -> [BusinessPayrollReviewSnapshot] {
        try await decode([BusinessPayrollReviewSnapshot].self, path: "/business/runtime/payroll-review/runs")
    }

    func loadPayrollRun(id: String) async throws -> BusinessPayrollReviewSnapshot {
        try await decode(BusinessPayrollReviewSnapshot.self, path: "/business/runtime/payroll-review/runs/\(id)")
    }

    func loadPayslip(id: String) async throws -> BusinessPayslipProjection {
        try await decode(BusinessPayslipProjection.self, path: "/business/runtime/payroll-review/payslips/\(id)")
    }

    private func decode<Value: Decodable>(_ type: Value.Type, path: String) async throws -> Value {
        let data = try await transport(.init(method: "GET", path: path, headers: [:]))
        return try decoder.decode(type, from: data)
    }
}
