import Foundation
import CryptoKit

/// Validate the exact bytes before sharing. No identifiers or free text belong in these seven columns.
nonisolated enum SupplierStatementCSV {
    private static let heading = "fecha,origen,descripcion,cargo,abono,saldo,moneda"
    private static let locale = Locale(identifier: "en_US_POSIX")

    @concurrent
    static func accepts(
        _ response: APIDataResponse, currency: String, from: String?, to: String?, asOf: String?
    ) async -> Bool {
        guard response.statusCode == 200, !Task.isCancelled, !response.data.isEmpty,
              response.data.count <= 32 * 1024 * 1024, currency.utf8.count == 3,
              currency.utf8.allSatisfy({ (65...90).contains($0) }) else { return false }
        var headers = [String: String]()
        for (field, value) in response.headers {
            let name = field.lowercased()
            guard headers.updateValue(value, forKey: name) == nil else { return false }
        }
        guard let type = headers["content-type"]?.lowercased().replacingOccurrences(of: " ", with: ""),
              type == "text/csv;charset=utf-8" || type == "text/csv",
              headers["x-nexo-export-type"] == "supplier_statement",
              headers["x-nexo-export-version"] == "27R.J.v1",
              let count = headers["x-nexo-export-row-count"], let expected = Int(count),
              (0...100_000).contains(expected), String(expected) == count,
              let digest = headers["x-nexo-export-sha256"], digest.utf8.count == 64,
              SHA256.hash(data: response.data).map({ String(format: "%02x", $0) }).joined() == digest,
              response.data.last == 10 else { return false }

        let data = response.data
        var start = data.startIndex
        var rows = -1
        var previous: Decimal? = from == nil ? .zero : nil
        var previousTime = ""
        while start < data.endIndex {
            guard !Task.isCancelled, rows < expected,
                  let end = data[start...].prefix(321).firstIndex(of: 10) else { return false }
            let line = data[start..<end]
            let bytes = line.last == 13 ? line.dropLast() : line
            guard let text = String(data: bytes, encoding: .utf8) else { return false }
            start = data.index(after: end)
            rows += 1
            if rows == 0 {
                guard text == heading else { return false }
                continue
            }
            let fields = text.split(separator: ",", maxSplits: 7, omittingEmptySubsequences: false)
            guard fields.count == 7, fields[6] == currency, let key = chronologicalKey(fields[0]),
                  key >= previousTime, let charge = amount(fields[3]), let credit = amount(fields[4]),
                  let balance = amount(fields[5]), (charge > 0) != (credit > 0) else { return false }
            let day = String(key.prefix(10))
            if let from, day < from { return false }
            if let to, day > to { return false }
            if let asOf, day > asOf { return false }
            switch (fields[1], fields[2]) {
            case ("SUPPLIER_DOCUMENT", "Documento de proveedor"), ("PAYMENT_ALLOCATION_REVERSAL", "Reversión de pago"):
                guard charge > 0 else { return false }
            case ("SOURCE_PAYMENT", "Pago al registrar el documento"), ("PAYMENT_ALLOCATION", "Pago aplicado"):
                guard credit > 0 else { return false }
            default: return false
            }
            var difference = charge > 0 ? charge : -credit
            var result = Decimal.zero
            if var before = previous {
                guard NSDecimalAdd(&result, &before, &difference, .plain) == .noError, result == balance else { return false }
            } else {
                // A period can begin with a balance carried forward from earlier invoices.
                var after = balance
                guard NSDecimalSubtract(&result, &after, &difference, .plain) == .noError, result >= 0 else { return false }
            }
            previous = balance
            previousTime = key
        }
        return rows == expected
    }

    private static func amount(_ field: Substring) -> Decimal? {
        let parts = field.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard let whole = parts.first, !whole.isEmpty, whole == "0" || whole.first != "0",
              parts.count == 1 || (1...6).contains(parts[1].utf8.count),
              field.utf8.count <= 37 + parts.count,
              parts.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        return Decimal(string: String(field), locale: locale)
    }

    /// Match the server's UTC instants exactly, including microseconds in the reversal time.
    private static func chronologicalKey(_ field: Substring) -> String? {
        let raw = Array(field.utf8)
        guard [20, 24, 27, 30].contains(raw.count), raw.last == 90, raw[4] == 45, raw[7] == 45,
              raw[10] == 84, raw[13] == 58, raw[16] == 58,
              raw.count == 20 || raw[19] == 46 else { return nil }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            for digit in raw[range] {
                guard (48...57).contains(digit) else { return nil }
                value = 10 * value + Int(digit - 48)
            }
            return value
        }
        guard let year = number(0..<4), year >= 1, let month = number(5..<7), (1...12).contains(month),
              let day = number(8..<10), day >= 1, let hour = number(11..<13), hour < 24,
              let minute = number(14..<16), minute < 60, let second = number(17..<19), second < 60
        else { return nil }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let lengths = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard day <= lengths[month - 1] else { return nil }
        let fraction = raw.count == 20 ? "" : String(field.dropFirst(20).dropLast())
        guard fraction.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        return String(field.prefix(19)) + "." + fraction + String(repeating: "0", count: 9 - fraction.count)
    }
}
