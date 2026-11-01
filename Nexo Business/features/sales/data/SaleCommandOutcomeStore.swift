import Foundation
import CryptoKit
import Observation

// A local quarantine, not a receipt or a replay queue. All access is synchronous
// on MainActor so participating writers in this app process cannot claim the same sale.
@MainActor
@Observable
final class SaleCommandOutcomeStore {
    enum Command: String, Codable, Sendable { case confirm, cancel, edit, paymentSequence, receivableCollection, internalTicket, physicalSaleNote, electronicInvoice, electronicEmail, electronicReception, electronicAuthorization, electronicRide }
    enum StoreError: Error { case unavailable, unresolved, invalidRecord, ownerMismatch, staleRead }
    struct Snapshot: Equatable, Sendable {
        let owner: UUID?
        let isPending: Bool
    }
    // Frozen before a list GET, including sales whose identifiers are not yet known.
    // Only returned sale scopes are decoded and compared; unrelated records do not
    // invalidate the list. This is local coordination, not a server revision.
    struct ReadBoundary: Sendable, Equatable {
        fileprivate let records: [String: Data]
        fileprivate let unreadable: Set<String>
    }
    private struct Record: Codable, Equatable {
        let format: Int
        let scope: String
        let owner: UUID
        let command: Command
        let idempotencyKey: String
        let completed: Bool?
        let sequence: [SequenceStep]?
        init(format: Int, scope: String, owner: UUID, command: Command, idempotencyKey: String,
            completed: Bool?, sequence: [SequenceStep]? = nil) {
            self.format = format
            self.scope = scope
            self.owner = owner
            self.command = command
            self.idempotencyKey = idempotencyKey
            self.completed = completed
            self.sequence = sequence
        }
    }

    private let directory: URL?
    private let namespace: String
    private var generation: UInt64 = 0

    init(directory: URL?, namespace: String) {
        self.directory = directory
        self.namespace = namespace
    }

    static func live(namespace: String) -> SaleCommandOutcomeStore {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first?.appendingPathComponent("SaleCommandOutcomes", isDirectory: true)
        return SaleCommandOutcomeStore(directory: directory, namespace: namespace)
    }

    func isBlocked(organizationId: String, saleId: String) -> Bool {
        _ = generation // Shared native views observe claims and completions.
        do { return try snapshot(organizationId: organizationId, saleId: saleId).isPending }
        catch { return true } // Unreadable or unknown formats never mean "no command".
    }

    func readBoundary() throws -> ReadBoundary {
        _ = generation
        guard let directory, Self.valid(namespace) else { throw StoreError.unavailable }
        let files: [URL]
        do { files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return ReadBoundary(records: [:], unreadable: [])
        }
        var records: [String: Data] = [:]
        var unreadable: Set<String> = []
        for file in files where file.pathExtension == "json" {
            do { records[file.lastPathComponent] = try Data(contentsOf: file) }
            catch { unreadable.insert(file.lastPathComponent) }
        }
        return ReadBoundary(records: records, unreadable: unreadable)
    }

    func snapshot(organizationId: String, saleId: String, boundary: ReadBoundary? = nil) throws -> Snapshot {
        _ = generation
        guard let entry = try record(organizationId: organizationId, saleId: saleId, boundary: boundary) else {
            return Snapshot(owner: nil, isPending: false)
        }
        return Snapshot(owner: entry.owner, isPending: entry.completed != true)
    }

    @discardableResult
    func begin(organizationId: String, saleId: String, owner: UUID,
               command: Command, idempotencyKey: IdempotencyKey,
               expectedSnapshot: Snapshot? = nil) throws -> Snapshot {
        guard command != .paymentSequence, Self.valid(idempotencyKey.rawValue) else { throw StoreError.invalidRecord }
        let current = try snapshot(organizationId: organizationId, saleId: saleId)
        guard !current.isPending else { throw StoreError.unresolved }
        if let expectedSnapshot, current != expectedSnapshot { throw StoreError.staleRead }
        let url = try location(organizationId: organizationId, saleId: saleId)
        // Pending records retain the existing format; old unresolved records stay blocked.
        let pending = Record(format: 1, scope: url.deletingPathExtension().lastPathComponent,
            owner: owner, command: command, idempotencyKey: idempotencyKey.rawValue, completed: nil)
        try persist(pending, at: url)
        return Snapshot(owner: owner, isPending: true)
    }

    // Keep a completion stamp so a command cannot disappear between two reads.
    // This stamp is local coordination data, not an authoritative server receipt.
    @discardableResult
    func complete(organizationId: String, saleId: String, owner: UUID) throws -> Snapshot {
        guard let pending = try record(organizationId: organizationId, saleId: saleId),
              pending.owner == owner, pending.completed == nil else { throw StoreError.ownerMismatch }
        if pending.command == .paymentSequence {
            guard let steps = pending.sequence, steps.allSatisfy({ $0.state == .acknowledged }) else {
                throw StoreError.invalidRecord
            }
            let completed = Record(format: 3, scope: pending.scope, owner: pending.owner,
                command: pending.command, idempotencyKey: pending.idempotencyKey, completed: true, sequence: steps)
            try persist(completed, at: location(organizationId: organizationId, saleId: saleId))
            return Snapshot(owner: owner, isPending: false)
        }
        let completed = Record(format: 2, scope: pending.scope, owner: owner,
            command: pending.command, idempotencyKey: pending.idempotencyKey, completed: true)
        try persist(completed, at: location(organizationId: organizationId, saleId: saleId))
        return Snapshot(owner: owner, isPending: false)
    }

    enum StepKind: String, Codable, Sendable { case customer, payment, credit, document }
    struct StepIdentity: Codable, Equatable, Sendable {
        let kind: StepKind
        let idempotencyKey: String
        init(kind: StepKind, key: IdempotencyKey) {
            self.kind = kind
            self.idempotencyKey = key.rawValue
        }
    }
    private enum StepState: String, Codable { case prepared, dispatched, acknowledged }
    private struct SequenceStep: Codable, Equatable {
        let identity: StepIdentity
        let state: StepState
    }

    @discardableResult
    func beginSequence(organizationId: String, saleId: String, owner: UUID,
        steps: [StepIdentity], expectedSnapshot: Snapshot) throws -> Snapshot {
        guard Self.validSequence(steps) else { throw StoreError.invalidRecord }
        let current = try snapshot(organizationId: organizationId, saleId: saleId)
        guard !current.isPending else { throw StoreError.unresolved }
        guard current == expectedSnapshot else { throw StoreError.staleRead }
        let url = try location(organizationId: organizationId, saleId: saleId)
        let pending = Record(format: 3, scope: url.deletingPathExtension().lastPathComponent,
            owner: owner, command: .paymentSequence, idempotencyKey: steps[0].idempotencyKey,
            completed: nil, sequence: steps.map { SequenceStep(identity: $0, state: .prepared) })
        try persist(pending, at: url)
        return Snapshot(owner: owner, isPending: true)
    }

    func markSequenceStepDispatched(organizationId: String, saleId: String, owner: UUID,
        step: StepIdentity) throws {
        try transitionSequenceStep(organizationId: organizationId, saleId: saleId, owner: owner,
            step: step, from: .prepared, to: .dispatched)
    }

    func acknowledgeSequenceStep(organizationId: String, saleId: String, owner: UUID,
        step: StepIdentity) throws {
        try transitionSequenceStep(organizationId: organizationId, saleId: saleId, owner: owner,
            step: step, from: .dispatched, to: .acknowledged)
    }

    private func transitionSequenceStep(organizationId: String, saleId: String, owner: UUID,
        step: StepIdentity, from: StepState, to: StepState) throws {
        guard let pending = try record(organizationId: organizationId, saleId: saleId),
              pending.owner == owner, pending.command == .paymentSequence, pending.completed == nil,
              var steps = pending.sequence else { throw StoreError.ownerMismatch }
        guard let index = steps.firstIndex(where: { $0.identity == step }), steps[index].state == from,
              steps.prefix(index).allSatisfy({ $0.state == .acknowledged }),
              steps.dropFirst(index + 1).allSatisfy({ $0.state == .prepared }) else { throw StoreError.invalidRecord }
        steps[index] = SequenceStep(identity: step, state: to)
        let changed = Record(format: 3, scope: pending.scope, owner: owner, command: .paymentSequence,
            idempotencyKey: pending.idempotencyKey, completed: nil, sequence: steps)
        try persist(changed, at: location(organizationId: organizationId, saleId: saleId))
    }

    private static func validSequence(_ steps: [StepIdentity]) -> Bool {
        let kinds = steps.map(\.kind)
        let allowed: [[StepKind]] = [[.payment], [.credit], [.payment, .document],
            [.customer, .payment], [.customer, .credit], [.customer, .payment, .document]]
        return allowed.contains(kinds) && steps.allSatisfy { valid($0.idempotencyKey) }
            && Set(steps.map(\.idempotencyKey)).count == steps.count
    }

    private static func validSequenceRecord(_ entry: Record) -> Bool {
        guard entry.format == 3, entry.command == .paymentSequence,
              entry.completed == nil || entry.completed == true,
              let steps = entry.sequence, validSequence(steps.map(\.identity)),
              entry.idempotencyKey == steps.first?.identity.idempotencyKey else { return false }
        var reachedUnacknowledged = false
        var reachedPrepared = false
        var dispatched = false
        for step in steps {
            switch step.state {
            case .acknowledged:
                guard !reachedUnacknowledged else { return false }
            case .dispatched:
                guard !dispatched, !reachedPrepared else { return false }
                reachedUnacknowledged = true
                dispatched = true
            case .prepared:
                reachedUnacknowledged = true
                reachedPrepared = true
            }
        }
        return entry.completed != true || steps.allSatisfy { $0.state == .acknowledged }
    }

    private func persist(_ entry: Record, at url: URL) throws {
        var parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try parent.setResourceValues(values)
        let data = try JSONEncoder().encode(entry)
        // The caller cannot dispatch or publish completion before persistence succeeds.
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        generation &+= 1
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        guard try JSONDecoder().decode(Record.self, from: Data(contentsOf: url)) == entry else {
            throw StoreError.invalidRecord
        }
    }

    private func record(organizationId: String, saleId: String, boundary: ReadBoundary? = nil) throws -> Record? {
        let url = try location(organizationId: organizationId, saleId: saleId)
        let data: Data
        if let boundary {
            guard !boundary.unreadable.contains(url.lastPathComponent) else { throw StoreError.unavailable }
            guard let captured = boundary.records[url.lastPathComponent] else { return nil }
            data = captured
        } else {
            do { data = try Data(contentsOf: url) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        }
        let pending = try JSONDecoder().decode(Record.self, from: data)
        let legacy = ((pending.format == 1 && pending.completed == nil)
                || (pending.format == 2 && pending.completed == true))
            && pending.command != .paymentSequence && pending.sequence == nil
        guard legacy || Self.validSequenceRecord(pending) else { throw StoreError.invalidRecord }
        guard pending.scope == url.deletingPathExtension().lastPathComponent,
              Self.valid(pending.idempotencyKey) else { throw StoreError.invalidRecord }
        return pending
    }

    private func location(organizationId: String, saleId: String) throws -> URL {
        guard let directory, [namespace, organizationId, saleId].allSatisfy(Self.valid) else {
            throw StoreError.unavailable
        }
        // Length-safe encoding avoids ambiguous scope joins and raw IDs in filenames.
        // The scope intentionally spans branch, activity and signed-in user changes.
        let data = try JSONEncoder().encode([namespace, organizationId, saleId])
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest).appendingPathExtension("json")
    }

    // A creation has no sale ID yet. A separate four-element scope cannot collide
    // with the existing three-element sale scopes. It spans user/branch changes.
    private struct CreationRecord: Codable, Equatable {
        let format: Int
        let scope: String
        let owner: UUID
        let idempotencyKey: String
        let completed: Bool
    }

    func creationSnapshot(organizationId: String) throws -> Snapshot {
        _ = generation
        guard let entry = try creationRecord(organizationId: organizationId) else {
            return Snapshot(owner: nil, isPending: false)
        }
        return Snapshot(owner: entry.owner, isPending: !entry.completed)
    }

    func isCreationBlocked(organizationId: String) -> Bool {
        do { return try creationSnapshot(organizationId: organizationId).isPending }
        catch { return true }
    }

    @discardableResult
    func beginCreation(organizationId: String, owner: UUID, idempotencyKey: IdempotencyKey,
        expectedSnapshot: Snapshot) throws -> Snapshot {
        guard Self.valid(idempotencyKey.rawValue) else { throw StoreError.invalidRecord }
        let current = try creationSnapshot(organizationId: organizationId)
        guard !current.isPending else { throw StoreError.unresolved }
        guard current == expectedSnapshot else { throw StoreError.staleRead }
        let url = try creationLocation(organizationId: organizationId)
        let pending = CreationRecord(format: 1, scope: url.deletingPathExtension().lastPathComponent,
            owner: owner, idempotencyKey: idempotencyKey.rawValue, completed: false)
        try persistCreation(pending, at: url)
        return Snapshot(owner: owner, isPending: true)
    }

    // Local completion of this process's own response; not a recovery receipt.
    @discardableResult
    func completeCreation(organizationId: String, owner: UUID) throws -> Snapshot {
        guard let pending = try creationRecord(organizationId: organizationId),
              pending.owner == owner, !pending.completed else { throw StoreError.ownerMismatch }
        let completed = CreationRecord(format: 1, scope: pending.scope, owner: owner,
            idempotencyKey: pending.idempotencyKey, completed: true)
        try persistCreation(completed, at: creationLocation(organizationId: organizationId))
        return Snapshot(owner: owner, isPending: false)
    }

    private func creationRecord(organizationId: String) throws -> CreationRecord? {
        let url = try creationLocation(organizationId: organizationId)
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        let entry = try JSONDecoder().decode(CreationRecord.self, from: data)
        guard entry.format == 1, entry.scope == url.deletingPathExtension().lastPathComponent,
              Self.valid(entry.idempotencyKey) else { throw StoreError.invalidRecord }
        return entry
    }

    private func creationLocation(organizationId: String) throws -> URL {
        guard let directory, [namespace, organizationId].allSatisfy(Self.valid) else { throw StoreError.unavailable }
        let data = try JSONEncoder().encode([namespace, organizationId, "creation", "quickSale"])
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest).appendingPathExtension("json")
    }

    private func persistCreation(_ entry: CreationRecord, at url: URL) throws {
        var parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try parent.setResourceValues(values)
        let data = try JSONEncoder().encode(entry)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        generation &+= 1
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        guard try JSONDecoder().decode(CreationRecord.self, from: Data(contentsOf: url)) == entry else {
            throw StoreError.invalidRecord
        }
    }

    private static func valid(_ value: String) -> Bool {
        !value.isEmpty && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && value.rangeOfCharacter(from: .controlCharacters) == nil
    }
    // Proforma commands share one organization-wide local quarantine, including
    // creation and revision where the returned identifier can be new. No sale ID
    // is fabricated. The five-element scope is separate from sale and creation scopes.
    enum ProformaCommand: String, Codable, Sendable { case create, update, send, accept, reject, expire, revision, convert }
    private struct ProformaRecord: Codable, Equatable {
        let format: Int
        let scope: String
        let owner: UUID
        let idempotencyKey: String
        let command: ProformaCommand
        let proformaId: String?
        let completed: Bool
    }

    func proformaSnapshot(organizationId: String) throws -> Snapshot {
        _ = generation
        guard let entry = try proformaRecord(organizationId: organizationId) else {
            return Snapshot(owner: nil, isPending: false)
        }
        return Snapshot(owner: entry.owner, isPending: !entry.completed)
    }

    func isProformaBlocked(organizationId: String) -> Bool {
        do { return try proformaSnapshot(organizationId: organizationId).isPending }
        catch { return true }
    }

    @discardableResult
    func beginProforma(organizationId: String, owner: UUID, command: ProformaCommand,
        proformaId: String?, idempotencyKey: IdempotencyKey,
        expectedSnapshot: Snapshot) throws -> Snapshot {
        guard Self.valid(idempotencyKey.rawValue),
              command == .create ? proformaId == nil : proformaId.map(Self.valid) == true else { throw StoreError.invalidRecord }
        let current = try proformaSnapshot(organizationId: organizationId)
        guard !current.isPending else { throw StoreError.unresolved }
        guard current == expectedSnapshot else { throw StoreError.staleRead }
        let url = try proformaLocation(organizationId: organizationId)
        let pending = ProformaRecord(format: 1, scope: url.deletingPathExtension().lastPathComponent,
            owner: owner, idempotencyKey: idempotencyKey.rawValue, command: command, proformaId: proformaId, completed: false)
        try persistProforma(pending, at: url)
        return Snapshot(owner: owner, isPending: true)
    }

    // Local completion of this process's own response; not a recovery receipt.
    @discardableResult
    func completeProforma(organizationId: String, owner: UUID) throws -> Snapshot {
        guard let pending = try proformaRecord(organizationId: organizationId),
              pending.owner == owner, !pending.completed else { throw StoreError.ownerMismatch }
        let completed = ProformaRecord(format: 1, scope: pending.scope, owner: owner,
            idempotencyKey: pending.idempotencyKey, command: pending.command, proformaId: pending.proformaId, completed: true)
        try persistProforma(completed, at: proformaLocation(organizationId: organizationId))
        return Snapshot(owner: owner, isPending: false)
    }

    private func proformaRecord(organizationId: String) throws -> ProformaRecord? {
        let url = try proformaLocation(organizationId: organizationId)
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        let entry = try JSONDecoder().decode(ProformaRecord.self, from: data)
        guard entry.format == 1, entry.scope == url.deletingPathExtension().lastPathComponent,
              Self.valid(entry.idempotencyKey),
              entry.command == .create ? entry.proformaId == nil : entry.proformaId.map(Self.valid) == true else { throw StoreError.invalidRecord }
        return entry
    }

    private func proformaLocation(organizationId: String) throws -> URL {
        guard let directory, [namespace, organizationId].allSatisfy(Self.valid) else { throw StoreError.unavailable }
        let data = try JSONEncoder().encode([namespace, organizationId, "commands", "proformas", "organization"])
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest).appendingPathExtension("json")
    }

    private func persistProforma(_ entry: ProformaRecord, at url: URL) throws {
        var parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try parent.setResourceValues(values)
        let data = try JSONEncoder().encode(entry)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        generation &+= 1
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        guard try JSONDecoder().decode(ProformaRecord.self, from: Data(contentsOf: url)) == entry else {
            throw StoreError.invalidRecord
        }
    }

    // Cash is quarantined per organization and branch, including opening before
    // a session exists. It never shares a fabricated sale scope.
    enum CashCommand: String, Codable, Sendable { case open, movement, close }
    private struct CashRecord: Codable, Equatable {
        let format: Int
        let scope: String
        let owner: UUID
        let idempotencyKey: String
        let requestId: String
        let command: CashCommand
        let cashSessionId: String?
        let completed: Bool
    }

    func cashSnapshot(organizationId: String, branchId: String) throws -> Snapshot {
        _ = generation
        guard let entry = try cashRecord(organizationId: organizationId, branchId: branchId) else {
            return Snapshot(owner: nil, isPending: false)
        }
        return Snapshot(owner: entry.owner, isPending: !entry.completed)
    }

    func isCashBlocked(organizationId: String, branchId: String) -> Bool {
        do { return try cashSnapshot(organizationId: organizationId, branchId: branchId).isPending }
        catch { return true }
    }

    @discardableResult
    func beginCash(organizationId: String, branchId: String, owner: UUID, command: CashCommand,
        cashSessionId: String?, idempotencyKey: IdempotencyKey, requestId: String,
        expectedSnapshot: Snapshot) throws -> Snapshot {
        guard Self.valid(idempotencyKey.rawValue), Self.valid(requestId),
              command == .open ? cashSessionId == nil : cashSessionId.map(Self.valid) == true else { throw StoreError.invalidRecord }
        let current = try cashSnapshot(organizationId: organizationId, branchId: branchId)
        guard !current.isPending else { throw StoreError.unresolved }
        guard current == expectedSnapshot else { throw StoreError.staleRead }
        let url = try cashLocation(organizationId: organizationId, branchId: branchId)
        let pending = CashRecord(format: 1, scope: url.deletingPathExtension().lastPathComponent,
            owner: owner, idempotencyKey: idempotencyKey.rawValue, requestId: requestId, command: command, cashSessionId: cashSessionId, completed: false)
        try persistCash(pending, at: url)
        return Snapshot(owner: owner, isPending: true)
    }

    // Local completion of this process's own response; not a recovery receipt.
    @discardableResult
    func completeCash(organizationId: String, branchId: String, owner: UUID) throws -> Snapshot {
        guard let pending = try cashRecord(organizationId: organizationId, branchId: branchId),
              pending.owner == owner, !pending.completed else { throw StoreError.ownerMismatch }
        let completed = CashRecord(format: 1, scope: pending.scope, owner: owner,
            idempotencyKey: pending.idempotencyKey, requestId: pending.requestId, command: pending.command, cashSessionId: pending.cashSessionId, completed: true)
        try persistCash(completed, at: cashLocation(organizationId: organizationId, branchId: branchId))
        return Snapshot(owner: owner, isPending: false)
    }

    private func cashRecord(organizationId: String, branchId: String) throws -> CashRecord? {
        let url = try cashLocation(organizationId: organizationId, branchId: branchId)
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
        let entry = try JSONDecoder().decode(CashRecord.self, from: data)
        guard entry.format == 1, entry.scope == url.deletingPathExtension().lastPathComponent,
              Self.valid(entry.idempotencyKey), Self.valid(entry.requestId),
              entry.command == .open ? entry.cashSessionId == nil : entry.cashSessionId.map(Self.valid) == true else { throw StoreError.invalidRecord }
        return entry
    }

    private func cashLocation(organizationId: String, branchId: String) throws -> URL {
        guard let directory, [namespace, organizationId, branchId].allSatisfy(Self.valid) else { throw StoreError.unavailable }
        let data = try JSONEncoder().encode([namespace, organizationId, "commands", "cash", branchId])
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(digest).appendingPathExtension("json")
    }

    private func persistCash(_ entry: CashRecord, at url: URL) throws {
        var parent = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try parent.setResourceValues(values)
        let data = try JSONEncoder().encode(entry)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        generation &+= 1
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        guard try JSONDecoder().decode(CashRecord.self, from: Data(contentsOf: url)) == entry else {
            throw StoreError.invalidRecord
        }
    }

}
