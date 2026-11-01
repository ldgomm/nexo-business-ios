//
//  PayrollReviewViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//
import Foundation
import Observation

@MainActor
@Observable
final class PayrollReviewViewModel {
    enum State: Equatable {
        case idle
        case loading
        case loaded([BusinessPayrollReviewSnapshot])
        case payslips([BusinessPayslipProjection])
        case failed(String)
    }

    let accessScope: BusinessWorkforceAccessScope
    private let repository: any BusinessPayrollReviewRepository
    private let accessContext: BusinessPayrollReviewAccessContext?
    private var storedState: State = .idle
    private var operation = UUID()
    private var seenGeneration: UInt64
    private var readGeneration: UInt64?
    private var readDestination: BusinessPayrollSurfaceDestination?

    init(repository: any BusinessPayrollReviewRepository,
         accessContext: BusinessPayrollReviewAccessContext? = nil,
         accessScope: BusinessWorkforceAccessScope? = nil) {
        self.repository = repository
        self.accessContext = accessContext
        let scope = accessScope ?? BusinessWorkforceAccessScope()
        self.accessScope = scope
        seenGeneration = scope.generation
    }

    var isAccessDenied: Bool { accessScope.isDenied || seenGeneration != accessScope.generation }
    var state: State {
        isAccessDenied ? .failed(BusinessReadAccessState.restrictedMessage) : storedState
    }
    var hasAuthorizedRead: Bool {
        !isAccessDenied && accessScope.accepts(readGeneration) && readDestination != nil
    }
    func canPresent(destination: BusinessPayrollSurfaceDestination, context: BusinessPayrollReviewAccessContext) -> Bool {
        hasAuthorizedRead && readDestination == destination && accessContext == context && permits(destination)
    }

    func clearSensitiveProjections() {
        operation = UUID()
        storedState = .idle
        readGeneration = nil
        readDestination = nil
    }

    func load(destination: BusinessPayrollSurfaceDestination, context: BusinessPayrollReviewAccessContext) async {
        guard accessContext == context else {
            clearSensitiveProjections()
            storedState = .failed("El acceso cambió. Vuelve a abrir esta pantalla.")
            return
        }
        await load(destination: destination)
    }

    func load(destination: BusinessPayrollSurfaceDestination = .payrollReview) async {
        guard !Task.isCancelled else { return }
        clearSensitiveProjections()
        guard permits(destination) else { deny(); return }
        // The existing discovery route requires payroll-review authority. Self-read
        // permission alone must never be promoted to access the aggregate payroll list.
        if destination == .myPayslip, let accessContext,
           !BusinessPayrollReviewAccessPolicy.canAccess(.payrollRunReview, context: accessContext) {
            storedState = .failed("No se pueden consultar tus comprobantes con el acceso actual.")
            return
        }
        let request = operation
        let generation = accessScope.generation
        storedState = .loading
        defer {
            if operation == request && Task.isCancelled { clearSensitiveProjections() }
        }
        do {
            let runs = try await repository.loadPayrollRuns()
            guard current(request, generation) else { return }
            guard valid(runs) else { throw ResponseFailure.mismatchedReference }
            switch destination {
            case .payrollReview:
                accept(.loaded(runs), destination: destination, generation: generation)
            case .myPayslip:
                guard let owner = accessContext?.employeeId else { throw ResponseFailure.mismatchedReference }
                let references = runs.flatMap(\.payslips).filter { $0.employeeId == owner }
                var values: [BusinessPayslipProjection] = []
                for reference in references {
                    guard current(request, generation) else { return }
                    let value = try await repository.loadPayslip(id: reference.id)
                    guard current(request, generation) else { return }
                    guard matches(value, reference: reference, employeeId: owner) else {
                        throw ResponseFailure.mismatchedReference
                    }
                    values.append(value)
                }
                // Embedded rows provide references only. Publish after every own read
                // succeeds; do not retain other employees' rows or aggregate amounts.
                accept(.payslips(values), destination: destination, generation: generation)
            }
        } catch {
            guard current(request, generation) else { return }
            if Self.isDenial(error) { deny(); return }
            clearSensitiveProjections()
            if !(error is CancellationError) {
                storedState = .failed("No se pudo comprobar la información autorizada de nómina. Actualiza e inténtalo nuevamente.")
            }
        }
    }

    static func isDenial(_ error: Error) -> Bool {
        if BusinessWorkforceAccessScope.isDenial(error) { return true }
        if let failure = error as? BusinessPayrollReviewRepositoryFailure, case .denied = failure { return true }
        return false
    }

    private func deny() {
        accessScope.deny()
        clearSensitiveProjections()
        storedState = .failed(BusinessReadAccessState.restrictedMessage)
    }
    private func current(_ request: UUID, _ generation: UInt64) -> Bool {
        operation == request && accessScope.generation == generation && !Task.isCancelled
    }
    private func accept(_ value: State, destination: BusinessPayrollSurfaceDestination, generation: UInt64) {
        guard accessScope.acceptRead(generation) else { return }
        seenGeneration = generation
        readGeneration = generation
        readDestination = destination
        storedState = value
    }
    private func permits(_ destination: BusinessPayrollSurfaceDestination) -> Bool {
        guard let accessContext else { return destination == .payrollReview }
        switch destination {
        case .payrollReview:
            return BusinessPayrollReviewAccessPolicy.canAccess(.payrollRunReview, context: accessContext)
        case .myPayslip:
            guard let employeeId = accessContext.employeeId, !employeeId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return BusinessPayrollReviewAccessPolicy.canAccess(.myPayslip, context: accessContext)
        }
    }
    private func validIdentifier(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 128 && id.rangeOfCharacter(from: .whitespacesAndNewlines) == nil &&
            !id.contains(where: { "/\\?#%".contains($0) })
    }
    private func valid(_ runs: [BusinessPayrollReviewSnapshot]) -> Bool {
        let slips = runs.flatMap(\.payslips)
        guard Set(runs.map(\.payrollRunId)).count == runs.count,
              Set(slips.map(\.id)).count == slips.count else { return false }
        return runs.allSatisfy { run in
            validIdentifier(run.payrollRunId) && !run.revision.isEmpty && !run.currencyCode.isEmpty &&
            !run.periodStartsOn.isEmpty && !run.periodEndsOn.isEmpty && run.payslips.allSatisfy { slip in
                validIdentifier(slip.id) && !slip.employeeId.isEmpty && !slip.revision.isEmpty &&
                slip.payrollRunId == run.payrollRunId && slip.periodStartsOn == run.periodStartsOn &&
                slip.periodEndsOn == run.periodEndsOn && slip.currencyCode == run.currencyCode
            }
        }
    }
    private func matches(_ value: BusinessPayslipProjection, reference: BusinessPayslipProjection, employeeId: String) -> Bool {
        value.id == reference.id && value.employeeId == employeeId &&
            value.payrollRunId == reference.payrollRunId && value.periodStartsOn == reference.periodStartsOn &&
            value.periodEndsOn == reference.periodEndsOn && value.currencyCode == reference.currencyCode && !value.revision.isEmpty
    }
    private enum ResponseFailure: Error { case mismatchedReference }
}
