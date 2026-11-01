import Foundation
import Observation

/// Keeps the payment route independent of transient copies of its SwiftUI presenter.
@MainActor
@Observable
final class SaleCartPaymentContext {
    private weak var cart: SaleCartViewModel?
    let ticket: SaleCartViewModel.SaleChildUpdateTicket
    let saleId: String
    let branchId: String
    private(set) var isPresented = true

    fileprivate init(cart: SaleCartViewModel, sale: BusinessSale,
        ticket: SaleCartViewModel.SaleChildUpdateTicket) {
        self.cart = cart
        self.ticket = ticket
        self.saleId = sale.id
        self.branchId = sale.branchId
    }

    var isCurrent: Bool {
        guard isPresented, let cart else { return false }
        return cart.saleChildUpdateIsCurrent(ticket)
            && cart.createdSale?.id == saleId && cart.createdSale?.branchId == branchId
            && !cart.registeredSaleHasUnsavedChanges
    }

    func finish() {
        guard isPresented else { return }
        isPresented = false
        cart?.endSaleChildUpdate(ticket)
    }
}

@MainActor
struct SaleCartPaymentRoute: Hashable, Identifiable {
    nonisolated let id: UUID
    let context: SaleCartPaymentContext
    let viewModel: PaymentRegisterViewModel

    init?(cart: SaleCartViewModel, sale: BusinessSale,
        makeViewModel: (SaleCartPaymentContext) -> PaymentRegisterViewModel) {
        guard cart.canCollectCreatedSale, cart.createdSale == sale,
              sale.branchId == cart.branchId,
              sale.organizationId == cart.organizationId,
              sale.activityId == cart.activityId,
              let ticket = cart.beginSaleChildUpdate(for: sale, source: .payment) else { return nil }
        let context = SaleCartPaymentContext(cart: cart, sale: sale, ticket: ticket)
        self.id = UUID()
        self.context = context
        self.viewModel = makeViewModel(context)
    }

    var isCurrent: Bool { context.isCurrent && viewModel.contextIsCurrent }

    func finish() { context.finish() }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    nonisolated func hash(into hasher: inout Hasher) { hasher.combine(id) }
}
