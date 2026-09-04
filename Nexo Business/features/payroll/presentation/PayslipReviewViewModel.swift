import Combine
import Foundation

final class PayslipReviewViewModel: ObservableObject {
    @Published private(set) var payslip: BusinessPayslipProjection?
    @Published private(set) var failureMessage: String?
    private let repository: any BusinessPayrollReviewRepository

    init(repository: any BusinessPayrollReviewRepository) { self.repository = repository }

    func load(id: String) async {
        do { payslip = try await repository.loadPayslip(id: id); failureMessage = nil }
        catch { failureMessage = String(describing: error) }
    }
}
