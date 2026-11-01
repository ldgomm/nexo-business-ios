import CryptoKit
import Darwin
import Foundation

enum BusinessProformaTemporaryDocuments {
    nonisolated static func write(data: Data, fileName: String, contentType: String,
                                  directory: URL, fileManager: FileManager = .default) throws -> BusinessProformaDownloadedDocument {
        try Task.checkCancellation()
        guard !data.isEmpty, directory.isFileURL, !fileName.isEmpty,
              fileName != ".", fileName != "..", !fileName.contains("/"), !fileName.contains("\\"),
              !fileName.utf8.contains(0) else {
            throw APIError.transport("No se recibió un documento local válido.")
        }
        let root = directory.standardizedFileURL.resolvingSymlinksInPath()
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        var folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        // The exclusive private directory is the ownership boundary for this one download.
        guard folder.path.withCString({ Darwin.mkdir($0, 0o700) }) == 0 else {
            throw APIError.transport("No fue posible preparar el documento local.")
        }
        let file = folder.appendingPathComponent(fileName, isDirectory: false)
        var handedOff = false
        defer {
            if !handedOff {
                file.path.withCString { _ = Darwin.unlink($0) }
                folder.path.withCString { _ = Darwin.rmdir($0) }
            }
        }
        var values = URLResourceValues(); values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        let resource = try BusinessProformaOwnedDocument(file: file, directory: folder, data: data)
        try Task.checkCancellation()
        let document = BusinessProformaDownloadedDocument(localURL: file, fileName: fileName,
            contentType: contentType, sizeBytes: data.count, resource: resource)
        handedOff = true
        return document
    }
}

private struct BusinessProformaFileIdentity: Sendable {
    let device: Int32
    let inode: UInt64
    let mode: UInt16
    let bytes: Int64

    nonisolated init(device: Int32, inode: UInt64, mode: UInt16, bytes: Int64) {
        self.device = device; self.inode = inode; self.mode = mode; self.bytes = bytes
    }
    nonisolated static func read(_ url: URL) -> BusinessProformaFileIdentity? {
        var value = stat()
        guard url.path.withCString({ Darwin.lstat($0, &value) }) == 0 else { return nil }
        return .init(device: Int32(value.st_dev), inode: UInt64(value.st_ino),
                     mode: UInt16(value.st_mode), bytes: Int64(value.st_size))
    }
    nonisolated var isRegular: Bool { mode & UInt16(S_IFMT) == UInt16(S_IFREG) }
    nonisolated var isDirectory: Bool { mode & UInt16(S_IFMT) == UInt16(S_IFDIR) }
    nonisolated func sameItem(as other: BusinessProformaFileIdentity) -> Bool {
        device == other.device && inode == other.inode && (mode & UInt16(S_IFMT)) == (other.mode & UInt16(S_IFMT))
    }
}

private final class BusinessProformaOwnedDocument: BusinessProformaDocumentResource, @unchecked Sendable {
    private let lock = NSLock()
    private let file: URL
    private let directory: URL
    private let fileIdentity: BusinessProformaFileIdentity
    private let directoryIdentity: BusinessProformaFileIdentity
    private let digest: Data
    nonisolated(unsafe) private var retired = false
    nonisolated(unsafe) private var removed = false

    nonisolated init(file: URL, directory: URL, data: Data) throws {
        guard let fileIdentity = BusinessProformaFileIdentity.read(file), fileIdentity.isRegular,
              let directoryIdentity = BusinessProformaFileIdentity.read(directory), directoryIdentity.isDirectory,
              fileIdentity.bytes == Int64(data.count) else {
            throw APIError.transport("No fue posible preparar el documento local.")
        }
        self.file = file; self.directory = directory
        self.fileIdentity = fileIdentity; self.directoryIdentity = directoryIdentity
        digest = Data(SHA256.hash(data: data))
    }
    nonisolated var isAvailable: Bool {
        lock.lock(); defer { lock.unlock() }; return !retired
    }
    nonisolated func discard() {
        lock.lock(); defer { lock.unlock() }
        retired = true
        guard !removed, let currentDirectory = BusinessProformaFileIdentity.read(directory),
              currentDirectory.isDirectory, currentDirectory.sameItem(as: directoryIdentity) else { return }
        if let currentFile = BusinessProformaFileIdentity.read(file) {
            // Never remove a replacement, symlink or file whose contents were changed.
            guard currentFile.isRegular, currentFile.sameItem(as: fileIdentity), currentFile.bytes == fileIdentity.bytes,
                  let data = try? Data(contentsOf: file), Data(SHA256.hash(data: data)) == digest else { return }
            guard file.path.withCString({ Darwin.unlink($0) }) == 0 else { return }
        }
        // rmdir only removes an empty directory; it never sweeps other files.
        directory.path.withCString { _ = Darwin.rmdir($0) }
        removed = true
    }
    deinit { discard() }
}

final class BusinessProformaDocumentLifetime: @unchecked Sendable {
    private let lock = NSLock()
    nonisolated(unsafe) private var document: BusinessProformaDownloadedDocument?

    nonisolated init() {}
    nonisolated func replace(with next: BusinessProformaDownloadedDocument?) {
        lock.lock(); let previous = document; document = next; lock.unlock()
        if previous?.id != next?.id { previous?.discardTemporaryFile() }
    }
    deinit { document?.discardTemporaryFile() }
}
