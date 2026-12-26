import Combine
import SwiftUI
import UIKit

/// 详情：双图切换、全字段与多值、校对留档、系统组件调用、标签、备注、编辑与删除。
struct CardDetailView: View {

    let environment: AppEnvironment
    let onChanged: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    @StateObject private var screen: DetailScreenModel
    @StateObject private var tagScreen: DetailTagModel
    @StateObject private var exportScreen: ExportScreenModel
    @State private var isEditing = false
    @State private var isDeleteConfirmationPresented = false
    @State private var tagInput = ""
    @State private var actionMessage: String?
    @State private var shareItem: ExportShareItem?

    init(card: BusinessCard, environment: AppEnvironment, onChanged: @escaping () -> Void) {
        self.environment = environment
        self.onChanged = onChanged
        _screen = StateObject(wrappedValue: DetailScreenModel(cardID: card.id, environment: environment))
        _tagScreen = StateObject(wrappedValue: DetailTagModel(environment: environment))
        _exportScreen = StateObject(wrappedValue: ExportScreenModel(environment: environment))
    }

    var body: some View {
        content
            .navigationTitle(screen.card?.displayTitle ?? "名片详情")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbarContent }
            .task { screen.loadIfNeeded() }
            .sheet(isPresented: $isEditing, onDismiss: {
                screen.reload()
                onChanged()
            }) {
                if let card = screen.card {
                    ManualEntryView(
                        mode: .edit(card.id),
                        existing: card,
                        environment: environment,
                        onFinished: {
                            screen.reload()
                            onChanged()
                        }
                    )
                }
            }
            .confirmationDialog(
                "删除这张名片？",
                isPresented: $isDeleteConfirmationPresented,
                titleVisibility: .visible
            ) {
                Button("删除", role: .destructive) {
                    screen.delete()
                }
                .accessibilityIdentifier("detail.confirmDeleteButton")
                Button("取消", role: .cancel) {}
            } message: {
                Text("删除后该名片及其关联数据将被清理，其他名片不受影响。")
            }
            .alert(
                "提示",
                isPresented: Binding(
                    get: { actionMessage != nil },
                    set: { newValue in
                        if !newValue {
                            actionMessage = nil
                        }
                    }
                )
            ) {
                Button("知道了", role: .cancel) { actionMessage = nil }
            } message: {
                Text(actionMessage ?? "")
            }
            .sheet(item: $shareItem, onDismiss: {
                exportScreen.cleanUp()
                if let message = exportScreen.cleanupErrorMessage {
                    actionMessage = message
                }
            }) { item in
                ExportShareSheet(fileURL: item.url) { _ in
                    shareItem = nil
                }
            }
            .onChange(of: exportScreen.state) { _, newState in
                switch newState {
                case .ready(let url):
                    shareItem = ExportShareItem(url: url)
                case .failed(let message):
                    actionMessage = message
                case .idle, .preparing:
                    break
                }
            }
            .onChange(of: screen.state) { _, newState in
                if case .deleted = newState {
                    onChanged()
                    dismiss()
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch screen.state {
        case .loading:
            ProgressView("正在加载名片…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .failed(let message):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("无法读取该名片")
                    .font(.headline)
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("重试") { screen.reload() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("detail.retryButton")
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("detail.failureView")

        case .deleted:
            Text("该名片已删除。")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .loaded:
            loadedContent
        }
    }

    @ViewBuilder
    private var loadedContent: some View {
        if let card = screen.card {
            List {
                if let message = screen.deleteErrorMessage {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("detail.deleteError")
                        Button("重试删除") { screen.delete() }
                            .accessibilityIdentifier("detail.retryDeleteButton")
                    }
                }

                imageSection(card)
                contactSection(card)

                Section("其它") {
                    valueRow("备注", card.notes.finalValue, identifier: "detail.notes")
                    LabeledContent("来源", value: card.recordSource == .manual ? "手动录入" : "扫描")
                        .accessibilityIdentifier("detail.source")
                    if let createdAt = Self.dateFormatter.string(for: card.createdAt) {
                        LabeledContent("创建时间", value: createdAt)
                            .accessibilityIdentifier("detail.createdAt")
                    }
                }

                tagSection(card)
                traceSection
            }
        }
    }

    // MARK: - 图像

    @ViewBuilder
    private func imageSection(_ card: BusinessCard) -> some View {
        Section("图像") {
            if let notice = screen.imageNotice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("detail.imageNotice")
            }

            if card.recordSource == .scan, !screen.availableImages.isEmpty {
                Picker(
                    "图像切换",
                    selection: Binding(
                        get: { screen.selectedImage },
                        set: { screen.selectImage($0) }
                    )
                ) {
                    ForEach(screen.availableImages, id: \.rawValue) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("detail.imagePicker")

                if let data = screen.currentImageData, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .accessibilityLabel("名片\(screen.selectedImage.displayName)")
                        .accessibilityIdentifier(
                            screen.selectedImage == .original ? "detail.originalImage" : "detail.processedImage"
                        )
                }
            }
        }
    }

    // MARK: - 联系信息

    @ViewBuilder
    private func contactSection(_ card: BusinessCard) -> some View {
        Section("联系信息") {
            valueRow("姓名", card.name.finalValue, identifier: "detail.name")
            valueRow("公司", card.company.finalValue, identifier: "detail.company")
            valueRow("职位", card.jobTitle.finalValue, identifier: "detail.jobTitle")
            actionRows("手机", values: card.mobile.finalValues, kind: .phone, identifier: "detail.mobile")
            actionRows("办公电话", values: card.phone.finalValues, kind: .phone, identifier: "detail.phone")
            actionRows("传真", values: card.fax.finalValues, kind: .phone, identifier: "detail.fax")
            actionRows("邮箱", values: card.email.finalValues, kind: .email, identifier: "detail.email")
            if let website = card.website.finalValue, !isBlank(website) {
                Button {
                    perform(.website, value: website)
                } label: {
                    LabeledContent("网址", value: website)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .accessibilityLabel("网址 \(website)，打开")
                .accessibilityIdentifier("detail.website")
            } else {
                valueRow("网址", nil, identifier: "detail.website")
            }
            valueRow("地址", card.address.finalValue, identifier: "detail.address")
        }
    }

    @ViewBuilder
    private func actionRows(
        _ label: String,
        values: [String],
        kind: ContactActionKind,
        identifier: String
    ) -> some View {
        if values.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(label)
                Spacer(minLength: 12)
                Text("—").foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(identifier)
        } else {
            ForEach(values.indices, id: \.self) { index in
                let value = values[index]
                Button {
                    perform(kind, value: value)
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(label)
                        Spacer(minLength: 12)
                        Text(value)
                            .multilineTextAlignment(.trailing)
                            .foregroundStyle(.tint)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label) \(value)，\(kind == .phone ? "拨打" : "发送邮件")")
                .accessibilityIdentifier("\(identifier).\(index)")
            }
        }
    }

    // MARK: - 校对留档

    @ViewBuilder
    private var traceSection: some View {
        if let message = screen.traceErrorMessage {
            Section("识别留档") {
                Text("识别留档读取失败：\(message)")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("detail.traceError")
            }
        } else if let verification = screen.verification {
            Section("识别留档") {
                traceRow("部门", values: screen.traceValues(.department), identifier: "detail.department")
                traceRow("邮编", values: screen.traceValues(.postalCode), identifier: "detail.postalCode")

                ForEach(ContactFieldKey.allCases, id: \.self) { key in
                    let raw = screen.traceRawValues(key)
                    let final = screen.traceValues(key)
                    if !raw.isEmpty || !final.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(key.displayName)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Text("原值：\(raw.isEmpty ? "—" : raw.joined(separator: "、"))")
                            Text("终值：\(final.isEmpty ? "—" : final.joined(separator: "、"))")
                        }
                        .font(.footnote)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("detail.trace.\(key.rawValue)")
                    }
                }

                if let savedAt = Self.dateFormatter.string(for: verification.savedAt) {
                    LabeledContent("校对保存时间", value: savedAt)
                        .font(.footnote)
                        .accessibilityIdentifier("detail.traceSavedAt")
                }
            }
        }
    }

    @ViewBuilder
    private func traceRow(_ label: String, values: [String], identifier: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
            Spacer(minLength: 12)
            Text(values.isEmpty ? "—" : values.joined(separator: "、"))
                .foregroundStyle(values.isEmpty ? .secondary : .primary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - 标签

    @ViewBuilder
    private func tagSection(_ card: BusinessCard) -> some View {
        Section("标签") {
            if card.tags.isEmpty {
                Text("暂无标签")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("detail.tags")
            } else {
                ForEach(card.tags, id: \.self) { tag in
                    HStack {
                        Text(tag)
                            .accessibilityIdentifier("detail.tag.\(tag)")
                        Spacer(minLength: 12)
                        Button {
                            tagScreen.detach(tag, from: card) { _ in
                                screen.reload()
                                onChanged()
                            }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("移除标签 \(tag)")
                        .accessibilityIdentifier("detail.tag.remove.\(tag)")
                    }
                }
            }

            HStack {
                TextField("新标签", text: $tagInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("detail.tagField")
                Button("添加") {
                    let value = tagInput
                    tagScreen.attach(value, to: card) { outcome in
                        if outcome == .added || outcome == .alreadyPresent {
                            tagInput = ""
                        }
                        screen.reload()
                        onChanged()
                    }
                }
                .disabled(tagInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("detail.addTagButton")
            }

            if let message = tagScreen.errorMessage {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("detail.tagError")
            }
        }
    }

    // MARK: - 工具栏

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigationBarTrailing) {
            Button("编辑") { isEditing = true }
                .disabled(!isLoaded)
                .accessibilityIdentifier("detail.editButton")
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            Button {
                guard let card = screen.card else {
                    return
                }
                exportScreen.prepare(cardID: card.id)
            } label: {
                Image(systemName: "square.and.arrow.up")
            }
            .accessibilityLabel("导出联系人")
            .disabled(!isLoaded || exportScreen.isPreparing)
            .accessibilityIdentifier("detail.exportButton")
        }
        ToolbarItem(placement: .navigationBarTrailing) {
            Button {
                isDeleteConfirmationPresented = true
            } label: {
                Image(systemName: "trash")
            }
            .accessibilityLabel("删除名片")
            .disabled(!isLoaded || screen.isDeleting)
            .accessibilityIdentifier("detail.deleteButton")
        }
    }

    private var isLoaded: Bool {
        if case .loaded = screen.state {
            return true
        }
        return false
    }

    // MARK: - 辅助

    private func perform(_ kind: ContactActionKind, value: String) {
        switch screen.contactLink(for: kind, value: value) {
        case .success(let url):
            openURL(url) { accepted in
                if !accepted {
                    actionMessage = "此设备无法打开\(kind.displayName)链接。"
                }
            }
        case .failure(let error):
            actionMessage = error.errorDescription
        }
    }

    @ViewBuilder
    private func valueRow(_ label: String, _ value: String?, identifier: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
            Spacer(minLength: 12)
            if let value, !isBlank(value) {
                Text(value)
                    .multilineTextAlignment(.trailing)
            } else {
                Text("—").foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private func isBlank(_ value: String) -> Bool {
        value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_Hans_CN")
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()
}

/// 详情状态桥接：界面只转发动作。
final class DetailScreenModel: ObservableObject {

    @Published private(set) var state: CardDetailState = .loading
    @Published private(set) var card: BusinessCard?
    @Published private(set) var verification: VerificationRecord?
    @Published private(set) var traceErrorMessage: String?
    @Published private(set) var selectedImage: CardImageKind = .original
    @Published private(set) var isDeleting = false
    @Published private(set) var deleteErrorMessage: String?

    private let model: CardDetailViewModel
    private var didLoad = false

    init(cardID: CardID, environment: AppEnvironment) {
        let model = CardDetailViewModel(cardID: cardID, repository: environment.repository)
        self.model = model
        model.onChange = { [weak self] in
            guard let self else {
                return
            }
            self.state = self.model.state
            self.card = self.model.card
            self.verification = self.model.verification
            self.traceErrorMessage = self.model.traceErrorMessage
            self.selectedImage = self.model.selectedImage
            self.isDeleting = self.model.isDeleting
            self.deleteErrorMessage = self.model.deleteErrorMessage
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
        model.reload()
    }

    func selectImage(_ kind: CardImageKind) {
        model.selectImage(kind)
    }

    func delete() {
        model.delete()
    }

    func contactLink(for kind: ContactActionKind, value: String) -> Result<URL, ContactLinkError> {
        model.contactLink(for: kind, value: value)
    }

    var imageNotice: String? { model.imageNotice }
    var availableImages: [CardImageKind] { model.availableImages }
    var currentImageData: Data? { model.currentImageData }

    func traceValues(_ key: ContactFieldKey) -> [String] {
        model.traceValues(key)
    }

    func traceRawValues(_ key: ContactFieldKey) -> [String] {
        model.traceRawValues(key)
    }
}

/// 详情内的导出状态桥接：准备、分享与清理都只转发给状态机。
final class ExportScreenModel: ObservableObject {

    @Published private(set) var state: CardExportState = .idle
    @Published private(set) var cleanupErrorMessage: String?

    private let model: CardExportViewModel

    init(environment: AppEnvironment) {
        let model = CardExportViewModel(
            repository: environment.repository,
            store: FileVCardExportStore()
        )
        self.model = model
        model.onChange = { [weak self] in
            guard let self else {
                return
            }
            self.state = self.model.state
            self.cleanupErrorMessage = self.model.cleanupErrorMessage
        }
    }

    var isPreparing: Bool {
        model.isPreparingNow
    }

    func prepare(cardID: CardID) {
        model.prepare(cardID: cardID)
    }

    func cleanUp() {
        model.cleanUp()
    }
}

/// 分享面板的 item 包装：同一文件 URL 作为稳定标识。
private struct ExportShareItem: Identifiable {

    let url: URL

    var id: URL {
        url
    }
}

/// 详情内的标签操作桥接。
final class DetailTagModel: ObservableObject {

    @Published private(set) var errorMessage: String?

    private let model: TagLibraryViewModel

    init(environment: AppEnvironment) {
        let model = TagLibraryViewModel(repository: environment.repository)
        self.model = model
        model.onChange = { [weak self] in
            guard let self else {
                return
            }
            self.errorMessage = self.model.lastError
        }
    }

    func attach(_ tag: String, to card: BusinessCard, completion: @escaping (TagMutationOutcome) -> Void) {
        model.attach(tag, to: card) { outcome in
            completion(outcome)
        }
    }

    func detach(_ tag: String, from card: BusinessCard, completion: @escaping (TagMutationOutcome) -> Void) {
        model.detach(tag, from: card) { outcome in
            completion(outcome)
        }
    }
}
