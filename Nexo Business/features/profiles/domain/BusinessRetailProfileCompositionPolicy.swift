import Foundation

struct BusinessRetailProfileCompositionPolicy: Sendable {
    let expectedTenantId: String
    let expectedActorId: String

    init(expectedTenantId: String, expectedActorId: String) {
        self.expectedTenantId = expectedTenantId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.expectedActorId = expectedActorId.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func compose(_ projection: BusinessRetailProfileProjection) -> BusinessRetailComposition {
        guard projection.knownState,
              !expectedTenantId.isEmpty,
              !expectedActorId.isEmpty,
              projection.tenantId.trimmingCharacters(in: .whitespacesAndNewlines) == expectedTenantId,
              projection.actorId.trimmingCharacters(in: .whitespacesAndNewlines) == expectedActorId,
              projection.profile.tenantId.trimmingCharacters(in: .whitespacesAndNewlines) == expectedTenantId,
              projection.capabilityBundle.tenantId.trimmingCharacters(in: .whitespacesAndNewlines) == expectedTenantId,
              canonicalProfileCode(projection.profile.code) == "retail",
              canonicalProfileCode(projection.capabilityBundle.profileCode) == "retail",
              Self.normalised(projection.profile.status) == "active",
              ["active", "ready"].contains(Self.normalised(projection.capabilityBundle.status)),
              projection.profile.revision > 0,
              projection.capabilityBundle.revision > 0,
              let preset = BusinessRetailProfilePreset(rawValue: Self.normalised(projection.profile.presetCode))
        else { return .empty }

        let bundleCapabilities = Set(projection.capabilityBundle.capabilityCodes.map(Self.normalised).filter { !$0.isEmpty })
        let activeCapabilities = Set(projection.activeCapabilityCodes.map(Self.normalised).filter { !$0.isEmpty })
        guard !bundleCapabilities.isEmpty, bundleCapabilities.isSubset(of: activeCapabilities) else { return .empty }
        let effectivePermissions = Set(projection.effectivePermissions.map(Self.normalised).filter { !$0.isEmpty })

        var sharedByFamily: [String: BusinessRetailSharedCapability] = [:]
        for code in bundleCapabilities.sorted() {
            guard let descriptor = Self.sharedDescriptor(for: code) else { continue }
            let candidate = BusinessRetailSharedCapability(
                family: descriptor.family,
                capabilityCode: code,
                title: descriptor.title,
                systemImage: descriptor.systemImage,
                accessibilityLabel: "\(descriptor.title), authorised shared capability"
            )
            if let current = sharedByFamily[descriptor.family], current.capabilityCode <= code { continue }
            sharedByFamily[descriptor.family] = candidate
        }

        var verticalByCode: [String: BusinessRetailVerticalContribution] = [:]
        for manifest in projection.verticalManifests {
            guard manifest.tenantId.trimmingCharacters(in: .whitespacesAndNewlines) == expectedTenantId,
                  manifest.revision > 0,
                  let specification = Self.verticalSpecification(for: manifest.code)
            else { return .empty }
            if verticalByCode[specification.code] != nil { return .empty }

            switch Self.normalised(manifest.status) {
            case "inactive": continue
            case "active": break
            default: return .empty
            }
            guard manifest.implemented, manifest.releaseGatesSatisfied else { continue }

            let manifestCapabilities = Set(manifest.capabilityCodes.map(Self.normalised).filter { !$0.isEmpty })
            guard !manifestCapabilities.isEmpty, manifestCapabilities.isSubset(of: bundleCapabilities) else { continue }
            let requiredPermission = "vertical.\(specification.code).view"
            var requiredPermissions = Set(manifest.requiredPermissions.map(Self.normalised).filter { !$0.isEmpty })
            requiredPermissions.insert(requiredPermission)
            guard requiredPermissions.allSatisfy({ effectivePermissions.contains("*") || effectivePermissions.contains($0) }) else { continue }

            let surfaces = Array(Set(manifest.surfaces.map(Self.normalised).filter { !$0.isEmpty })).sorted()
            guard !surfaces.isEmpty else { continue }
            let queueTotal = manifest.queueCounts.values.filter { $0 > 0 }.reduce(0, +)
            let metricTotal = manifest.metricCounts.values.filter { $0 > 0 }.reduce(0, +)
            let capability = manifestCapabilities.sorted()[0]
            verticalByCode[specification.code] = BusinessRetailVerticalContribution(
                code: specification.code,
                title: specification.title,
                systemImage: specification.systemImage,
                requiredCapability: capability,
                requiredPermission: requiredPermission,
                surfaces: surfaces,
                queueCount: queueTotal > 0 ? queueTotal : nil,
                metricCount: metricTotal > 0 ? metricTotal : nil,
                accessibilityLabel: "\(specification.title), authorised business module"
            )
        }

        let shared = sharedByFamily.values.sorted { $0.family < $1.family }
        let verticals = verticalByCode.values.sorted { $0.code < $1.code }
        guard !shared.isEmpty || !verticals.isEmpty else { return .empty }
        let summary = "\(preset.displayName): \(shared.count) shared capabilities, \(verticals.count) authorised business modules"
        return BusinessRetailComposition(
            preset: preset,
            sharedCapabilities: shared,
            verticalContributions: verticals,
            accessibilitySummary: summary
        )
    }

    private static func normalised(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func canonicalProfileCode(_ value: String) -> String {
        switch Self.normalised(value) {
        case "retail", "retail_store": return "retail"
        default: return ""
        }
    }

    private static func sharedDescriptor(for code: String) -> (family: String, title: String, systemImage: String)? {
        switch code {
        case "retail.basic", "commerce.sales", "commerce.orders", "sales.read":
            return ("commerce", "Commerce", "cart.fill")
        case "pos.sales", "pos.read":
            return ("pos", "Point of Sale", "creditcard.fill")
        case "retail.catalog", "catalog.read", "catalogue.read":
            return ("catalogue", "Catalogue", "square.grid.2x2.fill")
        case "retail.inventory_basic", "inventory.read", "inventory.basic":
            return ("inventory", "Inventory", "shippingbox.fill")
        case "procurement.read", "purchasing.read":
            return ("procurement", "Procurement", "cart.badge.plus")
        case "cash.read", "cash.operations":
            return ("cash", "Cash", "banknote.fill")
        case "finance.read", "accounting.read", "ap.read", "ar.read":
            return ("finance", "Finance", "chart.line.uptrend.xyaxis")
        default:
            if code.hasPrefix("country."), code.count > "country.".count {
                return ("country:\(code)", "Country Rules", "globe")
            }
            if code.hasPrefix("document."), code.count > "document.".count {
                return ("document:\(code)", "Documents", "doc.text.fill")
            }
            return nil
        }
    }

    private static func verticalSpecification(for rawCode: String) -> (code: String, title: String, systemImage: String)? {
        switch normalised(rawCode) {
        case "vts", "technical_service", "technical-service":
            return ("vts", "Technical Service", "wrench.and.screwdriver.fill")
        case "vres", "restaurant":
            return ("vres", "Restaurant", "fork.knife")
        case "vhlt", "health":
            return ("vhlt", "Health", "cross.case.fill")
        case "vfit", "fitness":
            return ("vfit", "Fitness", "figure.strengthtraining.traditional")
        default:
            return nil
        }
    }
}
