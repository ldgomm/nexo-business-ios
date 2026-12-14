import Foundation

extension BusinessProcurementSupplierStatementResponse {
    /// Validate the server's stream without substituting a client-calculated amount.
    func validStatementPage(
        after previous: [BusinessProcurementSupplierStatementLineResponse],
        opening: BusinessProcurementMoneyResponse?,
        closing: BusinessProcurementMoneyResponse?,
        filters: BusinessProcurementSupplierStatementFilters
    ) -> Bool {
        guard lines.count <= filters.limit, hasMore == (nextCursor != nil),
              !hasMore || (!lines.isEmpty && nextCursor != filters.cursor &&
                nextCursor?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false),
              Set(lines.map(\.id)).count == lines.count else { return false }

        func amount(_ money: BusinessProcurementMoneyResponse) -> Decimal? {
            guard money.currency == currency, money.amount.filter(\.isNumber).count <= 38,
                  money.amount.range(of: #"^(0|[1-9][0-9]{0,37})(\.[0-9]{1,6})?\z"#, options: .regularExpression) != nil
            else { return nil }
            return Decimal(string: money.amount, locale: Locale(identifier: "en_US_POSIX"))
        }
        guard var running = amount(openingBalance), let final = amount(closingBalance) else { return false }
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let iso = ISO8601DateFormatter()
        func timestamp(_ raw: String) -> Date? { fractional.date(from: raw) ?? iso.date(from: raw) }

        // Older responses may repeat the complete preceding page. Only accept an identical prefix.
        var last = previous.last
        if !previous.isEmpty {
            guard !lines.isEmpty else { return false }
            if lines.starts(with: previous) {
                guard lines.count > previous.count, opening == openingBalance else { return false }
                last = nil
            } else {
                let known = Set(previous.map(\.id))
                guard closing == openingBalance, lines.allSatisfy({ !known.contains($0.id) }) else { return false }
            }
        }
        for line in lines {
            guard !line.id.isEmpty, line.currency == currency, !line.sourceId.isEmpty,
                  !line.auditResourceId.isEmpty, let current = timestamp(line.occurredAt),
                  let charge = amount(line.charge), let credit = amount(line.credit),
                  let accepted = amount(line.runningBalance), (charge > 0) != (credit > 0) else { return false }
            if let last {
                guard let before = timestamp(last.occurredAt), before <= current,
                      last.occurredAt != line.occurredAt || last.id < line.id else { return false }
            }
            switch line.sourceType {
            case "SUPPLIER_DOCUMENT", "PAYMENT_ALLOCATION_REVERSAL":
                guard charge > 0 else { return false }
            case "SOURCE_PAYMENT", "PAYMENT_ALLOCATION", "SUPPLIER_PAYMENT":
                guard credit > 0 else { return false }
            default: return false
            }
            var difference = charge > 0 ? charge : -credit
            var result = Decimal.zero
            guard NSDecimalAdd(&result, &running, &difference, .plain) == .noError, result == accepted else { return false }
            running = accepted
            last = line
        }
        return running == final
    }
}
