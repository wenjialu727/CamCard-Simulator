import SwiftUI
import UIKit

/// 手录 / 编辑表单。View 只持有文本状态并转发保存动作，校验与写入语义在 ManualEntryViewModel。
struct ManualEntryView: View {

    let mode: ManualEntryMode
    let environment: AppEnvironment
    let onFinished: () -> Void

    private let recordSource: RecordSource?

    @Environment(\.dismiss) private var dismiss

    @State private var editor: ManualEntryViewModel
    @State private var draft: ManualCardDraft
    @State private var errorMessage: String?
    /// 失败提示的模态副本：表单可能停在底部，顶部错误行会落在视口之外。
    @State private var presentedError: String?
    @State private var isSaving = false

    init(
        mode: ManualEntryMode,
        existing: BusinessCard?,
        environment: AppEnvironment,
        onFinished: @escaping () -> Void
    ) {
        self.mode = mode
        self.environment = environment
        self.onFinished = onFinished
        self.recordSource = existing?.recordSource
        let viewModel = ManualEntryViewModel(repository: environment.repository, mode: mode, existing: existing)
        _editor = State(initialValue: viewModel)
        _draft = State(initialValue: viewModel.initialDraft)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("manual.errorMessage")
                    }
                }

                Section("基本信息") {
                    TextField("姓名", text: $draft.name)
                        .textContentType(.name)
                        .textInputAutocapitalization(.never)
                        .accessibilityIdentifier("manual.nameField")
                    TextField("公司", text: $draft.company)
                        .textContentType(.organizationName)
                        .accessibilityIdentifier("manual.companyField")
                    TextField("职位", text: $draft.jobTitle)
                        .textContentType(.jobTitle)
                        .accessibilityIdentifier("manual.jobTitleField")
                }

                rowsSection(
                    title: "手机",
                    placeholder: "手机号",
                    keyboard: .phonePad,
                    rows: $draft.mobiles,
                    identifierPrefix: "manual.mobile"
                )
                rowsSection(
                    title: "办公电话",
                    placeholder: "办公电话",
                    keyboard: .phonePad,
                    rows: $draft.phones,
                    identifierPrefix: "manual.phone"
                )
                rowsSection(
                    title: "传真",
                    placeholder: "传真",
                    keyboard: .phonePad,
                    rows: $draft.faxes,
                    identifierPrefix: "manual.fax"
                )
                rowsSection(
                    title: "邮箱",
                    placeholder: "邮箱地址",
                    keyboard: .emailAddress,
                    rows: $draft.emails,
                    identifierPrefix: "manual.email"
                )

                Section("其它") {
                    TextField("网址", text: $draft.website)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("manual.websiteField")
                    TextField("地址", text: $draft.address, axis: .vertical)
                        .lineLimit(1...3)
                        .accessibilityIdentifier("manual.addressField")
                }

                Section("备注") {
                    TextEditor(text: $draft.notes)
                        .frame(minHeight: 88)
                        .accessibilityIdentifier("manual.notesField")
                }

                Section {
                    Text(footerText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("manual.footerNote")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(isSaving)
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
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        // 取消不写盘：直接关闭。
                        dismiss()
                    }
                    .accessibilityIdentifier("manual.cancelButton")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        save()
                    }
                    .disabled(isSaving)
                    .accessibilityIdentifier("manual.saveButton")
                }
            }
        }
    }

    private var title: String {
        if case .edit = mode {
            return "编辑名片"
        }
        return "手动录入"
    }

    private var footerText: String {
        switch recordSource {
        case .scan:
            return "扫描记录可编辑字段；原图、处理图、OCR 结果与校对留档会被保留。"
        case .manual, .none:
            return "手录记录不含图片与识别结果，可随时编辑。"
        }
    }

    @ViewBuilder
    private func rowsSection(
        title: String,
        placeholder: String,
        keyboard: UIKeyboardType,
        rows: Binding<[String]>,
        identifierPrefix: String
    ) -> some View {
        Section(title) {
            ForEach(rows.wrappedValue.indices, id: \.self) { index in
                TextField(placeholder, text: rowBinding(rows: rows, index: index))
                    .keyboardType(keyboard)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("\(identifierPrefix).\(index)")
            }
            Button("添加一行") {
                rows.wrappedValue.append("")
            }
            .accessibilityIdentifier("\(identifierPrefix).addRow")
        }
    }

    private func rowBinding(rows: Binding<[String]>, index: Int) -> Binding<String> {
        Binding(
            get: {
                index < rows.wrappedValue.count ? rows.wrappedValue[index] : ""
            },
            set: { newValue in
                var copy = rows.wrappedValue
                if index < copy.count {
                    copy[index] = newValue
                }
                rows.wrappedValue = copy
            }
        )
    }

    private func save() {
        guard !isSaving else {
            return
        }
        isSaving = true
        errorMessage = nil
        let succeeded = editor.save(draft)
        isSaving = editor.isSaving
        errorMessage = editor.errorMessage
        if let message = errorMessage {
            // 表单可能停在底部，顶部错误行不可见，因此同时弹模态。
            presentedError = message
        }
        if succeeded {
            onFinished()
            dismiss()
        }
    }
}
