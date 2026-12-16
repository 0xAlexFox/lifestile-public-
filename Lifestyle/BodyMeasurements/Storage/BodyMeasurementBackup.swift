import CryptoKit
import Foundation
import PDFKit

enum BodyMeasurementBackupError: Error, Equatable {
    case invalidRecoveryCode
    case invalidArchive, unsupportedVersion, archiveTooLarge
}

/// Portable recovery key. Keep it separately from the encrypted archive; never log it.
struct BodyMeasurementBackupKey {
    private let key: SymmetricKey

    init() { key = SymmetricKey(size: .bits256) }

    init(recoveryCode: String) throws {
        guard let bytes = Data(base64Encoded: recoveryCode), bytes.count == 32 else {
            throw BodyMeasurementBackupError.invalidRecoveryCode
        }
        key = SymmetricKey(data: bytes)
    }

    var recoveryCode: String { key.withUnsafeBytes { Data($0).base64EncodedString() } }

    func seal(_ plaintext: Data, authenticating header: Data) throws -> Data? {
        try AES.GCM.seal(plaintext, using: key, authenticating: header).combined
    }

    func open(_ combined: Data, authenticating header: Data) throws -> Data {
        let sealed = try AES.GCM.SealedBox(combined: combined)
        return try AES.GCM.open(sealed, using: key, authenticating: header)
    }
}

struct BodyMeasurementArchiveEntry: Codable, Equatable, Sendable {
    let measurement: BodyMeasurement
    let originalPDF: Data

    func validate() throws {
        try measurement.validate()
        guard originalPDF.count <= InBodyPDFSource.maximumBytes,
              InBodyPDFSource.fingerprint(originalPDF) == measurement.pdfSHA256,
              let document = try? InBodyPDFSource.open(originalPDF), document.pageCount == 1 else {
            throw BodyMeasurementStoreError.invalidPDF
        }
    }
}

/// Independent authenticated envelope. Body archives and training archives have different headers.
enum BodyMeasurementBackup {
    private static let magic = Data("LIFESTYLE-BODY-BACKUP".utf8)
    private static let version: UInt8 = 1
    private static let header = magic + Data([version])
    private static let maximumArchiveBytes = 64 * 1024 * 1024
    static let maximumPDFBytes = 45 * 1024 * 1024 // Keep room for base64, metadata and the envelope.

    private struct Payload: Codable {
        let schemaVersion: Int
        let entries: [BodyMeasurementArchiveEntry]
    }

    static func export(_ entries: [BodyMeasurementArchiveEntry], key: BodyMeasurementBackupKey) throws -> Data {
        try validate(entries)
        let plaintext = try JSONEncoder().encode(Payload(schemaVersion: 1, entries: entries))
        guard plaintext.count <= maximumArchiveBytes - header.count - 28 else {
            throw BodyMeasurementBackupError.archiveTooLarge
        }
        guard let combined = try key.seal(plaintext, authenticating: header) else {
            throw BodyMeasurementBackupError.invalidArchive
        }
        return header + combined
    }

    static func decode(_ archive: Data, key: BodyMeasurementBackupKey) throws -> [BodyMeasurementArchiveEntry] {
        guard archive.count <= maximumArchiveBytes else { throw BodyMeasurementBackupError.archiveTooLarge }
        guard archive.count >= header.count + 28, archive.prefix(magic.count) == magic else {
            throw BodyMeasurementBackupError.invalidArchive
        }
        guard archive[archive.index(archive.startIndex, offsetBy: magic.count)] == version else {
            throw BodyMeasurementBackupError.unsupportedVersion
        }
        let payload: Payload
        do {
            let plaintext = try key.open(Data(archive.dropFirst(header.count)), authenticating: header)
            payload = try JSONDecoder().decode(Payload.self, from: plaintext)
        } catch {
            throw BodyMeasurementBackupError.invalidArchive
        }
        guard payload.schemaVersion == 1 else { throw BodyMeasurementBackupError.unsupportedVersion }
        try validate(payload.entries)
        return payload.entries
    }

    private static func validate(_ entries: [BodyMeasurementArchiveEntry]) throws {
        var ids = Set<UUID>()
        var fingerprints = Set<String>()
        var remaining = maximumPDFBytes
        for entry in entries {
            guard entry.originalPDF.count <= remaining else { throw BodyMeasurementBackupError.archiveTooLarge }
            remaining -= entry.originalPDF.count
            guard ids.insert(entry.measurement.id).inserted,
                  fingerprints.insert(entry.measurement.pdfSHA256).inserted else {
                throw BodyMeasurementBackupError.invalidArchive
            }
            do { try entry.validate() }
            catch { throw BodyMeasurementBackupError.invalidArchive }
        }
    }
}
