import Foundation

/// 详情页可切换的两张图。
public enum CardImageKind: String, CaseIterable, Equatable {

    case original
    case processed

    public var displayName: String {
        switch self {
        case .original:
            return "原图"
        case .processed:
            return "处理图"
        }
    }
}

public enum CardDetailState: Equatable {

    case loading
    case loaded
    case deleted
    case failed(message: String)
}

/// 详情状态机：加载名片与校对轨迹、切换双图、删除记录；打开系统组件只做校验。
public final class CardDetailViewModel {

    public private(set) var state: CardDetailState = .loading
    public private(set) var card: BusinessCard?
    public private(set) var verification: VerificationRecord?
    /// 轨迹读取失败时的可见提示；此时名片仍可查看与编辑。
    public private(set) var traceErrorMessage: String?
    public private(set) var selectedImage: CardImageKind = .original
    public private(set) var isDeleting = false
    public private(set) var deleteErrorMessage: String?

    public var onChange: (() -> Void)?
    public var onDeleted: (() -> Void)?

    private let cardID: CardID
    private let repository: CardRepository
    private let dispatcher: ActionDispatching
    private var generation = 0

    public init(
        cardID: CardID,
        repository: CardRepository,
        dispatcher: ActionDispatching = MainQueueDispatcher()
    ) {
        self.cardID = cardID
        self.repository = repository
        self.dispatcher = dispatcher
    }

    // MARK: - 加载

    public func load() {
        generation += 1
        let current = generation
        state = .loading
        onChange?()

        dispatcher.performInBackground { [weak self] in
            guard let self else {
                return
            }
            let cardResult = Result { try self.repository.card(id: self.cardID) }
            var trace: VerificationRecord?
            var traceFailure: String?
            var card: BusinessCard?
            var loadFailure: String?

            switch cardResult {
            case .success(let value):
                card = value
                if value == nil {
                    loadFailure = "该名片不存在，可能已被删除。"
                } else {
                    do {
                        trace = try self.repository.verification(cardID: self.cardID)
                    } catch {
                        traceFailure = Self.describe(error)
                    }
                }
            case .failure(let error):
                loadFailure = Self.describe(error)
            }

            self.dispatcher.performOnMain { [weak self] in
                guard let self, current == self.generation else {
                    return
                }
                self.verification = trace
                self.traceErrorMessage = traceFailure
                self.card = card
                if let loadFailure {
                    self.state = .failed(message: loadFailure)
                } else {
                    self.selectedImage = .original
                    self.state = .loaded
                }
                self.onChange?()
            }
        }
    }

    /// 编辑成功后的刷新：只重读数据，不重置筛选或删除状态。
    public func reload() {
        guard state != .deleted else {
            return
        }
        load()
    }

    // MARK: - 图像

    /// 扫描记录且双图完整时才提供切换；手录记录没有图像。
    public var availableImages: [CardImageKind] {
        guard let card, card.recordSource == .scan, let images = card.images, images.hasBothImages else {
            return []
        }
        return CardImageKind.allCases
    }

    public var imageNotice: String? {
        guard let card else {
            return nil
        }
        if card.recordSource == .manual {
            return "手动录入的记录没有图片。"
        }
        guard let images = card.images, images.hasBothImages else {
            return "扫描记录的图像缺失，无法核对原名片。"
        }
        return nil
    }

    public func selectImage(_ kind: CardImageKind) {
        guard availableImages.contains(kind) else {
            return
        }
        selectedImage = kind
        onChange?()
    }

    public var currentImageData: Data? {
        guard let images = card?.images, images.hasBothImages else {
            return nil
        }
        switch selectedImage {
        case .original:
            return images.originalImage
        case .processed:
            return images.processedImage
        }
    }

    // MARK: - 留档字段

    public var hasTrace: Bool {
        verification != nil
    }

    /// 轨迹中某字段的终值（部门、邮编等不进入 BusinessCard 的字段）。
    public func traceValues(_ key: ContactFieldKey) -> [String] {
        verification?.field(key)?.finalValues ?? []
    }

    public func traceRawValues(_ key: ContactFieldKey) -> [String] {
        verification?.field(key)?.rawValues ?? []
    }

    // MARK: - 系统组件

    public func contactLink(for kind: ContactActionKind, value: String) -> Result<URL, ContactLinkError> {
        ContactLink.url(for: kind, value: value)
    }

    // MARK: - 删除

    /// 二次确认由界面负责；这里只执行一次删除，失败保留记录并报告。
    public func delete() {
        guard !isDeleting, state != .deleted else {
            return
        }
        isDeleting = true
        deleteErrorMessage = nil
        onChange?()

        generation += 1
        let current = generation
        dispatcher.performInBackground { [weak self] in
            guard let self else {
                return
            }
            let result = Result { try self.repository.delete(id: self.cardID) }
            self.dispatcher.performOnMain { [weak self] in
                guard let self, current == self.generation else {
                    return
                }
                self.isDeleting = false
                switch result {
                case .success:
                    self.state = .deleted
                    self.card = nil
                    self.verification = nil
                    self.onChange?()
                    self.onDeleted?()
                case .failure(let error):
                    self.deleteErrorMessage = Self.describe(error)
                    self.onChange?()
                }
            }
        }
    }

    static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            return text
        }
        return (error as NSError).localizedDescription
    }
}
