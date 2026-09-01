import SwiftUI

struct BusinessCommercialImportsSurfaceView: View {
    let imports: [Business30RPGFCommercialImportProjection]
    let allocations: [Business30RPGFLandedCostAllocationProjection]

    var body: some View {
        List {
            Section("Commercial imports") {
                ForEach(imports) { item in
                    VStack(alignment: .leading) {
                        Text(item.id)
                        Text(item.shipmentId).foregroundStyle(.secondary)
                    }
                }
            }
            if !allocations.isEmpty {
                Section("Landed cost review") {
                    ForEach(allocations) { item in
                        Text("\(item.functionalAmountExact) \(item.functionalCurrencyCode)")
                    }
                }
            }
        }
        .accessibilityIdentifier("30rpg-f-commercial-imports-surface")
    }
}
