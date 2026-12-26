import Foundation

/// 校对轨迹存档：`<root>/Reviews/<cardID>.json`，与名片同一 cardID，写入失败即拒绝保存。
/// 独立于 `Cards/`，避免被列表扫描当作名片解码。
public final class FileVerificationArchive: VerificationArchiving {

    private let rootURL: URL
    private let fileStore: CardFileStore
    private let queue = DispatchQueue(label: "com.example.camcard.verification-archive")
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(rootURL: URL, fileStore: CardFileStore = FileSystemCardFileStore()) {
        self.rootURL = rootURL
        self.fileStore = fileStore

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder
    }

    private var reviewsDirectory: URL {
        rootURL.appendingPathComponent("Reviews", isDirectory: true)
    }

    private func recordURL(for cardID: CardID) -> URL {
        reviewsDirectory.appendingPathComponent("\(cardID.rawValue.uuidString).json")
    }

    public func store(_ record: VerificationRecord) throws -> URL {
        try queue.sync {
            try fileStore.createDirectory(at: reviewsDirectory)
            let data = try encoder.encode(record)
            let url = recordURL(for: record.cardID)
            try fileStore.writeAtomically(data, to: url)
            return url
        }
    }

    public func read(cardID: CardID) throws -> VerificationRecord? {
        try queue.sync {
            let url = recordURL(for: cardID)
            guard fileStore.fileExists(at: url) else {
                return nil
            }

            let data: Data
            do {
                data = try fileStore.readData(at: url)
            } catch {
                throw CardRepositoryError.readFailed(
                    operation: "legacy-trace.read",
                    reason: describe(error)
                )
            }

            let record: VerificationRecord
            do {
                record = try decoder.decode(VerificationRecord.self, from: data)
            } catch {
                throw CardRepositoryError.corruptedRecord(
                    identifier: cardID.rawValue.uuidString,
                    reason: "旧轨迹解码失败：\(describe(error))"
                )
            }

            guard record.cardID == cardID else {
                throw CardRepositoryError.verificationTraceMismatch(
                    cardID: cardID,
                    embeddedID: record.cardID
                )
            }
            return record
        }
    }

    public func contains(cardID: CardID) -> Bool {
        queue.sync {
            fileStore.fileExists(at: recordURL(for: cardID))
        }
    }

    public func remove(cardID: CardID) throws {
        try queue.sync {
            let url = recordURL(for: cardID)
            guard fileStore.fileExists(at: url) else {
                return
            }
            try fileStore.removeItem(at: url)
        }
    }

    private func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            return text
        }
        let nsError = error as NSError
        return "\(nsError.domain)#\(nsError.code): \(nsError.localizedDescription)"
    }
}
