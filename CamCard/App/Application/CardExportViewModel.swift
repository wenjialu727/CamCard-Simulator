import Foundation

public enum CardExportState: Equatable {

    case idle
    case preparing
    case ready(URL)
    case failed(message: String)
}

/// 导出状态机：读取仓库最新记录、生成 vCard、写入唯一临时文件、清理与重试。
public final class CardExportViewModel {

    public private(set) var state: CardExportState = .idle
    public private(set) var cleanupErrorMessage: String?
    public var onChange: (() -> Void)?

    private let repository: CardRepository
    private let store: VCardExportStoring
    private let dispatcher: ActionDispatching
    private var isPreparing = false
    private var generation = 0
#if DEBUG
    private var evidenceCardID: CardID?
#endif

    public init(
        repository: CardRepository,
        store: VCardExportStoring,
        dispatcher: ActionDispatching = MainQueueDispatcher()
    ) {
        self.repository = repository
        self.store = store
        self.dispatcher = dispatcher
    }

    public var isPreparingNow: Bool {
        isPreparing
    }

    /// 导出准备：进行中重复调用直接忽略；失败后可再次调用来重试。
    public func prepare(cardID: CardID) {
        guard !isPreparing else {
            return
        }

        // 上一次已生成但尚未清理的文件先清理；清理失败不影响本次使用新目录。
        if case .ready(let previous) = state {
            do {
                try store.removeTemporaryVCard(at: previous)
                cleanupErrorMessage = nil
            } catch {
                cleanupErrorMessage = Self.describe(error)
            }
        }

#if DEBUG
        evidenceCardID = cardID
#endif
        isPreparing = true
        state = .preparing
        onChange?()

        generation += 1
        let current = generation

        dispatcher.performInBackground { [weak self] in
            guard let self else {
                return
            }
            let result = Result { () throws -> URL in
                guard let card = try self.repository.card(id: cardID) else {
                    throw VCardExportError.cardNotFound(cardID)
                }
                let document = try VCardExporter.makeVCard(for: card)
                let url = try self.store.writeTemporaryVCard(
                    document.data,
                    contactName: card.name.finalValue ?? ""
                )
#if DEBUG
                do {
                    try UITestVCardExportEvidence.captureIfRequested(cardID: cardID, sourceURL: url)
                } catch {
                    try? self.store.removeTemporaryVCard(at: url)
                    throw error
                }
#endif
                return url
            }

            self.dispatcher.performOnMain { [weak self] in
                guard let self, current == self.generation else {
                    return
                }
                self.isPreparing = false
                switch result {
                case .success(let url):
                    self.state = .ready(url)
                case .failure(let error):
                    self.state = .failed(message: Self.describe(error))
                }
                self.onChange?()
            }
        }
    }

    /// 分享完成、取消或失败后调用：删除临时文件，不触碰名片记录。
    public func cleanUp() {
        guard case .ready(let url) = state else {
            return
        }
        do {
            try store.removeTemporaryVCard(at: url)
            cleanupErrorMessage = nil
            state = .idle
#if DEBUG
            if let evidenceCardID {
                try UITestVCardExportEvidence.recordCleanupIfRequested(
                    cardID: evidenceCardID,
                    sourceURL: url
                )
            }
#endif
        } catch {
            cleanupErrorMessage = Self.describe(error)
        }
        onChange?()
    }

    static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            return text
        }
        return (error as NSError).localizedDescription
    }
}
