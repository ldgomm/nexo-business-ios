//
//  BusinessWorkforcePayrollHubView.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Foundation
import SwiftUI

enum BusinessWorkforcePayrollContextResolver {
    static func workforce(_ context: BusinessContextResponse) -> BusinessWorkforceAccessContext {
        .init(
            activeCapabilities: capabilities(context),
            allowedPermissions: context.effectivePermissions
        )
    }

    static func payroll(_ context: BusinessContextResponse) -> BusinessPayrollReviewAccessContext {
        .init(
            activeCapabilities: capabilities(context),
            allowedPermissions: context.effectivePermissions,
            employeeId: context.user.id
        )
    }

    static func hasVisibleDestination(_ context: BusinessContextResponse) -> Bool {
        !BusinessWorkforceNavigationResolver.visibleDestinations(
            workforce: workforce(context),
            payroll: payroll(context)
        ).isEmpty
    }

    private static func capabilities(_ context: BusinessContextResponse) -> Set<String> {
        var resolved = Set(context.activeModules.map { $0.rawValue })
        resolved.formUnion(context.verticals.capabilities)
        context.verticals.activeVerticals.forEach { resolved.formUnion($0.capabilities) }
        return resolved
    }
}

private struct BusinessWorkforcePayrollRuntimeScope: Sendable {
    let organizationId: String
    let branchId: String
    let activityId: String
}

private enum BusinessWorkforcePayrollTransportFailure: Error, CustomStringConvertible {
    case invalidURL
    case unauthenticated
    case denied
    case conflict
    case server(Int)
    case unavailable
    case emptyResponse

    var description: String {
        switch self {
        case .invalidURL: return "Ruta de servicio no válida."
        case .unauthenticated: return "Debes iniciar sesión."
        case .denied: return "No tienes autorización para esta acción."
        case .conflict: return "La información cambió en el servidor. Actualiza e inténtalo de nuevo."
        case .server(let status): return "El servicio rechazó la solicitud (HTTP \(status))."
        case .unavailable: return "El servicio no está disponible."
        case .emptyResponse: return "El servicio no devolvió información."
        }
    }
}

private enum BusinessWorkforcePayrollAuthenticatedTransport {
    static func send(
        method: String,
        path: String,
        headers: [String: String],
        body: Data?,
        scope: BusinessWorkforcePayrollRuntimeScope,
        tokenStore: AuthTokenStoring
    ) async throws -> Data {
        var components = URLComponents(
            url: RuntimeConfig.current.environment.baseURL,
            resolvingAgainstBaseURL: false
        )
        components?.path = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = components?.url else { throw BusinessWorkforcePayrollTransportFailure.invalidURL }
        guard let token = await tokenStore.accessToken(), !token.isEmpty else {
            throw BusinessWorkforcePayrollTransportFailure.unauthenticated
        }

        let metadata = StaticDeviceMetadataProvider.stagingDefault(
            deviceId: RuntimeConfig.current.deviceId
        ).deviceMetadata()
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(scope.organizationId, forHTTPHeaderField: BusinessHeaders.organizationId)
        request.setValue(scope.branchId, forHTTPHeaderField: BusinessHeaders.branchId)
        request.setValue(scope.activityId, forHTTPHeaderField: BusinessHeaders.activityId)
        request.setValue(metadata.requestId, forHTTPHeaderField: BusinessHeaders.requestId)
        request.setValue(metadata.correlationId, forHTTPHeaderField: BusinessHeaders.correlationId)
        request.setValue(metadata.deviceId, forHTTPHeaderField: BusinessHeaders.deviceId)
        request.setValue(metadata.appName, forHTTPHeaderField: BusinessHeaders.appName)
        request.setValue(metadata.appVersion, forHTTPHeaderField: BusinessHeaders.appVersion)
        request.setValue(metadata.appBuild, forHTTPHeaderField: BusinessHeaders.appBuild)
        request.setValue(metadata.platform, forHTTPHeaderField: BusinessHeaders.platform)
        headers.forEach { request.setValue($0.value, forHTTPHeaderField: $0.key) }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: request)
        } catch {
            throw BusinessWorkforcePayrollTransportFailure.unavailable
        }
        guard let http = response as? HTTPURLResponse else {
            throw BusinessWorkforcePayrollTransportFailure.unavailable
        }
        switch http.statusCode {
        case 200..<300: break
        case 401: throw BusinessWorkforcePayrollTransportFailure.unauthenticated
        case 403: throw BusinessWorkforcePayrollTransportFailure.denied
        case 409, 412: throw BusinessWorkforcePayrollTransportFailure.conflict
        default: throw BusinessWorkforcePayrollTransportFailure.server(http.statusCode)
        }
        guard !data.isEmpty else { throw BusinessWorkforcePayrollTransportFailure.emptyResponse }
        return data
    }
}

private enum BusinessWorkforcePayrollRuntimeFactory {
    static func workforce(
        scope: BusinessWorkforcePayrollRuntimeScope,
        tokenStore: AuthTokenStoring
    ) -> BusinessWorkforceAPIRepository {
        BusinessWorkforceAPIRepository { request in
            try await BusinessWorkforcePayrollAuthenticatedTransport.send(
                method: request.method,
                path: request.path,
                headers: request.headers,
                body: request.body,
                scope: scope,
                tokenStore: tokenStore
            )
        }
    }

    static func payroll(
        scope: BusinessWorkforcePayrollRuntimeScope,
        tokenStore: AuthTokenStoring
    ) -> BusinessPayrollReviewAPIRepository {
        BusinessPayrollReviewAPIRepository { request in
            try await BusinessWorkforcePayrollAuthenticatedTransport.send(
                method: request.method,
                path: request.path,
                headers: request.headers,
                body: nil,
                scope: scope,
                tokenStore: tokenStore
            )
        }
    }
}

struct BusinessWorkforcePayrollHubView: View {
    private let context: BusinessContextResponse
    private let operationalSelection: BusinessOperationalSelection
    private let tokenStore: AuthTokenStoring

    init(
        context: BusinessContextResponse,
        operationalSelection: BusinessOperationalSelection,
        tokenStore: AuthTokenStoring
    ) {
        self.context = context
        self.operationalSelection = operationalSelection
        self.tokenStore = tokenStore
    }

    var body: some View {
        List {
            Section("Herramientas autorizadas") {
                ForEach(destinations, id: \.rawValue) { destination in
                    NavigationLink {
                        destinationView(destination)
                    } label: {
                        Label(title(destination), systemImage: icon(destination))
                    }
                }
            }
            Section {
                Label(
                    "Los valores de nómina, los saldos y el tiempo trabajado provienen del servidor. Esta aplicación no calcula ni contabiliza la nómina.",
                    systemImage: "checkmark.shield"
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Personal y nómina")
    }

    private var workforceAccess: BusinessWorkforceAccessContext {
        BusinessWorkforcePayrollContextResolver.workforce(context)
    }

    private var payrollAccess: BusinessPayrollReviewAccessContext {
        BusinessWorkforcePayrollContextResolver.payroll(context)
    }

    private var runtimeScope: BusinessWorkforcePayrollRuntimeScope {
        .init(
            organizationId: context.organization.id,
            branchId: operationalSelection.branchId,
            activityId: operationalSelection.activityId
        )
    }

    private var destinations: [BusinessWorkforceNavigationDestination] {
        BusinessWorkforceNavigationResolver.visibleDestinations(
            workforce: workforceAccess,
            payroll: payrollAccess
        )
    }

    @ViewBuilder
    private func destinationView(_ destination: BusinessWorkforceNavigationDestination) -> some View {
        switch destination {
        case .employeeDirectory:
            BusinessEmployeeDirectorySurfaceView(
                repository: BusinessWorkforcePayrollRuntimeFactory.workforce(
                    scope: runtimeScope,
                    tokenStore: tokenStore
                )
            )
        case .myAttendance:
            workforceView(.myAttendance)
        case .attendanceExceptions:
            workforceView(.attendanceExceptions)
        case .myLeave:
            workforceView(.myLeave)
        case .leaveDecisions:
            workforceView(.leaveDecisions)
        case .payrollReview:
            payrollView(.payrollReview)
        case .myPayslip:
            payrollView(.myPayslip)
        }
    }

    private func workforceView(_ destination: BusinessWorkforceSurfaceDestination) -> some View {
        BusinessWorkforceSurfaceView(
            attendance: MyAttendanceViewModel(
                repository: BusinessWorkforcePayrollRuntimeFactory.workforce(
                    scope: runtimeScope,
                    tokenStore: tokenStore
                )
            ),
            employeeId: context.user.id,
            destination: destination
        )
    }

    private func payrollView(_ destination: BusinessPayrollSurfaceDestination) -> some View {
        BusinessPayrollReviewSurfaceView(
            model: PayrollReviewViewModel(
                repository: BusinessWorkforcePayrollRuntimeFactory.payroll(
                    scope: runtimeScope,
                    tokenStore: tokenStore
                )
            ),
            accessContext: payrollAccess,
            destination: destination
        )
    }

    private func title(_ destination: BusinessWorkforceNavigationDestination) -> String {
        switch destination {
        case .employeeDirectory: return "Directorio de empleados"
        case .myAttendance: return "Mi asistencia"
        case .attendanceExceptions: return "Excepciones de asistencia"
        case .myLeave: return "Mis permisos"
        case .leaveDecisions: return "Decisiones de permisos"
        case .payrollReview: return "Revisión de nómina"
        case .myPayslip: return "Mi comprobante de pago"
        }
    }

    private func icon(_ destination: BusinessWorkforceNavigationDestination) -> String {
        switch destination {
        case .employeeDirectory: return "person.3"
        case .myAttendance: return "clock"
        case .attendanceExceptions: return "clock.badge.exclamationmark"
        case .myLeave: return "calendar"
        case .leaveDecisions: return "checkmark.circle"
        case .payrollReview: return "person.text.rectangle"
        case .myPayslip: return "doc.text"
        }
    }
}

private struct BusinessEmployeeDirectorySurfaceView: View {
    let repository: any BusinessWorkforceRepository
    @State private var employees: [BusinessEmployeeDirectoryEntry] = []
    @State private var isLoading = true
    @State private var failed = false

    var body: some View {
        Group {
            if isLoading {
                ProgressView("Cargando directorio de empleados")
            } else if failed {
                ContentUnavailableView(
                    "Directorio de empleados no disponible",
                    systemImage: "person.3",
                    description: Text("No se pudo cargar la información autorizada del servidor.")
                )
            } else {
                List(employees) { employee in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(employee.displayName)
                        Text([employee.roleLabel, employee.branchLabel].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Directorio de empleados")
        .task { await load() }
        .onDisappear {
            employees = []
            failed = false
        }
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            employees = try await repository.loadEmployeeDirectory()
            failed = false
        } catch {
            employees = []
            failed = true
        }
    }
}
