import Combine
import Foundation
import SwiftUI
import UIKit

/// 人工校对页：8 必需字段可编辑、4 可选字段保留，多值可追加/改/删。
/// 展示原图、处理图与 OCR 来源；字段级标疑带原因与行号。只有显式「保存」才写库。
struct VerificationView: View {

    let scan: RecognizedCardScan
    let extraction: ContactExtraction
    let environment: AppEnvironment
    let onSaved: () -> Void

    @StateObject private var screen: VerificationScreenModel
    @State private var isConfirmingAbandon = false
    @State private var didLeaveExplicitly = false
    @State private var newValues: [String: String] = [:]
    /// 失败提示的模态副本：页面可能停在底部，内联错误会落在视口之外。
    @State private var presentedError: String?
    // 关闭弹窗及键盘焦点变化不应清除仍需用户处理的失败原因。
    @State private var lastSaveError: String?
    @Environment(\.dismiss) private var dismiss

    init(
        scan: RecognizedCardScan,
        extraction: ContactExtraction,
        environment: AppEnvironment,
        onSaved: @escaping () -> Void
    ) {
        self.scan = scan
        self.extraction = extraction
        self.environment = environment
        self.onSaved = onSaved
        let model = VerificationScreenModel(scan: scan, extraction: extraction, environment: environment)
        model.onSaved = { _ in onSaved() }
        _screen = StateObject(wrappedValue: model)
    }

    var body: some View {
        content
            .navigationTitle("人工校对")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .toolbar { toolbarContent }
            .alert("放弃本次扫描？", isPresented: $isConfirmingAbandon) {
                Button("放弃", role: .destructive) {
                    didLeaveExplicitly = true
                    screen.abandon()
#if DEBUG
                    UITestB25Evidence.event("verification-abandoned", ["sessionID": scan.sessionID.uuidString])
#endif
                    dismiss()
                }
                Button("继续校对", role: .cancel) {}
            } message: {
                Text("本次校对内容不会保存；会话内的原图、处理图、OCR 原文与抽取结果会被清理。")
            }
            .alert("保存未能完成", isPresented: Binding(
                get: { presentedError != nil },
                set: { newValue in
                    if !newValue {
                        presentedError = nil
                    }
                }
            )) {
                Button("知道了", role: .cancel) { presentedError = nil }
            } message: {
                Text(presentedError ?? "")
            }
            .onChange(of: screen.errorMessage) { _, message in
                // 错误出现即弹模态，保证从页面底部触发保存时也能看到；内联提示保留供回看。
                guard let message else {
                    return
                }
                lastSaveError = message
                presentedError = message
            }
            .onChange(of: screen.draft) { _, _ in
                lastSaveError = nil
            }
            .onDisappear {
                guard !didLeaveExplicitly else {
                    return
                }
                screen.handlePageDisappear()
            }
    }

    // MARK: 框架

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("返回上一步") {
                leaveToPreviousStep()
            }
            .accessibilityIdentifier("verification.backButton")
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("保存") {
                lastSaveError = nil
                screen.save()
            }
            .disabled(!screen.canSave)
            .accessibilityIdentifier("verification.saveButton")
        }
    }

    private var content: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                statusBanner
                imagesSection
                summary
                fieldSection(
                    title: "必需字段",
                    identifier: "verification.requiredFields",
                    keys: ContactFieldKey.requiredKeys
                )
                fieldSection(
                    title: "可选字段",
                    identifier: "verification.optionalFields",
                    keys: ContactFieldKey.optionalKeys
                )
                rawTextSection
                actionSection
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder
    private var statusBanner: some View {
        if let message = screen.errorMessage ?? lastSaveError {
            Text(message)
                .font(.footnote)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("verification.errorMessage")
        }
        if screen.isSaving {
            HStack(spacing: 8) {
                ProgressView()
                Text("正在保存…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("verification.savingView")
        }
    }

    private var imagesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("原图与处理图")
                .font(.headline)
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("原图")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ProcessedImageView(data: scan.originalImageData)
                        .frame(maxHeight: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .accessibilityIdentifier("verification.originalImage")
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("实际送 OCR 的处理图")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ProcessedImageView(data: scan.processedImageData)
                        .frame(maxHeight: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .accessibilityIdentifier("verification.processedImage")
                }
            }
        }
    }

    private var summary: some View {
        let valuedCount = screen.draft.fields.filter { !$0.isEmpty }.count
        return Text(
            "已修改 \(screen.draft.editedFieldCount) 项 · 待核对 \(screen.draft.unresolvedFlagCount) 处 · "
                + "有值字段 \(valuedCount)/12"
        )
        .font(.caption)
        .foregroundStyle(.secondary)
        .accessibilityIdentifier("verification.summary")
    }

    private func fieldSection(
        title: String,
        identifier: String,
        keys: [ContactFieldKey]
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.headline)
                .accessibilityIdentifier(identifier)
            ForEach(keys, id: \.self) { key in
                fieldRow(key)
                Divider()
            }
        }
    }

    // MARK: 字段

    private func fieldRow(_ key: ContactFieldKey) -> some View {
        let field = screen.field(key)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(key.displayName)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("verification.field.\(key.rawValue)")
                Spacer()
                Text(field.summaryOrigin.displayName)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("verification.origin.\(key.rawValue)")
            }

            if key.isMultiValued {
                multiValueEditor(key: key, field: field)
            } else {
                TextField("未识别", text: singleBinding(key))
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(keyboard(for: key))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("verification.field.\(key.rawValue).value")
            }

            if !field.sourceLineIndices.isEmpty {
                Text("来源第 \(field.sourceLineIndices.map(String.init).joined(separator: "、")) 行")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("verification.sourceLines.\(key.rawValue)")
            }

            if !field.rawValues.isEmpty, field.summaryOrigin != .recognized {
                Text("识别原值：\(field.rawValues.joined(separator: " / "))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("verification.rawValue.\(key.rawValue)")
            }

            if !field.flags.isEmpty {
                flagsView(key: key, flags: field.flags)
            }

            if field.summaryOrigin == .edited || field.summaryOrigin == .cleared {
                Button("撤销本字段修改") {
                    screen.revert(key)
                }
                .font(.caption)
                .accessibilityIdentifier("verification.revert.\(key.rawValue)")
            }
        }
        .padding(.vertical, 4)
    }

    private func multiValueEditor(key: ContactFieldKey, field: VerificationFieldDraft) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if field.values.isEmpty {
                Text("未识别")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("verification.emptyValue.\(key.rawValue)")
            }
            ForEach(field.values.indices, id: \.self) { index in
                HStack(spacing: 8) {
                    TextField("值", text: multiBinding(key, index: index))
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(keyboard(for: key))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("verification.field.\(key.rawValue).value.\(index)")
                    Button {
                        screen.remove(key, at: index)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("删除\(key.displayName)第 \(index + 1) 条")
                    .accessibilityIdentifier("verification.field.\(key.rawValue).remove.\(index)")
                }
            }
            HStack(spacing: 8) {
                TextField("添加一条\(key.displayName)", text: newValueBinding(key))
                    .textFieldStyle(.roundedBorder)
                    .keyboardType(keyboard(for: key))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("verification.field.\(key.rawValue).newValue")
                Button("添加") {
                    if screen.append(key, text: newValues[key.rawValue] ?? "") {
                        newValues[key.rawValue] = ""
                    }
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("verification.field.\(key.rawValue).append")
            }
        }
    }

    private func flagsView(key: ContactFieldKey, flags: [FieldReviewFlag]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(flags.indices, id: \.self) { index in
                let flag = flags[index]
                let advisory = flag.kind == .ambiguity && extraction.field(key).ambiguities == [.unlabeledGuess]
                    && flags.count == 1
                Label {
                    Text(flag.accessibilityDescription)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: flag.isResolved ? "checkmark.circle" : (advisory ? "info.circle" : "exclamationmark.triangle"))
                }
                .foregroundStyle(flag.isResolved || advisory ? Color.secondary : Color.orange)
                .accessibilityLabel(flag.accessibilityDescription)
                .accessibilityIdentifier("verification.flag.\(key.rawValue).\(index)")
            }
        }
    }

    private var rawTextSection: some View {
        DisclosureGroup("OCR 原文（逐行只读）") {
            VStack(alignment: .leading, spacing: 4) {
                if extraction.rawLines.isEmpty {
                    Text("（引擎返回 0 行）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                ForEach(extraction.rawLines, id: \.index) { line in
                    HStack(alignment: .top, spacing: 8) {
                        Text(String(format: "%02d", line.index))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Text(line.text.isEmpty ? "（空行）" : line.text)
                            .font(.footnote)
                            .textSelection(.enabled)
                        if let confidence = line.confidence {
                            Text(String(format: "%.2f", confidence))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding(.top, 4)
        }
        .font(.footnote)
        .accessibilityIdentifier("verification.rawText")
    }

    private var actionSection: some View {
        VStack(spacing: 10) {
            Button {
                lastSaveError = nil
                screen.save()
            } label: {
                Label("保存名片", systemImage: "tray.and.arrow.down")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!screen.canSave)
            .accessibilityIdentifier("verification.saveBottomButton")

            Button("返回上一步") {
                leaveToPreviousStep()
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("verification.backBottomButton")

            Button("放弃本次扫描") {
                isConfirmingAbandon = true
            }
            .buttonStyle(.bordered)
            .foregroundStyle(.red)
            .accessibilityIdentifier("verification.abandonButton")

            Text("保存前不会写入名片夹；「返回上一步」保留本次校对，放弃或侧滑退出会清理本次会话。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("verification.footnote")
        }
    }

    // MARK: 绑定

    private func singleBinding(_ key: ContactFieldKey) -> Binding<String> {
        Binding(
            get: { screen.field(key).values.first?.finalValue ?? "" },
            set: { text in
                if (screen.field(key).values.first?.finalValue ?? "") != text {
                    screen.update(key, text: text)
                }
            }
        )
    }

    private func multiBinding(_ key: ContactFieldKey, index: Int) -> Binding<String> {
        Binding(
            get: {
                let values = screen.field(key).values
                return index < values.count ? (values[index].finalValue ?? "") : ""
            },
            set: { text in
                let values = screen.field(key).values
                guard values.indices.contains(index), (values[index].finalValue ?? "") != text else { return }
                screen.update(key, at: index, text: text)
            }
        )
    }

    private func newValueBinding(_ key: ContactFieldKey) -> Binding<String> {
        Binding(
            get: { newValues[key.rawValue] ?? "" },
            set: { newValues[key.rawValue] = $0 }
        )
    }

    private func keyboard(for key: ContactFieldKey) -> UIKeyboardType {
        switch key {
        case .mobile, .phone, .fax:
            return .phonePad
        case .email:
            return .emailAddress
        case .website:
            return .URL
        default:
            return .default
        }
    }

    private func leaveToPreviousStep() {
        didLeaveExplicitly = true
        screen.prepareForPreviousStep()
#if DEBUG
        UITestB25Evidence.event("verification-previous-step", ["sessionID": scan.sessionID.uuidString])
#endif
        dismiss()
    }
}

// MARK: - 桥接

final class VerificationScreenModel: ObservableObject {

    @Published private(set) var state: VerificationState
    @Published private(set) var draft: VerificationDraft
    @Published private(set) var savedCard: BusinessCard?

    var onSaved: ((BusinessCard) -> Void)?

    private let model: VerificationViewModel

    init(scan: RecognizedCardScan, extraction: ContactExtraction, environment: AppEnvironment) {
        let store = FileScanSessionStore()
        let model = VerificationViewModel(
            scan: scan,
            extraction: extraction,
            repository: environment.repository,
            extractionArchiver: store,
            sessionStore: store,
            rectifiedStorage: FileRectifiedImageStore()
        )
        self.model = model
        self.state = model.state
        self.draft = model.draft
        self.savedCard = model.savedCard
        model.onChange = { [weak self] in
            self?.publish()
        }
        model.onSaved = { [weak self] card in
            guard let self else {
                return
            }
            self.savedCard = card
            self.onSaved?(card)
        }
    }

    private func publish() {
        state = model.state
        draft = model.draft
        savedCard = model.savedCard
    }

    var canSave: Bool {
        model.canSave
    }

    var isSaving: Bool {
        state == .saving
    }

    var errorMessage: String? {
        if case .failed(let issue) = state {
            return issue.message
        }
        return nil
    }

    func field(_ key: ContactFieldKey) -> VerificationFieldDraft {
        model.draft.field(key)
    }

    func update(_ key: ContactFieldKey, text: String) {
        model.update(key, text: text)
    }

    @discardableResult
    func append(_ key: ContactFieldKey, text: String) -> Bool {
        model.append(key, text: text)
    }

    func update(_ key: ContactFieldKey, at index: Int, text: String) {
        model.update(key, at: index, text: text)
    }

    func remove(_ key: ContactFieldKey, at index: Int) {
        model.remove(key, at: index)
    }

    func revert(_ key: ContactFieldKey) {
        model.revert(key)
    }

    func save() {
        model.save()
    }

    func prepareForPreviousStep() {
        model.prepareForPreviousStep()
    }

    func abandon() {
        model.abandon()
    }

    func handlePageDisappear() {
        model.handlePageDisappear()
    }
}
