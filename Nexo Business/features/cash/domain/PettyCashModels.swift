//
//  PettyCashModels.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

enum BusinessPettyCashLifecycleState: Equatable, Sendable, Codable {
    case draft
    case pendingApproval
    case approved
    case settled
    case rejected
    case replenished
    case unknown(String)

    init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "draft": self = .draft
        case "pending_approval", "pending-approval": self = .pendingApproval
        case "approved": self = .approved
        case "settled": self = .settled
        case "rejected": self = .rejected
        case "replenished": self = .replenished
        default: self = .unknown(raw)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .draft: try container.encode("draft")
        case .pendingApproval: try container.encode("pending_approval")
        case .approved: try container.encode("approved")
        case .settled: try container.encode("settled")
        case .rejected: try container.encode("rejected")
        case .replenished: try container.encode("replenished")
        case .unknown(let raw): try container.encode(raw)
        }
    }
}

struct BusinessPettyCashFundProjection: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let displayName: String
    let currencyCode: String
    let availableAmount: String?
    let custodianUserId: String?
    let canSubmit: Bool
    let canSettle: Bool
    let canReplenish: Bool

    init(
        id: String,
        displayName: String,
        currencyCode: String,
        availableAmount: String? = nil,
        custodianUserId: String? = nil,
        canSubmit: Bool = false,
        canSettle: Bool = false,
        canReplenish: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.currencyCode = currencyCode
        self.availableAmount = availableAmount
        self.custodianUserId = custodianUserId
        self.canSubmit = canSubmit
        self.canSettle = canSettle
        self.canReplenish = canReplenish
    }
}

struct BusinessPettyCashItemProjection: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let fundId: String
    let kind: String
    let amount: String
    let state: BusinessPettyCashLifecycleState
    let approvalId: String?
    let serverRevision: String?
}

struct BusinessPettyCashWorkspaceProjection: Codable, Equatable, Sendable {
    let funds: [BusinessPettyCashFundProjection]
    let selectedFundId: String?
    let items: [BusinessPettyCashItemProjection]

    var selectedFund: BusinessPettyCashFundProjection? {
        guard let selectedFundId else { return funds.count == 1 ? funds.first : nil }
        return funds.first { $0.id == selectedFundId }
    }
}

enum BusinessPettyCashCommand: Equatable, Sendable {
    case requestAdvance(fundId: String, amount: String, reason: String)
    case submitVoucher(fundId: String, amount: String, reference: String)
    case settle(itemId: String, amount: String)
    case replenish(fundId: String, amount: String)
}
