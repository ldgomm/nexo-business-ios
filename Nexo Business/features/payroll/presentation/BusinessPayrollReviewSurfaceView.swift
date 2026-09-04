//
//  BusinessPayrollReviewSurfaceView.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import SwiftUI

enum BusinessPayrollSurfaceDestination: String, CaseIterable, Equatable {
    case payrollReview
    case myPayslip

    var navigationTitle: String {
        switch self {
        case .payrollReview: return "Revisión de nómina"
        case .myPayslip: return "Mi comprobante de pago"
        }
    }

    var loadingTitle: String {
        switch self {
        case .payrollReview: return "Cargando revisión de nómina"
        case .myPayslip: return "Cargando mi comprobante de pago"
        }
    }

    var unavailableTitle: String {
        switch self {
        case .payrollReview: return "La revisión de nómina no está disponible"
        case .myPayslip: return "Mi comprobante de pago no está disponible"
        }
    }

    var emptyTitle: String {
        switch self {
        case .payrollReview: return "No hay períodos de nómina para revisar"
        case .myPayslip: return "No hay comprobantes de pago disponibles"
        }
    }

    var systemImage: String {
        switch self {
        case .payrollReview: return "person.text.rectangle"
        case .myPayslip: return "doc.text"
        }
    }
}

struct BusinessPayrollReviewSurfaceView: View {
    @ObservedObject private var model: PayrollReviewViewModel
    private let accessContext: BusinessPayrollReviewAccessContext
    private let destination: BusinessPayrollSurfaceDestination

    init(
        model: PayrollReviewViewModel,
        accessContext: BusinessPayrollReviewAccessContext,
        destination: BusinessPayrollSurfaceDestination
    ) {
        self.model = model
        self.accessContext = accessContext
        self.destination = destination
    }

    var body: some View {
        ZStack {
            switch model.state {
            case .idle, .loading:
                ProgressView(destination.loadingTitle)
            case .failed(let message):
                failureView(message)
            case .loaded(let runs):
                loadedView(runs)
            }
        }
        .navigationTitle(destination.navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if case .idle = model.state {
                await model.load()
            }
        }
        .onDisappear { model.clearSensitiveProjections() }
    }

    private func failureView(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: destination.systemImage)
                .font(.title)
            Text(destination.unavailableTitle)
                .font(.headline)
                .multilineTextAlignment(.center)
            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Reintentar") {
                Task { await model.load() }
            }
        }
        .padding()
    }

    @ViewBuilder
    private func loadedView(_ runs: [BusinessPayrollReviewSnapshot]) -> some View {
        switch destination {
        case .payrollReview:
            payrollReviewView(runs)
        case .myPayslip:
            payslipView(ownPayslips(in: runs))
        }
    }

    @ViewBuilder
    private func payrollReviewView(_ runs: [BusinessPayrollReviewSnapshot]) -> some View {
        if runs.isEmpty {
            emptyView
        } else {
            List(runs) { run in
                VStack(alignment: .leading, spacing: 5) {
                    Text(
                        BusinessWorkforcePayrollPresentation.dateRange(
                            start: run.periodStartsOn,
                            end: run.periodEndsOn
                        )
                    )
                    Text(BusinessWorkforcePayrollPresentation.currency(run.netAmount, code: run.currencyCode))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if BusinessPayrollReviewAccessPolicy.isClosed(run) {
                        Label("Cerrado · solo lectura", systemImage: "lock.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func payslipView(_ payslips: [BusinessPayslipProjection]) -> some View {
        if payslips.isEmpty {
            emptyView
        } else {
            List(payslips) { payslip in
                VStack(alignment: .leading, spacing: 5) {
                    Text(
                        BusinessWorkforcePayrollPresentation.dateRange(
                            start: payslip.periodStartsOn,
                            end: payslip.periodEndsOn
                        )
                    )
                    Text(BusinessWorkforcePayrollPresentation.currency(payslip.netAmount, code: payslip.currencyCode))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Label("Documento personal protegido", systemImage: "lock.doc")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func ownPayslips(in runs: [BusinessPayrollReviewSnapshot]) -> [BusinessPayslipProjection] {
        guard let employeeId = accessContext.employeeId else { return [] }
        return runs.flatMap(\.payslips).filter { $0.employeeId == employeeId }
    }

    private var emptyView: some View {
        ContentUnavailableView(destination.emptyTitle, systemImage: destination.systemImage)
    }
}
