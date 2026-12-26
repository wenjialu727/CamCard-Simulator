import Combine
import Foundation
import SwiftUI

/// 文字识别页：展示真实进行状态、逐行原始输出、配置与导出，提供取消/重试/返回校正。
/// 本页不保存名片、不写结构化字段。
struct OCRView: View {

    let input: RecognizeInput
    /// B10：校对页保存需要同一仓库与校对轨迹存档。
    let environment: AppEnvironment
    let onClose: () -> Void

    @StateObject private var screen: OCRScreenModel
    @State private var extractionScan: RecognizedCardScan?
    @State private var isShowingExtraction = false
    @Environment(\.dismiss) private var dismiss

    init(input: RecognizeInput, environment: AppEnvironment, onClose: @escaping () -> Void) {
        self.input = input
        self.environment = environment
        self.onClose = onClose
        _screen = StateObject(wrappedValue: OCRScreenModel(input: input))
    }

    var body: some View {
        content
            .navigationTitle("文字识别")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回校正") {
                        screen.returnToRectify()
                        dismiss()
                    }
                    .accessibilityIdentifier("ocr.backButton")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("关闭") {
                        screen.finish()
                        onClose()
                    }
                    .accessibilityIdentifier("ocr.closeButton")
                }
            }
            .onAppear { screen.startIfNeeded() }
            .onDisappear { screen.handleDisappear() }
            .navigationDestination(isPresented: $isShowingExtraction) {
                if let extractionScan {
                    ExtractionView(
                        scan: extractionScan,
                        environment: environment,
                        onBackToRectify: {
                            screen.returnToRectify()
                            isShowingExtraction = false
                            dismiss()
                        },
                        onAbandon: {
                            screen.finish()
                            isShowingExtraction = false
                            onClose()
                        },
                        onSaved: {
                            // 保存成功：会话已由校对页清理，直接关闭扫描流程，由名片夹重新读取。
                            isShowingExtraction = false
                            onClose()
                        }
                    )
                }
            }
    }

    // MARK: 内容

    @ViewBuilder
    private var content: some View {
        switch screen.state {
        case .idle, .preparing:
            VStack(spacing: 12) {
                ProgressView()
                Text("正在准备识别…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("ocr.preparingView")

        case .recognizing:
            recognizingScreen

        case .succeeded(let evidence):
            resultScreen(evidence: evidence, isNoText: false)

        case .noText(let evidence):
            resultScreen(evidence: evidence, isNoText: true)

        case .failed(let issue):
            failureScreen(issue)

        case .cancelled:
            VStack(spacing: 16) {
                Image(systemName: "xmark.circle")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("已取消识别")
                    .font(.headline)
                Text("原图与处理图仍在本会话中，可返回校正调整后重新识别。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("重新识别") { screen.restart() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("ocr.restartButton")
                Button("返回校正") {
                    screen.returnToRectify()
                    dismiss()
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("ocr.backButton")
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("ocr.cancelledView")
        }
    }

    private var recognizingScreen: some View {
        VStack(spacing: 14) {
            ProcessedImageView(data: input.processedImageData)
                .frame(maxHeight: 260)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .accessibilityIdentifier("ocr.inputPreview")

            ProgressView()
            Text("正在识别名片文字…")
                .font(.headline)
                .accessibilityIdentifier("ocr.recognizingText")

            if let progress = screen.progress {
                ProgressView(value: progress)
                    .accessibilityIdentifier("ocr.progressBar")
                Text("\(Int((progress * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("ocr.progressText")
            }

            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                Group {
                    if let startedAt = screen.startedAt {
                        Text("已用时 \(String(format: "%.1f", max(0, context.date.timeIntervalSince(startedAt)))) 秒")
                    } else {
                        Text(" ")
                    }
                }
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("ocr.elapsed")
            }

            Text("识别在后台进行，可随时取消。")
                .font(.caption)
                .foregroundStyle(.secondary)

            Button("取消识别") { screen.cancel() }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("ocr.cancelButton")
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("ocr.recognizingView")
    }

    private func resultScreen(evidence: OCRRawEvidence, isNoText: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(isNoText ? "未识别到文字" : "识别完成")
                    .font(.title3.weight(.semibold))
                    .accessibilityIdentifier(isNoText ? "ocr.noTextView" : "ocr.successView")

                if isNoText {
                    Text("这张图没有可用的文字。可返回校正页调整四角或旋转，也可以重拍。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    Text("以下为引擎原始输出，未做规范化或润色。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Text(configurationText(evidence))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("ocr.configuration")

                if isNoText, !evidence.lines.isEmpty {
                    Text("引擎返回的空白行：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    rawLines(evidence, showEmptyPlaceholder: true)
                } else {
                    Text("逐行原文（保留引擎顺序）")
                        .font(.subheadline.weight(.semibold))
                    rawLines(evidence, showEmptyPlaceholder: !isNoText)
                }

                if !isNoText {
                    Text(evidence.rawText)
                        .font(.system(.footnote, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        .accessibilityIdentifier("ocr.rawText")
                }

                archiveSection

                if !isNoText {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("字段抽取结果预览；下一步进入人工校对，只有确认保存才会写入名片夹。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("ocr.b09Notice")
                        Button("下一步：字段抽取") { startExtraction() }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("ocr.extractButton")
                    }
                }

                actionButtons(canRetry: true)
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func rawLines(_ evidence: OCRRawEvidence, showEmptyPlaceholder: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if evidence.lines.isEmpty {
                Text("（引擎返回 0 行）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(evidence.lines, id: \.index) { line in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .top, spacing: 8) {
                            Text(String(format: "%02d", line.index))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(showEmptyPlaceholder && line.text.isEmpty ? "（空行）" : line.text)
                                .font(.footnote)
                                .textSelection(.enabled)
                        }
                        HStack(spacing: 10) {
                            if let confidence = line.confidence {
                                Text(String(format: "置信度 %.2f", confidence))
                            }
                            if let box = line.boundingBox {
                                Text(
                                    String(
                                        format: "位置 x %.2f · y %.2f · w %.2f · h %.2f",
                                        box.x, box.y, box.width, box.height
                                    )
                                )
                            }
                        }
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                    Divider()
                }
            }
        }
        .accessibilityIdentifier("ocr.lines")
    }

    @ViewBuilder
    private var archiveSection: some View {
        if let url = screen.archiveURL {
            VStack(alignment: .leading, spacing: 4) {
                ShareLink(item: url) {
                    Label("导出识别原文（JSON）", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("ocr.exportButton")
                Text(url.path)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("ocr.archivePath")
            }
        } else {
            Text("原文存档尚未生成。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func failureScreen(_ issue: OCRIssue) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(issue.message)
                .font(.footnote)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("ocr.errorMessage")
            actionButtons(canRetry: issue.isRetryable)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("ocr.failedView")
    }

    private func actionButtons(canRetry: Bool) -> some View {
        VStack(spacing: 10) {
            if canRetry {
                Button("重新识别") { screen.retryOrRestart() }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("ocr.retryButton")
            }
            Button("返回校正") {
                screen.returnToRectify()
                dismiss()
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("ocr.backButton")

            Button("完成并关闭") {
                screen.finish()
                onClose()
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("ocr.finishButton")
        }
    }

    private func configurationText(_ evidence: OCRRawEvidence) -> String {
        let configuration = evidence.configuration
        let requested = configuration.requestedLanguages.joined(separator: ",")
        let effective = configuration.effectiveLanguages.joined(separator: ",")
        let correction = configuration.usesLanguageCorrection ? "开" : "关"
        let seconds = Double(evidence.durationMilliseconds) / 1000
        return "语言 请求 \(requested) · 生效 \(effective) · \(configuration.recognitionLevel.rawValue) · "
            + "语言纠正 \(correction) · revision \(configuration.revision) · 耗时 \(String(format: "%.2f", seconds)) 秒"
    }

    private func startExtraction() {
        guard let scan = screen.proceedToExtraction() else {
            return
        }
        extractionScan = scan
        isShowingExtraction = true
    }
}

// MARK: - 桥接

final class OCRScreenModel: ObservableObject {

    @Published private(set) var state: OCRState = .idle
    @Published private(set) var archiveURL: URL?
    @Published private(set) var startedAt: Date?
    @Published private(set) var progress: Double?

    private let model: OCRViewModel
    private var didStart = false
    private var didRelease = false
    private var didFinish = false

    init(input: RecognizeInput) {
        let model = OCRViewModel(
            input: input,
            recognizer: Self.makeRecognizer(),
            sessionStore: FileScanSessionStore(),
            rectifiedStorage: FileRectifiedImageStore()
        )
        self.model = model
        model.onChange = { [weak self] in
            self?.publish()
        }
        publish()
    }

    private static func makeRecognizer() -> TextRecognizing {
#if DEBUG
        if let recognizer = UITestOCRFixture.recognizerIfRequested() {
            return recognizer
        }
#endif
        return VisionTextRecognizer()
    }

    private func publish() {
        state = model.state
        archiveURL = model.archiveURL
        startedAt = model.startedAt
        progress = model.progress
    }

    func startIfNeeded() {
        guard !didStart else {
            return
        }
        didStart = true
        model.start()
    }

    func cancel() {
        model.cancel()
    }

    func restart() {
        model.restart()
    }

    func retryOrRestart() {
        if model.state.canRetry {
            model.retry()
        } else {
            model.restart()
        }
    }

    func returnToRectify() {
        guard !didFinish else {
            return
        }
        didRelease = true
        model.releaseForAdjustment()
    }

    /// 显式前进：移交结果并把会话标记为已交接，页面消失时不再清理。
    func proceedToExtraction() -> RecognizedCardScan? {
        guard !didFinish else {
            return nil
        }
        return model.handOffForExtraction()
    }

    func finish() {
        guard !didFinish else {
            return
        }
        didFinish = true
        model.abandon()
    }

    /// 侧滑返回等未显式结束的离开：未前进时按返回校正处理，已前进时保留会话文件。
    func handleDisappear() {
        guard !didRelease, !didFinish else {
            return
        }
        didRelease = true
        model.handlePageDisappear()
    }
}
