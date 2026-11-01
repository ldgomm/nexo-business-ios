import Foundation
import XCTest
@testable import Nexo_Business

@MainActor
final class BusinessProformasDocumentLifetimeTests: XCTestCase {
    private let revisions = BusinessRevisions(catalogRevision: "catalog", taxConfigurationRevision: "tax")
    private let bytes = Data("<html>Documento de prueba</html>".utf8)
    private let denied = APIError.server(statusCode: 403, code: nil, message: "Restringido", requestId: nil)
    private let offline = APIError.transport("Interrumpido")

    private func directory() throws -> URL {
        let result = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: result, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: result) }
        return result
    }
    private func managed(_ directory: URL, data: Data? = nil, name: String = "proforma.html") throws -> BusinessProformaDownloadedDocument {
        try BusinessProformaTemporaryDocuments.write(data: data ?? bytes, fileName: name, contentType: "text/html", directory: directory)
    }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    private func entries(_ url: URL) throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: url.path) }
    private func transport() throws -> ProformaDocumentTransport {
        ProformaDocumentTransport(row: try rowData(), data: .init(data: bytes, statusCode: 200, headers: ["Content-Type": "text/html"]))
    }
    private func repository(_ transport: ProformaDocumentTransport, directory: URL) -> BusinessProformasAPIRepository {
        .init(apiClient: transport, documentsDirectory: directory)
    }
    private func native(_ repository: BusinessProformasRepository,
                        current: @escaping () -> Bool = { true }) -> BusinessProformaDetailViewModel {
        BusinessProformaDetailViewModel(organizationId: "org", proformaId: "pf", revisions: revisions,
            effectivePermissions: ["*"], repository: repository, readBranchId: "branch", readActivityId: "activity",
            isContextCurrent: current).makeNativeDetailModel()
    }
    private func loaded(_ repository: BusinessProformasRepository) async -> BusinessProformaDetailViewModel {
        let model = native(repository); await model.resume(); await model.downloadDocument(); return model
    }
    private func rowData(status: String = "DRAFT") throws -> Data {
        let value: [String: Any] = ["id": "pf", "organizationId": "org", "branchId": "branch", "activityId": "activity",
            "status": status, "proformaNumber": "PF-1", "issueDate": "2026-09-13", "currency": "USD",
            "customerId": "customer", "customerSnapshot": ["customerId": "customer", "displayName": "Cliente"],
            "lines": [["lineId": "line", "productId": "product", "displayName": "Producto", "quantity": "1",
                "unitPrice": "12.00", "rawSubtotal": "12.00", "discountAmount": "0.00", "netSubtotal": "12.00",
                "taxAmount": "0.00", "grandTotal": "12.00"]],
            "totals": ["subtotal": "12.00", "discountTotal": "0.00", "taxTotal": "0.00", "grandTotal": "12.00"]]
        return try JSONSerialization.data(withJSONObject: value)
    }
    private func assertRetired(_ document: BusinessProformaDownloadedDocument,
                               file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(document.isAvailable, file: file, line: line)
        XCTAssertFalse(exists(document.localURL), file: file, line: line)
    }

    func testOwnedDocumentKeepsBytesAndMetadataUntilDiscard() throws {
        let root = try directory(); let document = try managed(root)
        XCTAssertEqual(try Data(contentsOf: document.localURL), bytes)
        XCTAssertEqual(document.sizeBytes, bytes.count); XCTAssertEqual(document.fileName, "proforma.html")
        XCTAssertEqual(document.contentType, "text/html"); XCTAssertTrue(document.isAvailable)
        XCTAssertEqual(document.localURL.deletingLastPathComponent().deletingLastPathComponent().standardizedFileURL,
                       root.resolvingSymlinksInPath().standardizedFileURL)
        document.discardTemporaryFile(); assertRetired(document); XCTAssertTrue(try entries(root).isEmpty)
    }
    func testOwnedFolderAndFileUsePrivatePermissions() throws {
        let root = try directory(); let document = try managed(root)
        let file = try FileManager.default.attributesOfItem(atPath: document.localURL.path)
        let folder = try FileManager.default.attributesOfItem(atPath: document.localURL.deletingLastPathComponent().path)
        XCTAssertEqual((file[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual((folder[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        let values = try document.localURL.deletingLastPathComponent().resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }
    func testDiscardRetiresEveryCopyAndIsIdempotent() throws {
        let root = try directory(); let document = try managed(root); let copy = document
        XCTAssertEqual(document, copy)
        copy.discardTemporaryFile(); document.discardTemporaryFile(); assertRetired(copy)
        XCTAssertFalse(document.isAvailable); XCTAssertTrue(try entries(root).isEmpty)
    }
    func testLastReferenceDeletesUnpublishedOwnedDocument() throws {
        let root = try directory(); var document: BusinessProformaDownloadedDocument? = try managed(root)
        let url = try XCTUnwrap(document?.localURL); XCTAssertTrue(exists(url))
        document = nil; XCTAssertFalse(exists(url)); XCTAssertTrue(try entries(root).isEmpty)
    }
    func testBorrowedDocumentDoesNotDeleteAnExistingFile() throws {
        let root = try directory(); let url = root.appendingPathComponent("original.html")
        try bytes.write(to: url)
        let document = BusinessProformaDownloadedDocument(localURL: url, fileName: "original.html", contentType: "text/html", sizeBytes: bytes.count)
        document.discardTemporaryFile(); XCTAssertEqual(try Data(contentsOf: url), bytes)
        let lifetime = BusinessProformaDocumentLifetime(); lifetime.replace(with: document); lifetime.replace(with: nil)
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }
    func testIdenticalDownloadNamesNeverOverwriteEachOtherOrExistingFiles() throws {
        let root = try directory(); let original = root.appendingPathComponent("proforma.html"); try bytes.write(to: original)
        let first = try managed(root); let second = try managed(root, data: Data("Otro documento".utf8))
        XCTAssertNotEqual(first.localURL, second.localURL); XCTAssertNotEqual(first.id, second.id)
        first.discardTemporaryFile(); assertRetired(first); XCTAssertTrue(second.isAvailable)
        XCTAssertEqual(try Data(contentsOf: original), bytes)
        XCTAssertEqual(try Data(contentsOf: second.localURL), Data("Otro documento".utf8))
    }
    func testChangedOwnedBytesArePreservedOnRetirement() throws {
        let root = try directory(); let document = try managed(root, data: Data("original".utf8))
        let changed = Data("modified".utf8); try changed.write(to: document.localURL)
        document.discardTemporaryFile(); XCTAssertFalse(document.isAvailable)
        XCTAssertEqual(try Data(contentsOf: document.localURL), changed)
    }
    func testReplacedOwnedFileIsPreservedOnRetirement() throws {
        let root = try directory(); let document = try managed(root)
        let replacement = Data("Replacement file".utf8); try replacement.write(to: document.localURL, options: .atomic)
        document.discardTemporaryFile(); XCTAssertFalse(document.isAvailable)
        XCTAssertEqual(try Data(contentsOf: document.localURL), replacement)
    }
    func testSymlinkReplacementNeverDeletesItsTarget() throws {
        let root = try directory(); let document = try managed(root)
        let original = root.appendingPathComponent("original.html"); try bytes.write(to: original)
        try FileManager.default.removeItem(at: document.localURL)
        try FileManager.default.createSymbolicLink(at: document.localURL, withDestinationURL: original)
        document.discardTemporaryFile(); XCTAssertFalse(document.isAvailable)
        XCTAssertEqual(try Data(contentsOf: original), bytes)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: document.localURL.path), original.path)
    }
    func testReplacementDirectoryIsNotSwept() throws {
        let root = try directory(); let document = try managed(root)
        let folder = document.localURL.deletingLastPathComponent(); let moved = root.appendingPathComponent("moved")
        try FileManager.default.moveItem(at: folder, to: moved)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let replacement = Data("Foreign file".utf8); try replacement.write(to: document.localURL)
        document.discardTemporaryFile(); XCTAssertFalse(document.isAvailable)
        XCTAssertEqual(try Data(contentsOf: document.localURL), replacement)
        XCTAssertEqual(try Data(contentsOf: moved.appendingPathComponent(document.fileName)), bytes)
    }
    func testUnrelatedFileInsideOwnedDirectoryIsPreserved() throws {
        let root = try directory(); let document = try managed(root)
        let other = document.localURL.deletingLastPathComponent().appendingPathComponent("other.txt")
        try Data("Preservar".utf8).write(to: other)
        document.discardTemporaryFile(); assertRetired(document)
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "Preservar")
    }
    func testEmptyDownloadIsRejectedBeforeCreatingFiles() throws {
        let root = try directory()
        XCTAssertThrowsError(try managed(root, data: Data()))
        XCTAssertTrue(try entries(root).isEmpty)
    }
    func testFailureAfterWritingRemovesOnlyTheNewTemporaryFile() throws {
        let root = try directory(); let existing = root.appendingPathComponent("original.html"); try bytes.write(to: existing)
        XCTAssertThrowsError(try BusinessProformaTemporaryDocuments.write(data: bytes, fileName: "proforma.html",
            contentType: "text/html", directory: root, fileManager: ProformaDocumentFailingFileManager()))
        XCTAssertEqual(try entries(root), ["original.html"]); XCTAssertEqual(try Data(contentsOf: existing), bytes)
    }
    func testUnsafeLeafNamesCannotEscapeThePrivateDirectory() throws {
        let root = try directory()
        for name in ["", ".", "..", "../outside.html", "/outside.html", "folder/file.html", "folder\\file.html", "a\u{0000}b"] {
            XCTAssertThrowsError(try managed(root, name: name))
        }
        XCTAssertTrue(try entries(root).isEmpty)
    }
    func testRepositoryUsesManagedResourceAndSafeFallbackName() async throws {
        let root = try directory(); let client = try transport()
        client.data = .init(data: bytes, statusCode: 200, headers: ["Content-Disposition": "attachment; filename=\"...\""])
        let result = try await repository(client, directory: root).downloadDocumentHtml(organizationId: "org", proformaId: "pf")
        XCTAssertEqual(result.fileName, "proforma.html"); XCTAssertEqual(result.contentType, "text/html")
        XCTAssertEqual(client.downloadPaths, ["/api/v1/business/proformas/pf/document.html"])
        XCTAssertEqual(client.downloadOrganizations, ["org"])
        result.discardTemporaryFile(); assertRetired(result); XCTAssertTrue(try entries(root).isEmpty)
    }
    func testConcurrentRepositoryDownloadsOwnIndependentFiles() async throws {
        let root = try directory(); let client = try transport(); let repo = repository(client, directory: root)
        async let first = repo.downloadDocumentHtml(organizationId: "org", proformaId: "pf")
        async let second = repo.downloadDocumentHtml(organizationId: "org", proformaId: "pf")
        let (one, two) = try await (first, second)
        XCTAssertNotEqual(one.localURL, two.localURL); XCTAssertEqual(client.downloadPaths.count, 2)
        one.discardTemporaryFile(); assertRetired(one); XCTAssertTrue(exists(two.localURL))
        two.discardTemporaryFile(); XCTAssertTrue(try entries(root).isEmpty)
    }
    func testSuspendDeletesPublishedDocumentEvenIfCallerRetainsItsCopy() async throws {
        let root = try directory(); let client = try transport(); let model = await loaded(repository(client, directory: root))
        let document = try XCTUnwrap(model.downloadedDocument); let generation = model.accessGeneration
        XCTAssertTrue(model.canUseDocument(document, generation: generation))
        model.suspend(); assertRetired(document); XCTAssertNil(model.downloadedDocument)
        XCTAssertFalse(model.canUseDocument(document, generation: generation)); XCTAssertTrue(try entries(root).isEmpty)
    }
    func testContextInvalidationDeletesPublishedDocument() async throws {
        let root = try directory(); let client = try transport(); let model = await loaded(repository(client, directory: root))
        let document = try XCTUnwrap(model.downloadedDocument)
        model.invalidateContext(); assertRetired(document); XCTAssertNil(model.downloadedDocument)
    }
    func testRefreshingDetailRetiresPreviousDocument() async throws {
        let root = try directory(); let client = try transport(); let model = await loaded(repository(client, directory: root))
        let document = try XCTUnwrap(model.downloadedDocument)
        await model.refresh(); assertRetired(document); XCTAssertTrue(model.hasAuthorizedRead)
        XCTAssertNil(model.downloadedDocument)
    }
    func testReplacingDownloadRetiresOnlyPreviousDocument() async throws {
        let root = try directory(); let client = try transport(); let model = await loaded(repository(client, directory: root))
        let first = try XCTUnwrap(model.downloadedDocument); await model.downloadDocument()
        let second = try XCTUnwrap(model.downloadedDocument)
        assertRetired(first); XCTAssertTrue(second.isAvailable); XCTAssertTrue(exists(second.localURL))
        XCTAssertNotEqual(first.localURL, second.localURL); XCTAssertEqual(try entries(root).count, 1)
    }
    func testStartingCommandRetiresPreviousDocumentWithoutChangingWriteFlow() async throws {
        let root = try directory(); let client = try transport(); let model = await loaded(repository(client, directory: root))
        let document = try XCTUnwrap(model.downloadedDocument); client.row = try rowData(status: "SENT")
        await model.send(); assertRetired(document); XCTAssertEqual(model.proforma?.status, .sent)
        XCTAssertFalse(model.hasUnconfirmedCommand); XCTAssertEqual(client.writePaths, ["/api/v1/business/proformas/pf/send"])
    }
    func testDownloadDenialRetiresPreviousFileAndAccess() async throws {
        let root = try directory(); let client = try transport(); let model = await loaded(repository(client, directory: root))
        let document = try XCTUnwrap(model.downloadedDocument); client.dataError = denied
        await model.downloadDocument(); assertRetired(document); XCTAssertTrue(model.isAccessDenied)
        XCTAssertNil(model.downloadedDocument); XCTAssertTrue(try entries(root).isEmpty)
    }
    func testFailedDownloadLeavesNoPreviousExport() async throws {
        let root = try directory(); let client = try transport(); let model = await loaded(repository(client, directory: root))
        let document = try XCTUnwrap(model.downloadedDocument); client.dataError = offline
        await model.downloadDocument(); assertRetired(document); XCTAssertNil(model.downloadedDocument)
        XCTAssertFalse(model.isAccessDenied); XCTAssertTrue(try entries(root).isEmpty)
    }
    func testLateDownloadAfterSuspendIsDiscardedFromDisk() async throws {
        let root = try directory(); let client = try transport(); let model = native(repository(client, directory: root))
        await model.resume(); let held = ProformaDocumentHeld(); client.dataHandler = { try await held.value() }
        let task = Task { await model.downloadDocument() }; await fulfillment(of: [held.entered], timeout: 3)
        model.suspend(); held.resolve(client.data); await task.value
        XCTAssertNil(model.downloadedDocument); XCTAssertFalse(model.hasAuthorizedRead); XCTAssertTrue(try entries(root).isEmpty)
    }
    func testLateDownloadAfterParentContextLossIsDiscarded() async throws {
        let root = try directory(); let client = try transport(); var current = true
        let model = native(repository(client, directory: root), current: { current }); await model.resume()
        let held = ProformaDocumentHeld(); client.dataHandler = { try await held.value() }
        let task = Task { await model.downloadDocument() }; await fulfillment(of: [held.entered], timeout: 3)
        current = false; held.resolve(client.data); await task.value
        XCTAssertNil(model.downloadedDocument); XCTAssertTrue(try entries(root).isEmpty); XCTAssertFalse(model.isMutating)
    }
    func testCancelledDownloadDoesNotPersistOrPublishFile() async throws {
        let root = try directory(); let client = try transport(); let model = native(repository(client, directory: root))
        await model.resume(); let held = ProformaDocumentHeld(); client.dataHandler = { try await held.value() }
        let task = Task { await model.downloadDocument() }; await fulfillment(of: [held.entered], timeout: 3)
        task.cancel(); held.resolve(client.data); await task.value
        XCTAssertNil(model.downloadedDocument); XCTAssertTrue(try entries(root).isEmpty)
        XCTAssertFalse(model.hasUnconfirmedCommand)
    }
    func testOldDownloadCannotDeleteNewPublishedFile() async throws {
        let root = try directory(); let client = try transport(); let model = native(repository(client, directory: root))
        await model.resume(); let old = ProformaDocumentHeld(); client.dataHandler = { try await old.value() }
        let task = Task { await model.downloadDocument() }; await fulfillment(of: [old.entered], timeout: 3)
        model.suspend(); await model.resume(); client.dataHandler = nil; await model.downloadDocument()
        let current = try XCTUnwrap(model.downloadedDocument); old.resolve(client.data); await task.value
        XCTAssertEqual(model.downloadedDocument, current); XCTAssertTrue(current.isAvailable)
        XCTAssertEqual(try Data(contentsOf: current.localURL), bytes); XCTAssertEqual(try entries(root).count, 1)
    }
    func testOldDownloadCannotFinishNewPendingDownload() async throws {
        let root = try directory(); let client = try transport(); let model = native(repository(client, directory: root))
        await model.resume(); let old = ProformaDocumentHeld(); client.dataHandler = { try await old.value() }
        let first = Task { await model.downloadDocument() }; await fulfillment(of: [old.entered], timeout: 3)
        model.suspend(); await model.resume(); let next = ProformaDocumentHeld(); client.dataHandler = { try await next.value() }
        let second = Task { await model.downloadDocument() }; await fulfillment(of: [next.entered], timeout: 3)
        old.resolve(client.data); await first.value
        XCTAssertTrue(model.isMutating); XCTAssertNil(model.downloadedDocument); XCTAssertTrue(try entries(root).isEmpty)
        next.resolve(client.data); await second.value
        XCTAssertNotNil(model.downloadedDocument); XCTAssertFalse(model.isMutating); XCTAssertEqual(try entries(root).count, 1)
    }
    func testReleasingModelRetiresFileEvenWhenDocumentCopySurvives() async throws {
        let root = try directory(); let client = try transport()
        var model: BusinessProformaDetailViewModel? = await loaded(repository(client, directory: root))
        weak var weakModel = model
        let document = try XCTUnwrap(model?.downloadedDocument); model = nil
        XCTAssertNil(weakModel); assertRetired(document); XCTAssertTrue(try entries(root).isEmpty)
    }
    func testRetiredOwnedDocumentCannotBePublishedAgain() async throws {
        let root = try directory(); let document = try managed(root); document.discardTemporaryFile()
        let client = try transport(); let repo = PreparedProformaDocumentRepository(apiClient: client, document: document)
        let model = native(repo); await model.resume(); await model.downloadDocument()
        XCTAssertNil(model.downloadedDocument); XCTAssertNotNil(model.visibleErrorMessage)
        XCTAssertFalse(model.isMutating); XCTAssertFalse(document.isAvailable)
    }
    func testMalformedManagedDocumentIsDiscardedBeforePublication() async throws {
        let root = try directory(); let original = try managed(root)
        let malformed = BusinessProformaDownloadedDocument(localURL: original.localURL, fileName: original.fileName,
            contentType: original.contentType, sizeBytes: 0, resource: ProformaDocumentForwardingResource(original))
        let client = try transport(); let repo = PreparedProformaDocumentRepository(apiClient: client, document: malformed)
        let model = native(repo); await model.resume(); await model.downloadDocument()
        XCTAssertNil(model.downloadedDocument); XCTAssertNotNil(model.visibleErrorMessage); assertRetired(original)
    }
}

@MainActor
private final class ProformaDocumentTransport: APIDataClient {
    var row: Data
    var data: APIDataResponse
    var dataError: APIError?
    var dataHandler: (() async throws -> APIDataResponse)?
    var downloadPaths: [String] = []
    var downloadOrganizations: [String] = []
    var writePaths: [String] = []
    init(row: Data, data: APIDataResponse) { self.row = row; self.data = data }
    nonisolated func send<Response: Decodable>(_ request: APIRequest<Response>) async throws -> Response {
        let bytes = await rowForRequest(path: request.path, method: request.method.rawValue)
        return try JSONDecoder.nexoDefault.decode(Response.self, from: bytes)
    }
    private func rowForRequest(path: String, method: String) -> Data {
        if method != "GET" { writePaths.append(path) }
        return row
    }
    func sendData(_ request: APIRequest<EmptyResponse>) async throws -> APIDataResponse {
        downloadPaths.append(request.path); downloadOrganizations.append(request.headers[BusinessHeaders.organizationId] ?? "")
        if let dataHandler { return try await dataHandler() }
        if let dataError { throw dataError }
        return data
    }
}

@MainActor
private final class ProformaDocumentHeld {
    let entered = XCTestExpectation(description: "Descarga suspendida")
    private var continuation: CheckedContinuation<APIDataResponse, Error>?
    func value() async throws -> APIDataResponse {
        try await withCheckedThrowingContinuation { continuation = $0; entered.fulfill() }
    }
    func resolve(_ value: APIDataResponse) { continuation?.resume(returning: value); continuation = nil }
}

private final class PreparedProformaDocumentRepository: BusinessProformasAPIRepository, @unchecked Sendable {
    let document: BusinessProformaDownloadedDocument
    init(apiClient: APIClient, document: BusinessProformaDownloadedDocument) {
        self.document = document; super.init(apiClient: apiClient)
    }
    override func downloadDocumentHtml(organizationId: String, proformaId: String) async throws -> BusinessProformaDownloadedDocument { document }
}

private final class ProformaDocumentForwardingResource: BusinessProformaDocumentResource {
    let document: BusinessProformaDownloadedDocument
    init(_ document: BusinessProformaDownloadedDocument) { self.document = document }
    var isAvailable: Bool { document.isAvailable }
    func discard() { document.discardTemporaryFile() }
}

private final class ProformaDocumentFailingFileManager: FileManager, @unchecked Sendable {
    override func setAttributes(_ attributes: [FileAttributeKey: Any], ofItemAtPath path: String) throws {
        throw CocoaError(.fileWriteNoPermission)
    }
}
