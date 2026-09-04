//
//  PayrollReviewViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Combine
import Foundation

final class PayrollReviewViewModel: ObservableObject {
    enum State: Equatable {
        case idle
        case loading
        case loaded([BusinessPayrollReviewSnapshot])
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    private let repository: any BusinessPayrollReviewRepository

    init(repository: any BusinessPayrollReviewRepository) { self.repository = repository }

    func load() async {
        state = .loading
        do { state = .loaded(try await repository.loadPayrollRuns()) }
        catch { state = .failed("No se pudo cargar la información autorizada de nómina.") }
    }

    func clearSensitiveProjections() {
        state = .idle
    }
}
