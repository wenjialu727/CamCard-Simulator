import Foundation

/// 标签增删结果：空白、重复与写入失败分开，界面可分别提示。
public enum TagMutationOutcome: Equatable {

    case added
    case removed
    case blank
    case alreadyPresent
    case notPresent
    case failed(message: String)
}

/// 跨卡删除标签的报告：失败卡片保留原标签，可重试。
public struct TagDeletionReport: Equatable {

    public let tag: String
    public let removedCardIDs: [CardID]
    public let failedCardIDs: [CardID]

    public init(tag: String, removedCardIDs: [CardID], failedCardIDs: [CardID]) {
        self.tag = tag
        self.removedCardIDs = removedCardIDs
        self.failedCardIDs = failedCardIDs
    }

    public var isComplete: Bool {
        failedCardIDs.isEmpty
    }
}

/// 标签能力：目录来自各名片标签的并集，不新增独立存储文件。
///
/// 删除标签只解除关联：逐张 `update` 移除标签，名片本身不动；
/// 任一张失败不中断其余，失败卡片保留原标签并可在重试时继续处理。
public final class TagLibraryViewModel {

    public private(set) var tags: [String] = []
    public private(set) var isWorking = false
    public private(set) var lastError: String?

    public var onChange: (() -> Void)?

    private let repository: CardRepository
    private let dispatcher: ActionDispatching

    public init(repository: CardRepository, dispatcher: ActionDispatching = MainQueueDispatcher()) {
        self.repository = repository
        self.dispatcher = dispatcher
    }

    /// 重新派生标签目录：读取在后台，结果回主线程。
    public func load() {
        dispatcher.performInBackground { [weak self] in
            guard let self else {
                return
            }
            let result = Result { try self.repository.snapshot() }
            self.dispatcher.performOnMain { [weak self] in
                guard let self else {
                    return
                }
                switch result {
                case .success(let snapshot):
                    self.tags = CardSearch.tagCatalog(from: snapshot.cards)
                    self.lastError = nil
                case .failure(let error):
                    self.lastError = CardDetailViewModel.describe(error)
                }
                self.onChange?()
            }
        }
    }

    /// 创建或添加标签：去首尾空白、拒绝空白、同卡精确去重。
    /// 以后台读取到的最新记录为准，避免用过期快照覆盖其他修改。
    public func attach(_ text: String, to card: BusinessCard, completion: ((TagMutationOutcome) -> Void)? = nil) {
        let tag = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tag.isEmpty else {
            completion?(.blank)
            return
        }

        dispatcher.performInBackground { [weak self] in
            guard let self else {
                return
            }
            let outcome: TagMutationOutcome
            do {
                guard let current = try self.repository.card(id: card.id) else {
                    outcome = .failed(message: "要修改的名片不存在，可能已被删除")
                    self.finish(outcome, tag: tag) { completion?($0) }
                    return
                }
                if current.tags.contains(tag) {
                    outcome = .alreadyPresent
                } else {
                    var updated = current
                    updated.addTag(tag)
                    try self.repository.update(updated)
                    outcome = .added
                }
            } catch {
                outcome = .failed(message: CardDetailViewModel.describe(error))
            }
            self.finish(outcome, tag: tag) { completion?($0) }
        }
    }

    /// 只从这一张名片解除关联；同样以最新记录为准。
    public func detach(_ tag: String, from card: BusinessCard, completion: ((TagMutationOutcome) -> Void)? = nil) {
        dispatcher.performInBackground { [weak self] in
            guard let self else {
                return
            }
            let outcome: TagMutationOutcome
            do {
                guard let current = try self.repository.card(id: card.id) else {
                    outcome = .failed(message: "要修改的名片不存在，可能已被删除")
                    self.finish(outcome, tag: tag) { completion?($0) }
                    return
                }
                if !current.tags.contains(tag) {
                    outcome = .notPresent
                } else {
                    var updated = current
                    updated.removeTag(tag)
                    try self.repository.update(updated)
                    outcome = .removed
                }
            } catch {
                outcome = .failed(message: CardDetailViewModel.describe(error))
            }
            self.finish(outcome, tag: tag) { completion?($0) }
        }
    }

    private func finish(
        _ outcome: TagMutationOutcome,
        tag: String? = nil,
        completion: @escaping (TagMutationOutcome) -> Void
    ) {
        dispatcher.performOnMain { [weak self] in
            guard let self else {
                return
            }
            switch outcome {
            case .added:
                if let tag, !self.tags.contains(tag) {
                    self.tags = (self.tags + [tag]).sorted()
                }
                self.lastError = nil
            case .removed, .blank, .alreadyPresent, .notPresent:
                self.lastError = nil
            case .failed(let message):
                self.lastError = message
            }
            self.onChange?()
            completion(outcome)
        }
    }

    /// 删除标签：解除全部关联，不删除任何名片；部分失败可重试。
    public func deleteTagEverywhere(_ tag: String, completion: ((TagDeletionReport) -> Void)? = nil) {
        guard !isWorking else {
            return
        }
        isWorking = true
        lastError = nil
        onChange?()

        dispatcher.performInBackground { [weak self] in
            guard let self else {
                return
            }
            var removed: [CardID] = []
            var failed: [CardID] = []
            var failureMessage: String?

            let snapshotResult = Result { try self.repository.snapshot() }
            switch snapshotResult {
            case .success(let snapshot):
                for card in snapshot.cards where card.tags.contains(tag) {
                    var updated = card
                    updated.removeTag(tag)
                    do {
                        try self.repository.update(updated)
                        removed.append(card.id)
                    } catch {
                        failed.append(card.id)
                        failureMessage = CardDetailViewModel.describe(error)
                    }
                }
            case .failure(let error):
                failureMessage = CardDetailViewModel.describe(error)
            }

            let report = TagDeletionReport(tag: tag, removedCardIDs: removed, failedCardIDs: failed)

            self.dispatcher.performOnMain { [weak self] in
                guard let self else {
                    return
                }
                self.isWorking = false
                self.lastError = failureMessage
                if report.isComplete {
                    self.tags.removeAll { $0 == tag }
                }
                self.onChange?()
                completion?(report)
            }
        }
    }
}
