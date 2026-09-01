import Foundation

@MainActor
final class Business30RPGFLandedCostReviewViewModel {
    private let repository: any Business30RPGFCommercialImportRepository
    private let context: Business30RPGFCommercialImportAccessContext
    private(set) var allocations: [Business30RPGFLandedCostAllocationProjection] = []
    private(set) var failure: Business30RPGFOperationError?

    init(repository: any Business30RPGFCommercialImportRepository, context: Business30RPGFCommercialImportAccessContext) {
        self.repository = repository
        self.context = context
    }

    func load(importId: String) async {
        guard Business30RPGFCommercialImportAccessPolicy.canReviewLandedCost(importId, context: context) else {
            allocations = []
            failure = .denied
            return
        }
        do {
            allocations = try await repository.loadLandedCost(importId: importId).filter { $0.importId == importId }
            failure = nil
        } catch {
            allocations = []
            failure = .transport(String(describing: error))
        }
    }
}
