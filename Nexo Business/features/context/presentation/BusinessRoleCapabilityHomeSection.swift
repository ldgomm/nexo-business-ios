//
//  BusinessRoleCapabilityHomeSection.swift
//  Nexo Business
//
//  Created by José Ruiz on 21/6/26.
//

import Foundation

struct BusinessWorkforceHomeCounts: Equatable {
    let attendanceExceptions: Int
    let leaveDecisions: Int
    let payrollRunsForReview: Int
}

struct BusinessWorkforceHomeCard: Equatable, Identifiable {
    let id: String
    let title: String
    let count: Int
}

enum BusinessWorkforceHomeComposer {
    static func cards(counts: BusinessWorkforceHomeCounts) -> [BusinessWorkforceHomeCard] {
        [
            .init(id: "attendance-exceptions", title: "Excepciones de asistencia", count: counts.attendanceExceptions),
            .init(id: "leave-decisions", title: "Decisiones de permisos", count: counts.leaveDecisions),
            .init(id: "payroll-review", title: "Revisión de nómina", count: counts.payrollRunsForReview),
        ].filter { $0.count > 0 }
    }
}
