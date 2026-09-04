//
//  WorkforceStatusPresentation.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Foundation

enum WorkforceStatusPresentation {
    static func label(for lifecycle: BusinessWorkforceLifecycle) -> String {
        switch lifecycle {
        case .scheduled: return "Programado"
        case .clockedIn: return "Entrada registrada"
        case .clockedOut: return "Salida registrada"
        case .exceptionPending: return "Excepción pendiente"
        case .approved: return "Aprobado"
        case .rejected: return "Rechazado"
        case .cancelled: return "Cancelado"
        case .unknown(let value): return "Desconocido (\(value))"
        }
    }

    static func allowsDecision(for lifecycle: BusinessWorkforceLifecycle) -> Bool {
        lifecycle == .exceptionPending
    }
}
