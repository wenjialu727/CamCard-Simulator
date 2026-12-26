import Combine
import Foundation
import SwiftUI

/// 字段抽取只读预览：展示 12 字段（值或空）、来源行、歧义与候选、逐行原文与结构化 JSON。
/// 本页不写名片记录、不提供保存入口；人工校对与保存由下一步的校对页承担。
struct ExtractionView: View {

    let scan: RecognizedCardScan
    let environment: AppEnvironment
    let onBackToRectify: () -> Void
    let onAbandon: () -> Void
    /// B10：保存成功后关闭扫描流程并刷新名片夹。
    let onSaved: () -> Void

    @StateObject private var screen: ExtractionScreenModel
    @State private var isConfirmingAbandon = false
    @State private var verificationPayload: VerificationPayload?
    @Environment(\.dismiss) private var dismiss

    init(
        scan: RecognizedCardScan,
        environment: AppEnvironment,
        onBackToRectify: @escaping () -> Void,
        onAbandon: @escaping () -> Void,
        onSaved: @escaping () -> Void
    ) {
        self.scan = scan
        self.environment = environment
        self.onBackToRectify = onBackToRectify
        self.onAbandon = onAbandon
        self.onSaved = onSaved
        _screen = StateObject(wrappedValue: ExtractionScreenModel(scan: scan))
    }

    var body: some View {
        content
            .navigationTitle("字段抽取")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回识别") { dismiss() }
                        .accessibilityIdentifier("extraction.backToOCRButton")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("返回校正") {
                        screen.returnToRectify()
                        onBackToRectify()
                    }
                    .accessibilityIdentifier("extraction.backToRectifyButton")
                }
            }
            .onAppear { screen.startIfNeeded() }
            .navigationDestination(item: $verificationPayload) { payload in
                VerificationView(
                    scan: payload.scan,
                    extraction: payload.extraction,
                    environment: environment,
                    onSaved: onSaved
                )
            }
            .alert("放弃本次扫描？", isPresented: $isConfirmingAbandon) {
                Button("放弃", role: .destructive) {
                    screen.abandon()
                    onAbandon()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("将删除本会话的原图、处理图、OCR 原文与抽取结果，且不可恢复。")
            }
    }

    // MARK: 状态

    @ViewBuilder
    private var content: some View {
        switch screen.state {
        case .idle, .extracting:
            VStack(spacing: 12) {
                ProgressView()
                Text("正在抽取字段…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("extraction.preparingView")

        case .succeeded(let extraction):
            resultScreen(extraction)

        case .failed(let issue):
            failureScreen(issue)

        case .cancelled:
            VStack(spacing: 12) {
                Text("本次抽取已结束")
                    .font(.headline)
                Text("返回校正后可重新识别并抽取。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("extraction.cancelledView")
        }
    }

    private func resultScreen(_ extraction: ContactExtraction) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("抽取完成（只读）")
                    .font(.title3.weight(.semibold))
                    .accessibilityIdentifier("extraction.successView")

                Text("本页只预览抽取结果与来源证据，不写名片记录；下一步进入人工校对。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("extraction.b10Notice")

                Text("规则版本 \(extraction.ruleVersion) · 字段 \(extraction.fields.filter { !$0.isEmpty }.count)/12 有值")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("extraction.summary")

                fieldSection(
                    title: "必需字段",
                    identifier: "extraction.requiredFields",
                    keys: ContactFieldKey.requiredKeys,
                    extraction: extraction
                )
                fieldSection(
                    title: "可选字段",
                    identifier: "extraction.optionalFields",
                    keys: ContactFieldKey.optionalKeys,
                    extraction: extraction
                )

                rawSection(extraction)
                archiveSection

                proceedSection

                actionButtons
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func fieldSection(
        title: String,
        identifier: String,
        keys: [ContactFieldKey],
        extraction: ContactExtraction
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .accessibilityIdentifier(identifier)
            ForEach(keys, id: \.self) { key in
                fieldRow(key: key, field: extraction.field(key))
                Divider()
            }
        }

    }

    private func fieldRow(key: ContactFieldKey, field: ExtractedField) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(key.displayName)
                    .accessibilityIdentifier("extraction.field.\(key.rawValue)")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if field.isEmpty {
                    Text("空")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("extraction.emptyValue.\(key.rawValue)")
                }
            }
            if !field.isEmpty {
                Text(field.displayText)
                    .font(.body)
                    .textSelection(.enabled)
                Text("来源第 \(field.sourceLineIndices.map(String.init).joined(separator: "、")) 行")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("extraction.sourceLines.\(key.rawValue)")
            }
            ForEach(field.ambiguities.indices, id: \.self) { index in
                Text("待复核：\(field.ambiguities[index].displayName)")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("extraction.ambiguity.\(key.rawValue)")
            }
            ForEach(field.candidates.indices, id: \.self) { index in
                let candidate = field.candidates[index]
                Text("候选：\(candidate.text)（第 \(candidate.lineIndex) 行 · \(candidate.reason.displayName)）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("extraction.candidate.\(key.rawValue)")
            }
        }
        .padding(.vertical, 2)

    }

    private func rawSection(_ extraction: ContactExtraction) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("逐行原文（保留引擎顺序）")
                .font(.headline)
            ForEach(extraction.rawLines, id: \.index) { line in
                HStack(alignment: .top, spacing: 8) {
                    Text(String(format: "%02d", line.index))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.text.isEmpty ? "（空行）" : line.text)
                            .font(.footnote)
                            .textSelection(.enabled)
                        if let confidence = line.confidence {
                            Text(String(format: "置信度 %.2f", confidence))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .accessibilityIdentifier("extraction.rawLines")

            DisclosureGroup("规范化副本（仅用于比对，不替代原文）") {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(extraction.normalizedLines, id: \.index) { line in
                        Text(String(format: "%02d", line.index) + "  " + line.text)
                            .font(.system(.caption2, design: .monospaced))
                            .textSelection(.enabled)
                    }
                }
                .padding(.top, 4)
            }
            .font(.footnote)
            .accessibilityIdentifier("extraction.normalizedLines")
        }
    }

    @ViewBuilder
    private var archiveSection: some View {
        if let url = screen.archiveURL {
            VStack(alignment: .leading, spacing: 4) {
                ShareLink(item: url) {
                    Label("导出结构化抽取（JSON）", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("extraction.exportButton")
                Text(url.path)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("extraction.archivePath")
            }
        } else {
            Text("结构化存档尚未生成。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var proceedSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("下一步进入人工校对：可修改字段、追加多值，确认保存后才写入名片夹。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("下一步：人工校对") {
                guard let extraction = screen.extraction else {
                    return
                }
                verificationPayload = VerificationPayload(scan: scan, extraction: extraction)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("extraction.proceedButton")
        }
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            Button("返回识别") { dismiss() }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("extraction.backToOCRButton")
            Button("返回校正") {
                screen.returnToRectify()
                onBackToRectify()
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("extraction.backToRectifyButton")
            Button("放弃本次扫描") { isConfirmingAbandon = true }
                .buttonStyle(.bordered)
                .foregroundStyle(.red)
                .accessibilityIdentifier("extraction.abandonButton")
        }
    }

    private func failureScreen(_ issue: ExtractionIssue) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(issue.message)
                .font(.footnote)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("extraction.errorMessage")
            Button("重试抽取") { screen.retry() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("extraction.retryButton")
            Button("返回校正") {
                screen.returnToRectify()
                onBackToRectify()
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("extraction.backToRectifyButton")
            Button("放弃本次扫描") { isConfirmingAbandon = true }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("extraction.abandonButton")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("extraction.failedView")
    }
}

// MARK: - 桥接

/// 前进到校对页所需的稳定输入：两图/原文证据 + 抽取结果。仅移交，不清理会话。
private struct VerificationPayload: Identifiable, Hashable {

    let id = UUID()
    let scan: RecognizedCardScan
    let extraction: ContactExtraction

    static func == (lhs: VerificationPayload, rhs: VerificationPayload) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

final class ExtractionScreenModel: ObservableObject {

    @Published private(set) var state: ExtractionState = .idle
    @Published private(set) var archiveURL: URL?

    var extraction: ContactExtraction? {
        model.state.extraction
    }

    private let model: ExtractionViewModel
    private var didStart = false
    private var didInvalidate = false

    init(scan: RecognizedCardScan) {
        let store = FileScanSessionStore()
        let model = ExtractionViewModel(
            scan: scan,
            extractor: FieldExtractor(),
            archiver: store,
            sessionStore: store,
            rectifiedStorage: FileRectifiedImageStore()
        )
        self.model = model
        model.onChange = { [weak self] in
            self?.publish()
        }
        publish()
    }

    private func publish() {
        state = model.state
        archiveURL = model.archiveURL
    }

    func startIfNeeded() {
        guard !didStart else {
            return
        }
        didStart = true
        model.start()
    }

    func retry() {
        model.retry()
    }

    func returnToRectify() {
        guard !didInvalidate else {
            return
        }
        didInvalidate = true
        model.invalidateForAdjustment()
    }

    func abandon() {
        model.abandon()
    }
}
