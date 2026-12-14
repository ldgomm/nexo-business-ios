//
//  BusinessSupplierStatementViewModelTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 15/7/26.
//

import Foundation
import CryptoKit
import XCTest
@testable import Nexo_Business

@MainActor
class BusinessSupplierStatementViewModelTests: XCTestCase {
    func testLoadRequiresActivePurchasesModuleBeforeNetworkCall() async {
        let client = QueuedSupplierStatementsAPIClient(responses: [Self.emptyStatementJSON])
        let viewModel = makeViewModel(
            activeModules: [],
            permissions: [BusinessProcurementPermission.supplierStatementsView],
            client: client
        )

        await viewModel.loadIfNeeded()

        XCTAssertEqual(
            viewModel.errorMessage,
            "El módulo Compras no está activo para esta organización."
        )
        XCTAssertTrue(client.capturedRequests.isEmpty)
        XCTAssertFalse(viewModel.hasLoaded)
    }

    func testLoadRequiresStatementPermissionBeforeNetworkCall() async {
        let client = QueuedSupplierStatementsAPIClient(responses: [Self.emptyStatementJSON])
        let viewModel = makeViewModel(permissions: [], client: client)

        await viewModel.loadIfNeeded()

        XCTAssertEqual(
            viewModel.errorMessage,
            "No tienes permiso para consultar estados de cuenta de proveedores."
        )
        XCTAssertTrue(client.capturedRequests.isEmpty)
        XCTAssertFalse(viewModel.hasLoaded)
    }

    func testExportRequiresViewAndExactExportPermissionBeforeNetworkCall() async {
        let client = QueuedSupplierStatementsAPIClient(
            responses: [],
            dataResponses: [Self.statementCSVResponse]
        )
        let withoutExport = makeViewModel(
            permissions: [BusinessProcurementPermission.supplierStatementsView],
            client: client
        )

        await withoutExport.exportCSV()

        XCTAssertFalse(withoutExport.canExportCSV)
        XCTAssertEqual(
            withoutExport.errorMessage,
            "No tienes permiso para exportar estados de cuenta de proveedores."
        )
        XCTAssertNil(withoutExport.downloadedCSVFile)
        XCTAssertTrue(client.capturedDataRequests.isEmpty)

        let withoutView = makeViewModel(
            permissions: [BusinessProcurementPermission.supplierStatementsExport],
            client: client
        )

        await withoutView.exportCSV()

        XCTAssertFalse(withoutView.canExportCSV)
        XCTAssertEqual(
            withoutView.errorMessage,
            "No tienes permiso para consultar estados de cuenta de proveedores."
        )
        XCTAssertTrue(client.capturedDataRequests.isEmpty)
    }

    func testExportUsesCurrentContextFiltersWithoutPagingAndKeepsServerFile() async throws {
        let tempDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "nexo-statement-view-model-tests-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: tempDirectory) }
        let client = QueuedSupplierStatementsAPIClient(
            responses: [],
            dataResponses: [Self.statementCSVResponse]
        )
        let viewModel = makeViewModel(
            permissions: [
                BusinessProcurementPermission.supplierStatementsView,
                BusinessProcurementPermission.supplierStatementsExport,
            ],
            client: client,
            downloadDirectory: tempDirectory
        )
        viewModel.currency = " usd "
        viewModel.from = " 2026-07-01 "
        viewModel.to = " 2026-07-31 "
        viewModel.asOf = " 2026-07-31 "

        await viewModel.exportCSV()

        XCTAssertTrue(viewModel.canExportCSV)
        XCTAssertFalse(viewModel.isExportingCSV)
        XCTAssertFalse(viewModel.lastFailureWasExport)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(
            viewModel.infoMessage,
            "CSV autoritativo del servidor listo para compartir."
        )
        let request = try XCTUnwrap(client.capturedDataRequests.first)
        XCTAssertEqual(request.method, .get)
        XCTAssertEqual(
            request.path,
            BusinessProcurementRoutes.supplierStatementCSV("sup_1")
        )
        XCTAssertEqual(request.headers[BusinessHeaders.organizationId], "org_1")
        XCTAssertEqual(request.headers[BusinessHeaders.branchId], "br_1")
        XCTAssertEqual(request.queryDictionary["branchId"], "br_1")
        XCTAssertEqual(request.queryDictionary["currency"], "USD")
        XCTAssertEqual(request.queryDictionary["from"], "2026-07-01")
        XCTAssertEqual(request.queryDictionary["to"], "2026-07-31")
        XCTAssertEqual(request.queryDictionary["asOf"], "2026-07-31")
        XCTAssertNil(request.queryDictionary["limit"])
        XCTAssertNil(request.queryDictionary["cursor"])

        let file = try XCTUnwrap(viewModel.downloadedCSVFile)
        XCTAssertTrue(file.localURL.isFileURL)
        XCTAssertEqual(file.fileName, "supplier-statement.csv")
        XCTAssertEqual(file.contentType, "text/csv; charset=utf-8")
        XCTAssertEqual(file.sizeBytes, Self.statementCSVResponse.data.count)
        XCTAssertEqual(
            file.responseHeaders["X-Nexo-Export-Version"],
            "27R.J.v1"
        )
        XCTAssertEqual(
            try Data(contentsOf: file.localURL),
            Self.statementCSVResponse.data
        )

        viewModel.from = "2026-07-02"

        XCTAssertNil(viewModel.downloadedCSVFile)
        XCTAssertNil(viewModel.infoMessage)
    }

    func testExportStepUpErrorIsExplicitAndDoesNotExposeAFile() async {
        let client = QueuedSupplierStatementsAPIClient(
            responses: [],
            dataFailures: [
                .server(
                    statusCode: 403,
                    code: "step_up_required",
                    message: "additional authentication required",
                    requestId: "req_statement_export"
                ),
            ]
        )
        let viewModel = makeViewModel(
            permissions: [
                BusinessProcurementPermission.supplierStatementsView,
                BusinessProcurementPermission.supplierStatementsExport,
            ],
            client: client
        )

        await viewModel.exportCSV()

        XCTAssertEqual(client.capturedDataRequests.count, 1)
        XCTAssertNil(viewModel.downloadedCSVFile)
        XCTAssertTrue(viewModel.lastFailureWasExport)
        XCTAssertEqual(
            viewModel.errorMessage,
            "La sesión necesita confirmación adicional para exportar este estado de cuenta. Vuelve a autenticarte e inténtalo nuevamente."
        )
    }

    func testConcurrentExportAttemptsIssueOneDownload() async {
        let client = QueuedSupplierStatementsAPIClient(
            responses: [],
            dataResponses: [Self.statementCSVResponse],
            dataDelayNanoseconds: 20_000_000
        )
        let viewModel = makeViewModel(
            permissions: [
                BusinessProcurementPermission.supplierStatementsView,
                BusinessProcurementPermission.supplierStatementsExport,
            ],
            client: client
        )

        let firstExport = Task { await viewModel.exportCSV() }
        while !viewModel.isExportingCSV {
            await Task.yield()
        }
        await viewModel.exportCSV()
        await firstExport.value

        XCTAssertEqual(client.capturedDataRequests.count, 1)
        XCTAssertNotNil(viewModel.downloadedCSVFile)
        XCTAssertFalse(viewModel.isExportingCSV)
    }

    func testSearchUsesSupplierContextCurrencyDatesCutoffAndFirstPageBoundary() async throws {
        let client = QueuedSupplierStatementsAPIClient(responses: [Self.firstPageJSON])
        let viewModel = makeViewModel(client: client)
        viewModel.currency = " usd "
        viewModel.from = " 2026-07-01 "
        viewModel.to = " 2026-07-31 "
        viewModel.asOf = " 2026-07-31 "

        await viewModel.search()

        XCTAssertEqual(viewModel.lines.map(\.id), ["stmt_1"])
        XCTAssertEqual(viewModel.openingBalance?.amount, "10.00")
        XCTAssertEqual(viewModel.closingBalance?.amount, "60.00")
        XCTAssertEqual(viewModel.statementCurrency, "USD")
        XCTAssertEqual(viewModel.statementFrom, "2026-07-01")
        XCTAssertEqual(viewModel.statementTo, "2026-07-31")
        XCTAssertEqual(viewModel.statementAsOf, "2026-07-31")
        XCTAssertEqual(viewModel.nextCursor, "cursor_2")
        XCTAssertTrue(viewModel.hasMore)
        XCTAssertTrue(viewModel.hasLoaded)
        XCTAssertNil(viewModel.errorMessage)

        let request = try XCTUnwrap(client.capturedRequests.first)
        XCTAssertEqual(request.method, .get)
        XCTAssertEqual(
            request.path,
            BusinessProcurementRoutes.supplierStatement("sup_1")
        )
        XCTAssertEqual(request.headers[BusinessHeaders.organizationId], "org_1")
        XCTAssertEqual(request.headers[BusinessHeaders.branchId], "br_1")
        XCTAssertEqual(request.queryDictionary["branchId"], "br_1")
        XCTAssertEqual(request.queryDictionary["currency"], "USD")
        XCTAssertEqual(request.queryDictionary["from"], "2026-07-01")
        XCTAssertEqual(request.queryDictionary["to"], "2026-07-31")
        XCTAssertEqual(request.queryDictionary["asOf"], "2026-07-31")
        XCTAssertEqual(request.queryDictionary["limit"], "100")
        XCTAssertNil(request.queryDictionary["cursor"])
    }

    func testInvalidCurrencyAndDateStopBeforeNetworkCall() async {
        let client = QueuedSupplierStatementsAPIClient(responses: [Self.emptyStatementJSON])
        let viewModel = makeViewModel(client: client)
        viewModel.currency = "US"

        await viewModel.search()

        XCTAssertEqual(
            viewModel.errorMessage,
            "La moneda debe usar un código de tres letras, por ejemplo USD."
        )
        XCTAssertTrue(client.capturedRequests.isEmpty)

        viewModel.currency = "USD"
        viewModel.from = "31/07/2026"
        await viewModel.search()

        XCTAssertEqual(
            viewModel.errorMessage,
            "La fecha inicial debe usar el formato AAAA-MM-DD."
        )
        XCTAssertTrue(client.capturedRequests.isEmpty)
        XCTAssertFalse(viewModel.hasLoaded)
    }

    func testInvertedRangeAndCutoffStopBeforeNetworkCall() async {
        let client = QueuedSupplierStatementsAPIClient(responses: [Self.emptyStatementJSON])
        let viewModel = makeViewModel(client: client)
        viewModel.from = "2026-08-01"
        viewModel.to = "2026-07-31"

        await viewModel.search()

        XCTAssertEqual(
            viewModel.errorMessage,
            "La fecha inicial no puede ser posterior a la final."
        )
        XCTAssertTrue(client.capturedRequests.isEmpty)

        viewModel.from = "2026-07-01"
        viewModel.to = "2026-07-31"
        viewModel.asOf = "2026-07-30"
        await viewModel.search()

        XCTAssertEqual(
            viewModel.errorMessage,
            "La fecha final no puede ser posterior a la fecha de corte."
        )
        XCTAssertTrue(client.capturedRequests.isEmpty)
    }

    func testPaginationKeepsServerBalancesAndAppendsUniqueLinesWithoutLocalRecalculation() async throws {
        let client = QueuedSupplierStatementsAPIClient(
            responses: [Self.firstPageJSON, Self.secondPageJSON]
        )
        let viewModel = makeViewModel(client: client)
        viewModel.from = "2026-07-01"
        viewModel.to = "2026-07-31"
        viewModel.asOf = "2026-07-31"

        await viewModel.loadIfNeeded()
        let firstLine = try XCTUnwrap(viewModel.lines.first)
        await viewModel.loadNextPageIfNeeded(currentLine: firstLine)

        XCTAssertEqual(viewModel.lines.map(\.id), ["stmt_1", "stmt_2"])
        XCTAssertEqual(viewModel.openingBalance?.amount, "10.00")
        XCTAssertEqual(viewModel.closingBalance?.amount, "40.00")
        XCTAssertFalse(viewModel.hasMore)
        XCTAssertNil(viewModel.nextCursor)
        XCTAssertEqual(client.capturedRequests.count, 2)
        XCTAssertEqual(
            client.capturedRequests[1].queryDictionary["cursor"],
            "cursor_2"
        )
    }

    func testMismatchedServerContextIsRejectedWithoutMixingStatementTruth() async {
        let client = QueuedSupplierStatementsAPIClient(
            responses: [Self.mismatchedStatementJSON]
        )
        let viewModel = makeViewModel(client: client)

        await viewModel.loadIfNeeded()

        XCTAssertTrue(viewModel.lines.isEmpty)
        XCTAssertNil(viewModel.openingBalance)
        XCTAssertNil(viewModel.closingBalance)
        XCTAssertFalse(viewModel.hasLoaded)
        XCTAssertEqual(
            viewModel.errorMessage,
            "El servidor devolvió un estado de cuenta de otro contexto. No se mezclaron saldos ni movimientos."
        )
    }

    func testEmptyStatementAndAPIErrorHaveExplicitMessages() async {
        let emptyClient = QueuedSupplierStatementsAPIClient(
            responses: [Self.emptyStatementJSON]
        )
        let emptyViewModel = makeViewModel(client: emptyClient)

        await emptyViewModel.loadIfNeeded()

        XCTAssertTrue(emptyViewModel.lines.isEmpty)
        XCTAssertEqual(
            emptyViewModel.infoMessage,
            "No encontramos movimientos para este proveedor y estos filtros."
        )
        XCTAssertTrue(emptyViewModel.hasLoaded)

        let failingClient = QueuedSupplierStatementsAPIClient(
            responses: [],
            failures: [
                .server(
                    statusCode: 503,
                    code: "procurement_temporarily_unavailable",
                    message: "upstream exception",
                    requestId: "req_statement"
                ),
            ]
        )
        let failingViewModel = makeViewModel(client: failingClient)

        await failingViewModel.loadIfNeeded()

        XCTAssertEqual(
            failingViewModel.errorMessage,
            "El servidor no respondió correctamente. Inténtalo nuevamente en unos segundos."
        )
        XCTAssertFalse(failingViewModel.hasLoaded)
    }

    func testStatementPresentationMapsBusinessSourceDateAndAuditLabels() throws {
        let response = try JSONDecoder.nexoDefault.decode(
            BusinessProcurementSupplierStatementResponse.self,
            from: Data(Self.firstPageJSON.utf8)
        )
        let line = try XCTUnwrap(response.lines.first)

        XCTAssertEqual(
            line.businessSupplierStatementSourceName,
            "Documento de proveedor"
        )
        XCTAssertEqual(
            line.businessSupplierStatementOccurredAtText,
            "2026-07-15"
        )
        XCTAssertEqual(
            line.businessSupplierStatementAuditName,
            "Evidencia del documento"
        )
        XCTAssertEqual(
            line.runningBalance.businessDisplayText(
                locale: Locale(identifier: "en_US")
            ),
            "$60.00"
        )
    }

    func testStatementSurfaceKeepsBackendBalanceAndTraceabilityBoundariesExplicit() throws {
        let viewSource = try sourceText(
            at: "Nexo Business/features/procurement/presentation/BusinessSupplierStatementView.swift"
        )
        let viewModelSource = try sourceText(
            at: "Nexo Business/features/procurement/presentation/BusinessSupplierStatementViewModel.swift"
        )

        XCTAssertTrue(viewSource.contains("Estado de cuenta operativo"))
        XCTAssertTrue(viewSource.contains("Saldo inicial"))
        XCTAssertTrue(viewSource.contains("Saldo final"))
        XCTAssertTrue(viewSource.contains("Saldo corriente"))
        XCTAssertTrue(viewSource.contains("proceden del backend"))
        XCTAssertTrue(viewSource.contains("no los suma ni recalcula localmente"))
        XCTAssertTrue(viewSource.contains("Referencia de origen verificada por el backend"))
        XCTAssertTrue(viewSource.contains("los identificadores internos no se muestran"))
        XCTAssertTrue(viewSource.contains("Reintentar"))
        XCTAssertTrue(viewSource.contains("Reintentar exportación"))
        XCTAssertTrue(viewSource.contains("Exportar estado de cuenta CSV"))
        XCTAssertTrue(viewSource.contains("cantidades e importes canónicos"))
        XCTAssertTrue(viewSource.contains("no reconstruye movimientos ni recalcula saldos"))
        XCTAssertTrue(viewSource.contains("ShareLink(item: file.localURL)"))
        XCTAssertTrue(viewSource.contains("no sustituye un libro o estado contable oficial"))
        XCTAssertTrue(
            viewModelSource.contains(
                "BusinessProcurementPermission.supplierStatementsExport"
            )
        )
        XCTAssertTrue(viewModelSource.contains("downloadSupplierStatementCSV"))
        XCTAssertTrue(viewModelSource.contains("filters: filters"))
        XCTAssertTrue(viewModelSource.contains("retryLastFailure"))
        XCTAssertFalse(viewSource.contains("Text(line.sourceId)"))
        XCTAssertFalse(viewSource.contains("Text(line.auditResourceId)"))
        XCTAssertFalse(viewSource.contains(".reduce("))
        XCTAssertFalse(viewModelSource.contains(".reduce("))
        XCTAssertFalse(viewSource.contains("Data("))
        XCTAssertFalse(viewSource.contains(".write("))
        XCTAssertFalse(viewSource.contains("NavigationLink"))
    }

    func testStatementAcceptsThePreviousClosingAmountAsAnOpeningAndShowsTheReversalSeparately() async throws {
        let applied = Self.lineJSON(id: "s2", occurredAt: "2026-07-16T00:00:00Z", sourceType: "PAYMENT_ALLOCATION",
                                    description: "Pago", charge: "0", credit: "0.001", runningBalance: "59.999")
        let reversed = Self.lineJSON(id: "s3", occurredAt: "2026-07-16T00:00:01.456123Z", sourceType: "PAYMENT_ALLOCATION_REVERSAL",
                                     description: "Reversión", charge: "0.001", credit: "0", runningBalance: "60")
        let second = Self.statementJSON(lines: [applied, reversed], openingBalance: "60.00", closingBalance: "60",
                                        nextCursor: nil, hasMore: false)
        let model = makeViewModel(client: QueuedSupplierStatementsAPIClient(responses: [Self.firstPageJSON, second]))
        await model.loadIfNeeded()
        let first = try XCTUnwrap(model.lines.first)
        await model.loadNextPageIfNeeded(currentLine: first)
        XCTAssertEqual(model.lines.map(\.id), ["stmt_1", "s2", "s3"])
        XCTAssertEqual(model.lines.last?.businessSupplierStatementSourceName, "Reversión de pago")
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(model.closingBalance?.amount, "60")
    }

    func testStatementRejectsBrokenContinuityDuplicateIdentifiersAndConflictingReplays() async throws {
        let bill = Self.lineJSON(id: "stmt_1", occurredAt: "2026-07-15T15:00:00Z", sourceType: "SUPPLIER_DOCUMENT",
                                 description: "Different invoice", charge: "50", credit: "0", runningBalance: "60")
        let applied = Self.lineJSON(id: "s2", occurredAt: "2026-07-16T00:00:00Z", sourceType: "PAYMENT_ALLOCATION",
                                    description: "Pago", charge: "0", credit: "20", runningBalance: "40")
        let invalid = [
            Self.statementJSON(lines: [applied], openingBalance: "59", closingBalance: "40", nextCursor: nil, hasMore: false),
            Self.statementJSON(lines: [bill, applied], openingBalance: "10.00", closingBalance: "40", nextCursor: nil, hasMore: false),
            Self.statementJSON(lines: [applied, applied], openingBalance: "60.00", closingBalance: "40", nextCursor: nil, hasMore: false),
            Self.statementJSON(lines: [applied], openingBalance: "60.00", closingBalance: "40", nextCursor: "cursor_2", hasMore: true)
        ]
        for page in invalid {
            let model = makeViewModel(client: QueuedSupplierStatementsAPIClient(responses: [Self.firstPageJSON, page]))
            await model.loadIfNeeded()
            let first = try XCTUnwrap(model.lines.first)
            await model.loadNextPageIfNeeded(currentLine: first)
            XCTAssertEqual(model.lines, [first])
            XCTAssertEqual(model.closingBalance?.amount, "60.00")
            XCTAssertNotNil(model.errorMessage)
        }
    }

    func testStatementRejectsInvalidMonetaryRepresentationsAndSignsBeforeShowingAnyAmount() async {
        for amount in ["50.00extra", "5e1", "50,00", "50.0000000", "-50", "49.999999"] {
            let bill = Self.lineJSON(id: "stmt_1", occurredAt: "2026-07-15T15:00:00Z", sourceType: "SUPPLIER_DOCUMENT",
                                     description: "Factura", charge: amount, credit: "0", runningBalance: "60")
            let page = Self.statementJSON(lines: [bill], openingBalance: "10", closingBalance: "60", nextCursor: nil, hasMore: false)
            let model = makeViewModel(client: QueuedSupplierStatementsAPIClient(responses: [page]))
            await model.loadIfNeeded()
            XCTAssertFalse(model.hasLoaded)
            XCTAssertNil(model.closingBalance)
            XCTAssertNotNil(model.errorMessage)
        }
    }

    private var exportHeading: String { "fecha,origen,descripcion,cargo,abono,saldo,moneda\r\n" }

    private var exportedMovements: [String] { [
        "2026-01-12T00:00:00Z,SUPPLIER_DOCUMENT,Documento de proveedor,11.000001,0,11.000001,USD",
        "2026-01-12T00:00:00Z,SOURCE_PAYMENT,Pago al registrar el documento,0,1,10.000001,USD",
        "2026-01-31T00:00:00Z,PAYMENT_ALLOCATION,Pago aplicado,0,1.3,8.700001,USD",
        "2026-02-01T12:00:00.123456Z,PAYMENT_ALLOCATION_REVERSAL,Reversión de pago,1.3,0,10.000001,USD"
    ] }

    private func statementExport(
        _ lines: [String], custom: [String: String] = [:], status: Int = 200, raw: Data? = nil
    ) -> APIDataResponse {
        let data = raw ?? Data((exportHeading + lines.map { $0 + "\r\n" }.joined()).utf8)
        let headers = [
            "Content-Type": "text/csv; charset=utf-8",
            "Content-Disposition": "attachment; filename=\"supplier-statement.csv\"",
            "X-Nexo-Export-Type": "supplier_statement",
            "X-Nexo-Export-Version": "27R.J.v1",
            "X-Nexo-Export-Row-Count": String(lines.count),
            "X-Nexo-Export-SHA256": SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        ]
        return APIDataResponse(data: data, statusCode: status, headers: headers.merging(custom) { _, new in new })
    }

    private func verifyExport(_ response: APIDataResponse, from: String? = nil, to: String? = nil, asOf: String? = nil) async -> Bool {
        await SupplierStatementCSV.accepts(response, currency: "USD", from: from, to: to, asOf: asOf)
    }

    func testSupplierCSVValidatesAllFourMovementsAndAnIntervalStartingWithACredit() async {
        let lines = exportedMovements
        let full = await verifyExport(statementExport(lines), asOf: "2026-02-01")
        let carried = await verifyExport(statementExport([lines[2]]), from: "2026-01-31", to: "2026-01-31")
        let empty = await verifyExport(statementExport([]))
        XCTAssertTrue(full && carried && empty)
        let unbalanced = await verifyExport(statementExport([lines[2]]))
        let late = await verifyExport(statementExport(lines), asOf: "2026-01-31")
        let early = await verifyExport(statementExport(lines), from: "2026-01-13")
        let after = await verifyExport(statementExport(lines), to: "2026-01-31")
        XCTAssertFalse(unbalanced || late || early || after)
    }

    func testSupplierCSVRejectsFalseHeadersAmbiguousCountsAndTruncatedOrDifferentBytes() async {
        let content = exportedMovements
        for bad in [
            ["Content-Type": "text/html"], ["Content-Type": "application/not-text/csv"],
            ["Content-Type": "text/csv; charset=iso-8859-1"], ["content-type": "text/html"],
            ["X-Nexo-Export-Type": "supplier_payments"], ["X-Nexo-Export-Version": "27R.L.v1"],
            ["X-Nexo-Export-Row-Count": "3"], ["X-Nexo-Export-Row-Count": "+4"],
            ["X-Nexo-Export-Row-Count": "100001"], ["X-Nexo-Export-SHA256": String(repeating: "f", count: 64)]
        ] {
            let result = await verifyExport(statementExport(content, custom: bad))
            XCTAssertFalse(result)
        }
        for bad in [Data(), Data([0xff, 10]), Data(exportHeading.dropLast().utf8),
                    Data("<html>\n".utf8), Data((exportHeading + "\r\n").utf8)] {
            let result = await verifyExport(statementExport([], raw: bad))
            XCTAssertFalse(result)
        }
        let partial = await verifyExport(statementExport(content, status: 206))
        XCTAssertFalse(partial)
    }

    func testSupplierCSVRejectsFormulaTextInvalidDatesAmountsCurrencyAndReorderedRowsEvenWithAValidDigest() async {
        let lines = exportedMovements
        for (before, after) in [
            ("USD", "EUR"), ("2026-01-12", "2026-02-29"), ("00:00:00", "24:00:00"),
            ("Documento de proveedor", "=1+2"), ("Documento de proveedor", "Private note"),
            ("Documento de proveedor", "Texto,adicional"), ("SUPPLIER_DOCUMENT", "PAYMENT_ALLOCATION"),
            ("11.000001", "11.0000001"), ("11.000001", "11e3"), ("11.000001", "+11"),
            ("11.000001", "-11"), ("11.000001", "0011"), (",0,11", ",1,11")
        ] {
            let response = statementExport([lines[0].replacingOccurrences(of: before, with: after)])
            let valid = await verifyExport(response)
            XCTAssertFalse(valid, after)
        }
        var tampered = lines
        tampered[1] = lines[1].replacingOccurrences(of: "10.000001", with: "10")
        let wrongBalance = await verifyExport(statementExport(tampered))
        tampered[1] = lines[1].replacingOccurrences(of: "2026-01-12", with: "2026-02-01")
        let wrongDate = await verifyExport(statementExport(tampered))
        XCTAssertFalse(wrongBalance || wrongDate)
    }

    func testSupplierDownloadDoesNotStoreAnIncorrectChecksumOrDispatchAnInvalidSupplierPath() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let bad = statementExport(exportedMovements, custom: ["X-Nexo-Export-SHA256": "invalid"])
        let client = QueuedSupplierStatementsAPIClient(responses: [], dataResponses: [bad])
        let model = makeViewModel(permissions: [BusinessProcurementPermission.supplierStatementsView,
            BusinessProcurementPermission.supplierStatementsExport], client: client, downloadDirectory: folder)
        await model.exportCSV()
        XCTAssertNil(model.downloadedCSVFile)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertTrue(model.lastFailureWasExport)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
        let repository = BusinessProcurementAPIRepository(apiClient: client, downloadDirectory: folder)
        for id in ["../sup_1", "sup_1?currency=EUR", "sup_1\n", "sup_1%2Fother"] {
            do {
                _ = try await repository.downloadSupplierStatementCSV(organizationId: "org_1", supplierId: id,
                    filters: .init(currency: "USD"))
                XCTFail("Invalid supplier accepted")
            } catch { XCTAssertEqual(error as? APIError, .invalidURL) }
        }
        XCTAssertEqual(client.capturedDataRequests.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path))
    }

    func testProcurementDiagnosticsProtectStatementRequestsAndUnsuccessfulDecoding() {
        for path in [BusinessProcurementRoutes.supplierStatement("sup_1"),
                     BusinessProcurementRoutes.supplierStatementCSV("sup_1"),
                     BusinessProcurementRoutes.supplierPayments, BusinessProcurementRoutes.supplierDocuments] {
            XCTAssertTrue(URLSessionAPIClient.isPrivateProcurementPath(path))
        }
        XCTAssertTrue(URLSessionAPIClient.isPrivateProcurementPath(nil))
        XCTAssertFalse(URLSessionAPIClient.isPrivateProcurementPath("/api/v1/business/health"))
    }

    private func makeViewModel(
        activeModules: Set<ModuleCode> = [.modulePurchases],
        permissions: Set<String> = [
            BusinessProcurementPermission.supplierStatementsView,
        ],
        client: QueuedSupplierStatementsAPIClient,
        downloadDirectory: URL? = nil
    ) -> BusinessSupplierStatementViewModel {
        BusinessSupplierStatementViewModel(
            organizationId: "org_1",
            branchId: "br_1",
            supplierId: "sup_1",
            supplierName: "Ferretería Uno",
            currency: "USD",
            activeModules: activeModules,
            effectivePermissions: permissions,
            repository: BusinessProcurementAPIRepository(
                apiClient: client,
                downloadDirectory: downloadDirectory
            )
        )
    }

    private func sourceText(at repositoryRelativePath: String) throws -> String {
        let repositoryRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(
            contentsOf: repositoryRoot.appendingPathComponent(repositoryRelativePath),
            encoding: .utf8
        )
    }

    private static var statementCSVResponse: APIDataResponse {
        APIDataResponse(
            data: Data(
                "fecha,origen,descripcion,cargo,abono,saldo,moneda\n".utf8
            ),
            statusCode: 200,
            headers: [
                "Content-Type": "text/csv; charset=utf-8",
                "Content-Disposition": "attachment; filename=\"../supplier-statement.csv\"",
                "X-Nexo-Export-Type": "supplier_statement",
                "X-Nexo-Export-Version": "27R.J.v1",
                "X-Nexo-Export-Row-Count": "0",
                "X-Nexo-Export-SHA256": "7218dbdd2bf3e7f3b1dc241451b7ffb85d837427a13f5f6f0ba1dd62c88a528f",
            ]
        )
    }

    private static var firstPageJSON: String {
        statementJSON(
            lines: [
                lineJSON(
                    id: "stmt_1",
                    occurredAt: "2026-07-15T15:00:00Z",
                    sourceType: "SUPPLIER_DOCUMENT",
                    description: "Factura 001-001-0000123",
                    charge: "50.00",
                    credit: "0.00",
                    runningBalance: "60.00"
                ),
            ],
            openingBalance: "10.00",
            closingBalance: "60.00",
            nextCursor: "cursor_2",
            hasMore: true
        )
    }

    private static var secondPageJSON: String {
        statementJSON(
            lines: [
                lineJSON(
                    id: "stmt_1",
                    occurredAt: "2026-07-15T15:00:00Z",
                    sourceType: "SUPPLIER_DOCUMENT",
                    description: "Factura 001-001-0000123",
                    charge: "50.00",
                    credit: "0.00",
                    runningBalance: "60.00"
                ),
                lineJSON(
                    id: "stmt_2",
                    occurredAt: "2026-07-31T12:00:00Z",
                    sourceType: "SUPPLIER_PAYMENT",
                    description: "Pago PAG-0001",
                    charge: "0.00",
                    credit: "20.00",
                    runningBalance: "40.00",
                    auditResourceType: "supplier_payment"
                ),
            ],
            openingBalance: "10.00",
            closingBalance: "40.00",
            nextCursor: nil,
            hasMore: false
        )
    }

    private static var emptyStatementJSON: String {
        statementJSON(
            lines: [],
            openingBalance: "0.00",
            closingBalance: "0.00",
            nextCursor: nil,
            hasMore: false
        )
    }

    private static var mismatchedStatementJSON: String {
        statementJSON(
            supplierId: "sup_other",
            lines: [],
            openingBalance: "0.00",
            closingBalance: "0.00",
            nextCursor: nil,
            hasMore: false
        )
    }

    private static func statementJSON(
        supplierId: String = "sup_1",
        lines: [String],
        openingBalance: String,
        closingBalance: String,
        nextCursor: String?,
        hasMore: Bool
    ) -> String {
        let encodedCursor = nextCursor.map { "\"\($0)\"" } ?? "null"
        return """
        {
          "supplierId":"\(supplierId)","branchId":"br_1","currency":"USD",
          "from":"2026-07-01","to":"2026-07-31","asOf":"2026-07-31",
          "openingBalance":{"amount":"\(openingBalance)","currency":"USD"},
          "lines":[\(lines.joined(separator: ","))],
          "closingBalance":{"amount":"\(closingBalance)","currency":"USD"},
          "nextCursor":\(encodedCursor),"hasMore":\(hasMore)
        }
        """
    }

    private static func lineJSON(
        id: String,
        occurredAt: String,
        sourceType: String,
        description: String,
        charge: String,
        credit: String,
        runningBalance: String,
        auditResourceType: String = "supplier_document"
    ) -> String {
        return """
        {
          "id":"\(id)","occurredAt":"\(occurredAt)","sourceType":"\(sourceType)",
          "sourceId":"source_\(id)","description":"\(description)",
          "charge":{"amount":"\(charge)","currency":"USD"},
          "credit":{"amount":"\(credit)","currency":"USD"},
          "runningBalance":{"amount":"\(runningBalance)","currency":"USD"},
          "currency":"USD","auditResourceType":"\(auditResourceType)",
          "auditResourceId":"audit_\(id)"
        }
        """
    }
}

private struct CapturedSupplierStatementRequest {
    let method: HTTPMethod
    let path: String
    let queryItems: [URLQueryItem]
    let headers: [String: String]

    var queryDictionary: [String: String] {
        Dictionary(uniqueKeysWithValues: queryItems.map { ($0.name, $0.value ?? "") })
    }
}

private class QueuedSupplierStatementsAPIClient: APIDataClient, @unchecked Sendable {
    private var responses: [Data]
    private var failures: [APIError]
    private var dataResponses: [APIDataResponse]
    private var dataFailures: [APIError]
    private let dataDelayNanoseconds: UInt64
    private(set) var capturedRequests: [CapturedSupplierStatementRequest] = []
    private(set) var capturedDataRequests: [CapturedSupplierStatementRequest] = []

    init(
        responses: [String],
        failures: [APIError] = [],
        dataResponses: [APIDataResponse] = [],
        dataFailures: [APIError] = [],
        dataDelayNanoseconds: UInt64 = 0
    ) {
        self.responses = responses.map { Data($0.utf8) }
        self.failures = failures
        self.dataResponses = dataResponses
        self.dataFailures = dataFailures
        self.dataDelayNanoseconds = dataDelayNanoseconds
    }

    func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        capturedRequests.append(
            CapturedSupplierStatementRequest(
                method: request.method,
                path: request.path,
                queryItems: request.queryItems,
                headers: request.headers
            )
        )
        if !failures.isEmpty {
            throw failures.removeFirst()
        }
        guard !responses.isEmpty else {
            throw APIError.emptyResponse
        }
        return try JSONDecoder.nexoDefault.decode(
            Response.self,
            from: responses.removeFirst()
        )
    }

    func sendData(_ request: APIRequest<EmptyResponse>) async throws -> APIDataResponse {
        XCTAssertFalse(request.allowsAutomaticRetry)
        capturedDataRequests.append(
            CapturedSupplierStatementRequest(
                method: request.method,
                path: request.path,
                queryItems: request.queryItems,
                headers: request.headers
            )
        )
        if dataDelayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: dataDelayNanoseconds)
        }
        if !dataFailures.isEmpty {
            throw dataFailures.removeFirst()
        }
        guard !dataResponses.isEmpty else {
            throw APIError.emptyResponse
        }
        return dataResponses.removeFirst()
    }
}
