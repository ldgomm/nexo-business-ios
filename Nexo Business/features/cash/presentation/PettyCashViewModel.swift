//
//  PettyCashViewModel.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation
import SwiftUI

enum BusinessPettyCashViewState: Equatable, Sendable {
    case idle
    case loading
    case ready(BusinessPettyCashWorkspaceProjection)
    case failed(String)
}

@MainActor
final class BusinessPettyCashViewModel {
    private let repository: any BusinessPettyCashAuthorityRepository
    private(set) var state: BusinessPettyCashViewState = .idle
    private(set) var lastSubmittedIdentity: BusinessCommandIdentity?

    init(repository: any BusinessPettyCashAuthorityRepository) {
        self.repository = repository
    }

    func load() async {
        await execute { try await repository.loadWorkspace() }
    }

    func selectFund(id: String) async {
        await execute { try await repository.selectFund(id: id) }
    }

    func submit(command: BusinessPettyCashCommand, identity: BusinessCommandIdentity) async {
        lastSubmittedIdentity = identity
        await execute { try await repository.submit(command: command, identity: identity) }
    }

    private func execute(
        _ operation: () async throws -> BusinessPettyCashWorkspaceProjection
    ) async {
        state = .loading
        do {
            state = .ready(try await operation())
        } catch {
            state = .failed("La caja chica no está disponible temporalmente.")
        }
    }
}

struct BusinessPettyCashSection: View {
    let workspace: BusinessPettyCashWorkspaceProjection

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Caja chica")
                .font(.headline)
            ForEach(workspace.funds) { fund in
                VStack(alignment: .leading, spacing: 4) {
                    Text(fund.displayName)
                    if let amount = fund.availableAmount {
                        Text("\(fund.currencyCode) \(amount)")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(workspace.items) { item in
                LabeledContent(item.kind, value: item.amount)
            }
        }
        .accessibilityIdentifier("business.petty_cash.section")
    }
}
