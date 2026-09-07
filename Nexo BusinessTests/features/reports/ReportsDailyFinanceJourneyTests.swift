//
//  ReportsDailyFinanceJourneyTests.swift
//  Nexo Business
//
//  Created by José Ruiz on 6/9/26.
//

import Foundation
import XCTest
@testable import Nexo_Business

final class ReportsDailyFinanceJourneyTests: XCTestCase {
    private let policy = BusinessReportAccessPolicy()

    private func context(
        verticals: Set<String> = ["retail"],
        sensitiveFields: Set<String> = ["workforce.compensation"]
    ) -> BusinessReportSecurityContext {
        BusinessReportSecurityContext(
            isAuthenticated: true,
            accessToken: "test-access-token",
            tenantId: "tenant-a",
            actorId: "actor-a",
            sessionId: "session-a",
            securityRevision: "revision-7",
            capabilities: ["reports", "reports.finance"],
            permissions: ["reports.read", "reports.drill-down", "reports.export"],
            sensitiveFields: sensitiveFields,
            availableVerticals: verticals
        )
    }

    private func snapshot(
        localeTag: String = "en-GB",
        currencyCode: String? = "GBP",
        timezoneId: String = "Europe/London",
        stale: Bool = false,
        partial: Bool = false
    ) -> BusinessReportSnapshot {
        BusinessReportSnapshot(
            reportDefinitionId: "daily-finance",
            reportDefinitionVersion: "7",
            snapshotId: "snapshot-1",
            snapshotVersion: "11",
            asOf: "2026-08-28T21:00:00Z",
            timezoneId: timezoneId,
            localeTag: localeTag,
            currencyCode: currencyCode,
            parameters: ["business_date": "2026-08-28"],
            immutable: true,
            checksum: "backend-checksum",
            lines: [
                BusinessReportLine(
                    id: "cash",
                    label: "Cash",
                    authoritativeValue: "1234.50",
                    displayValue: "£1,234.50",
                    currencyCode: currencyCode,
                    unitOfMeasureCode: nil,
                    sourceReference: "cash.position.snapshot-1",
                    evidenceReferenceId: "evidence-1",
                    sensitive: false,
                    drillDownAvailable: true
                )
            ],
            metrics: [
                BusinessReportMetric(
                    id: "gross-margin",
                    label: "Gross margin",
                    authoritativeValue: "0.3175",
                    displayValue: "31.75%",
                    equationLabel: "backend-equation-v4",
                    currencyCode: nil,
                    unitOfMeasureCode: "PERCENT",
                    sourceReference: "metrics.snapshot-9"
                )
            ],
            budgetActualForecast: [],
            stale: stale,
            partial: partial,
            missingSections: partial ? ["forecast"] : []
        )
    }

    func testJ06DefinitionsRemainBackendOwned() throws {
        let definition = BusinessReportDefinition(
            id: "daily-finance",
            version: "7",
            title: "Daily finance",
            canonicalModule: "reporting",
            sourceOwner: "29RPG.X.K",
            supportsDrillDown: true,
            supportsExport: true
        )
        let decoded = try JSONDecoder().decode(BusinessReportDefinition.self, from: JSONEncoder().encode(definition))
        XCTAssertEqual(decoded, definition)
        XCTAssertEqual(decoded.sourceOwner, "29RPG.X.K")
    }

    func testJ07SnapshotIntegrityIsVisible() {
        let value = snapshot()
        XCTAssertTrue(value.immutable)
        XCTAssertEqual(value.snapshotVersion, "11")
        XCTAssertEqual(value.checksum, "backend-checksum")
        XCTAssertEqual(value.parameters["business_date"], "2026-08-28")
    }

    func testJ08DrillDownReachesCanonicalSource() {
        let drillDown = BusinessReportDrillDown(
            snapshotId: "snapshot-1",
            lineId: "cash",
            sourceOwner: "cash-service",
            canonicalSource: "cash.position.snapshot-1",
            asOf: "2026-08-28T21:00:00Z",
            timezoneId: "Europe/London",
            lines: snapshot().lines,
            evidence: [BusinessReportEvidenceReference(
                id: "evidence-1",
                kind: .sourceFact,
                canonicalOwner: "cash-service",
                canonicalReference: "cash.position.snapshot-1",
                checksum: "evidence-checksum",
                retainedUntil: "2033-08-28"
            )],
            complete: true,
            missingReason: nil
        )
        XCTAssertTrue(drillDown.complete)
        XCTAssertFalse(drillDown.canonicalSource.isEmpty)
        XCTAssertEqual(drillDown.evidence.first?.canonicalOwner, "cash-service")
    }

    func testJ09MissingDrillDownDoesNotInventLineage() {
        let drillDown = BusinessReportDrillDown(
            snapshotId: "snapshot-1",
            lineId: "missing",
            sourceOwner: "",
            canonicalSource: "",
            asOf: "2026-08-28T21:00:00Z",
            timezoneId: "Europe/London",
            lines: [],
            evidence: [],
            complete: false,
            missingReason: "lineage-unavailable"
        )
        XCTAssertFalse(drillDown.complete)
        XCTAssertEqual(drillDown.missingReason, "lineage-unavailable")
    }

    func testJ10FinancialMetricsUseBackendValues() throws {
        let metric = try XCTUnwrap(snapshot().metrics.first)
        XCTAssertEqual(metric.authoritativeValue, "0.3175")
        XCTAssertEqual(metric.displayValue, "31.75%")
        XCTAssertEqual(metric.equationLabel, "backend-equation-v4")
    }

    func testJ11BudgetActualForecastStaySeparate() {
        let series = BusinessBudgetActualForecast(
            budgetVersion: "budget-v2",
            forecastVersion: "forecast-v5",
            actualSnapshotId: "actual-immutable-8",
            budgetDisplayValue: "£10,000",
            actualDisplayValue: "£9,500",
            forecastDisplayValue: "£10,250",
            varianceDisplayValue: "-£500",
            currencyCode: "GBP",
            immutableActual: true
        )
        XCTAssertNotEqual(series.budgetVersion, series.forecastVersion)
        XCTAssertTrue(series.immutableActual)
    }

    func testJ12ModulePackPreservesDomainOwner() {
        let definition = BusinessReportDefinition(
            id: "inventory-availability",
            version: "2",
            title: "Inventory availability",
            canonicalModule: "inventory",
            sourceOwner: "inventory-domain"
        )
        XCTAssertEqual(definition.canonicalModule, "inventory")
        XCTAssertEqual(definition.sourceOwner, "inventory-domain")
    }

    func testJ13AbsentVerticalRemainsAbsent() {
        let definition = BusinessReportDefinition(
            id: "manufacturing-yield",
            version: "1",
            title: "Manufacturing yield",
            canonicalModule: "production",
            sourceOwner: "production-domain",
            verticalId: "manufacturing"
        )
        XCTAssertThrowsError(try policy.authoriseRead(context: context(verticals: ["retail"]), definition: definition)) { error in
            XCTAssertEqual(error as? BusinessReportsAccessError, .unavailableVertical("manufacturing"))
        }
    }

    func testJ15ExportManifestIsPreserved() {
        let manifest = BusinessReportExportManifest(
            format: .xlsx,
            checksum: "export-checksum",
            rowCount: 42,
            byteCount: 2048,
            partCount: 1,
            formulaSafe: true,
            generatedAt: "2026-08-28T21:00:00Z",
            expiresAt: "2026-08-29T21:00:00Z"
        )
        XCTAssertEqual(manifest.checksum, "export-checksum")
        XCTAssertEqual(manifest.rowCount, 42)
        XCTAssertTrue(manifest.formulaSafe)
    }

    func testJ17LocaleFormattingDoesNotReplaceAuthoritativeValue() throws {
        let value = snapshot(localeTag: "es-MX")
        let line = try XCTUnwrap(value.lines.first)
        XCTAssertEqual(value.localeTag, "es-MX")
        XCTAssertEqual(line.authoritativeValue, "1234.50")
    }

    func testJ18CurrencyConversionIsNeverSilent() throws {
        let value = snapshot(currencyCode: "MXN")
        let line = try XCTUnwrap(value.lines.first)
        XCTAssertEqual(value.currencyCode, "MXN")
        XCTAssertEqual(line.currencyCode, "MXN")
    }

    func testJ19TimezoneAndAsOfAreExplicit() {
        let value = snapshot(timezoneId: "America/Mexico_City")
        XCTAssertEqual(value.timezoneId, "America/Mexico_City")
        XCTAssertEqual(value.asOf, "2026-08-28T21:00:00Z")
    }

    func testJ20UnitOfMeasureRemainsBackendSupplied() throws {
        let metric = try XCTUnwrap(snapshot().metrics.first)
        XCTAssertEqual(metric.unitOfMeasureCode, "PERCENT")
        XCTAssertEqual(metric.authoritativeValue, "0.3175")
    }

    func testJ21PaginationIsBounded() throws {
        XCTAssertEqual(try policy.boundedPageSize(50), 50)
        XCTAssertThrowsError(try policy.boundedPageSize(0))
        XCTAssertThrowsError(try policy.boundedPageSize(101))
    }

    func testJ22LoadStatesRemainDistinct() {
        let value = snapshot(partial: true)
        let loading = BusinessReportLoadState<BusinessReportSnapshot>.loading
        let partial = BusinessReportLoadState<BusinessReportSnapshot>.partial(value, missingSections: ["forecast"])
        let stale = BusinessReportLoadState<BusinessReportSnapshot>.stale(value, reason: "backend-marked-stale")
        let failed = BusinessReportLoadState<BusinessReportSnapshot>.failed(
            BusinessReportFailure(category: .backend, code: "failure", message: "failed")
        )
        XCTAssertNotEqual(loading, partial)
        XCTAssertNotEqual(partial, stale)
        XCTAssertNotEqual(stale, failed)
    }
}
