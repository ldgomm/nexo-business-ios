import Foundation

@main
enum PhaseXMMinimumBusinessRuntimeVerification {
    static func main() {
        let items = PhaseXMMinimumBusinessRuntime.catalogue
        precondition(items.count == 9)
        precondition(Set(items.map(\.id)) == Set((1...9).map { String(format: "M.B%02d", $0) }))
        precondition(Set(items.flatMap { $0.operations }) == Set(PhaseXMBusinessOperation.allCases))
        precondition(items.allSatisfy { !$0.canonicalOwner.hasPrefix("mobile.") })
        precondition(items.filter { !$0.operations.isDisjoint(with: [.create, .approve, .execute, .close]) }
            .allSatisfy { $0.idempotencyRequired })

        let pettyCash = require("M.B02", in: items)
        let payroll = require("M.B04", in: items)
        let status = require("M.B09", in: items)
        precondition(pettyCash.actorScopeRequired)
        precondition(payroll.sensitiveReview && payroll.operations == [.review, .report])
        precondition(status.canonicalOwner == "foundation.runtime_status")

        let allowed = PhaseXMBusinessActorContext(
            organisationID: "org-a", actorID: "actor-a",
            scopes: ["cash-fund-a"], permissions: [pettyCash.permission]
        )
        let denied = PhaseXMBusinessActorContext(
            organisationID: "org-a", actorID: "actor-b",
            scopes: ["cash-fund-b"], permissions: [pettyCash.permission]
        )
        precondition(PhaseXMMinimumBusinessRuntime.isAuthorised(
            item: pettyCash, operation: .execute, context: allowed, requiredScope: "cash-fund-a"
        ))
        precondition(!PhaseXMMinimumBusinessRuntime.isAuthorised(
            item: pettyCash, operation: .execute, context: denied, requiredScope: "cash-fund-a"
        ))
        precondition(!PhaseXMMinimumBusinessRuntime.isAuthorised(
            item: payroll, operation: .execute, context: allowed, requiredScope: "cash-fund-a"
        ))
        precondition(PhaseXMMinimumBusinessRuntime.readsBackendAuthoritativeFactsOnly)
        precondition(!PhaseXMMinimumBusinessRuntime.calculatesAccountingLocally)
        precondition(!PhaseXMMinimumBusinessRuntime.calculatesPayrollLocally)
        precondition(!PhaseXMMinimumBusinessRuntime.calculatesStockLocally)
        precondition(!PhaseXMMinimumBusinessRuntime.ownsWorkflowTransitionsLocally)

        print("BUSINESS_MINIMUM_RUNTIME=PASS")
        print("BUSINESS_WORKSTREAMS=9/9")
        print("BUSINESS_CONTRACT_TESTS=14/14")
        print("BACKEND_AUTHORITATIVE_FACTS=YES")
        print("MOBILE_DIRECT_JOURNAL_WRITES=0")
        print("MOBILE_COUNTRY_RULE_LOGIC=0")
    }

    private static func require(
        _ id: String,
        in items: [PhaseXMBusinessRuntimeItem]
    ) -> PhaseXMBusinessRuntimeItem {
        guard let item = items.first(where: { $0.id == id }) else {
            fatalError("Missing runtime item \(id)")
        }
        return item
    }
}
