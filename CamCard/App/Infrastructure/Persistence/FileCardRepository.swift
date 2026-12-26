import Foundation

/// 文件型名片仓库：一张名片一个文件，文件即提交点。
///
/// 布局：`<root>/Cards/<id>.json`，信封内同时包含记录、两张图、识别证据，
/// 以及可选的校对轨迹（B10.1）。一次原子替换同时提交全部内容，
/// 因此不存在「名片与轨迹两次写」的跨文件不一致。
/// 旧 B10 的 `<root>/Reviews/<id>.json` 只作为兼容读取来源，写入时清理该 cardID 的副本。
public final class FileCardRepository: CardRepository {

    /// 当前信封版本。`verification` 是可选增量键，旧文件缺键即 nil，故不升版本。
    public static let currentSchemaVersion = 1

    private struct Envelope: Codable {
        let schemaVersion: Int
        let card: BusinessCard
        let verification: VerificationRecord?
    }

    private let rootURL: URL
    private let store: CardFileStore
    private let legacyReviews: VerificationArchiving?
    private let queue = DispatchQueue(label: "com.example.camcard.card-repository")
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(
        rootURL: URL,
        fileStore: CardFileStore = FileSystemCardFileStore(),
        legacyReviewStore: VerificationArchiving? = nil
    ) {
        self.rootURL = rootURL
        self.store = fileStore
        self.legacyReviews = legacyReviewStore ?? FileVerificationArchive(rootURL: rootURL, fileStore: fileStore)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // 秒级时间戳往返不丢精度，同时保持 JSON 可读。
        encoder.dateEncodingStrategy = .secondsSince1970
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        self.decoder = decoder
    }

    private var cardsDirectory: URL {
        rootURL.appendingPathComponent("Cards", isDirectory: true)
    }

    private func recordURL(for id: CardID) -> URL {
        cardsDirectory.appendingPathComponent("\(id.rawValue.uuidString).json")
    }

    // MARK: - CardRepository

    public func insert(_ card: BusinessCard) throws {
        try insert(card, verification: nil)
    }

    public func insert(_ card: BusinessCard, verification: VerificationRecord?) throws {
        try queue.sync {
            try validate(card)
            try validateTrace(verification, cardID: card.id)

            let data = try encode(card, verification: verification, operation: "insert")
            let url = recordURL(for: card.id)

            if store.fileExists(at: url) {
                let existing: Data
                do {
                    existing = try store.readData(at: url)
                } catch {
                    throw CardRepositoryError.readFailed(operation: "insert.compare", reason: describe(error))
                }
                // 逐字节相同 = 上一次已提交、调用方未收到结果；按幂等重试处理，不新增、不改字节。
                guard existing == data else {
                    throw CardRepositoryError.duplicateID(card.id)
                }
                try cleanupLegacyReview(cardID: card.id)
                return
            }

            try writeEnvelope(data, to: url, operation: "insert")
            try cleanupLegacyReview(cardID: card.id)
        }
    }

    public func update(_ card: BusinessCard) throws {
        try update(card, verification: nil)
    }

    public func update(_ card: BusinessCard, verification: VerificationRecord?) throws {
        try queue.sync {
            try validate(card)
            try validateTrace(verification, cardID: card.id)

            let url = recordURL(for: card.id)
            guard store.fileExists(at: url) else {
                throw CardRepositoryError.notFound(card.id)
            }
            // 同一串行临界区内先读取并校验原文件：损坏、版本未知或身份错配时绝不覆盖。
            let existing = try decodeEnvelope(at: url, identifier: card.id.rawValue.uuidString)
            if existing.card.recordSource == .scan, card.recordSource == .manual {
                throw CardRepositoryError.recordSourceDowngradeRejected(card.id)
            }

            let trace: VerificationRecord?
            if let verification {
                trace = verification
            } else if let inline = existing.verification {
                trace = inline
            } else {
                // 旧轨迹读取失败、损坏或标识错配必须在写盘前抛出：零写入、零清理。
                trace = try legacyReviews?.read(cardID: card.id)
            }
            try validateTrace(trace, cardID: card.id)
            if card.recordSource == .manual, trace != nil {
                throw CardRepositoryError.corruptedRecord(
                    identifier: card.id.rawValue.uuidString,
                    reason: "手录记录不应携带校对轨迹"
                )
            }

            let data = try encode(card, verification: trace, operation: "update")
            try writeEnvelope(data, to: url, operation: "update")
            try cleanupLegacyReview(cardID: card.id)
        }
    }

    public func card(id: CardID) throws -> BusinessCard? {
        try queue.sync {
            let url = recordURL(for: id)
            guard store.fileExists(at: url) else {
                return nil
            }
            return try decodeEnvelope(at: url, identifier: id.rawValue.uuidString).card
        }
    }

    public func verification(cardID: CardID) throws -> VerificationRecord? {
        try queue.sync {
            let url = recordURL(for: cardID)
            if store.fileExists(at: url) {
                let envelope = try decodeEnvelope(at: url, identifier: cardID.rawValue.uuidString)
                if let inline = envelope.verification {
                    return inline
                }
            }
            // B10 旧轨迹只读回退；不迁移、不删除，等写入或删除时清理。
            // 旧文件读取失败或损坏必须向上暴露，不得伪装成「没有轨迹」。
            return try legacyReviews?.read(cardID: cardID)
        }
    }

    public func snapshot() throws -> CardLibrarySnapshot {
        try queue.sync {
            guard store.fileExists(at: cardsDirectory) else {
                return CardLibrarySnapshot(cards: [], corrupted: [])
            }

            let urls: [URL]
            do {
                urls = try store.contentsOfDirectory(at: cardsDirectory)
            } catch {
                throw CardRepositoryError.readFailed(operation: "list", reason: describe(error))
            }

            var cards: [BusinessCard] = []
            var corrupted: [CorruptedCardRecord] = []

            for url in urls where url.pathExtension == "json" {
                let identifier = url.deletingPathExtension().lastPathComponent
                do {
                    cards.append(try decodeEnvelope(at: url, identifier: identifier).card)
                } catch {
                    corrupted.append(CorruptedCardRecord(identifier: identifier, reason: describe(error)))
                }
            }

            cards.sort { lhs, rhs in
                if lhs.createdAt == rhs.createdAt {
                    return lhs.id < rhs.id
                }
                return lhs.createdAt > rhs.createdAt
            }
            corrupted.sort { $0.identifier < $1.identifier }
            return CardLibrarySnapshot(cards: cards, corrupted: corrupted)
        }
    }

    public func delete(id: CardID) throws {
        try queue.sync {
            let url = recordURL(for: id)
            let cardExisted = store.fileExists(at: url)

            if cardExisted {
                do {
                    try store.removeItem(at: url)
                } catch {
                    throw CardRepositoryError.writeFailed(operation: "delete", reason: describe(error))
                }
            }

            // 存在性判断只看文件是否存在，不以「能否解码」代替，损坏副本也必须清理。
            let legacyExisted = legacyReviews?.contains(cardID: id) ?? false
            if legacyExisted {
                // 名片已到删除提交点；轨迹清理失败必须可诊断，重试时继续清理。
                try cleanupLegacyReview(cardID: id)
            }

            guard cardExisted || legacyExisted else {
                throw CardRepositoryError.notFound(id)
            }
        }
    }

    // MARK: - 内部实现

    private func validate(_ card: BusinessCard) throws {
        do {
            try card.validate()
        } catch let error as BusinessCardValidationError {
            throw CardRepositoryError.invalidCard(error)
        }
    }

    private func validateTrace(_ trace: VerificationRecord?, cardID: CardID) throws {
        guard let trace else {
            return
        }
        guard trace.cardID == cardID else {
            throw CardRepositoryError.verificationTraceMismatch(cardID: cardID, embeddedID: trace.cardID)
        }
    }

    private func encode(
        _ card: BusinessCard,
        verification: VerificationRecord?,
        operation: String
    ) throws -> Data {
        do {
            let envelope = Envelope(
                schemaVersion: Self.currentSchemaVersion,
                card: card,
                verification: verification
            )
            return try encoder.encode(envelope)
        } catch {
            throw CardRepositoryError.writeFailed(operation: "\(operation).encode", reason: describe(error))
        }
    }

    private func writeEnvelope(_ data: Data, to url: URL, operation: String) throws {
        do {
            try store.createDirectory(at: cardsDirectory)
        } catch {
            throw CardRepositoryError.writeFailed(operation: "\(operation).directory", reason: describe(error))
        }

#if DEBUG
        if UITestB25WriteFault.consume(.cardEnvelope) {
            throw CardRepositoryError.writeFailed(operation: operation, reason: "B25 注入：单信封提交前失败")
        }
#endif

        do {
            try store.writeAtomically(data, to: url)
        } catch {
            throw CardRepositoryError.writeFailed(operation: operation, reason: describe(error))
        }
    }

    private func cleanupLegacyReview(cardID: CardID) throws {
        guard let legacyReviews else {
            return
        }
        do {
            try legacyReviews.remove(cardID: cardID)
        } catch {
            throw CardRepositoryError.traceCleanupFailed(cardID: cardID, reason: describe(error))
        }
    }

    /// 解码并做五步校验：版本 → 身份 → 图像结构 → 领域约束 → 轨迹身份。
    /// 任一不满足即抛可诊断错误，绝不删除或覆盖原文件。
    private func decodeEnvelope(at url: URL, identifier: String) throws -> Envelope {
        let data: Data
        do {
            data = try store.readData(at: url)
        } catch {
            throw CardRepositoryError.readFailed(operation: "read", reason: describe(error))
        }

        let envelope: Envelope
        do {
            envelope = try decoder.decode(Envelope.self, from: data)
        } catch {
            throw CardRepositoryError.corruptedRecord(identifier: identifier, reason: "解码失败：\(describe(error))")
        }

        guard envelope.schemaVersion == Self.currentSchemaVersion else {
            throw CardRepositoryError.unsupportedSchemaVersion(
                identifier: identifier,
                found: envelope.schemaVersion,
                supported: Self.currentSchemaVersion
            )
        }

        let card = envelope.card

        guard identifier.uppercased() == card.id.rawValue.uuidString.uppercased() else {
            throw CardRepositoryError.identityMismatch(identifier: identifier, embeddedID: card.id)
        }

        if let images = card.images, !images.hasBothImages {
            throw CardRepositoryError.missingImage(card.id)
        }
        if card.recordSource == .scan, card.images == nil {
            throw CardRepositoryError.missingImage(card.id)
        }
        if card.recordSource == .manual, card.images != nil {
            throw CardRepositoryError.corruptedRecord(identifier: identifier, reason: "手录记录不应带图像")
        }

        do {
            try card.validate()
        } catch let error as BusinessCardValidationError {
            throw CardRepositoryError.corruptedRecord(identifier: identifier, reason: "领域校验失败：\(error.rawValue)")
        }

        if let trace = envelope.verification {
            guard trace.cardID == card.id else {
                throw CardRepositoryError.corruptedRecord(
                    identifier: identifier,
                    reason: "校对轨迹标识与名片不一致"
                )
            }
            guard card.recordSource == .scan else {
                throw CardRepositoryError.corruptedRecord(
                    identifier: identifier,
                    reason: "手录记录不应携带校对轨迹"
                )
            }
        }
        return envelope
    }

    private func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            return text
        }
        let nsError = error as NSError
        return "\(nsError.domain)#\(nsError.code): \(nsError.localizedDescription)"
    }
}
