//
//  BusinessWorkforceSurfaceView.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//
import Foundation
import SwiftUI

enum BusinessWorkforcePayrollPresentation {
    private static let presentationLocale = Locale(identifier: "es_EC")
    private static let transportLocale = Locale(identifier: "en_US_POSIX")

    static func scheduleRange(
        start: String,
        end: String,
        timeZoneIdentifier: String
    ) -> String {
        guard let startsAt = parseInstant(start), let endsAt = parseInstant(end) else {
            return "Horario no disponible"
        }
        let timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current
        let formatter = dateTimeFormatter(timeZone: timeZone)
        return formatter.string(from: startsAt) + " – " + formatter.string(from: endsAt)
    }

    static func dateRange(start: String, end: String) -> String {
        guard let startsOn = parseDate(start), let endsOn = parseDate(end) else {
            return "Fecha no disponible"
        }
        let formatter = dateFormatter()
        let startText = formatter.string(from: startsOn)
        let endText = formatter.string(from: endsOn)
        return startsOn == endsOn ? startText : startText + " – " + endText
    }

    static func timeZoneLabel(_ identifier: String) -> String {
        guard let timeZone = TimeZone(identifier: identifier) else {
            return "Hora local del negocio"
        }
        return timeZone.localizedName(for: .generic, locale: presentationLocale) ?? "Hora local del negocio"
    }

    static func durationMinutes(_ rawValue: String) -> String {
        guard let number = decimalNumber(rawValue), number.doubleValue >= 0 else {
            return "Duración no disponible"
        }
        let value = number.doubleValue
        let rounded = value.rounded()
        if abs(value - rounded) < 0.000_001 {
            let totalMinutes = Int(rounded)
            let hours = totalMinutes / 60
            let minutes = totalMinutes % 60
            if hours > 0 && minutes > 0 { return "\(hours) h \(minutes) min" }
            if hours > 0 { return "\(hours) h" }
            return "\(minutes) min"
        }
        return decimalText(number) + " min"
    }

    static func durationHours(_ rawValue: String) -> String {
        guard let number = decimalNumber(rawValue), number.doubleValue >= 0 else {
            return "Duración no disponible"
        }
        return decimalText(number) + " h"
    }

    static func currency(_ rawValue: String, code: String) -> String {
        guard let number = decimalNumber(rawValue) else { return "Importe no disponible" }
        let currencyCode = code.uppercased()
        let formatter = NumberFormatter()
        formatter.locale = presentationLocale
        formatter.numberStyle = .currency
        formatter.currencyCode = currencyCode
        formatter.currencySymbol = currencyCode
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: number) ?? currencyCode + " " + decimalText(number)
    }

    static func leaveTypeLabel(_ identifier: String) -> String {
        switch normalisedToken(identifier) {
        case "ANNUAL", "ANNUAL_LEAVE", "VACATION", "VACATIONS", "VACACIONES":
            return "Vacaciones"
        case "SICK", "SICK_LEAVE", "MEDICAL", "MEDICAL_LEAVE", "ENFERMEDAD":
            return "Permiso médico"
        case "MATERNITY", "MATERNITY_LEAVE":
            return "Licencia por maternidad"
        case "PATERNITY", "PATERNITY_LEAVE":
            return "Licencia por paternidad"
        case "BEREAVEMENT", "BEREAVEMENT_LEAVE":
            return "Licencia por duelo"
        case "PERSONAL", "PERSONAL_LEAVE":
            return "Permiso personal"
        default:
            return "Permiso laboral"
        }
    }

    private static func parseInstant(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: value) { return date }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: value)
    }

    private static func parseDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = transportLocale
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: value)
    }

    private static func dateTimeFormatter(timeZone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = presentationLocale
        formatter.timeZone = timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }

    private static func dateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = presentationLocale
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }

    private static func decimalNumber(_ value: String) -> NSDecimalNumber? {
        guard let decimal = Decimal(string: value, locale: transportLocale) else { return nil }
        return NSDecimalNumber(decimal: decimal)
    }

    private static func decimalText(_ number: NSDecimalNumber) -> String {
        let formatter = NumberFormatter()
        formatter.locale = presentationLocale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        return formatter.string(from: number) ?? number.stringValue
    }

    private static func normalisedToken(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: transportLocale)
            .uppercased()
            .replacingOccurrences(of: "-", with: "_")
            .replacingOccurrences(of: " ", with: "_")
    }
}

enum BusinessWorkforceSurfaceDestination: String, CaseIterable, Equatable {
    case myAttendance
    case attendanceExceptions
    case myLeave
    case leaveDecisions

    var navigationTitle: String {
        switch self {
        case .myAttendance: return "Mi asistencia"
        case .attendanceExceptions: return "Excepciones de asistencia"
        case .myLeave: return "Mis permisos"
        case .leaveDecisions: return "Decisiones de permisos"
        }
    }

    var loadingTitle: String {
        switch self {
        case .myAttendance: return "Cargando mi asistencia"
        case .attendanceExceptions: return "Cargando excepciones de asistencia"
        case .myLeave: return "Cargando mis permisos"
        case .leaveDecisions: return "Cargando decisiones de permisos"
        }
    }

    var unavailableTitle: String {
        switch self {
        case .myAttendance: return "Mi asistencia no está disponible"
        case .attendanceExceptions: return "Las excepciones de asistencia no están disponibles"
        case .myLeave: return "Mis permisos no están disponibles"
        case .leaveDecisions: return "Las decisiones de permisos no están disponibles"
        }
    }

    var emptyTitle: String {
        switch self {
        case .myAttendance: return "No hay registros de asistencia"
        case .attendanceExceptions: return "No hay excepciones de asistencia"
        case .myLeave: return "No hay permisos registrados"
        case .leaveDecisions: return "No hay decisiones pendientes"
        }
    }

    var systemImage: String {
        switch self {
        case .myAttendance: return "clock"
        case .attendanceExceptions: return "clock.badge.exclamationmark"
        case .myLeave: return "calendar"
        case .leaveDecisions: return "checkmark.circle"
        }
    }
}

struct BusinessWorkforceSurfaceView: View {
    @State private var attendance: MyAttendanceViewModel
    let employeeId: String
    let destination: BusinessWorkforceSurfaceDestination

    init(
        attendance: MyAttendanceViewModel,
        employeeId: String,
        destination: BusinessWorkforceSurfaceDestination
    ) {
        _attendance = State(initialValue: attendance)
        self.employeeId = employeeId
        self.destination = destination
    }

    var body: some View {
        ZStack {
            switch attendance.state {
            case .idle, .loading:
                ProgressView(destination.loadingTitle)
            case .failed(let message):
                failureView(message)
            case .loaded(let snapshot):
                if attendance.canPresent(employeeId: employeeId, destination: accessDestination) {
                    loadedView(snapshot)
                } else {
                    ProgressView(destination.loadingTitle)
                }
            }
        }
        .navigationTitle(destination.navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: employeeId + "|" + destination.rawValue) { await load() }
        .onDisappear { attendance.clearSensitiveProjections() }
    }

    private var accessDestination: BusinessWorkforceDestination {
        switch destination {
        case .myAttendance: return .myAttendance
        case .attendanceExceptions: return .attendanceExceptions
        case .myLeave: return .myLeave
        case .leaveDecisions: return .leaveDecisions
        }
    }
    private func load() async {
        await attendance.load(employeeId: employeeId, destination: accessDestination)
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
                Task { await load() }
            }
        }
        .padding()
    }

    @ViewBuilder
    private func loadedView(_ snapshot: BusinessWorkforceSnapshot) -> some View {
        switch destination {
        case .myAttendance:
            attendanceView(snapshot)
        case .attendanceExceptions:
            attendanceExceptionsView(snapshot)
        case .myLeave:
            leaveView(snapshot)
        case .leaveDecisions:
            leaveDecisionsView(snapshot)
        }
    }

    @ViewBuilder
    private func attendanceView(_ snapshot: BusinessWorkforceSnapshot) -> some View {
        if snapshot.schedules.isEmpty && snapshot.attendance.isEmpty {
            emptyView
        } else {
            List {
                if !snapshot.schedules.isEmpty {
                    Section("Horarios") {
                        ForEach(snapshot.schedules) { schedule in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(
                                    BusinessWorkforcePayrollPresentation.scheduleRange(
                                        start: schedule.localStartsOn ?? schedule.startsAt,
                                        end: schedule.localEndsOn ?? schedule.endsAt,
                                        timeZoneIdentifier: schedule.timeZoneIdentifier
                                    )
                                )
                                Text(BusinessWorkforcePayrollPresentation.timeZoneLabel(schedule.timeZoneIdentifier))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if !snapshot.attendance.isEmpty {
                    Section("Registros de asistencia") {
                        ForEach(snapshot.attendance) { record in
                            LabeledContent(
                                WorkforceStatusPresentation.label(for: record.lifecycle),
                                value: BusinessWorkforcePayrollPresentation.durationMinutes(record.workedDurationMinutes)
                            )
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func attendanceExceptionsView(_ snapshot: BusinessWorkforceSnapshot) -> some View {
        if snapshot.exceptions.isEmpty {
            emptyView
        } else {
            List {
                Section("Excepciones de asistencia") {
                    ForEach(snapshot.exceptions) { exception in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(exception.kind)
                            Text(exception.reason)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(WorkforceStatusPresentation.label(for: exception.lifecycle))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let resolutionNote = exception.resolutionNote, !resolutionNote.isEmpty {
                                Text(resolutionNote)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func leaveView(_ snapshot: BusinessWorkforceSnapshot) -> some View {
        if snapshot.leaveBalances.isEmpty && snapshot.leaveRequests.isEmpty {
            emptyView
        } else {
            List {
                if !snapshot.leaveBalances.isEmpty {
                    Section("Saldos de permisos") {
                        ForEach(snapshot.leaveBalances) { balance in
                            LabeledContent(
                                BusinessWorkforcePayrollPresentation.leaveTypeLabel(balance.leaveTypeId),
                                value: BusinessWorkforcePayrollPresentation.durationHours(balance.availableDurationHours)
                            )
                        }
                    }
                }
                if !snapshot.leaveRequests.isEmpty {
                    Section("Mis solicitudes") {
                        ForEach(snapshot.leaveRequests) { request in
                            leaveRequestRow(request)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func leaveDecisionsView(_ snapshot: BusinessWorkforceSnapshot) -> some View {
        let reviewableRequests = snapshot.leaveRequests.filter {
            WorkforceStatusPresentation.allowsDecision(for: $0.lifecycle)
        }
        if reviewableRequests.isEmpty {
            emptyView
        } else {
            List {
                Section("Solicitudes para revisión") {
                    ForEach(reviewableRequests) { request in
                        leaveRequestRow(request)
                    }
                }
                if snapshot.pendingDecisionCount > 0 {
                    Section("Pendientes") {
                        Text(snapshot.pendingDecisionCount, format: .number)
                    }
                }
            }
        }
    }

    private func leaveRequestRow(_ request: BusinessLeaveRequestProjection) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(BusinessWorkforcePayrollPresentation.dateRange(start: request.startsOn, end: request.endsOn))
            Text(
                BusinessWorkforcePayrollPresentation.leaveTypeLabel(request.leaveTypeId)
                    + " · "
                    + BusinessWorkforcePayrollPresentation.durationHours(request.requestedDurationHours)
            )
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(WorkforceStatusPresentation.label(for: request.lifecycle))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var emptyView: some View {
        ContentUnavailableView(destination.emptyTitle, systemImage: destination.systemImage)
    }
}
