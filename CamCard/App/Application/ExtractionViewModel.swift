import Foundation

// MARK: - 存档协议

/// 抽取结果存档：与 OCR 原文、两图共用同一会话目录，但独立成文件。
public protocol ExtractionArchiving {

    func storeExtraction(_ extraction: ContactExtraction, sessionID: UUID) throws -> URL
    func readExtraction(sessionID: UUID) -> ContactExtraction?
    func removeExtraction(sessionID: UUID)
}

// MARK: - 问题与状态

public enum ExtractionIssue: Error, Equatable {

    case extractionFailed(message: String)
    case archiveFailed(message: String)

    public var message: String {
        switch self {
        case .extractionFailed(let message):
            return "字段抽取失败：\(message)"
        case .archiveFailed(let message):
            return "抽取结果保存失败：\(message)"
        }
    }

    /// 纯规则与存档失败都可原地重试；原图、处理图与原文不受影响。
    public var isRetryable: Bool {
        true
    }
}

extension ExtractionIssue: LocalizedError {

    public var errorDescription: String? {
        message
    }
}

public enum ExtractionState: Equatable {

    case idle
    case extracting
    case succeeded(ContactExtraction)
    case failed(ExtractionIssue)
    case cancelled

    public var extraction: ContactExtraction? {
        if case .succeeded(let extraction) = self {
            return extraction
        }
        return nil
    }

    public var isBusy: Bool {
        self == .extracting
    }

    public var canRetry: Bool {
        if case .failed(let issue) = self {
            return issue.isRetryable
        }
        return false
    }
}

// MARK: - 状态机

/// 抽取会话：消费 B08 的 `RecognizedCardScan`，纯规则抽取 + 会话存档。
/// 不写名片记录，不修改原文与两图；返回改图与放弃的文件清理分别处理。
public final class ExtractionViewModel {

    public private(set) var state: ExtractionState = .idle
    public private(set) var archiveURL: URL?
    public var onChange: (() -> Void)?

    public let scan: RecognizedCardScan

    public var sessionID: UUID {
        scan.sessionID
    }

    private let extractor: CardExtracting
    private let archiver: ExtractionArchiving
    private let sessionStore: ScanSessionStoring
    private let rectifiedStorage: RectifiedImageStoring
    private var generation = 0

    public init(
        scan: RecognizedCardScan,
        extractor: CardExtracting = FieldExtractor(),
        archiver: ExtractionArchiving,
        sessionStore: ScanSessionStoring,
        rectifiedStorage: RectifiedImageStoring
    ) {
        self.scan = scan
        self.extractor = extractor
        self.archiver = archiver
        self.sessionStore = sessionStore
        self.rectifiedStorage = rectifiedStorage
    }

    public func start() {
        guard state == .idle else {
            return
        }
        run()
    }

    public func retry() {
        guard state.canRetry else {
            return
        }
        run()
    }

    private func run() {
        generation += 1
        let current = generation
        archiveURL = nil
        state = .extracting
        onChange?()

        let result: Result<ContactExtraction, ExtractionIssue>
        do {
            let extraction = try extractor.extract(scan.evidence)
            guard extraction.rawText == scan.evidence.rawText else {
                throw ExtractionIssue.extractionFailed(message: "抽取结果改写了原始文本。")
            }
            let url = try archiver.storeExtraction(extraction, sessionID: scan.sessionID)
            guard let readBack = archiver.readExtraction(sessionID: scan.sessionID), readBack == extraction else {
                throw ExtractionIssue.archiveFailed(message: "抽取结果写入后读回不一致。")
            }
            archiveURL = url
            result = .success(extraction)
        } catch let issue as ExtractionIssue {
            result = .failure(issue)
        } catch {
            result = .failure(.extractionFailed(message: Self.describe(error)))
        }

        guard current == generation else {
            return
        }
        switch result {
        case .success(let extraction):
            state = .succeeded(extraction)
        case .failure(let issue):
            state = .failed(issue)
        }
        onChange?()
    }

    /// 返回校正：移除本次抽取存档并作废旧结果；两图与 OCR 原文的清理由 OCR 会话负责。
    public func invalidateForAdjustment() {
        generation += 1
        archiver.removeExtraction(sessionID: scan.sessionID)
        archiveURL = nil
        state = .cancelled
        onChange?()
    }

    /// 最终放弃：只按本会话 ID 清理两图、OCR 原文与抽取存档，不影响其他会话。
    public func abandon() {
        generation += 1
        archiver.removeExtraction(sessionID: scan.sessionID)
        sessionStore.removeEvidence(sessionID: scan.sessionID)
        sessionStore.remove(sessionID: scan.sessionID)
        rectifiedStorage.remove(sessionID: scan.sessionID)
        archiveURL = nil
        state = .cancelled
        onChange?()
    }

    private static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            return text
        }
        return (error as NSError).localizedDescription
    }
}
