import SwiftUI

struct BusinessFoundationOperationsSurfaceView: View {
    let title: String
    let items: [Business30RPGGQueueItem]
    let error: Business30RPGGOperationError?
    let recoveringItemIds: Set<String>
    let onRecover: (Business30RPGGQueueItem, String) -> Void

    var body: some View {
        List {
            if let error {
                Section("Error") {
                    Text(errorDescription(error))
                        .foregroundColor(.red)
                        .accessibilityLabel("Operational error: \(errorDescription(error))")
                }
            }
            ForEach(items) { item in
                Section(item.title) {
                    Text(item.humanReference?.value ?? item.id)
                    Text(String(describing: item.state))
                    if let quantity = item.quantity {
                        Text("\(quantity.sourceExact) \(quantity.unitCode)")
                    }
                    if let action = item.recoveryActions.first, item.state.isRecoverable {
                        Button(recoveringItemIds.contains(item.id) ? "Recovering…" : "Recover") {
                            onRecover(item, action)
                        }
                        .disabled(recoveringItemIds.contains(item.id))
                        .accessibilityIdentifier("30rpg-g-recover-\(item.id)")
                    }
                }
            }
        }
        .navigationTitle(title)
        .accessibilityIdentifier("30rpg-g-foundation-operations")
    }

    private func errorDescription(_ error: Business30RPGGOperationError) -> String {
        switch error {
        case .denied: return "Access denied"
        case .tenantMismatch: return "Tenant mismatch"
        case .actorMismatch: return "Actor mismatch"
        case .staleRevision: return "This item changed. Refresh and try again."
        case .unknownState: return "Unsupported server state"
        case .unsupportedCriticalField: return "Unsupported required field"
        case .invalidResponse: return "Invalid server response"
        case .transport: return "Unable to load operations"
        }
    }
}
