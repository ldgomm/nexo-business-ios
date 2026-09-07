//
//  BusinessCommandSecurityRepository.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation

protocol BusinessCommandSecurityRepository {
    func execute<Payload: Encodable, Output: Decodable>(
        path: String,
        payload: Payload,
        context: BusinessCommandSecurityContext,
        identity: BusinessCommandIdentity,
        requirement: BusinessCommandSecurityRequirement,
        responseType: Output.Type
    ) async throws -> BusinessCommandExecutionResult<Output>
}

actor BusinessCommandIdentityRegistry {
    private struct Record: Equatable {
        let identity: BusinessCommandIdentity
        let tenantId: String
        let actorId: String
        let securityRevision: String
    }

    private var records: [String: Record] = [:]

    func resolve(
        proposed: BusinessCommandIdentity,
        context: BusinessCommandSecurityContext
    ) throws -> BusinessCommandIdentity {
        let record = Record(
            identity: proposed,
            tenantId: context.tenantId,
            actorId: context.actorId,
            securityRevision: context.securityRevision
        )
        if let current = records[proposed.logicalIntentId] {
            guard current.tenantId == record.tenantId,
                  current.actorId == record.actorId,
                  current.securityRevision == record.securityRevision
            else { throw BusinessCommandSecurityError.staleActorContext }
            guard current.identity == proposed else {
                throw BusinessCommandSecurityError.intentIdentityChanged
            }
            return current.identity
        }
        records[proposed.logicalIntentId] = record
        return proposed
    }

    func release(logicalIntentId: String) {
        records.removeValue(forKey: logicalIntentId)
    }
}
