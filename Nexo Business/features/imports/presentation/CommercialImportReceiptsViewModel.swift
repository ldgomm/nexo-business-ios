import Foundation

@MainActor
final class Business30RPGFCommercialImportReceiptsViewModel {
    private let repository: any Business30RPGFCommercialImportRepository
    private let context: Business30RPGFCommercialImportAccessContext
    private(set) var imports: [Business30RPGFCommercialImportProjection] = []
    private(set) var lastOutcome: Business30RPGFImportReceiptOutcome?
    private(set) var failure: Business30RPGFOperationError?

    init(repository: any Business30RPGFCommercialImportRepository, context: Business30RPGFCommercialImportAccessContext) {
        self.repository = repository
        self.context = context
    }

    func refresh() async {
        do {
            imports = try await repository.loadImports(tenantId: context.tenantId, actorId: context.actorId)
                .filter { $0.tenantId == context.tenantId && $0.state.isKnown && Business30RPGFCommercialImportAccessPolicy.canRead($0.id, context: context) }
            failure = nil
        } catch {
            imports = []
            failure = .transport(String(describing: error))
        }
    }

    func receive(_ intent: Business30RPGFImportReceiptIntent) async {
        guard Business30RPGFCommercialImportAccessPolicy.canReceive(intent.importId, context: context) else {
            failure = .denied
            return
        }
        do { lastOutcome = try await repository.submitReceipt(intent); failure = nil }
        catch { failure = .transport(String(describing: error)) }
    }
}
