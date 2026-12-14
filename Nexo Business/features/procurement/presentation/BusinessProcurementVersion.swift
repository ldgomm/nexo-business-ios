import Foundation

extension APIError {
    var requiresProcurementRefresh: Bool {
        switch code?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "procurement_version_conflict", "procurement_invalid_version", "procurement_version_precondition_required":
            return true
        default:
            return false
        }
    }
}
