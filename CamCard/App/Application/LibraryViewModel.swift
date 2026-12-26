import Foundation

/// 名片夹的五种界面状态：读失败与空库必须区分，损坏不得被当成空库。
public enum LibraryContent: Equatable {
    case loading
    case empty
    case cards([BusinessCard])
    case partiallyCorrupted(cards: [BusinessCard], corruptedCount: Int)
    case failed(message: String)

    /// 可展示的健康记录；非列表态为空。
    public var visibleCards: [BusinessCard] {
        switch self {
        case .cards(let cards):
            return cards
        case .partiallyCorrupted(let cards, _):
            return cards
        case .loading, .empty, .failed:
            return []
        }
    }

    public var corruptedCount: Int {
        switch self {
        case .partiallyCorrupted(_, let count):
            return count
        default:
            return 0
        }
    }

    public var isFirstLaunchEmpty: Bool {
        if case .empty = self {
            return true
        }
        return false
    }
}

/// 列表筛选条件：关键词与标签同时生效；两者都不为空时取交集。
public struct LibraryFilter: Equatable {

    public var query: String
    public var tag: String?

    public init(query: String = "", tag: String? = nil) {
        self.query = query
        self.tag = tag
    }

    public var isActive: Bool {
        !CardSearch.normalize(query).isEmpty || tag != nil
    }
}

/// 搜索态：只有「库里本来有记录但筛选为空」才是无结果，空库与读取失败另由内容态表达。
public enum LibrarySearchState: Equatable {

    case idle
    case results(count: Int)
    case noResults
}

/// 名片夹状态机：读取在后台、更新回主线程；所有显示判断都收敛在这里，便于测试。
public final class LibraryViewModel {

    public private(set) var content: LibraryContent = .loading
    public var onChange: (() -> Void)?

    /// 当前筛选条件；刷新与编辑后保持不变，不因列表重建被清空。
    public private(set) var filter = LibraryFilter()
    /// 标签目录：已加载记录标签的并集。
    public private(set) var tags: [String] = []

    /// 最近一次成功加载的健康记录；搜索只在这份内存数据上过滤，不再读盘。
    private var loadedCards: [BusinessCard] = []

    private let repository: CardRepository
    private let dispatcher: ActionDispatching
    private var loadGeneration = 0

    public init(repository: CardRepository, dispatcher: ActionDispatching = MainQueueDispatcher()) {
        self.repository = repository
        self.dispatcher = dispatcher
    }

    /// 经筛选后的展示记录；未筛选时与内容态一致。
    public var displayCards: [BusinessCard] {
        CardSearch.filter(loadedCards, query: filter.query, tag: filter.tag)
    }

    public var isFiltering: Bool {
        filter.isActive
    }

    public var searchState: LibrarySearchState {
        guard filter.isActive else {
            return .idle
        }
        switch content {
        case .cards, .partiallyCorrupted:
            let count = displayCards.count
            return count == 0 ? .noResults : .results(count: count)
        case .loading, .empty, .failed:
            return .idle
        }
    }

    /// 后台读取后可能变化的标签目录在刷新时重建，筛选中的标签若已不存在则清除。
    public func setQuery(_ text: String) {
        guard filter.query != text else {
            return
        }
        filter.query = text
        onChange?()
    }

    public func setTagFilter(_ tag: String?) {
        guard filter.tag != tag else {
            return
        }
        filter.tag = tag
        onChange?()
    }

    public func clearFilter() {
        guard filter.isActive else {
            return
        }
        filter = LibraryFilter()
        onChange?()
    }

    /// 首次加载与主动重试。
    public func load() {
        loadGeneration += 1
        let generation = loadGeneration
        content = .loading
        onChange?()

        dispatcher.performInBackground { [weak self] in
            guard let self else {
                return
            }
            let result = Result { try self.repository.snapshot() }
            self.dispatcher.performOnMain { [weak self] in
                guard let self else {
                    return
                }
                guard generation == self.loadGeneration else {
                    return
                }
                switch result {
                case .success(let snapshot):
                    self.content = Self.makeContent(from: snapshot)
                    self.reloadDerivedState()
                case .failure(let error):
                    self.content = .failed(message: Self.describe(error))
                    self.loadedCards = []
                    self.tags = []
                }
                self.onChange?()
            }
        }
    }

    /// 加载结果落地后派生内存记录与标签目录；筛选条件保持。
    private func reloadDerivedState() {
        loadedCards = content.visibleCards
        tags = CardSearch.tagCatalog(from: loadedCards)
        if let tag = filter.tag, !tags.contains(tag) {
            filter.tag = nil
        }
    }

    /// 保存成功后的刷新：语义上只读列表，不再写库。
    public func refresh() {
        load()
    }

    static func makeContent(from snapshot: CardLibrarySnapshot) -> LibraryContent {
        let sorted = snapshot.cards.sorted { lhs, rhs in
            if lhs.createdAt == rhs.createdAt {
                return lhs.id < rhs.id
            }
            return lhs.createdAt > rhs.createdAt
        }
        if !snapshot.corrupted.isEmpty {
            return .partiallyCorrupted(cards: sorted, corruptedCount: snapshot.corrupted.count)
        }
        return sorted.isEmpty ? .empty : .cards(sorted)
    }

    static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            return text
        }
        return (error as NSError).localizedDescription
    }
}

// MARK: - 降级展示（纯函数，View 不再自行判断）

extension BusinessCard {

    public var displayTitle: String {
        if let value = Self.nonBlank(name.finalValue) {
            return value
        }
        if let value = Self.nonBlank(company.finalValue) {
            return value
        }
        if let value = Self.nonBlank(jobTitle.finalValue) {
            return value
        }
        if let value = displayPrimaryContact {
            return value
        }
        return "未命名名片"
    }

    public var displaySubtitle: String? {
        let parts = [Self.nonBlank(company.finalValue), Self.nonBlank(jobTitle.finalValue)].compactMap { $0 }
        let filtered = parts.filter { $0 != displayTitle }
        return filtered.isEmpty ? nil : filtered.joined(separator: " · ")
    }

    public var displayPrimaryContact: String? {
        for field in [mobile, phone, fax, email] {
            for value in field.finalValues {
                if let nonBlank = Self.nonBlank(value) {
                    return nonBlank
                }
            }
        }
        return Self.nonBlank(website.finalValue)
    }

    /// 手录记录没有图片：列表用界面图标占位，存储里仍无图。
    public var hasImage: Bool {
        images != nil
    }

    private static func nonBlank(_ value: String?) -> String? {
        guard let value else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
