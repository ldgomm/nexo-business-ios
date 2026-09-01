//
//  ReceivableStatusPresentation.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation

enum ReceivableStatusPresentation {
    static func displayName(_ status: String?) -> String {
        switch status {
        case "pending":
            return "Pendiente"
        case "open":
            return "Abierta"
        case "partially_collected":
            return "Cobro parcial"
        case "partial":
            return "Cobro parcial"
        case "collected":
            return "Cobrada"
        case "paid":
            return "Pagada"
        case "overdue":
            return "Vencida"
        case "canceled":
            return "Cancelada"
        case "cancelled":
            return "Cancelada"
        case "voided":
            return "Anulada"
        case "written_off":
            return "Castigada"
        case let value?:
            return value
        case nil:
            return "Sin estado"
        }
    }

    static func canCollect(_ status: String?) -> Bool {
        switch status {
        case "collected", "paid", "canceled", "cancelled", "voided", "written_off":
            return false
        default:
            return true
        }
    }

    static func systemImage(_ status: String?) -> String {
        switch status {
        case "collected", "paid":
            return "checkmark.circle"
        case "partially_collected", "partial":
            return "clock.badge.checkmark"
        case "overdue":
            return "exclamationmark.triangle"
        case "canceled", "cancelled", "voided", "written_off":
            return "xmark.circle"
        case "pending", "open":
            return "creditcard"
        default:
            return "creditcard"
        }
    }
}

enum Business30RPGDReceivableStatusPresentation {
    static func label(for state: Business30RPGDFinancialLifecycle) -> String {
        switch state {
        case .draft: return "Draft"
        case .pendingApproval: return "Pending approval"
        case .open: return "Open"
        case .partiallySettled: return "Partially settled"
        case .settled: return "Settled"
        case .rejected: return "Rejected"
        case .unknown(let raw): return "Unknown (\(raw))"
        }
    }

    static func allowsCollection(for state: Business30RPGDFinancialLifecycle) -> Bool {
        switch state {
        case .open, .partiallySettled: return true
        case .draft, .pendingApproval, .settled, .rejected, .unknown: return false
        }
    }
}
