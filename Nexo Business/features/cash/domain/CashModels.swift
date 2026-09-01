//
//  CashModels.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation

enum CashMovementType: String, Codable, CaseIterable, Identifiable, Sendable {
    case inflow
    case outflow
    case adjustment

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .inflow:
            return "Ingreso"
        case .outflow:
            return "Egreso"
        case .adjustment:
            return "Ajuste"
        }
    }

    var backendType: String {
        switch self {
        case .inflow, .outflow:
            return "manual"
        case .adjustment:
            return "adjustment"
        }
    }

    var backendDirection: String {
        rawValue
    }
}

struct OpenCashSessionRequest: Encodable, Equatable, Sendable {
    let branchId: String
    let openingAmount: String
    let note: String?
    let openedAt: Date?
    let requestId: String?

    init(
        branchId: String,
        openingAmount: String,
        note: String? = nil,
        openedAt: Date? = nil,
        requestId: String? = nil
    ) {
        self.branchId = branchId
        self.openingAmount = openingAmount
        self.note = note
        self.openedAt = openedAt
        self.requestId = requestId
    }

    private enum CodingKeys: String, CodingKey {
        case requestId
        case branchId
        case openingBalance
        case openedAt
        case notes
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(requestId, forKey: .requestId)
        try container.encode(branchId, forKey: .branchId)
        try container.encode(MoneyAmount(amount: openingAmount), forKey: .openingBalance)
        try container.encodeIfPresent(openedAt, forKey: .openedAt)
        try container.encodeIfPresent(note, forKey: .notes)
    }
}

struct CloseCashSessionRequest: Encodable, Equatable, Sendable {
    let countedAmount: String
    let note: String?
    let reason: String
    let closedAt: Date?
    let requestId: String?

    init(
        countedAmount: String,
        note: String? = nil,
        reason: String? = nil,
        closedAt: Date? = nil,
        requestId: String? = nil
    ) {
        self.countedAmount = countedAmount
        self.note = note
        self.reason = reason?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
            ?? note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
            ?? "Cierre diario"
        self.closedAt = closedAt
        self.requestId = requestId
    }

    private enum CodingKeys: String, CodingKey {
        case requestId
        case countedCashAmount
        case reason
        case closedAt
        case notes
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(requestId, forKey: .requestId)
        try container.encode(MoneyAmount(amount: countedAmount), forKey: .countedCashAmount)
        try container.encode(reason, forKey: .reason)
        try container.encodeIfPresent(closedAt, forKey: .closedAt)
        try container.encodeIfPresent(note, forKey: .notes)
    }
}

struct RegisterCashMovementRequest: Encodable, Equatable, Sendable {
    let type: CashMovementType
    let amount: String
    let note: String?
    let occurredAt: Date?
    let referenceId: String?
    let requestId: String?

    init(
        type: CashMovementType,
        amount: String,
        note: String? = nil,
        occurredAt: Date? = nil,
        referenceId: String? = nil,
        requestId: String? = nil
    ) {
        self.type = type
        self.amount = amount
        self.note = note
        self.occurredAt = occurredAt
        self.referenceId = referenceId
        self.requestId = requestId
    }

    private enum CodingKeys: String, CodingKey {
        case requestId
        case type
        case direction
        case amount
        case occurredAt
        case referenceId
        case notes
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(requestId, forKey: .requestId)
        try container.encode(type.backendType, forKey: .type)
        try container.encode(type.backendDirection, forKey: .direction)
        try container.encode(MoneyAmount(amount: amount), forKey: .amount)
        try container.encodeIfPresent(occurredAt, forKey: .occurredAt)
        try container.encodeIfPresent(referenceId, forKey: .referenceId)
        try container.encodeIfPresent(note, forKey: .notes)
    }
}

struct CashSession: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let branchId: String
    let status: String
    let openedAt: Date?
    let closedAt: Date?
    let openingAmount: MoneyAmount?
    let countedAmount: MoneyAmount?
    let expectedAmount: MoneyAmount?
    let differenceAmount: MoneyAmount?

    init(
        id: String,
        branchId: String,
        status: String,
        openedAt: Date?,
        closedAt: Date?,
        openingAmount: MoneyAmount?,
        countedAmount: MoneyAmount?,
        expectedAmount: MoneyAmount? = nil,
        differenceAmount: MoneyAmount? = nil
    ) {
        self.id = id
        self.branchId = branchId
        self.status = status
        self.openedAt = openedAt
        self.closedAt = closedAt
        self.openingAmount = openingAmount
        self.countedAmount = countedAmount
        self.expectedAmount = expectedAmount
        self.differenceAmount = differenceAmount
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case branchId
        case status
        case openedAt
        case closedAt
        case openingAmount
        case openingBalance
        case countedAmount
        case countedCashAmount
        case expectedAmount
        case expectedCashAmount
        case differenceAmount
        case cashDifferenceAmount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        branchId = try container.decodeIfPresent(String.self, forKey: .branchId) ?? ""
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? "open"
        openedAt = try container.decodeIfPresent(Date.self, forKey: .openedAt)
        closedAt = try container.decodeIfPresent(Date.self, forKey: .closedAt)
        openingAmount = try container.decodeIfPresent(MoneyAmount.self, forKey: .openingAmount)
            ?? container.decodeIfPresent(MoneyAmount.self, forKey: .openingBalance)
        countedAmount = try container.decodeIfPresent(MoneyAmount.self, forKey: .countedAmount)
            ?? container.decodeIfPresent(MoneyAmount.self, forKey: .countedCashAmount)
        expectedAmount = try container.decodeIfPresent(MoneyAmount.self, forKey: .expectedAmount)
            ?? container.decodeIfPresent(MoneyAmount.self, forKey: .expectedCashAmount)
        differenceAmount = try container.decodeIfPresent(MoneyAmount.self, forKey: .differenceAmount)
            ?? container.decodeIfPresent(MoneyAmount.self, forKey: .cashDifferenceAmount)
    }
}

struct CashMovement: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let cashSessionId: String
    let type: CashMovementType
    let amount: MoneyAmount
    let note: String?
    let status: String?
    let createdAt: Date?

    init(
        id: String,
        cashSessionId: String,
        type: CashMovementType,
        amount: MoneyAmount,
        note: String?,
        status: String? = nil,
        createdAt: Date? = nil
    ) {
        self.id = id
        self.cashSessionId = cashSessionId
        self.type = type
        self.amount = amount
        self.note = note
        self.status = status
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case cashSessionId
        case type
        case direction
        case amount
        case note
        case notes
        case status
        case createdAt
        case occurredAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        cashSessionId = try container.decodeIfPresent(String.self, forKey: .cashSessionId) ?? ""
        let rawDirection = try container.decodeIfPresent(String.self, forKey: .direction)
        let rawType = try container.decodeIfPresent(String.self, forKey: .type)
        type = CashMovementType(rawValue: rawDirection ?? rawType ?? "") ?? .adjustment
        amount = try container.decode(MoneyAmount.self, forKey: .amount)
        note = try container.decodeIfPresent(String.self, forKey: .note)
            ?? container.decodeIfPresent(String.self, forKey: .notes)
        status = try container.decodeIfPresent(String.self, forKey: .status)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
            ?? container.decodeIfPresent(Date.self, forKey: .occurredAt)
    }
}

struct CashCurrentSessionResponse: Decodable, Equatable, Sendable {
    let session: CashSession?

    init(session: CashSession?) {
        self.session = session
    }

    private enum CodingKeys: String, CodingKey {
        case session
        case cashSession
        case id
    }

    init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: CodingKeys.self) {
            if let session = try? container.decodeIfPresent(CashSession.self, forKey: .session) {
                self.session = session
                return
            }

            if let session = try? container.decodeIfPresent(CashSession.self, forKey: .cashSession) {
                self.session = session
                return
            }

            if container.contains(.id) {
                self.session = try CashSession(from: decoder)
                return
            }
        }

        self.session = nil
    }
}

struct CashSessionResponse: Decodable, Equatable, Sendable {
    let session: CashSession
    let idempotencyReplayed: Bool?

    init(
        session: CashSession,
        idempotencyReplayed: Bool? = nil
    ) {
        self.session = session
        self.idempotencyReplayed = idempotencyReplayed
    }

    private enum CodingKeys: String, CodingKey {
        case session
        case cashSession
        case idempotencyReplayed
    }

    init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: CodingKeys.self) {
            idempotencyReplayed = try container.decodeIfPresent(Bool.self, forKey: .idempotencyReplayed)

            if let session = try? container.decode(CashSession.self, forKey: .session) {
                self.session = session
                return
            }

            if let session = try? container.decode(CashSession.self, forKey: .cashSession) {
                self.session = session
                return
            }
        } else {
            idempotencyReplayed = nil
        }

        self.session = try CashSession(from: decoder)
    }
}

struct CashMovementResponse: Decodable, Equatable, Sendable {
    let movement: CashMovement
    let session: CashSession?
    let idempotencyReplayed: Bool?

    init(
        movement: CashMovement,
        session: CashSession? = nil,
        idempotencyReplayed: Bool? = nil
    ) {
        self.movement = movement
        self.session = session
        self.idempotencyReplayed = idempotencyReplayed
    }

    private enum CodingKeys: String, CodingKey {
        case movement
        case cashMovement
        case session
        case cashSession
        case idempotencyReplayed
    }

    init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: CodingKeys.self) {
            idempotencyReplayed = try container.decodeIfPresent(Bool.self, forKey: .idempotencyReplayed)
            session = try container.decodeIfPresent(CashSession.self, forKey: .session)
                ?? container.decodeIfPresent(CashSession.self, forKey: .cashSession)

            if let movement = try? container.decode(CashMovement.self, forKey: .movement) {
                self.movement = movement
                return
            }

            if let movement = try? container.decode(CashMovement.self, forKey: .cashMovement) {
                self.movement = movement
                return
            }
        } else {
            idempotencyReplayed = nil
            session = nil
        }

        self.movement = try CashMovement(from: decoder)
    }
}


struct CashSessionsResponse: Decodable, Equatable, Sendable {
    let sessions: [CashSession]
    let totalCount: Int?

    init(sessions: [CashSession], totalCount: Int? = nil) {
        self.sessions = sessions
        self.totalCount = totalCount
    }

    private enum CodingKeys: String, CodingKey {
        case sessions
        case cashSessions
        case items
        case results
        case data
        case totalCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sessions = try container.decodeIfPresent([CashSession].self, forKey: .sessions)
            ?? container.decodeIfPresent([CashSession].self, forKey: .cashSessions)
            ?? container.decodeIfPresent([CashSession].self, forKey: .items)
            ?? container.decodeIfPresent([CashSession].self, forKey: .results)
            ?? container.decodeIfPresent([CashSession].self, forKey: .data)
            ?? []
        totalCount = try container.decodeIfPresent(Int.self, forKey: .totalCount)
    }
}

struct CashMovementsResponse: Decodable, Equatable, Sendable {
    let movements: [CashMovement]
    let totalCount: Int?

    init(movements: [CashMovement], totalCount: Int? = nil) {
        self.movements = movements
        self.totalCount = totalCount
    }

    private enum CodingKeys: String, CodingKey {
        case movements
        case cashMovements
        case items
        case results
        case data
        case totalCount
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        movements = try container.decodeIfPresent([CashMovement].self, forKey: .movements)
            ?? container.decodeIfPresent([CashMovement].self, forKey: .cashMovements)
            ?? container.decodeIfPresent([CashMovement].self, forKey: .items)
            ?? container.decodeIfPresent([CashMovement].self, forKey: .results)
            ?? container.decodeIfPresent([CashMovement].self, forKey: .data)
            ?? []
        totalCount = try container.decodeIfPresent(Int.self, forKey: .totalCount)
    }
}

private extension String {
    var nilIfBlank: String? {
        isEmpty ? nil : self
    }
}

enum BusinessCashRegisterKind: Equatable, Sendable, Codable {
    case personal
    case shared
    case centralCashier
    case unknown(String)

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "personal": self = .personal
        case "shared", "multi", "multi_cash": self = .shared
        case "central_cashier", "central-cashier", "centralcashier": self = .centralCashier
        default: self = .unknown(raw)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .personal: try container.encode("personal")
        case .shared: try container.encode("shared")
        case .centralCashier: try container.encode("central_cashier")
        case .unknown(let raw): try container.encode(raw)
        }
    }

    var displayLabel: String {
        switch self {
        case .personal: return "Personal cash"
        case .shared: return "Shared register"
        case .centralCashier: return "Central cashier"
        case .unknown: return "Unknown register type"
        }
    }
}

enum BusinessCashSessionStatus: Equatable, Sendable, Codable {
    case open
    case closing
    case closed
    case blocked
    case unknown(String)

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "open": self = .open
        case "closing", "pending_close", "pending-close": self = .closing
        case "closed": self = .closed
        case "blocked", "suspended": self = .blocked
        default: self = .unknown(raw)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .open: try container.encode("open")
        case .closing: try container.encode("closing")
        case .closed: try container.encode("closed")
        case .blocked: try container.encode("blocked")
        case .unknown(let raw): try container.encode(raw)
        }
    }

    var displayLabel: String {
        switch self {
        case .open: return "Open"
        case .closing: return "Closing"
        case .closed: return "Closed"
        case .blocked: return "Blocked"
        case .unknown: return "Unknown"
        }
    }
}

enum BusinessCashApprovalState: Equatable, Sendable, Codable {
    case notRequired
    case pending
    case approved
    case rejected
    case unknown(String)

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "not_required", "not-required", "none": self = .notRequired
        case "pending": self = .pending
        case "approved": self = .approved
        case "rejected": self = .rejected
        default: self = .unknown(raw)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .notRequired: try container.encode("not_required")
        case .pending: try container.encode("pending")
        case .approved: try container.encode("approved")
        case .rejected: try container.encode("rejected")
        case .unknown(let raw): try container.encode(raw)
        }
    }
}

struct BusinessCashRegisterProjection: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let displayName: String
    let kind: BusinessCashRegisterKind
    let canSelect: Bool
    let canOpen: Bool
    let canCollect: Bool
    let canClose: Bool

    init(
        id: String,
        displayName: String,
        kind: BusinessCashRegisterKind,
        canSelect: Bool = true,
        canOpen: Bool = false,
        canCollect: Bool = false,
        canClose: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.canSelect = canSelect
        self.canOpen = canOpen
        self.canCollect = canCollect
        self.canClose = canClose
    }
}

struct BusinessCashSessionProjection: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let registerId: String
    let status: BusinessCashSessionStatus
    let currencyCode: String
    let openingAmount: String?
    let expectedAmount: String?
    let countedAmount: String?
    let differenceAmount: String?
    let soldByUserId: String?
    let collectedByUserId: String?
    let approvalState: BusinessCashApprovalState
    let revision: String?

    init(
        id: String,
        registerId: String,
        status: BusinessCashSessionStatus,
        currencyCode: String,
        openingAmount: String? = nil,
        expectedAmount: String? = nil,
        countedAmount: String? = nil,
        differenceAmount: String? = nil,
        soldByUserId: String? = nil,
        collectedByUserId: String? = nil,
        approvalState: BusinessCashApprovalState = .notRequired,
        revision: String? = nil
    ) {
        self.id = id
        self.registerId = registerId
        self.status = status
        self.currencyCode = currencyCode
        self.openingAmount = openingAmount
        self.expectedAmount = expectedAmount
        self.countedAmount = countedAmount
        self.differenceAmount = differenceAmount
        self.soldByUserId = soldByUserId
        self.collectedByUserId = collectedByUserId
        self.approvalState = approvalState
        self.revision = revision
    }
}

struct BusinessCashWorkspaceProjection: Codable, Equatable, Sendable {
    let registers: [BusinessCashRegisterProjection]
    let selectedRegisterId: String?
    let session: BusinessCashSessionProjection?
    let serverRevision: String?

    init(
        registers: [BusinessCashRegisterProjection],
        selectedRegisterId: String? = nil,
        session: BusinessCashSessionProjection? = nil,
        serverRevision: String? = nil
    ) {
        self.registers = registers
        self.selectedRegisterId = selectedRegisterId
        self.session = session
        self.serverRevision = serverRevision
    }

    var resolvedRegister: BusinessCashRegisterProjection? {
        if let selectedRegisterId {
            return registers.first { $0.id == selectedRegisterId && $0.canSelect }
        }
        guard registers.count == 1, let only = registers.first, only.canSelect else { return nil }
        return only
    }
}

struct BusinessCashCommandIdentity: Codable, Equatable, Sendable {
    let requestId: String
    let idempotencyKey: String

    init(requestId: String, idempotencyKey: String) {
        self.requestId = requestId
        self.idempotencyKey = idempotencyKey
    }
}

enum BusinessCashCommandIntent: Equatable, Sendable {
    case open(registerId: String, openingAmount: String)
    case movement(sessionId: String, movementType: String, amount: String, reason: String?)
    case close(sessionId: String, countedAmount: String)
}

enum BusinessCashAuthorityFailure: Error, Equatable, Sendable, CustomStringConvertible {
    case unavailable
    case permissionDenied
    case registerSelectionRequired
    case registerNotEligible
    case openSessionRequired
    case backendConflict(String)
    case unknownState(String)

    var description: String {
        switch self {
        case .unavailable: return "Cash authority is unavailable."
        case .permissionDenied: return "Cash permission is denied."
        case .registerSelectionRequired: return "Select an eligible register."
        case .registerNotEligible: return "The selected register is not eligible."
        case .openSessionRequired: return "An authoritative open cash session is required."
        case .backendConflict(let message): return message
        case .unknownState(let value): return "Unknown cash state: \(value)"
        }
    }
}
