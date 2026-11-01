//
//  AppContainer.swift
//  Nexo Business
//
//  Created by José Ruiz on 11/6/26.
//
import Foundation

class AppContainer: @unchecked Sendable {
    let tokenStore: AuthTokenStoring
    let selectionStore: BusinessSelectionStoring
    let networkStatusProvider: NetworkStatusProviding
    let operationGate: AsyncOperationGate
    let authRepository: AuthRepository
    let organizationAccessRepository: BusinessOrganizationAccessRepository
    let contextRepository: BusinessContextRepository
    let capabilityCompositionCache: BusinessCapabilityCompositionCache
    let catalogRepository: CatalogRepository
    let productsRepository: ProductsRepository
    let salesRepository: SalesRepository
    let cashRepository: CashRepository
    let paymentsRepository: PaymentsRepository
    let receivablesRepository: ReceivablesRepository
    let documentsRepository: BusinessDocumentsRepository
    let pendingOperationsRepository: PendingOperationsRepository
    let dailyReportRepository: BusinessDailyReportRepository
    let exportsRepository: BusinessExportsRepository
    let salesHistoryRepository: SalesHistoryRepository
    let customersRepository: CustomersRepository
    let inventoryRepository: InventoryRepository
    let teamRepository: BusinessTeamRepository
    let proformasRepository: BusinessProformasRepository
    let supportNotificationsRepository: BusinessSupportNotificationsRepository
    let procurementRepository: BusinessProcurementRepository
    let financeControlRepository: any BusinessFinanceControlRepository
    let operationsRepository: any BusinessOperationsRepository
    let foundationOperationsRepository: any FoundationOperationsRepository

    init(
        tokenStore: AuthTokenStoring,
        selectionStore: BusinessSelectionStoring,
        networkStatusProvider: NetworkStatusProviding = SystemNetworkStatusProvider(),
        operationGate: AsyncOperationGate = AsyncOperationGate(),
        authRepository: AuthRepository,
        organizationAccessRepository: BusinessOrganizationAccessRepository,
        contextRepository: BusinessContextRepository,
        catalogRepository: CatalogRepository,
        productsRepository: ProductsRepository,
        salesRepository: SalesRepository,
        cashRepository: CashRepository,
        paymentsRepository: PaymentsRepository,
        receivablesRepository: ReceivablesRepository,
        documentsRepository: BusinessDocumentsRepository,
        pendingOperationsRepository: PendingOperationsRepository,
        dailyReportRepository: BusinessDailyReportRepository,
        exportsRepository: BusinessExportsRepository,
        salesHistoryRepository: SalesHistoryRepository,
        customersRepository: CustomersRepository,
        inventoryRepository: InventoryRepository,
        teamRepository: BusinessTeamRepository,
        proformasRepository: BusinessProformasRepository,
        supportNotificationsRepository: BusinessSupportNotificationsRepository,
        procurementRepository: BusinessProcurementRepository,
        financeControlRepository: any BusinessFinanceControlRepository = BusinessFinanceControlDeferredRepository(),
        operationsRepository: any BusinessOperationsRepository = BusinessOperationsUnavailableRepository(),
        foundationOperationsRepository: any FoundationOperationsRepository = FoundationOperationsUnavailableRepository(),
        capabilityCompositionCache: BusinessCapabilityCompositionCache = BusinessCapabilityCompositionCache()
    ) {
        self.tokenStore = tokenStore
        self.selectionStore = selectionStore
        self.networkStatusProvider = networkStatusProvider
        self.operationGate = operationGate
        self.authRepository = authRepository
        self.organizationAccessRepository = organizationAccessRepository
        self.contextRepository = contextRepository
        self.capabilityCompositionCache = capabilityCompositionCache
        self.catalogRepository = catalogRepository
        self.productsRepository = productsRepository
        self.salesRepository = salesRepository
        self.cashRepository = cashRepository
        self.paymentsRepository = paymentsRepository
        self.receivablesRepository = receivablesRepository
        self.documentsRepository = documentsRepository
        self.pendingOperationsRepository = pendingOperationsRepository
        self.dailyReportRepository = dailyReportRepository
        self.exportsRepository = exportsRepository
        self.salesHistoryRepository = salesHistoryRepository
        self.customersRepository = customersRepository
        self.inventoryRepository = inventoryRepository
        self.teamRepository = teamRepository
        self.proformasRepository = proformasRepository
        self.supportNotificationsRepository = supportNotificationsRepository
        self.procurementRepository = procurementRepository
        self.financeControlRepository = financeControlRepository
        self.operationsRepository = operationsRepository
        self.foundationOperationsRepository = foundationOperationsRepository
    }

    static func live(config: RuntimeConfig) -> AppContainer {
        let tokenStore = KeychainAuthTokenStore()
        let selectionStore = UserDefaultsBusinessSelectionStore(
            preferredOrganizationId: config.organizationId
        )
        let deviceMetadataProvider = StaticDeviceMetadataProvider.stagingDefault(
            deviceId: config.deviceId
        )

        let rawApiClient = URLSessionAPIClient(
            environment: config.environment,
            tokenStore: tokenStore,
            deviceMetadataProvider: deviceMetadataProvider
        )

        let apiClient: APIClient = RetryingAPIClient(
            wrapping: rawApiClient,
            policy: .businessDefault,
            logger: AppLogger.shared
        )

        let capabilityCompositionCache = BusinessCapabilityCompositionCache()
        let contextRepository = BusinessCapabilityAwareContextRepository(
            wrapping: BusinessContextAPIRepository(apiClient: apiClient),
            cache: capabilityCompositionCache
        )

        let saleCommandOutcomes = SaleCommandOutcomeStore.live(namespace: config.environment.baseURL.absoluteString)
        return AppContainer(
            tokenStore: tokenStore,
            selectionStore: selectionStore,
            networkStatusProvider: SystemNetworkStatusProvider(),
            operationGate: AsyncOperationGate(),
            authRepository: APIAuthRepository(
                apiClient: apiClient,
                tokenStore: tokenStore
            ),
            organizationAccessRepository: BusinessOrganizationAccessAPIRepository(apiClient: apiClient),
            contextRepository: contextRepository,
            catalogRepository: CatalogAPIRepository(apiClient: apiClient),
            productsRepository: ProductsAPIRepository(apiClient: apiClient),
            salesRepository: SalesAPIRepository(apiClient: apiClient,
                commandOutcomeStore: saleCommandOutcomes),
            cashRepository: CashAPIRepository(apiClient: apiClient, commandOutcomeStore: saleCommandOutcomes),
            paymentsRepository: PaymentsAPIRepository(apiClient: apiClient),
            receivablesRepository: ReceivablesAPIRepository(apiClient: apiClient, commandOutcomeStore: saleCommandOutcomes),
            documentsRepository: BusinessDocumentsAPIRepository(apiClient: apiClient, commandOutcomeStore: saleCommandOutcomes),
            pendingOperationsRepository: PendingOperationsAPIRepository(apiClient: apiClient),
            dailyReportRepository: BusinessDailyReportAPIRepository(apiClient: apiClient),
            exportsRepository: BusinessExportsAPIRepository(apiClient: apiClient),
            salesHistoryRepository: SalesHistoryAPIRepository(apiClient: apiClient),
            customersRepository: CustomersAPIRepository(apiClient: apiClient),
            inventoryRepository: InventoryAPIRepository(apiClient: apiClient),
            teamRepository: BusinessTeamAPIRepository(apiClient: apiClient),
            proformasRepository: BusinessProformasAPIRepository(apiClient: apiClient, commandOutcomeStore: saleCommandOutcomes),
            supportNotificationsRepository: BusinessSupportNotificationsAPIRepository(apiClient: apiClient),
            procurementRepository: BusinessProcurementAPIRepository(apiClient: apiClient),
            financeControlRepository: BusinessFinanceControlAPIRepository(apiClient: apiClient),
            operationsRepository: BusinessOperationsAPIRepository(apiClient: apiClient),
            foundationOperationsRepository: BusinessFoundationOperationsAPIRepository(apiClient: apiClient),
            capabilityCompositionCache: capabilityCompositionCache
        )
    }
}

struct BusinessWorkforceRepositoryBundle {
    let workforce: any BusinessWorkforceRepository
    let payrollReview: any BusinessPayrollReviewRepository
}

enum BusinessWorkforceRepositoryFactory {
    static func make(
        workforceTransport: @escaping BusinessWorkforceAPIRepository.Transport,
        payrollTransport: @escaping BusinessPayrollReviewAPIRepository.Transport
    ) -> BusinessWorkforceRepositoryBundle {
        .init(
            workforce: BusinessWorkforceAPIRepository(transport: workforceTransport),
            payrollReview: BusinessPayrollReviewAPIRepository(transport: payrollTransport)
        )
    }
}

struct FoundationOperationsRepositoryBundle {
    let foundations: any FoundationOperationsRepository
}

extension AppContainer {
    static func foundationOperationsRepositories(apiClient: APIClient) -> FoundationOperationsRepositoryBundle {
        FoundationOperationsRepositoryBundle(foundations: BusinessFoundationOperationsAPIRepository(apiClient: apiClient))
    }
}

struct BusinessCommandSecurityBundle {
    let policy: BusinessCommandSecurityPolicy
    let repository: BusinessCommandSecurityAPIRepository

    @MainActor
    func makeCoordinator() -> BusinessOperationSecurityCoordinator {
        BusinessOperationSecurityCoordinator(repository: repository)
    }
}

extension AppContainer {
    static func commandSecurityBundle(
        transport: @escaping BusinessCommandSecurityTransport
    ) -> BusinessCommandSecurityBundle {
        let policy = BusinessCommandSecurityPolicy()
        return BusinessCommandSecurityBundle(
            policy: policy,
            repository: BusinessCommandSecurityAPIRepository(transport: transport, policy: policy)
        )
    }
}

struct BusinessReportsComposition {
    let repository: any BusinessReportsRepository
    let accessPolicy: BusinessReportAccessPolicy

    init(
        repository: any BusinessReportsRepository,
        accessPolicy: BusinessReportAccessPolicy = BusinessReportAccessPolicy()
    ) {
        self.repository = repository
        self.accessPolicy = accessPolicy
    }

    @MainActor
    func makeViewModels() -> (
        reports: BusinessReportsViewModel,
        dailyFinance: DailyFinanceViewModel,
        drillDown: ReportDrillDownViewModel,
        export: ReportExportViewModel
    ) {
        let boundary = BusinessReportReadBoundary()
        return (
            BusinessReportsViewModel(repository: repository, accessBoundary: boundary),
            DailyFinanceViewModel(repository: repository, accessBoundary: boundary),
            ReportDrillDownViewModel(repository: repository, accessBoundary: boundary),
            ReportExportViewModel(repository: repository, accessBoundary: boundary)
        )
    }
}
