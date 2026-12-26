import Combine
import SwiftUI
import UIKit

/// 检测与校正界面：显示真实边界、允许拖角、支持整图回退与手动旋转，
/// 确认后生成并暂存处理图，随后交给文字识别页。
struct RectifyView: View {

    let image: RectifiableImage
    /// B10：向下传给识别与校对页，保存时复用同一仓库。
    let environment: AppEnvironment
    let onRetake: () -> Void
    let onClose: () -> Void

    @StateObject private var screen: RectifyScreenModel
    @State private var recognizeInput: RecognizeInput?
    @State private var isShowingRecognition = false

    init(
        image: RectifiableImage,
        environment: AppEnvironment,
        onRetake: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.image = image
        self.environment = environment
        self.onRetake = onRetake
        self.onClose = onClose
        _screen = StateObject(wrappedValue: RectifyScreenModel(image: image))
    }

    var body: some View {
        content
            .navigationTitle("校正名片")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        screen.cancel()
                        onClose()
                    }
                    .accessibilityIdentifier("rectify.cancelButton")
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("重拍") {
                        screen.cancel()
                        onRetake()
                    }
                    .accessibilityIdentifier("rectify.retakeButton")
                }
            }
            .onAppear { screen.start() }
            .onDisappear { screen.discard() }
            .navigationDestination(isPresented: $isShowingRecognition) {
                if let recognizeInput {
                    OCRView(input: recognizeInput, environment: environment, onClose: onClose)
                }
            }
    }

    // MARK: 内容

    @ViewBuilder
    private var content: some View {
        switch screen.state {
        case .idle, .detecting:
            VStack(spacing: 12) {
                ProgressView()
                Text("正在检测卡片边界…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("rectify.detectingView")

        case .detected(let quad):
            editor(quad: quad, draggable: false, footer: detectedFooter)

        case .adjusting(let quad):
            editor(quad: quad, draggable: true, footer: adjustingFooter)

        case .notDetected:
            VStack(spacing: 16) {
                if let preview = screen.previewImage {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 320)
                }
                Text("未检出卡片边界")
                    .font(.headline)
                    .accessibilityIdentifier("rectify.notDetectedView")
                Text("可以直接用整张照片继续；如果照片里有明显边缘，也可以手动调整四角。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                notDetectedActions
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        case .processing:
            VStack(spacing: 12) {
                ProgressView()
                Text("正在生成处理图…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("rectify.processingView")

        case .ready(let draft):
            readyScreen(draft)

        case .failed(let issue):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(issue.message)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("rectify.errorMessage")
                if issue.isRetryable {
                    Button("重试") { screen.retry() }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("rectify.retryButton")
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("rectify.failedView")
        }
    }

    private func editor(quad: CardQuad, draggable: Bool, footer: some View) -> some View {
        VStack(spacing: 12) {
            GeometryReader { proxy in
                let layout = ImageDisplayLayout(
                    imageSize: Size2D(
                        width: Double(screen.previewImage?.size.width ?? CGFloat(image.pixelWidth)),
                        height: Double(screen.previewImage?.size.height ?? CGFloat(image.pixelHeight))
                    ),
                    viewSize: Size2D(width: Double(proxy.size.width), height: Double(proxy.size.height))
                )
                ZStack {
                    if let preview = screen.previewImage {
                        Image(uiImage: preview)
                            .resizable()
                            .scaledToFit()
                            .accessibilityIdentifier("rectify.preview")
                    } else {
                        ProgressView()
                    }

                    QuadShape(quad: quad, layout: layout)
                        .fill(Color.accentColor.opacity(0.15))
                    QuadShape(quad: quad, layout: layout)
                        .stroke(Color.accentColor, lineWidth: 2)
                        .accessibilityElement(children: .ignore)
                        .accessibilityIdentifier("rectify.detectedQuad")

                    ForEach(QuadCorner.allCases, id: \.self) { corner in
                        cornerHandle(corner, quad: quad, layout: layout, draggable: draggable)
                    }
                }
                .coordinateSpace(name: "quadCanvas")
            }
            .padding(.horizontal, 12)
            .frame(maxHeight: .infinity)

            if let rejection = screen.rejection {
                Text(rejectionHint(rejection))
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("rectify.rejectionHint")
            }

            footer
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
        }
    }

    private var detectedFooter: some View {
        VStack(spacing: 10) {
            Text("已检出卡片边界，可拖动四角调整。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("手动调整") { screen.beginAdjust() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("rectify.manualAdjustButton")
                Button("整图继续") { screen.useFullFrame() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("rectify.fullFrameButton")
                Button("旋转") { screen.rotate() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("rectify.rotateButton")
            }
            Button("确认并生成处理图") { screen.confirm() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("rectify.confirmButton")
        }
    }

    private var adjustingFooter: some View {
        VStack(spacing: 10) {
            Text("拖动四个角对齐卡片边缘；超出范围会被拒绝。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("一键贴边") { screen.snapToEdges() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("rectify.snapButton")
                Button("旋转") { screen.rotate() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("rectify.rotateButton")
                Button("取消调整") { screen.cancelAdjust() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("rectify.cancelAdjustButton")
            }
            Button("确认并生成处理图") { screen.confirm() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("rectify.confirmButton")
        }
    }

    private var notDetectedActions: some View {
        VStack(spacing: 10) {
            Button("整图继续") { screen.useFullFrame() }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("rectify.fullFrameButton")
            HStack(spacing: 12) {
                Button("手动调整") { screen.beginAdjust() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("rectify.manualAdjustButton")
                Button("旋转") { screen.rotate() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("rectify.rotateButton")
                Button("重新检测") { screen.retry() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("rectify.retryButton")
            }
        }
    }

    private func readyScreen(_ draft: RectifiedDraft) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                ProcessedImageView(data: draft.processedImageData)
                    .frame(maxHeight: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .accessibilityIdentifier("rectify.processedPreview")

                Text("已生成处理图")
                    .font(.headline)
                    .accessibilityIdentifier("rectify.handoffView")

                Text("下一步用这张处理图做文字识别；本页与会话文件会交给识别会话持有。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Text(metadataText(draft))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("rectify.metadata")

                Button("下一步：文字识别") { handOff(draft) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("rectify.startOCRButton")

                HStack(spacing: 12) {
                    Button("重新调整") { screen.reopenForAdjustment() }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("rectify.reopenAdjustButton")
                    Button("旋转后重测") { screen.rotateFromReady() }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("rectify.rotateFromReadyButton")
                }
            }
            .padding(20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func handOff(_ draft: RectifiedDraft) {
        guard let handed = screen.handOff() else {
            return
        }
        recognizeInput = RecognizeInput(draft: handed, originalImageData: image.encodedData)
        isShowingRecognition = true
    }

    private func metadataText(_ draft: RectifiedDraft) -> String {
        var parts = [
            draft.isFullFrame ? "整图回退" : "按最终四角校正",
            "EXIF \(draft.exifOrientation.rawValue)（\(draft.exifOrientation.displayName)）"
        ]
        if draft.rotation.degrees != 0 {
            parts.append("手动旋转 \(draft.rotation.degrees)°")
        }
        if let reason = draft.fallbackReason {
            switch reason {
            case .notDetected: parts.append("回退原因：未检出")
            case .manualSnapToEdges: parts.append("回退原因：手动贴边")
            case .userSelectedFullFrame: parts.append("回退原因：主动选择整图")
            }
        }
        return parts.joined(separator: " · ")
    }

    private func cornerHandle(
        _ corner: QuadCorner,
        quad: CardQuad,
        layout: ImageDisplayLayout,
        draggable: Bool
    ) -> some View {
        let point = layout.viewPoint(from: quad.point(for: corner))
        return Circle()
            .fill(Color.white)
            .frame(width: 28, height: 28)
            .overlay(Circle().stroke(Color.accentColor, lineWidth: 2))
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("quadCanvas"))
                    .onChanged { value in
                        guard draggable else {
                            return
                        }
                        screen.moveCorner(
                            corner,
                            toViewPoint: Point2D(x: Double(value.location.x), y: Double(value.location.y)),
                            layout: layout
                        )
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("\(cornerName(corner))手柄")
            .accessibilityHint(draggable ? "拖动调整四角；也可用操作菜单按方向微调" : "先点「手动调整」才能移动")
            .accessibilityAction(named: "向左微调") {
                nudge(corner, in: quad, layout: layout, dx: -Self.nudgeStep, dy: 0)
            }
            .accessibilityAction(named: "向右微调") {
                nudge(corner, in: quad, layout: layout, dx: Self.nudgeStep, dy: 0)
            }
            .accessibilityAction(named: "向上微调") {
                nudge(corner, in: quad, layout: layout, dx: 0, dy: -Self.nudgeStep)
            }
            .accessibilityAction(named: "向下微调") {
                nudge(corner, in: quad, layout: layout, dx: 0, dy: Self.nudgeStep)
            }
            .accessibilityIdentifier("rectify.corner.\(corner.rawValue)")
            .accessibilityValue(Self.cornerValue(quad.point(for: corner)))
            .position(x: point.x, y: point.y)
    }

    /// VoiceOver 微调步长：归一化 1%，越界与非法形状仍由 `moveCorner` 的校验拒绝。
    private static let nudgeStep = 0.01

    private static func cornerValue(_ point: NormalizedPoint) -> String {
        String(format: "%.4f,%.4f", point.x, point.y)
    }

    private func cornerName(_ corner: QuadCorner) -> String {
        switch corner {
        case .topLeft:
            return "左上角"
        case .topRight:
            return "右上角"
        case .bottomRight:
            return "右下角"
        case .bottomLeft:
            return "左下角"
        }
    }

    private func nudge(
        _ corner: QuadCorner,
        in quad: CardQuad,
        layout: ImageDisplayLayout,
        dx: Double,
        dy: Double
    ) {
        guard case .adjusting = screen.state else {
            return
        }
        let current = quad.point(for: corner)
        let target = NormalizedPoint(
            x: min(max(current.x + dx, 0), 1),
            y: min(max(current.y + dy, 0), 1)
        )
        screen.moveCorner(corner, toViewPoint: layout.viewPoint(from: target), layout: layout)
    }

    private func rejectionHint(_ error: QuadValidationError) -> String {
        switch error {
        case .outOfBounds:
            return "这个位置超出图像范围，已保留上一次有效框。"
        case .degenerate:
            return "四个角太接近或共线，已保留上一次有效框。"
        case .selfIntersecting:
            return "四角交叉了，已保留上一次有效框。"
        case .concave:
            return "框变成了凹形，已保留上一次有效框。"
        case .wrongOrder:
            return "四角顺序不对，已保留上一次有效框。"
        }
    }
}

/// 归一化四角 → 视图坐标的覆盖层路径。
struct QuadShape: Shape {

    let quad: CardQuad
    let layout: ImageDisplayLayout

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let points = quad.points.map { layout.viewPoint(from: $0) }
        guard let first = points.first else {
            return path
        }
        path.move(to: CGPoint(x: first.x, y: first.y))
        for point in points.dropFirst() {
            path.addLine(to: CGPoint(x: point.x, y: point.y))
        }
        path.closeSubpath()
        return path
    }
}

/// 处理图预览：后台解码，避免大图阻塞主线程。
struct ProcessedImageView: View {

    let data: Data

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else {
                ZStack {
                    Color.secondary.opacity(0.08)
                    ProgressView()
                }
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: data.count) {
            let payload = data
            let decoded = await Task.detached(priority: .userInitiated) {
                UIImage(data: payload)
            }.value
            image = decoded
        }
    }
}

// MARK: - 桥接

final class RectifyScreenModel: ObservableObject {

    @Published private(set) var state: RectifyState = .idle
    @Published private(set) var rejection: QuadValidationError?
    @Published private(set) var previewImage: UIImage?

    private let model: RectifyViewModel
    private let image: RectifiableImage
    private var previewKey = ""

    init(image: RectifiableImage) {
        let model = RectifyViewModel(
            image: image,
            detector: VisionCardDetector(),
            rectifier: CoreImageRectifier(),
            storage: FileRectifiedImageStore()
        )
        self.model = model
        self.image = image
        model.onChange = { [weak self] in
            self?.publish()
        }
        publish()
    }

    private func publish() {
        state = model.state
        rejection = model.lastRejection
        let key = "\(model.rotationSteps.steps)"
        if key != previewKey {
            previewKey = key
            loadPreview(steps: model.rotationSteps.steps)
        }
    }

    private func loadPreview(steps: Int) {
        let data = image.encodedData
        let orientation = image.exifOrientation
        let token = String(steps)
        DispatchQueue.global(qos: .userInitiated).async {
            let decoded = try? UprightImageDecoder.image(
                from: data,
                orientation: orientation,
                rotationSteps: steps
            )
            let uiImage = decoded.map { UIImage(cgImage: $0) }
            DispatchQueue.main.async { [weak self] in
                // 连续旋转时先发起的解码可能后完成；只有 token 仍是当前步数才允许覆盖。
                guard let self, self.previewKey == token else {
                    return
                }
                self.previewImage = uiImage
            }
        }
    }

    func start() {
        model.start()
    }

    func retry() {
        model.retry()
    }

    func rotate() {
        model.rotate()
    }

    func beginAdjust() {
        model.beginAdjust()
    }

    func cancelAdjust() {
        model.cancelAdjust()
    }

    func snapToEdges() {
        model.snapToEdges()
    }

    func useFullFrame() {
        model.useFullFrame()
    }

    func confirm() {
        model.confirm()
    }

    func handOff() -> RectifiedDraft? {
        model.handOff()
    }

    func reopenForAdjustment() {
        model.reopenForAdjustment()
    }

    func rotateFromReady() {
        model.rotateFromReady()
    }

    func cancel() {
        model.cancel()
    }

    func discard() {
        model.discard()
    }

    func moveCorner(_ corner: QuadCorner, toViewPoint point: Point2D, layout: ImageDisplayLayout) {
        // 不夹取：越界交由框校验拒绝并保留上一次有效框。
        model.moveCorner(corner, to: layout.normalizedPoint(from: point))
    }
}
