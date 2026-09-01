import SwiftUI

struct BusinessLogisticsSurfaceView: View {
    let title: String
    let work: [Business30RPGFWarehouseWorkProjection]

    var body: some View {
        List(work) { item in
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(item.id)
                Text(item.warehouseId).foregroundStyle(.secondary)
                Text("Revision \(item.revision)").font(.caption)
            }
        }
        .accessibilityIdentifier("30rpg-f-logistics-surface")
    }
}
