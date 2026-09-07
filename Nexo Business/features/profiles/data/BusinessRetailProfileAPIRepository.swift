//
//  BusinessRetailProfileAPIRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

protocol BusinessRetailProfileRepository: Sendable {
    func loadProfile(organizationId: String) async throws -> BusinessCapabilityCompositionResolution
    func cachedProfile(organizationId: String) async -> BusinessCapabilityCompositionResolution?
}

final class BusinessRetailProfileAPIRepository: BusinessRetailProfileRepository, @unchecked Sendable {
    private let contextRepository: any BusinessContextRepository
    private let cache: BusinessCapabilityCompositionCache

    init(
        contextRepository: any BusinessContextRepository,
        cache: BusinessCapabilityCompositionCache
    ) {
        self.contextRepository = contextRepository
        self.cache = cache
    }

    func loadProfile(organizationId: String) async throws -> BusinessCapabilityCompositionResolution {
        let context = try await contextRepository.getContext(organizationId: organizationId)
        let resolution = BusinessCapabilityCompositionResolver.resolve(context)
        await cache.store(resolution)
        return resolution
    }

    func cachedProfile(organizationId: String) async -> BusinessCapabilityCompositionResolution? {
        await cache.entry(for: organizationId)?.resolution
    }
}
extension BusinessRetailProfileAPIRepository: BusinessCommandSecurityParticipant {
    static let commandSecurityBinding = BusinessCommandSecurityBinding(
        feature: "retail_profile_projection",
        requirement: .init(
            permission: "profiles.read", capability: "retail", requiresExpectedRevision: false,
            containsSensitiveFields: true
        ),
        supportsMutation: false
    )
}
