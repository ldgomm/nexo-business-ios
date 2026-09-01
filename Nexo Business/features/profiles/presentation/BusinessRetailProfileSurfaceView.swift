import SwiftUI

struct BusinessRetailProfileSurfaceView: View {
    let composition: BusinessRetailComposition

    var body: some View {
        Group {
            if !composition.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    if let preset = composition.preset {
                        Text(preset.displayName)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                    }
                    if !composition.sharedCapabilities.isEmpty {
                        ForEach(composition.sharedCapabilities) { capability in
                            Label(capability.title, systemImage: capability.systemImage)
                                .accessibilityLabel(capability.accessibilityLabel)
                        }
                    }
                    ForEach(composition.verticalContributions) { contribution in
                        HStack(spacing: 8) {
                            Label(contribution.title, systemImage: contribution.systemImage)
                            Spacer()
                            if let queueCount = contribution.queueCount, queueCount > 0 {
                                Text("\(queueCount)")
                                    .font(.caption.monospacedDigit())
                                    .accessibilityLabel("\(queueCount) pending items")
                            }
                            if let metricCount = contribution.metricCount, metricCount > 0 {
                                Text("\(metricCount)")
                                    .font(.caption.monospacedDigit())
                                    .accessibilityLabel("\(metricCount) active items")
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(contribution.accessibilityLabel)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel(composition.accessibilitySummary)
                .accessibilityIdentifier("30rpg-h-retail-composition")
            }
        }
    }
}
