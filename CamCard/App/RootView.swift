import Combine
import SwiftUI

/// 名片夹首页：五态展示、加号菜单、搜索入口；未接入的入口显式提示。
struct RootView: View {

    let environment: AppEnvironment

    @StateObject private var screen: LibraryScreenModel
    @State private var isManualEntryPresented = false
    @State private var isTagManagerPresented = false
    @State private var captureRequest: CaptureRequest?
    @State private var pendingActionMessage: String?

    init(environment: AppEnvironment) {
        self.environment = environment
        _screen = StateObject(wrappedValue: LibraryScreenModel(environment: environment))
    }

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("名片夹")
                .searchable(
                    text: Binding(
                        get: { screen.query },
                        set: { screen.setQuery($0) }
                    ),
                    placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "搜索姓名、公司、职位、电话、邮箱"
                )
                .toolbar { toolbarContent }
                .alert(
                    "提示",
                    isPresented: Binding(
                        get: { pendingActionMessage != nil },
                        set: { newValue in
                            if !newValue {
                                pendingActionMessage = nil
                            }
                        }
                    )
                ) {
                    Button("知道了", role: .cancel) {
                        pendingActionMessage = nil
                    }
                } message: {
                    Text(pendingActionMessage ?? "")
                }
                .sheet(isPresented: $isManualEntryPresented) {
                    ManualEntryView(
                        mode: .create,
                        existing: nil,
                        environment: environment,
                        onFinished: { screen.reload() }
                    )
                }
                .sheet(isPresented: $isTagManagerPresented) {
                    TagManagerView(environment: environment) {
                        screen.reload()
                    }
                }
                .fullScreenCover(item: $captureRequest, onDismiss: { screen.reload() }) { request in
                    CaptureView(entry: request.entry, environment: environment)
                }
                .task { screen.loadIfNeeded() }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch screen.content {
        case .loading:
            ProgressView("正在加载名片…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .empty:
            EmptyLibraryView(
                onManualEntry: { isManualEntryPresented = true },
                onScan: { captureRequest = CaptureRequest(entry: .camera) }
            )

        case .cards:
            filteredList

        case .partiallyCorrupted:
            VStack(spacing: 0) {
                CorruptionBanner(count: screen.content.corruptedCount) {
                    screen.retry()
                }
                if screen.content.visibleCards.isEmpty {
                    Text("现有记录都无法读取，可尝试重新加载。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(24)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    filteredList
                }
            }

        case .failed(let message):
            FailureView(message: message) {
                screen.retry()
            }
        }
    }

    @ViewBuilder
    private var filteredList: some View {
        switch screen.searchState {
        case .noResults:
            NoResultsView {
                screen.clearFilter()
            }
        case .idle, .results:
            cardList(screen.displayCards)
        }
    }

    private func cardList(_ cards: [BusinessCard]) -> some View {
        List(cards) { card in
            NavigationLink {
                CardDetailView(card: card, environment: environment) {
                    screen.reload()
                }
            } label: {
                CardLibraryRow(card: card)
            }
            .accessibilityIdentifier("library.row.\(card.id.rawValue.uuidString)")
        }
        .listStyle(.plain)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarLeading) {
            Menu {
                Button {
                    screen.setTagFilter(nil)
                } label: {
                    Label("全部标签", systemImage: screen.tagFilter == nil ? "checkmark" : "tag")
                }
                .accessibilityIdentifier("library.tagFilter.all")

                if !screen.tags.isEmpty {
                    Divider()
                    ForEach(screen.tags, id: \.self) { tag in
                        Button {
                            screen.setTagFilter(tag)
                        } label: {
                            Label(tag, systemImage: screen.tagFilter == tag ? "checkmark" : "tag")
                        }
                        .accessibilityIdentifier("library.tagFilter.\(tag)")
                    }
                }

                Divider()
                Button {
                    isTagManagerPresented = true
                } label: {
                    Label("管理标签", systemImage: "tag.circle")
                }
                .accessibilityIdentifier("library.manageTags")
            } label: {
                Image(systemName: screen.tagFilter == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
            }
            .accessibilityLabel(screen.tagFilter.map { "标签筛选：\($0)" } ?? "标签筛选")
            .accessibilityIdentifier("library.tagFilterButton")
        }

        ToolbarItem(placement: .navigationBarTrailing) {
            Menu {
                Button {
                    isManualEntryPresented = true
                } label: {
                    Label("手动录入", systemImage: "square.and.pencil")
                }
                .accessibilityIdentifier("library.addManual")

                Button {
                    captureRequest = CaptureRequest(entry: .camera)
                } label: {
                    Label("扫描名片", systemImage: "camera")
                }
                .accessibilityIdentifier("library.addScan")

                Button {
                    captureRequest = CaptureRequest(entry: .photoLibrary)
                } label: {
                    Label("从相册导入", systemImage: "photo.on.rectangle")
                }
                .accessibilityIdentifier("library.addPhoto")
            } label: {
                Image(systemName: "plus")
            }
            .accessibilityLabel("添加名片")
            .accessibilityIdentifier("library.addButton")
        }
    }
}

/// 把可测的状态机桥接成 SwiftUI 可观察对象；界面只转发动作。
final class LibraryScreenModel: ObservableObject {

    @Published private(set) var content: LibraryContent = .loading
    @Published private(set) var query: String = ""
    @Published private(set) var tags: [String] = []
    @Published private(set) var searchState: LibrarySearchState = .idle
    @Published private(set) var displayCards: [BusinessCard] = []
    @Published private(set) var tagFilter: String?

    private let model: LibraryViewModel
    private var didLoad = false

    init(environment: AppEnvironment) {
        let model = LibraryViewModel(repository: environment.repository)
        self.model = model
        model.onChange = { [weak self] in
            guard let self else {
                return
            }
            self.content = self.model.content
            self.query = self.model.filter.query
            self.tagFilter = self.model.filter.tag
            self.tags = self.model.tags
            self.searchState = self.model.searchState
            self.displayCards = self.model.displayCards
        }
    }

    func loadIfNeeded() {
        guard !didLoad else {
            return
        }
        didLoad = true
        model.load()
    }

    func reload() {
        model.refresh()
    }

    func retry() {
        model.load()
    }

    func setQuery(_ text: String) {
        model.setQuery(text)
    }

    func setTagFilter(_ tag: String?) {
        model.setTagFilter(tag)
    }

    func clearFilter() {
        model.clearFilter()
    }
}

struct CardLibraryRow: View {

    let card: BusinessCard

    var body: some View {
        HStack(spacing: 12) {
            thumbnail
            VStack(alignment: .leading, spacing: 3) {
                Text(card.displayTitle)
                    .font(.headline)
                    .lineLimit(1)
                if let subtitle = card.displaySubtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let contact = card.displayPrimaryContact, contact != card.displayTitle {
                    Text(contact)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private var thumbnail: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(Color.secondary.opacity(0.15))
            .frame(width: 44, height: 44)
            .overlay {
                Image(systemName: card.hasImage ? "photo" : "person.crop.rectangle")
                    .foregroundStyle(.secondary)
            }
            .accessibilityHidden(true)
    }

    private var accessibilityText: String {
        var parts = [card.displayTitle]
        if let subtitle = card.displaySubtitle {
            parts.append(subtitle)
        }
        if let contact = card.displayPrimaryContact, contact != card.displayTitle {
            parts.append(contact)
        }
        return parts.joined(separator: "，")
    }
}

struct NoResultsView: View {

    let onClear: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("没有匹配的名片")
                .font(.headline)
            Text("换一个关键词，或清除标签筛选后再试。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("清除筛选", action: onClear)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("library.clearFilterButton")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("library.noResultsView")
    }
}

struct EmptyLibraryView: View {

    let onManualEntry: () -> Void
    let onScan: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "person.crop.rectangle.stack")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("暂无名片")
                .font(.title3.weight(.semibold))
            Text("拍摄、导入或手动录入的名片会出现在这里。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button(action: onScan) {
                Label("扫描第一张名片", systemImage: "camera")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("library.emptyScanButton")

            Button(action: onManualEntry) {
                Label("手动录入第一张名片", systemImage: "square.and.pencil")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("library.emptyAddButton")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct CorruptionBanner: View {

    let count: Int
    let onRetry: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text("有 \(count) 条记录无法读取，其他名片仍可查看。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Button("重新加载", action: onRetry)
                .font(.footnote)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.secondary.opacity(0.08))
        .accessibilityIdentifier("library.corruptionBanner")
    }
}

struct FailureView: View {

    let message: String
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("无法读取名片库")
                .font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("重试", action: onRetry)
                .buttonStyle(.bordered)
                .accessibilityIdentifier("library.retryButton")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("library.failureView")
    }
}

struct StartupErrorView: View {

    let message: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "externaldrive.badge.exclamationmark")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("无法初始化名片存储")
                .font(.headline)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("startup.errorView")
    }
}
