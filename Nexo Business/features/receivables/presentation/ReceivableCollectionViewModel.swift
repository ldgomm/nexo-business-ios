//
//  ReceivableCollectionViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 1/6/26.
//

import Foundation
import Observation

@MainActor
@Observable
class ReceivableCollectionViewModel {
    let receivable: ReceivableRecord
    private(set) var currentCashSession: CashSession?
    private(set) var isLoadingCash = false
    private(set) var isSubmitting = false
    private(set) var paymentResult: PaymentRecord?
    private(set) var updatedReceivable: ReceivableRecord?
    var selectedMethod: BusinessPaymentMethod = .cash
    var amount: String
    var reference = ""
    var note = ""
    var errorMessage: String?
    var infoMessage: String?

    private let organizationId: String
    private let branchId: String
    private let effectivePermissions: Set<String>
    private let cashRepository: CashRepository
    private let receivablesRepository: ReceivablesRepository

    init(
        organizationId: String,
        branchId: String,
        receivable: ReceivableRecord,
        effectivePermissions: Set<String>,
        cashRepository: CashRepository,
        receivablesRepository: ReceivablesRepository
    ) {
        self.organizationId = organizationId
        self.branchId = branchId
        self.receivable = receivable
        self.effectivePermissions = effectivePermissions
        self.cashRepository = cashRepository
        self.receivablesRepository = receivablesRepository
        self.amount = receivable.effectiveBalance.amount
    }

    var currentReceivable: ReceivableRecord {
        updatedReceivable ?? receivable
    }

    var currentBalance: MoneyAmount {
        currentReceivable.effectiveBalance
    }

    var isSettled: Bool {
        currentReceivable.isSettled
    }

    var primaryActionTitle: String {
        guard !isSettled else { return "Cuenta cobrada" }
        return isAmountEqualToBalance(amount) ? "Cobrar saldo total" : "Registrar abono"
    }

    var canCollect: Bool {
        guard !isSubmitting else { return false }
        guard !isSettled else { return false }
        guard hasPermission([
            "business.receivables.collect",
            "receivables.collect",
            "business.payments.collect",
            "payments.collect"
        ]) else { return false }
        guard !currentReceivable.isMissingCustomer else { return false }
        guard isValidAmount(amount) else { return false }
        guard isAmountWithinBalance(amount) else { return false }

        if selectedMethod == .cash {
            return currentCashSession?.isOpen == true
        }

        return true
    }

    func load() async {
        guard !branchId.isEmpty else {
            errorMessage = "Falta sucursal activa. Actualiza el contexto."
            return
        }

        guard !isLoadingCash else { return }

        isLoadingCash = true
        errorMessage = nil

        defer { isLoadingCash = false }

        do {
            let response = try await cashRepository.current(
                organizationId: organizationId,
                branchId: branchId
            )
            currentCashSession = response.session
        } catch let error as APIError {
            print("❌ Preview APIError:", error)
            errorMessage = error.userMessage
        } catch {
            print("❌ Preview Error:", error)
            errorMessage = error.localizedDescription
        }
    }

    func collect() async {
        guard canCollect else {
            errorMessage = validationMessage()
            return
        }

        isSubmitting = true
        errorMessage = nil
        infoMessage = nil

        defer { isSubmitting = false }

        do {
            let response = try await receivablesRepository.collect(
                organizationId: organizationId,
                idempotencyKey: .generate(prefix: "receivable-collect"),
                request: CollectReceivableRequest(
                    receivableId: currentReceivable.id,
                    saleId: currentReceivable.saleId,
                    cashSessionId: selectedMethod == .cash ? currentCashSession?.id : nil,
                    method: selectedMethod.rawValue,
                    amount: normalized(amount),
                    reference: emptyToNil(reference),
                    note: emptyToNil(note)
                )
            )

            updatedReceivable = response.receivable
            paymentResult = response.payment
            amount = response.receivable.effectiveBalance.amount
            infoMessage = response.idempotencyReplayed == true
                ? "Abono recuperado de un intento anterior."
                : "Abono registrado correctamente."
        } catch let error as APIError {
            print("❌ Preview APIError:", error)
            if isBalanceExceededMessage(error.userMessage) {
                await refreshCurrentReceivableAfterBalanceError()
                errorMessage = "El monto no puede ser mayor al saldo pendiente. Actualizamos la cuenta por cobrar."
            } else {
                errorMessage = error.userMessage
            }
        } catch {
            print("❌ Preview Error:", error)
            errorMessage = error.localizedDescription
        }
    }

    private func validationMessage() -> String {
        if !hasPermission(["business.receivables.collect", "receivables.collect", "business.payments.collect", "payments.collect"]) {
            return "No tienes permiso para registrar abonos."
        }

        if currentReceivable.isMissingCustomer {
            return "Esta cuenta por cobrar no tiene cliente identificado. Revísala antes de registrar abonos."
        }

        if isSettled {
            return "Esta cuenta ya está cobrada. No se pueden registrar más abonos."
        }

        if !isValidAmount(amount) {
            return "Ingresa un monto válido mayor a cero."
        }

        if !isAmountWithinBalance(amount) {
            return "El monto no puede ser mayor al saldo pendiente."
        }

        if selectedMethod == .cash && currentCashSession?.isOpen != true {
            return "Necesitas una caja abierta para registrar abonos en efectivo."
        }

        return "No se puede registrar el abono con el estado actual."
    }

    private func hasPermission(_ candidates: [String]) -> Bool {
        candidates.contains { effectivePermissions.contains($0) }
    }

    private func isValidAmount(_ text: String) -> Bool {
        guard let value = decimal(from: text) else { return false }
        return value > Decimal.zero
    }

    private func isAmountWithinBalance(_ text: String) -> Bool {
        guard let value = decimal(from: text), let balance = decimal(from: currentBalance.amount) else { return false }
        return value > Decimal.zero && value <= balance
    }

    private func isAmountEqualToBalance(_ text: String) -> Bool {
        guard let value = decimal(from: text), let balance = decimal(from: currentBalance.amount) else { return false }
        return value == balance
    }

    private func decimal(from text: String) -> Decimal? {
        Decimal(
            string: normalized(text).replacingOccurrences(of: ",", with: "."),
            locale: Locale(identifier: "en_US_POSIX")
        )
    }

    private func isBalanceExceededMessage(_ message: String) -> Bool {
        message.localizedCaseInsensitiveContains("cannot exceed receivable balance") ||
        message.localizedCaseInsensitiveContains("mayor al saldo") ||
        message.localizedCaseInsensitiveContains("excede")
    }

    private func refreshCurrentReceivableAfterBalanceError() async {
        do {
            let response = try await receivablesRepository.list(
                organizationId: organizationId,
                customerId: currentReceivable.customerId,
                status: "open,partially_paid,partially_collected,overdue,paid,collected,closed,settled",
                limit: 100
            )

            if let refreshed = response.receivables.first(where: { $0.id == currentReceivable.id }) {
                updatedReceivable = refreshed
                amount = refreshed.effectiveBalance.amount
            }
        } catch {
            // Best effort refresh only; keep the original backend error humanized.
        }
    }

    private func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func emptyToNil(_ text: String) -> String? {
        let value = normalized(text)
        return value.isEmpty ? nil : value
    }
}

enum Business30RPGDReceivableCollectionState: Equatable {
    case idle
    case submitting
    case submitted(Business30RPGDReceivableCollectionOutcome)
    case conflict(currentRevision: String)
    case overAllocation
    case failed(String)
}

final class Business30RPGDReceivableCollectionViewModel {
    private let repository: any Business30RPGDReceivablesAuthorityRepository
    private(set) var state: Business30RPGDReceivableCollectionState = .idle
    private(set) var lastIdentity: Business30RPGDCommandIdentity?

    init(repository: any Business30RPGDReceivablesAuthorityRepository) { self.repository = repository }

    func submit(intent: Business30RPGDReceivableCollectionIntent, identity: Business30RPGDCommandIdentity) async {
        lastIdentity = identity
        state = .submitting
        do { state = .submitted(try await repository.submitCollection(intent, identity: identity)) }
        catch Business30RPGDAuthorityFailure.revisionConflict(let revision) { state = .conflict(currentRevision: revision) }
        catch Business30RPGDAuthorityFailure.overAllocation { state = .overAllocation }
        catch { state = .failed(String(describing: error)) }
    }
}
