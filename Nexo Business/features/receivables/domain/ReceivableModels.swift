//
//  ReceivableModels.swift
//  Nexo Business
//
//  Created by José Ruiz on 29/5/26.
//

import Foundation

struct CreateReceivableRequest: Encodable, Equatable, Sendable {
    let saleId: String
    let customerId: String?
    let amount: String?
    let dueDate: Date?
    let note: String?
    let reason: String
    let requestId: String?
    
    init(
        saleId: String,
        customerId: String,
        amount: String,
        dueDate: Date? = nil,
        note: String? = nil
    ) {
        self.init(
            saleId: saleId,
            customerId: customerId,
            amount: amount,
            dueAt: dueDate,
            reason: note?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfBlank
            ?? "Cuenta por cobrar",
            note: note
        )
    }
    
    init(
        saleId: String,
        dueAt: Date? = nil,
        reason: String,
        requestId: String? = nil
    ) {
        self.init(
            saleId: saleId,
            customerId: nil,
            amount: nil,
            dueAt: dueAt,
            reason: reason,
            note: nil,
            requestId: requestId
        )
    }
    
    private init(
        saleId: String,
        customerId: String?,
        amount: String?,
        dueAt: Date?,
        reason: String,
        note: String?,
        requestId: String? = nil
    ) {
        self.saleId = saleId
        self.customerId = customerId
        self.amount = amount
        self.dueDate = dueAt
        self.reason = reason
        self.note = note
        self.requestId = requestId
    }
    
    private enum CodingKeys: String, CodingKey {
        case requestId
        case saleId
        case dueAt
        case reason
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(requestId, forKey: .requestId)
        try container.encode(saleId, forKey: .saleId)
        try container.encodeIfPresent(dueDate, forKey: .dueAt)
        try container.encode(reason, forKey: .reason)
    }
}

struct CollectReceivableRequest: Encodable, Equatable, Sendable {
    let receivableId: String
    let saleId: String?
    let cashSessionId: String?
    let method: String
    let amount: String
    let reference: String?
    let note: String?
    let collectedAt: Date?
    let requestId: String?
    
    init(
        receivableId: String,
        cashSessionId: String? = nil,
        method: String,
        amount: String,
        reference: String? = nil,
        note: String? = nil
    ) {
        self.init(
            receivableId: receivableId,
            saleId: nil,
            cashSessionId: cashSessionId,
            method: method,
            amount: amount,
            reference: reference,
            note: note,
            collectedAt: nil,
            requestId: nil
        )
    }
    
    init(
        receivableId: String,
        saleId: String? = nil,
        cashSessionId: String? = nil,
        method: String,
        amount: String,
        reference: String? = nil,
        note: String? = nil,
        collectedAt: Date? = nil,
        requestId: String? = nil
    ) {
        self.receivableId = receivableId
        self.saleId = saleId
        self.cashSessionId = cashSessionId
        self.method = method
        self.amount = amount
        self.reference = reference
        self.note = note
        self.collectedAt = collectedAt
        self.requestId = requestId
    }
    
    private enum CodingKeys: String, CodingKey {
        case requestId
        case receivableId
        case saleId
        case cashSessionId
        case amount
        case method
        case collectedAt
        case reference
        case notes
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(requestId, forKey: .requestId)
        try container.encode(receivableId, forKey: .receivableId)
        try container.encodeIfPresent(saleId, forKey: .saleId)
        try container.encodeIfPresent(cashSessionId, forKey: .cashSessionId)
        try container.encode(MoneyAmount(amount: amount), forKey: .amount)
        try container.encode(method, forKey: .method)
        try container.encodeIfPresent(collectedAt, forKey: .collectedAt)
        try container.encodeIfPresent(reference, forKey: .reference)
        try container.encodeIfPresent(note, forKey: .notes)
    }
}

struct ReceivableCustomerSnapshot: Decodable, Equatable, Sendable {
    let id: String?
    let displayName: String?

    init(id: String? = nil, displayName: String? = nil) {
        self.id = id
        self.displayName = displayName
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case mongoId = "_id"
        case displayName
        case name
        case fullName
        case legalName
        case razonSocial
        case customerName
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)

        let decodedId = try container.decodeIfPresent(String.self, forKey: .id)
        let decodedMongoId = try container.decodeIfPresent(String.self, forKey: .mongoId)
        id = decodedId ?? decodedMongoId

        let decodedDisplayName = try container.decodeIfPresent(String.self, forKey: .displayName)
        let decodedName = try container.decodeIfPresent(String.self, forKey: .name)
        let decodedFullName = try container.decodeIfPresent(String.self, forKey: .fullName)
        let decodedLegalName = try container.decodeIfPresent(String.self, forKey: .legalName)
        let decodedRazonSocial = try container.decodeIfPresent(String.self, forKey: .razonSocial)
        let decodedCustomerName = try container.decodeIfPresent(String.self, forKey: .customerName)

        let candidates: [String?] = [
            decodedDisplayName,
            decodedName,
            decodedFullName,
            decodedLegalName,
            decodedRazonSocial,
            decodedCustomerName
        ]

        displayName = candidates
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
    }
}

struct ReceivableRecord: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let organizationId: String?
    let balanceDue: MoneyAmount?
    let saleId: String
    let customerId: String?
    let customerName: String?
    let customerSnapshot: ReceivableCustomerSnapshot?
    let branchId: String?
    let status: String
    let amount: MoneyAmount
    let balance: MoneyAmount?
    let originalAmount: MoneyAmount?
    let paidAmount: MoneyAmount?
    let remainingAmount: MoneyAmount?
    let dueDate: Date?
    let createdAt: Date?
    
    init(
        id: String,
        saleId: String,
        customerId: String? = nil,
        customerName: String? = nil,
        customerSnapshot: ReceivableCustomerSnapshot? = nil,
        branchId: String? = nil,
        status: String,
        amount: MoneyAmount,
        balance: MoneyAmount? = nil,
        originalAmount: MoneyAmount? = nil,
        paidAmount: MoneyAmount? = nil,
        remainingAmount: MoneyAmount? = nil,
        dueDate: Date? = nil,
        createdAt: Date? = nil,
        organizationId: String? = nil,
        balanceDue: MoneyAmount? = nil
    ) {
        self.id = id
        self.organizationId = organizationId
        self.balanceDue = balanceDue
        self.saleId = saleId
        self.customerId = customerId
        self.customerName = customerName
        self.customerSnapshot = customerSnapshot
        self.branchId = branchId
        self.status = status
        self.amount = amount
        self.balance = balance
        self.originalAmount = originalAmount
        self.paidAmount = paidAmount
        self.remainingAmount = remainingAmount
        self.dueDate = dueDate
        self.createdAt = createdAt
    }
    
    private enum CodingKeys: String, CodingKey {
        case id
        case organizationId
        case balanceDue
        case saleId
        case customerId
        case customerName
        case customerSnapshot
        case customer
        case branchId
        case status
        case amount
        case balance
        case originalAmount
        case paidAmount
        case remainingAmount
        case dueDate
        case dueAt
        case createdAt
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        organizationId = try container.decodeIfPresent(String.self, forKey: .organizationId)
        balanceDue = try container.decodeIfPresent(MoneyAmount.self, forKey: .balanceDue)
        saleId = try container.decodeIfPresent(String.self, forKey: .saleId) ?? ""
        customerSnapshot = try container.decodeIfPresent(ReceivableCustomerSnapshot.self, forKey: .customerSnapshot)
            ?? container.decodeIfPresent(ReceivableCustomerSnapshot.self, forKey: .customer)
        customerId = try container.decodeIfPresent(String.self, forKey: .customerId)
            ?? customerSnapshot?.id
        customerName = try container.decodeIfPresent(String.self, forKey: .customerName)
        branchId = try container.decodeIfPresent(String.self, forKey: .branchId)
        status = try container.decodeIfPresent(String.self, forKey: .status) ?? ""
        originalAmount = try container.decodeIfPresent(MoneyAmount.self, forKey: .originalAmount)
        paidAmount = try container.decodeIfPresent(MoneyAmount.self, forKey: .paidAmount)
        remainingAmount = try container.decodeIfPresent(MoneyAmount.self, forKey: .remainingAmount)
        amount = try container.decodeIfPresent(MoneyAmount.self, forKey: .amount)
        ?? originalAmount
        ?? remainingAmount
        ?? MoneyAmount(amount: "0.00")
        balance = try container.decodeIfPresent(MoneyAmount.self, forKey: .balance)
        ?? remainingAmount
        dueDate = try container.decodeIfPresent(Date.self, forKey: .dueDate)
        ?? container.decodeIfPresent(Date.self, forKey: .dueAt)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt)
    }
}

struct ReceivableResponse: Decodable, Equatable, Sendable {
    let receivable: ReceivableRecord
    let idempotencyReplayed: Bool?
    
    init(receivable: ReceivableRecord, idempotencyReplayed: Bool? = nil) {
        self.receivable = receivable
        self.idempotencyReplayed = idempotencyReplayed
    }
    
    private enum CodingKeys: String, CodingKey {
        case receivable
        case idempotencyReplayed
    }
    
    init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: CodingKeys.self),
           let receivable = try? container.decode(ReceivableRecord.self, forKey: .receivable) {
            self.receivable = receivable
            self.idempotencyReplayed = try container.decodeIfPresent(Bool.self, forKey: .idempotencyReplayed)
            return
        }
        
        self.receivable = try ReceivableRecord(from: decoder)
        self.idempotencyReplayed = nil
    }
}

struct ReceivableCollectionResponse: Decodable, Equatable, Sendable {
    let receivable: ReceivableRecord
    let payment: PaymentRecord?
    let idempotencyReplayed: Bool?
    
    init(
        receivable: ReceivableRecord,
        payment: PaymentRecord? = nil,
        idempotencyReplayed: Bool? = nil
    ) {
        self.receivable = receivable
        self.payment = payment
        self.idempotencyReplayed = idempotencyReplayed
    }
    
    private enum CodingKeys: String, CodingKey {
        case receivable
        case payment
        case idempotencyReplayed
    }
    
    init(from decoder: Decoder) throws {
        if let container = try? decoder.container(keyedBy: CodingKeys.self),
           let receivable = try? container.decode(ReceivableRecord.self, forKey: .receivable) {
            self.receivable = receivable
            self.payment = try container.decodeIfPresent(PaymentRecord.self, forKey: .payment)
            self.idempotencyReplayed = try container.decodeIfPresent(Bool.self, forKey: .idempotencyReplayed)
            return
        }
        
        self.receivable = try ReceivableRecord(from: decoder)
        self.payment = nil
        self.idempotencyReplayed = nil
    }
}

struct ReceivablesListResponse: Decodable, Equatable, Sendable {
    let receivables: [ReceivableRecord]
    let total: Int?
    let hasMore: Bool?
    let nextCursor: String?
    
    init(
        receivables: [ReceivableRecord],
        total: Int? = nil,
        hasMore: Bool? = nil,
        nextCursor: String? = nil
    ) {
        self.receivables = receivables
        self.total = total
        self.hasMore = hasMore
        self.nextCursor = nextCursor
    }

    private enum CodingKeys: String, CodingKey {
        case receivables
        case items
        case results
        case data
        case total
        case hasMore
        case nextCursor
    }

    init(from decoder: Decoder) throws {
        if let array = try? [ReceivableRecord](from: decoder) {
            self.receivables = array
            self.total = array.count
            self.hasMore = false
            self.nextCursor = nil
            return
        }

        let container = try decoder.container(keyedBy: CodingKeys.self)
        guard let key = [CodingKeys.receivables, .items, .results, .data].first(where: { container.contains($0) }) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Missing receivables envelope"))
        }
        self.receivables = try container.decode([ReceivableRecord].self, forKey: key)
        self.total = try container.decodeIfPresent(Int.self, forKey: .total)
        self.hasMore = try container.decodeIfPresent(Bool.self, forKey: .hasMore)
        self.nextCursor = try container.decodeIfPresent(String.self, forKey: .nextCursor)
    }
}

extension ReceivableRecord {
    var effectiveBalance: MoneyAmount {
        balance ?? remainingAmount ?? amount
    }

    var displayCustomerName: String {
        if let customerName = normalizedDisplayName(customerName) {
            return customerName
        }

        if let snapshotName = normalizedDisplayName(customerSnapshot?.displayName) {
            return snapshotName
        }

        if let customerId = customerId?.trimmingCharacters(in: .whitespacesAndNewlines), !customerId.isEmpty {
            return "Cliente por revisar"
        }

        return "Cliente por revisar"
    }

    var hasResolvableCustomerName: Bool {
        normalizedDisplayName(customerName) != nil || normalizedDisplayName(customerSnapshot?.displayName) != nil
    }

    var displaySaleReference: String {
        let normalized = saleId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return "Venta por revisar" }
        if normalized.uppercased().hasPrefix("SALE-") {
            return normalized.uppercased()
        }
        if normalized.lowercased().hasPrefix("sale_") {
            return "SALE-" + normalized.dropFirst(5).uppercased()
        }
        return "SALE-" + normalized.uppercased()
    }

    func withCustomerName(_ displayName: String?) -> ReceivableRecord {
        guard let displayName = normalizedDisplayName(displayName) else { return self }

        return ReceivableRecord(
            id: id,
            saleId: saleId,
            customerId: customerId,
            customerName: displayName,
            customerSnapshot: customerSnapshot,
            branchId: branchId,
            status: status,
            amount: amount,
            balance: balance,
            originalAmount: originalAmount,
            paidAmount: paidAmount,
            remainingAmount: remainingAmount,
            dueDate: dueDate,
            createdAt: createdAt,
            organizationId: organizationId,
            balanceDue: balanceDue
        )
    }

    private func normalizedDisplayName(_ value: String?) -> String? {
        guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
            return nil
        }

        let genericNames = [
            "cliente identificado",
            "cliente",
            "consumidor final",
            "final consumer"
        ]

        if genericNames.contains(value.lowercased()) {
            return nil
        }

        return value
    }

    var isMissingCustomer: Bool {
        guard let customerId = customerId?.trimmingCharacters(in: .whitespacesAndNewlines), !customerId.isEmpty else {
            return true
        }

        return BusinessElectronicInvoiceCustomerPolicy.isFinalConsumerCustomerId(customerId)
    }

    var isSettled: Bool {
        let normalizedStatus = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if ["paid", "collected", "closed", "settled"].contains(normalizedStatus) {
            return true
        }

        guard let value = Decimal(
            string: effectiveBalance.amount.replacingOccurrences(of: ",", with: "."),
            locale: Locale(identifier: "en_US_POSIX")
        ) else {
            return false
        }

        return value <= Decimal.zero
    }
}

private extension String {
    var nilIfBlank: String? {
        isEmpty ? nil : self
    }
}

// Strict validation for branch-bound GETs. Command response compatibility is retained above.
enum ReceivablesReadContract {
    static let allStatuses: Set<String> = ["open", "partially_collected", "settled", "overdue", "written_off", "canceled"]
    static func identifier(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9_.:-]{1,128}$"#, options: .regularExpression) != nil
    }
    static func statuses(_ value: String?) -> Set<String>? {
        guard let value else { return allStatuses }
        guard !value.isEmpty, value.count <= 256 else { return nil }
        if value.lowercased() == "all" { return allStatuses }
        var result = Set<String>()
        for item in value.lowercased().split(separator: ",", omittingEmptySubsequences: false) {
            switch item {
            case "open", "pending": result.insert("open")
            case "partially_collected", "partially_paid", "partial": result.insert("partially_collected")
            case "settled", "paid", "collected", "closed": result.insert("settled")
            case "overdue": result.insert("overdue")
            case "written_off": result.insert("written_off")
            case "canceled", "cancelled", "voided": result.insert("canceled")
            default: return nil
            }
        }
        return result
    }
    static func decimal(_ money: MoneyAmount) -> Decimal? {
        guard money.currency.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil,
              money.amount.range(of: #"^[0-9]{1,24}(\.[0-9]{1,12})?$"#, options: .regularExpression) != nil,
              let value = Decimal(string: money.amount, locale: Locale(identifier: "en_US_POSIX")),
              !value.isNaN else { return nil }
        return value
    }
}
extension ReceivableRecord {
    func isBoundReceivablesRead(organizationId: String, branchId: String) -> Bool {
        guard self.organizationId == organizationId, self.branchId == branchId,
              ReceivablesReadContract.identifier(id), ReceivablesReadContract.identifier(saleId),
              let customerId, ReceivablesReadContract.identifier(customerId),
              customerSnapshot?.id == nil || customerSnapshot?.id == customerId,
              ReceivablesReadContract.allStatuses.contains(status), let createdAt, createdAt.timeIntervalSince1970.isFinite,
              dueDate == nil || dueDate!.timeIntervalSince1970.isFinite,
              let originalAmount, let paidAmount, let remainingAmount,
              let original = ReceivablesReadContract.decimal(originalAmount),
              let paid = ReceivablesReadContract.decimal(paidAmount),
              let remaining = ReceivablesReadContract.decimal(remainingAmount),
              paid <= original, paid + remaining == original else { return false }
        let values = [amount, balance, balanceDue, originalAmount, paidAmount, remainingAmount].compactMap { $0 }
        guard values.allSatisfy({ $0.currency == originalAmount.currency && ReceivablesReadContract.decimal($0) != nil }),
              ReceivablesReadContract.decimal(amount) == original,
              ReceivablesReadContract.decimal(effectiveBalance) == remaining else { return false }
        if let balanceDue, ReceivablesReadContract.decimal(balanceDue) != remaining { return false }
        return true
    }
}
extension ReceivablesListResponse {
    func isBoundReceivablesRead(organizationId: String, branchId: String,
                               customerId: String? = nil, status: String? = nil, limit: Int) -> Bool {
        guard (1...250).contains(limit), ReceivablesReadContract.identifier(organizationId),
              ReceivablesReadContract.identifier(branchId),
              customerId == nil || ReceivablesReadContract.identifier(customerId!),
              let statuses = ReceivablesReadContract.statuses(status),
              let total, total >= 0, let hasMore, nextCursor == nil,
              receivables.count == min(total, limit), hasMore == (total > receivables.count),
              Set(receivables.map(\.id)).count == receivables.count else { return false }
        return receivables.allSatisfy {
            $0.isBoundReceivablesRead(organizationId: organizationId, branchId: branchId)
                && (customerId == nil || $0.customerId == customerId) && statuses.contains($0.status)
        }
    }
}
