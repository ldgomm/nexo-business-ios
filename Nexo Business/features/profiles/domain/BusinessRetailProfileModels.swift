import Foundation

enum BusinessRetailProfilePreset: String, Codable, CaseIterable, Sendable {
    case general
    case tech
    case clothes
    case books
    case homeAppliances = "home_appliances"
    case liquor

    var displayName: String {
        switch self {
        case .general: return "Retail"
        case .tech: return "Tech"
        case .clothes: return "Clothes"
        case .books: return "Books"
        case .homeAppliances: return "Home Appliances"
        case .liquor: return "Liquor"
        }
    }
}

struct BusinessProfileDefinition: Codable, Equatable, Sendable {
    let tenantId: String
    let code: String
    let status: String
    let presetCode: String
    let revision: Int
}

struct CapabilityBundle: Codable, Equatable, Sendable {
    let tenantId: String
    let profileCode: String
    let status: String
    let capabilityCodes: Set<String>
    let revision: Int
}

struct BusinessVerticalManifestProjection: Codable, Equatable, Sendable {
    let tenantId: String
    let code: String
    let status: String
    let implemented: Bool
    let releaseGatesSatisfied: Bool
    let capabilityCodes: Set<String>
    let requiredPermissions: Set<String>
    let surfaces: Set<String>
    let queueCounts: [String: Int]
    let metricCounts: [String: Int]
    let revision: Int
}

struct BusinessRetailProfileProjection: Codable, Equatable, Sendable {
    let tenantId: String
    let actorId: String
    let knownState: Bool
    let profile: BusinessProfileDefinition
    let capabilityBundle: CapabilityBundle
    let activeCapabilityCodes: Set<String>
    let effectivePermissions: Set<String>
    let verticalManifests: [BusinessVerticalManifestProjection]
}

struct BusinessRetailSharedCapability: Equatable, Identifiable, Sendable {
    let family: String
    let capabilityCode: String
    let title: String
    let systemImage: String
    let accessibilityLabel: String

    var id: String { family }
}

struct BusinessRetailVerticalContribution: Equatable, Identifiable, Sendable {
    let code: String
    let title: String
    let systemImage: String
    let requiredCapability: String
    let requiredPermission: String
    let surfaces: [String]
    let queueCount: Int?
    let metricCount: Int?
    let accessibilityLabel: String

    var id: String { code }
}

struct BusinessRetailComposition: Equatable, Sendable {
    let preset: BusinessRetailProfilePreset?
    let sharedCapabilities: [BusinessRetailSharedCapability]
    let verticalContributions: [BusinessRetailVerticalContribution]
    let accessibilitySummary: String

    var isEmpty: Bool {
        sharedCapabilities.isEmpty && verticalContributions.isEmpty
    }

    static let empty = BusinessRetailComposition(
        preset: nil,
        sharedCapabilities: [],
        verticalContributions: [],
        accessibilitySummary: ""
    )
}
