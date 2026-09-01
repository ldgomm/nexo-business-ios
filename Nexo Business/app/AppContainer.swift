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
    let accountingReviewRepository: any BusinessAccountingReviewRepository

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
        accountingReviewRepository: any BusinessAccountingReviewRepository = BusinessAccountingReviewDeferredRepository()
    ) {
        self.tokenStore = tokenStore
        self.selectionStore = selectionStore
        self.networkStatusProvider = networkStatusProvider
        self.operationGate = operationGate
        self.authRepository = authRepository
        self.organizationAccessRepository = organizationAccessRepository
        self.contextRepository = contextRepository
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
        self.accountingReviewRepository = accountingReviewRepository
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
            contextRepository: BusinessContextAPIRepository(apiClient: apiClient),
            catalogRepository: CatalogAPIRepository(apiClient: apiClient),
            productsRepository: ProductsAPIRepository(apiClient: apiClient),
            salesRepository: SalesAPIRepository(apiClient: apiClient),
            cashRepository: CashAPIRepository(apiClient: apiClient),
            paymentsRepository: PaymentsAPIRepository(apiClient: apiClient),
            receivablesRepository: ReceivablesAPIRepository(apiClient: apiClient),
            documentsRepository: BusinessDocumentsAPIRepository(apiClient: apiClient),
            pendingOperationsRepository: PendingOperationsAPIRepository(apiClient: apiClient),
            dailyReportRepository: BusinessDailyReportAPIRepository(apiClient: apiClient),
            exportsRepository: BusinessExportsAPIRepository(apiClient: apiClient),
            salesHistoryRepository: SalesHistoryAPIRepository(apiClient: apiClient),
            customersRepository: CustomersAPIRepository(apiClient: apiClient),
            inventoryRepository: InventoryAPIRepository(apiClient: apiClient),
            teamRepository: BusinessTeamAPIRepository(apiClient: apiClient),
            proformasRepository: BusinessProformasAPIRepository(apiClient: apiClient),
            supportNotificationsRepository: BusinessSupportNotificationsAPIRepository(apiClient: apiClient),
            procurementRepository: BusinessProcurementAPIRepository(apiClient: apiClient),
            financeControlRepository: BusinessFinanceControlAPIRepository(apiClient: apiClient),
            accountingReviewRepository: BusinessAccountingReviewAPIRepository(apiClient: apiClient),
        )
    }
}

struct Business30RPGERepositoryBundle {
    let workforce: any BusinessWorkforceRepository
    let payrollReview: any BusinessPayrollReviewRepository
}

enum Business30RPGERepositoryFactory {
    static func make(
        workforceTransport: @escaping BusinessWorkforceAPIRepository.Transport,
        payrollTransport: @escaping BusinessPayrollReviewAPIRepository.Transport
    ) -> Business30RPGERepositoryBundle {
        .init(
            workforce: BusinessWorkforceAPIRepository(transport: workforceTransport),
            payrollReview: BusinessPayrollReviewAPIRepository(transport: payrollTransport)
        )
    }
}

struct Business30RPGFRepositoryBundle {
    let logistics: any Business30RPGFLogisticsRepository
    let transport: any Business30RPGFTransportRepository
    let commercialImports: any Business30RPGFCommercialImportRepository
    let production: any Business30RPGFProductionRepository
}

extension AppContainer {
    static func nexo30rpgFRepositories(transport: @escaping Business30RPGFHTTPTransport) -> Business30RPGFRepositoryBundle {
        Business30RPGFRepositoryBundle(
            logistics: BusinessLogisticsAPIRepository(transport: transport),
            transport: BusinessTransportAPIRepository(transport: transport),
            commercialImports: BusinessCommercialImportAPIRepository(transport: transport),
            production: BusinessProductionAPIRepository(transport: transport)
        )
    }
}

struct Business30RPGGRepositoryBundle {
    let foundations: any Business30RPGGFoundationOperationsRepository
}

extension AppContainer {
    static func nexo30rpgGRepositories(transport: @escaping Business30RPGFHTTPTransport) -> Business30RPGGRepositoryBundle {
        Business30RPGGRepositoryBundle(foundations: BusinessFoundationOperationsAPIRepository(transport: transport))
    }
}

struct Business30RPGHRepositoryBundle {
    let retailProfile: any BusinessRetailProfileRepository
}

extension AppContainer {
    static func nexo30rpgHRepositories(transport: @escaping Business30RPGFHTTPTransport) -> Business30RPGHRepositoryBundle {
        Business30RPGHRepositoryBundle(retailProfile: BusinessRetailProfileAPIRepository(transport: transport))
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
        (
            BusinessReportsViewModel(repository: repository),
            DailyFinanceViewModel(repository: repository),
            ReportDrillDownViewModel(repository: repository),
            ReportExportViewModel(repository: repository)
        )
    }
}
