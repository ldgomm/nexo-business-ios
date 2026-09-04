//
//  BusinessPayrollReviewRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Foundation

protocol BusinessPayrollReviewRepository {
    func loadPayrollRuns() async throws -> [BusinessPayrollReviewSnapshot]
    func loadPayrollRun(id: String) async throws -> BusinessPayrollReviewSnapshot
    func loadPayslip(id: String) async throws -> BusinessPayslipProjection
}

enum BusinessPayrollReviewRepositoryFailure: Error, Equatable {
    case denied
    case notFound
    case unavailable
}
