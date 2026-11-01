import Foundation

/// Invalidates reads and editor callbacks as soon as access is denied.
struct BusinessReadAccessState {
    private(set) var generation: UInt64 = 0
    private(set) var isDenied = false

    static let restrictedMessage = "Acceso restringido. Actualiza para volver a comprobar tus permisos."

    static func isDenial(_ error: Error) -> Bool {
        guard let error = error as? APIError else { return false }
        if case .missingAccessToken = error { return true }
        return error.statusCode == 401 || error.statusCode == 403
    }

    mutating func deny() {
        generation &+= 1
        isDenied = true
    }

    func isCurrent(_ value: UInt64) -> Bool { value == generation }

    @discardableResult
    mutating func acceptRead(_ value: UInt64) -> Bool {
        guard isCurrent(value) else { return false }
        isDenied = false
        return true
    }

    func acceptsUpdate(_ value: UInt64?) -> Bool {
        !isDenied && (value == nil || value == generation)
    }
}
