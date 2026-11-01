//
//  BusinessProcurementRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 15/7/26.
//

import Foundation

struct BusinessProcurementSupplierFilters: Equatable, Sendable {
    var query: String? = nil
    var status: BusinessSupplierStatus? = nil
    var category: String? = nil
    var updatedFrom: String? = nil
    var updatedTo: String? = nil
    var limit: Int = 50
    var cursor: String? = nil
}

struct BusinessProcurementPurchaseOrderFilters: Equatable, Sendable {
    var branchId: String? = nil
    var supplierId: String? = nil
    var statuses: [BusinessPurchaseOrderStatus] = []
    var expectedFrom: String? = nil
    var expectedTo: String? = nil
    var query: String? = nil
    var limit: Int = 50
    var cursor: String? = nil
}

struct BusinessProcurementPurchaseReceiptFilters: Equatable, Sendable {
    var branchId: String? = nil
    var supplierId: String? = nil
    var purchaseOrderId: String? = nil
    var statuses: [BusinessPurchaseReceiptStatus] = []
    var receivedFrom: String? = nil
    var receivedTo: String? = nil
    var limit: Int = 50
    var cursor: String? = nil
}

struct BusinessProcurementSupplierDocumentFilters: Equatable, Sendable {
    var branchId: String? = nil
    var supplierId: String? = nil
    var documentTypes: [String] = []
    var statuses: [BusinessSupplierDocumentStatus] = []
    var documentDateFrom: String? = nil
    var documentDateTo: String? = nil
    var dueDateFrom: String? = nil
    var dueDateTo: String? = nil
    var query: String? = nil
    var limit: Int = 50
    var cursor: String? = nil
}

struct BusinessProcurementPayableFilters: Equatable, Sendable {
    var branchId: String? = nil
    var supplierId: String? = nil
    var settlementStatuses: [String] = []
    var effectiveStatuses: [BusinessPayableEffectiveStatus] = []
    var dueFrom: String? = nil
    var dueTo: String? = nil
    var currency: String? = nil
    var asOf: String? = nil
    var limit: Int = 50
    var cursor: String? = nil
}

struct BusinessProcurementPayableAgingFilters: Equatable, Sendable {
    var branchId: String? = nil
    var supplierId: String? = nil
    var currency: String? = nil
    var asOf: String? = nil
}

struct BusinessProcurementSupplierPaymentFilters: Equatable, Sendable {
    var branchId: String? = nil
    var supplierId: String? = nil
    var statuses: [BusinessSupplierPaymentStatus] = []
    var paymentFrom: String? = nil
    var paymentTo: String? = nil
    var method: String? = nil
    var query: String? = nil
    var limit: Int = 50
    var cursor: String? = nil
}

struct BusinessProcurementSupplierStatementFilters: Equatable, Sendable {
    let currency: String
    var branchId: String? = nil
    var from: String? = nil
    var to: String? = nil
    var asOf: String? = nil
    var limit: Int = 100
    var cursor: String? = nil
}

struct BusinessProcurementAttachmentUpload: Equatable, Sendable {
    let sourceType: BusinessProcurementAttachmentSourceType
    let sourceId: String
    let expectedSourceVersion: Int64
    let fileName: String
    let mediaType: BusinessProcurementAttachmentMediaType
    let data: Data
}

struct BusinessProcurementDownloadedFile: Equatable, Sendable {
    let localURL: URL
    let fileName: String
    let contentType: String
    let sizeBytes: Int
    let responseHeaders: [String: String]
}

enum BusinessProcurementRepositoryError: LocalizedError, Equatable, Sendable {
    case binaryClientUnavailable
    case attachmentFileNameRequired
    case attachmentSourceIdRequired
    case attachmentSourceVersionInvalid
    case attachmentEmpty
    case attachmentTooLarge(maximumBytes: Int)

    var errorDescription: String? {
        switch self {
        case .binaryClientUnavailable:
            return "El cliente HTTP no soporta descargas binarias."
        case .attachmentFileNameRequired:
            return "El archivo adjunto requiere un nombre."
        case .attachmentSourceIdRequired:
            return "El archivo adjunto requiere un recurso de origen."
        case .attachmentSourceVersionInvalid:
            return "La versión del recurso adjunto debe ser positiva."
        case .attachmentEmpty:
            return "El archivo adjunto está vacío."
        case .attachmentTooLarge(let maximumBytes):
            return "El archivo adjunto supera el máximo de \(maximumBytes) bytes."
        }
    }
}

protocol BusinessProcurementRepository: Sendable {
    func listSuppliers(
        organizationId: String,
        filters: BusinessProcurementSupplierFilters
    ) async throws -> BusinessProcurementSupplierListResponse

    func getSupplier(
        organizationId: String,
        supplierId: String
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse

    func createSupplier(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierWriteRequest
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse

    func updateSupplier(
        organizationId: String,
        supplierId: String,
        request: BusinessProcurementSupplierWriteRequest
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse

    func changeSupplierStatus(
        organizationId: String,
        supplierId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierStatusRequest
    ) async throws -> BusinessProcurementSupplierEnvelopeResponse

    func listPurchaseOrders(
        organizationId: String,
        filters: BusinessProcurementPurchaseOrderFilters
    ) async throws -> BusinessProcurementPurchaseOrderListResponse

    func getPurchaseOrder(
        organizationId: String,
        orderId: String
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse

    func createPurchaseOrder(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseOrderWriteRequest
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse

    func updatePurchaseOrder(
        organizationId: String,
        orderId: String,
        request: BusinessProcurementPurchaseOrderWriteRequest
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse

    func performPurchaseOrderAction(
        organizationId: String,
        orderId: String,
        action: BusinessPurchaseOrderAction,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseOrderActionRequest
    ) async throws -> BusinessProcurementPurchaseOrderEnvelopeResponse

    func listPurchaseReceipts(
        organizationId: String,
        filters: BusinessProcurementPurchaseReceiptFilters
    ) async throws -> BusinessProcurementPurchaseReceiptListResponse

    func getPurchaseReceipt(
        organizationId: String,
        receiptId: String
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse

    func createPurchaseReceipt(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseReceiptWriteRequest
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse

    func updatePurchaseReceipt(
        organizationId: String,
        receiptId: String,
        request: BusinessProcurementPurchaseReceiptWriteRequest
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse

    func performPurchaseReceiptAction(
        organizationId: String,
        receiptId: String,
        action: BusinessPurchaseReceiptAction,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementPurchaseReceiptActionRequest
    ) async throws -> BusinessProcurementPurchaseReceiptEnvelopeResponse

    func listSupplierDocuments(
        organizationId: String,
        filters: BusinessProcurementSupplierDocumentFilters
    ) async throws -> BusinessProcurementSupplierDocumentListResponse

    func getSupplierDocument(
        organizationId: String,
        documentId: String
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse

    func createSupplierDocument(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierDocumentWriteRequest
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse

    func updateSupplierDocument(
        organizationId: String,
        documentId: String,
        request: BusinessProcurementSupplierDocumentWriteRequest
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse

    func performSupplierDocumentAction(
        organizationId: String,
        documentId: String,
        action: BusinessSupplierDocumentAction,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierDocumentActionRequest
    ) async throws -> BusinessProcurementSupplierDocumentEnvelopeResponse

    func listPayables(
        organizationId: String,
        filters: BusinessProcurementPayableFilters
    ) async throws -> BusinessProcurementPayableListResponse

    func getPayable(
        organizationId: String,
        payableId: String,
        asOf: String?
    ) async throws -> BusinessProcurementPayableEnvelopeResponse

    func getPayableAging(
        organizationId: String,
        filters: BusinessProcurementPayableAgingFilters
    ) async throws -> BusinessProcurementPayableAgingResponse

    func listSupplierPayments(
        organizationId: String,
        filters: BusinessProcurementSupplierPaymentFilters
    ) async throws -> BusinessProcurementSupplierPaymentListResponse

    func getSupplierPayment(
        organizationId: String,
        paymentId: String
    ) async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse

    func recordSupplierPayment(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierPaymentCreateRequest
    ) async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse

    func voidSupplierPayment(
        organizationId: String,
        paymentId: String,
        idempotencyKey: IdempotencyKey,
        request: BusinessProcurementSupplierPaymentVoidRequest
    ) async throws -> BusinessProcurementSupplierPaymentEnvelopeResponse

    func getSupplierStatement(
        organizationId: String,
        supplierId: String,
        filters: BusinessProcurementSupplierStatementFilters
    ) async throws -> BusinessProcurementSupplierStatementResponse

    func downloadSupplierStatementCSV(
        organizationId: String,
        supplierId: String,
        filters: BusinessProcurementSupplierStatementFilters
    ) async throws -> BusinessProcurementDownloadedFile

    func uploadAttachment(
        organizationId: String,
        idempotencyKey: IdempotencyKey,
        upload: BusinessProcurementAttachmentUpload
    ) async throws -> BusinessProcurementAttachmentEnvelopeResponse

    func downloadAttachment(
        organizationId: String,
        attachmentId: String
    ) async throws -> BusinessProcurementDownloadedFile

    func deleteAttachment(
        organizationId: String,
        attachmentId: String,
        expectedSourceVersion: Int64
    ) async throws
}

protocol BusinessPayablesScopedReadRepository: Sendable {
    func listScopedPayables(organizationId: String, branchId: String,
                            filters: BusinessProcurementPayableFilters) async throws -> BusinessProcurementPayableListResponse
}

enum BusinessPayablesReadContract {
    static func identifier(_ value: String) -> Bool {
        value.range(of: #"^[A-Za-z0-9_.:-]{1,128}$"#, options: .regularExpression) != nil
    }
    static func date(_ value: String) -> Bool {
        guard value.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil else { return false }
        let f = DateFormatter(); f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyy-MM-dd"; f.isLenient = false
        return f.date(from: value).map { f.string(from: $0) == value } ?? false
    }
    static func money(_ value: BusinessProcurementMoneyResponse, currency: String) -> Bool {
        value.currency == currency && value.amount.range(of: #"^[0-9]{1,32}(\.[0-9]{1,6})?$"#, options: .regularExpression) != nil &&
        Decimal(string: value.amount, locale: Locale(identifier: "en_US_POSIX")).map { !$0.isNaN && $0 >= 0 } == true
    }
    static func valid(_ filters: BusinessProcurementPayableFilters, organizationId: String, branchId: String) -> Bool {
        guard identifier(organizationId), identifier(branchId), filters.branchId == branchId,
            (1...250).contains(filters.limit), filters.supplierId.map(identifier) ?? true,
            filters.currency.map({ $0.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil }) ?? true,
            [filters.dueFrom, filters.dueTo, filters.asOf].allSatisfy({ $0.map(date) ?? true }),
            filters.settlementStatuses.allSatisfy({ ["OPEN", "PARTIALLY_PAID", "PAID", "CANCELLED"].contains($0) }),
            filters.cursor.map({ !$0.isEmpty && $0.utf8.count <= 512 && $0.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil }) ?? true
        else { return false }
        if let start = filters.dueFrom, let end = filters.dueTo, start > end { return false }
        return true
    }
    static func matches(_ response: BusinessProcurementPayableListResponse,
                        organizationId: String, branchId: String, filters: BusinessProcurementPayableFilters) -> Bool {
        guard valid(filters, organizationId: organizationId, branchId: branchId), date(response.asOf),
            filters.asOf == nil || filters.asOf == response.asOf, response.payables.count <= filters.limit,
            Set(response.payables.map(\.id)).count == response.payables.count,
            response.hasMore == (response.nextCursor != nil), !response.hasMore || response.payables.count == filters.limit
        else { return false }
        if let cursor = response.nextCursor {
            guard cursor != filters.cursor, !cursor.isEmpty, cursor.utf8.count <= 512,
                cursor.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil else { return false }
        }
        return response.payables.allSatisfy { row in
            row.branchId == branchId && [row.id, row.supplierId, row.sourceId, row.sourceType].allSatisfy(identifier) &&
            row.version >= 0 && date(row.dueDate) &&
            (filters.supplierId == nil || filters.supplierId == row.supplierId) &&
            (filters.currency == nil || filters.currency == row.currency) &&
            row.currency.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil &&
            [row.originalAmount, row.paidAmount, row.balance].allSatisfy({ money($0, currency: row.currency) }) &&
            ["OPEN", "PARTIALLY_PAID", "PAID", "CANCELLED"].contains(row.settlementStatus) &&
            (filters.settlementStatuses.isEmpty || filters.settlementStatuses.contains(row.settlementStatus)) &&
            (filters.effectiveStatuses.isEmpty || filters.effectiveStatuses.contains(row.effectiveStatus)) &&
            (filters.dueFrom == nil || row.dueDate >= filters.dueFrom!) &&
            (filters.dueTo == nil || row.dueDate <= filters.dueTo!) &&
            Set(row.allocationIds).count == row.allocationIds.count && row.allocationIds.allSatisfy(identifier)
        }
    }
}

protocol BusinessPurchaseReceiptsScopedReadRepository: Sendable {
    func listScopedPurchaseReceipts(organizationId: String, branchId: String,
        filters: BusinessProcurementPurchaseReceiptFilters) async throws -> BusinessProcurementPurchaseReceiptListResponse
}
protocol BusinessSupplierDocumentsScopedReadRepository: Sendable {
    func listScopedSupplierDocuments(organizationId: String, branchId: String,
        filters: BusinessProcurementSupplierDocumentFilters) async throws -> BusinessProcurementSupplierDocumentListResponse
}

enum BusinessPurchaseReadsContract {
    static func identifier(_ value: String) -> Bool { BusinessPayablesReadContract.identifier(value) }
    static func date(_ value: String) -> Bool { BusinessPayablesReadContract.date(value) }
    static func cursor(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 512 && value.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil
    }
    static func instant(_ value: String) -> Date? {
        guard value.range(of: #"^[0-9]{4}-[0-9]{2}-[0-9]{2}T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\.[0-9]{1,9})?Z$"#,
                          options: .regularExpression) != nil, date(String(value.prefix(10))) else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = value.contains(".") ? [.withInternetDateTime, .withFractionalSeconds] : [.withInternetDateTime]
        return f.date(from: value)
    }
    static func range(_ from: String?, _ to: String?) -> Bool {
        [from, to].allSatisfy { $0.map(date) ?? true } && (from == nil || to == nil || from! <= to!)
    }
    static func page(ids: [String], hasMore: Bool, next: String?, requested: String?, limit: Int) -> Bool {
        ids.count <= limit && ids.allSatisfy(identifier) && Set(ids).count == ids.count &&
        hasMore == (next != nil) && (!hasMore || ids.count == limit) &&
        (next.map { cursor($0) && $0 != requested } ?? true)
    }
    static func valid(_ f: BusinessProcurementPurchaseReceiptFilters, organizationId: String, branchId: String) -> Bool {
        guard identifier(organizationId), identifier(branchId), f.branchId == branchId,
            [f.supplierId, f.purchaseOrderId].allSatisfy({ $0.map(identifier) ?? true }), (1...250).contains(f.limit),
            f.cursor.map(cursor) ?? true,
            [f.receivedFrom, f.receivedTo].allSatisfy({ $0.map { instant($0) != nil } ?? true }) else { return false }
        if let from = f.receivedFrom, let to = f.receivedTo { return instant(from)! <= instant(to)! }
        return true
    }
    static func matches(_ response: BusinessProcurementPurchaseReceiptListResponse, organizationId: String,
                        branchId: String, filters f: BusinessProcurementPurchaseReceiptFilters) -> Bool {
        guard valid(f, organizationId: organizationId, branchId: branchId),
            page(ids: response.purchaseReceipts.map(\.id), hasMore: response.hasMore, next: response.nextCursor,
                 requested: f.cursor, limit: f.limit) else { return false }
        return response.purchaseReceipts.allSatisfy { r in
            guard r.branchId == branchId, identifier(r.supplierId), identifier(r.warehouseId),
                r.purchaseOrderId.map(identifier) ?? true, !r.receiptNumber.isEmpty, r.version >= 0,
                let received = instant(r.receivedAt), instant(r.createdAt) != nil, instant(r.updatedAt) != nil,
                (f.supplierId == nil || f.supplierId == r.supplierId),
                (f.purchaseOrderId == nil || f.purchaseOrderId == r.purchaseOrderId),
                f.statuses.isEmpty || f.statuses.contains(r.status) else { return false }
            return (f.receivedFrom.map { received >= instant($0)! } ?? true) &&
                (f.receivedTo.map { received <= instant($0)! } ?? true)
        }
    }
    static func valid(_ f: BusinessProcurementSupplierDocumentFilters, organizationId: String, branchId: String) -> Bool {
        identifier(organizationId) && identifier(branchId) && f.branchId == branchId &&
        (f.supplierId.map(identifier) ?? true) && (1...250).contains(f.limit) && (f.cursor.map(cursor) ?? true) &&
        f.documentTypes.allSatisfy({ ["SUPPLIER_INVOICE", "EXPENSE"].contains($0) }) &&
        range(f.documentDateFrom, f.documentDateTo) && range(f.dueDateFrom, f.dueDateTo) &&
        (f.query.map { !$0.isEmpty && $0.utf16.count <= 200 && $0.rangeOfCharacter(from: .controlCharacters) == nil } ?? true)
    }
    static func matches(_ response: BusinessProcurementSupplierDocumentListResponse, organizationId: String,
                        branchId: String, filters f: BusinessProcurementSupplierDocumentFilters) -> Bool {
        guard valid(f, organizationId: organizationId, branchId: branchId),
            page(ids: response.supplierDocuments.map(\.id), hasMore: response.hasMore, next: response.nextCursor,
                 requested: f.cursor, limit: f.limit) else { return false }
        return response.supplierDocuments.allSatisfy { r in
            guard r.branchId == branchId, identifier(r.supplierId), !r.documentNumber.isEmpty,
                ["SUPPLIER_INVOICE", "EXPENSE"].contains(r.documentType), r.version >= 0, date(r.documentDate),
                r.dueDate.map(date) ?? true, instant(r.createdAt) != nil, instant(r.updatedAt) != nil,
                r.currency.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil,
                [r.subtotal, r.discountTotal, r.taxTotal, r.total, r.payableAmount].allSatisfy({ BusinessPayablesReadContract.money($0, currency: r.currency) }),
                (f.supplierId == nil || f.supplierId == r.supplierId),
                f.documentTypes.isEmpty || f.documentTypes.contains(r.documentType),
                f.statuses.isEmpty || f.statuses.contains(r.status),
                (f.documentDateFrom == nil || r.documentDate >= f.documentDateFrom!),
                (f.documentDateTo == nil || r.documentDate <= f.documentDateTo!),
                (f.dueDateFrom == nil || r.dueDate.map { $0 >= f.dueDateFrom! } == true),
                (f.dueDateTo == nil || r.dueDate.map { $0 <= f.dueDateTo! } == true) else { return false }
            return f.query.map { r.documentNumber.lowercased().contains($0.lowercased()) } ?? true
        }
    }
}

protocol BusinessPurchaseOrdersScopedReadRepository: Sendable {
    func listScopedPurchaseOrders(organizationId: String, branchId: String,
        filters: BusinessProcurementPurchaseOrderFilters) async throws -> BusinessProcurementPurchaseOrderListResponse
}
protocol BusinessSupplierPaymentsScopedReadRepository: Sendable {
    func listScopedSupplierPayments(organizationId: String, branchId: String,
        filters: BusinessProcurementSupplierPaymentFilters) async throws -> BusinessProcurementSupplierPaymentListResponse
}

enum BusinessOrderPaymentReadsContract {
    static let paymentMethods: Set<String> = ["CASH", "BANK_TRANSFER", "CARD_MANUAL", "CARD_GATEWAY", "DIGITAL_WALLET", "OTHER"]
    static func base(organizationId: String, branchId: String, requestedBranch: String?, supplier: String?,
                     limit: Int, cursor: String?, query: String?) -> Bool {
        BusinessPurchaseReadsContract.identifier(organizationId) && BusinessPurchaseReadsContract.identifier(branchId) &&
        requestedBranch == branchId && (supplier.map(BusinessPurchaseReadsContract.identifier) ?? true) &&
        (1...250).contains(limit) && (cursor.map(BusinessPurchaseReadsContract.cursor) ?? true) &&
        (query.map { !$0.isEmpty && $0.utf16.count <= 200 && $0.rangeOfCharacter(from: .controlCharacters) == nil } ?? true)
    }
    static func valid(_ f: BusinessProcurementPurchaseOrderFilters, organizationId: String, branchId: String) -> Bool {
        base(organizationId: organizationId, branchId: branchId, requestedBranch: f.branchId, supplier: f.supplierId,
             limit: f.limit, cursor: f.cursor, query: f.query) && BusinessPurchaseReadsContract.range(f.expectedFrom, f.expectedTo)
    }
    static func valid(_ f: BusinessProcurementSupplierPaymentFilters, organizationId: String, branchId: String) -> Bool {
        base(organizationId: organizationId, branchId: branchId, requestedBranch: f.branchId, supplier: f.supplierId,
             limit: f.limit, cursor: f.cursor, query: f.query) && BusinessPurchaseReadsContract.range(f.paymentFrom, f.paymentTo) &&
        (f.method.map { paymentMethods.contains($0) } ?? true)
    }
    static func matches(_ response: BusinessProcurementPurchaseOrderListResponse, organizationId: String,
                        branchId: String, filters f: BusinessProcurementPurchaseOrderFilters) -> Bool {
        guard valid(f, organizationId: organizationId, branchId: branchId),
            BusinessPurchaseReadsContract.page(ids: response.purchaseOrders.map(\.id), hasMore: response.hasMore,
                next: response.nextCursor, requested: f.cursor, limit: f.limit) else { return false }
        return response.purchaseOrders.allSatisfy { r in
            guard r.branchId == branchId, BusinessPurchaseReadsContract.identifier(r.supplierId), !r.orderNumber.isEmpty,
                r.version >= 1, r.supplierSnapshot.supplierId == r.supplierId,
                r.currency.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil,
                r.expectedDate.map(BusinessPurchaseReadsContract.date) ?? true,
                BusinessPurchaseReadsContract.instant(r.createdAt) != nil, BusinessPurchaseReadsContract.instant(r.updatedAt) != nil,
                (f.supplierId == nil || f.supplierId == r.supplierId), f.statuses.isEmpty || f.statuses.contains(r.status),
                (f.expectedFrom == nil || r.expectedDate.map { $0 >= f.expectedFrom! } == true),
                (f.expectedTo == nil || r.expectedDate.map { $0 <= f.expectedTo! } == true),
                [r.subtotal, r.discountTotal, r.taxTotal, r.total].allSatisfy({ $0.map { BusinessPayablesReadContract.money($0, currency: r.currency) } ?? true }),
                Set(r.lines.map(\.id)).count == r.lines.count,
                r.lines.allSatisfy({ line in
                    BusinessPurchaseReadsContract.identifier(line.id) &&
                    [line.unitCost, line.discountAmount, line.grossAmount, line.netAmount, line.taxAmount, line.lineTotal]
                        .allSatisfy({ $0.map { BusinessPayablesReadContract.money($0, currency: r.currency) } ?? true })
                }) else { return false }
            return f.query.map { r.orderNumber.lowercased().contains($0.lowercased()) } ?? true
        }
    }
    static func matches(_ response: BusinessProcurementSupplierPaymentListResponse, organizationId: String,
                        branchId: String, filters f: BusinessProcurementSupplierPaymentFilters) -> Bool {
        guard valid(f, organizationId: organizationId, branchId: branchId),
            BusinessPurchaseReadsContract.page(ids: response.supplierPayments.map(\.id), hasMore: response.hasMore,
                next: response.nextCursor, requested: f.cursor, limit: f.limit) else { return false }
        return response.supplierPayments.allSatisfy { r in
            guard r.branchId == branchId, BusinessPurchaseReadsContract.identifier(r.supplierId), !r.paymentNumber.isEmpty,
                r.version >= 1, BusinessPurchaseReadsContract.date(r.paymentDate),
                r.currency.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil,
                BusinessPayablesReadContract.money(r.amount, currency: r.currency),
                r.method.map({ paymentMethods.contains($0) }) ?? true,
                BusinessPurchaseReadsContract.instant(r.createdAt) != nil, BusinessPurchaseReadsContract.instant(r.updatedAt) != nil,
                (f.supplierId == nil || f.supplierId == r.supplierId), f.statuses.isEmpty || f.statuses.contains(r.status),
                (f.paymentFrom == nil || r.paymentDate >= f.paymentFrom!), (f.paymentTo == nil || r.paymentDate <= f.paymentTo!),
                (f.method == nil || f.method == r.method), Set(r.allocations.map(\.id)).count == r.allocations.count,
                r.allocations.allSatisfy({ a in
                    BusinessPurchaseReadsContract.identifier(a.id) && BusinessPurchaseReadsContract.identifier(a.payableId) &&
                    !a.createdBy.isEmpty && BusinessPurchaseReadsContract.instant(a.createdAt) != nil &&
                    [a.amount, a.payableBalanceBefore, a.payableBalanceAfter].allSatisfy({ BusinessPayablesReadContract.money($0, currency: r.currency) })
                }) else { return false }
            return f.query.map { r.paymentNumber.lowercased().contains($0.lowercased()) } ?? true
        }
    }
}
