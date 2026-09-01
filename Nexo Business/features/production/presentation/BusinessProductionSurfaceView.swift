import SwiftUI

struct BusinessProductionSurfaceView: View {
    let orders: [Business30RPGFProductionOrderProjection]
    let cost: Business30RPGFProductionCostProjection?

    var body: some View {
        List {
            ForEach(orders) { order in
                VStack(alignment: .leading) {
                    Text(order.id).font(.headline)
                    Text("BOM/formula \(order.bomOrFormulaId) · \(order.bomOrFormulaVersion)")
                    Text("Revision \(order.revision)").font(.caption)
                }
            }
            if let cost {
                Section("Cost review") {
                    Text("Actual \(cost.actualAmountExact) \(cost.currencyCode)")
                    Text("Variance \(cost.varianceAmountExact) \(cost.currencyCode)")
                }
            }
        }
        .accessibilityIdentifier("30rpg-f-production-surface")
    }
}
