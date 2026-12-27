import AVFoundation
import Combine
import ImageIO
import PhotosUI
#if DEBUG && targetEnvironment(simulator) && CAMCARD_CAMERA_TEST
import Photos
#endif
import SwiftUI
import UIKit

/// 从名片夹进入采集的方式：相机或相册。相册入口直达系统选择器。
struct CaptureRequest: Identifiable {

    enum Entry {
        case camera
        case photoLibrary
    }

    let id = UUID()
    let entry: Entry
}

/// 采集界面：取景、快门、拍照结果预览、重拍、确认，以及权限/无相机/中断/失败的恢复页。
struct CaptureView: View {

    let entry: CaptureRequest.Entry
    /// B10：校对页保存需要同一仓库与校对轨迹存档。
    let environment: AppEnvironment

    @StateObject private var screen = CaptureScreenModel()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var settingsUnavailable = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var isPickerPresented = false
#if DEBUG
    @State private var debugImportState = UITestB25CaptureHarness.stateDescription
#endif

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
#if DEBUG && targetEnvironment(simulator) && CAMCARD_CAMERA_TEST
                if let fixture = screen.cameraFixture {
                    VStack(spacing: 6) {
                        Text("模拟相机 · 合成图 · 非系统授权")
                            .font(.caption.bold())
                            .accessibilityIdentifier("lab.simulation")
                        if PHPhotoLibrary.authorizationStatus(for: .readWrite) == .denied {
                            Text("系统已拒绝全库访问").font(.caption).accessibilityIdentifier("lab.deniedLibrary")
                        }
                        if fixture.holdFirst && screen.state == .capturing {
                            Text("等待测试帧").accessibilityIdentifier("lab.inFlight")
                        }
                        if screen.returnedFrame {
                            Text("已交回上次测试帧").accessibilityIdentifier("lab.returned")
                        }
                        if screen.state == .requestingPermission {
                            HStack {
                                Button("模拟允许") { fixture.respond(.authorized) }
                                    .accessibilityIdentifier("lab.allow")
                                Button("模拟拒绝") { fixture.respond(.denied) }
                                    .accessibilityIdentifier("lab.deny")
                            }
                        } else if screen.state == .permissionDenied {
                            Button("模拟在设置中允许并返回") {
                                fixture.respond(.authorized)
                                screen.sceneBecameActive()
                            }
                            .accessibilityIdentifier("lab.return")
                        }
                    }
                    .padding(6).frame(maxWidth: .infinity).background(Color.yellow.opacity(0.25))
                }
#endif
                content
#if DEBUG
                if UITestB25CaptureHarness.showsPanel {
                    debugHarnessPanel
                }
#endif
            }
                .navigationTitle("扫描名片")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if showsCaptureCancel {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") {
                                screen.cancel()
                                dismiss()
                            }
                            .accessibilityIdentifier("capture.cancelButton")
                        }
                    }
                }
                .photosPicker(
                    isPresented: $isPickerPresented,
                    selection: $pickerItem,
                    matching: .images,
                    photoLibrary: .shared()
                )
                .onChange(of: pickerItem) { _, item in
                    guard let item else {
                        return
                    }
                    loadPickedPhoto(item)
                }
                .onChange(of: isPickerPresented) { _, presented in
                    handlePickerDismissal(isPresented: presented)
                }
        }
        .onAppear {
#if DEBUG
            if entry == .photoLibrary, ProcessInfo.processInfo.arguments.contains("-CamCardUITestFixtureCard") {
                loadFixtureCard()
                return
            }
#endif
            if entry == .camera {
                screen.startCamera()
            } else {
                presentPicker()
            }
        }
        .onDisappear {
            screen.releaseResources()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                screen.sceneBecameActive()
            } else {
                screen.sceneBecameInactive()
            }
        }
    }

    // 校正页在同一个导航栈根视图内，取消时须先释放校正会话。
    private var showsCaptureCancel: Bool {
        if case .handedOff(let input) = screen.state, RectifiableImage(input: input) != nil { return false }
        return true
    }

    // MARK: 内容

    @ViewBuilder
    private var content: some View {
        switch screen.state {
        case .idle, .checkingPermission, .requestingPermission:
            VStack(spacing: 12) {
                ProgressView()
                Text("正在准备相机…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("capture.preparingView")

        case .previewing, .capturing:
            // Keep the same AVCaptureVideoPreviewLayer attached until the photo arrives.
            previewScreen
                .disabled(screen.state == .capturing)
                .overlay {
                    if screen.state == .capturing {
                        ProgressView("正在拍摄…")
                            .padding(12)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
                    }
                }

        case .captured(let input):
            resultScreen(input)

        case .handedOff(let input):
            if let image = RectifiableImage(input: input) {
                RectifyView(
                    image: image,
                    environment: environment,
                    onRetake: { screen.restartFromHandOff() },
                    onClose: {
                        screen.cancel()
                        dismiss()
                    }
                )
            } else {
                VStack(spacing: 12) {
                    Text("无法读取这张图片，请重新拍摄或从相册换一张。")
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("capture.invalidImageMessage")
                    Button("重新采集") {
                        screen.restartFromHandOff()
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("capture.restartButton")
                }
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

        case .permissionDenied:
            recoveryScreen(
                title: "相机权限已关闭",
                message: AcquisitionIssue.permissionDenied.message,
                identifier: "capture.deniedView",
                showsSettings: true
            )

        case .permissionRestricted:
            recoveryScreen(
                title: "相机访问受限",
                message: AcquisitionIssue.permissionRestricted.message,
                identifier: "capture.restrictedView",
                showsSettings: false
            )

        case .cameraUnavailable:
            recoveryScreen(
                title: "相机不可用",
                message: AcquisitionIssue.cameraUnavailable.message,
                identifier: "capture.unavailableView",
                showsSettings: false
            )

        case .interrupted:
            VStack(spacing: 12) {
                Image(systemName: "pause.circle")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("相机会话被系统中断")
                    .font(.headline)
                Text("中断结束后可以继续取景；已拍摄的照片不会丢失。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("恢复取景") {
                    screen.resumeFromInterruption()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("capture.resumeButton")
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("capture.interruptedView")

        case .failed(let issue):
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.circle")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(issue.message)
                    .font(.footnote)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("capture.errorMessage")
                HStack(spacing: 12) {
                    if issue.isRetryable {
                        Button("重试") {
                            screen.retry()
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("capture.retryButton")
                    }
                    Button("从相册导入") {
                        presentPicker()
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("capture.usePhotoLibraryButton")
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityIdentifier("capture.failureView")
        }
    }

    private var previewScreen: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottom) {
#if DEBUG && targetEnvironment(simulator) && CAMCARD_CAMERA_TEST
                if let image = screen.cameraFixture?.preview {
                    Image(uiImage: image).resizable().scaledToFit()
                        .accessibilityLabel("合成名片取景")
                        .accessibilityIdentifier("lab.preview")
                } else {
                    CameraPreviewView(session: screen.session)
                        .accessibilityIdentifier("capture.preview")
                }
#else
                CameraPreviewView(session: screen.session)
                    .accessibilityIdentifier("capture.preview")
#endif
                Text(screen.ready ? "把名片放进取景框，尽量占满画面" : "正在启动相机…")
                    .font(.footnote)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .clipped()

            HStack {
                Button {
                    presentPicker()
                } label: {
                    Label("相册", systemImage: "photo.on.rectangle")
                }
                .accessibilityIdentifier("capture.photoButton")
                .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    screen.shutter()
                } label: {
                    Circle()
                        .fill(Color.white)
                        .padding(6)
                        .overlay(Circle().strokeBorder(Color.white, lineWidth: 3))
                        .frame(width: 72, height: 72)
                        .contentShape(Circle())
                }
                .disabled(!screen.ready)
                .opacity(screen.ready ? 1 : 0.45)
                .accessibilityLabel(screen.ready ? "快门" : "相机启动中")
                .accessibilityIdentifier("capture.shutterButton")

                Button {
                    screen.cancel()
                    dismiss()
                } label: {
                    Text("取消")
                }
                .accessibilityIdentifier("capture.previewCancelButton")
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .tint(.white)
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .background(Color.black.ignoresSafeArea(edges: .bottom))
        }
    }

    private func resultScreen(_ input: CardImageInput) -> some View {
        VStack(spacing: 12) {
            CapturedImageView(input: input)
                .padding(.horizontal, 16)
                .accessibilityIdentifier("capture.resultImage")

            Text("请确认照片清晰、方向正确；不满意可以重拍。")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Text("来源：\(input.source == .camera ? "相机拍摄" : "从相册导入") · \(input.pixelWidth)×\(input.pixelHeight)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("capture.resultMeta")

            HStack(spacing: 16) {
                Button("重拍") {
                    screen.retake()
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("capture.retakeButton")

                Button("确认") {
                    screen.confirm()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("capture.confirmButton")
            }
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func recoveryScreen(
        title: String,
        message: String,
        identifier: String,
        showsSettings: Bool
    ) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.badge.ellipsis")
                .font(.system(size: 40))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
                .font(.headline)
                .accessibilityIdentifier(identifier)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if showsSettings {
                Button("去设置打开相机权限") {
                    openSystemSettings()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("capture.openSettingsButton")
                if settingsUnavailable {
                    Text("无法打开设置。请在系统设置的「隐私与安全性」中选择「相机」，允许本应用访问。")
                        .font(.footnote)
                        .accessibilityIdentifier("capture.settingsUnavailable")
                }
                Button("重新检查权限") { screen.recheckPermission() }
                    .accessibilityIdentifier("capture.recheckPermission")
            }

            Button("改用相册导入") {
                presentPicker()
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("capture.usePhotoLibraryButton")

            Button("关闭") {
                dismiss()
            }
            .accessibilityIdentifier("capture.closeButton")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)

    }

    // MARK: 动作

    private func presentPicker() {
        // 已有待确认图像时不叠加第二张，避免覆盖用户刚拍的那张。
        guard screen.state.capturedInput == nil else {
            return
        }
        isPickerPresented = true
    }

    private func handlePickerDismissal(isPresented: Bool) {
        guard !isPresented else {
            return
        }
        guard pickerItem == nil else {
            return
        }
        screen.pickerCancelled()
        // 相册入口进入时，取消选择就回到名片夹，不留下空白采集页。
        if entry == .photoLibrary, screen.state.capturedInput == nil {
            dismiss()
        }
    }

    private func loadPickedPhoto(_ item: PhotosPickerItem) {
        guard let generation = screen.requestPhotoImport() else {
            pickerItem = nil
            return
        }
        Task {
            do {
                guard let data = try await item.loadTransferable(type: Data.self) else {
                    screen.handlePhotoImport(.failure(AcquisitionIssue.invalidImage), generation: generation)
                    pickerItem = nil
                    return
                }
                let payload = try PickedImageInspector.payload(from: data)
                screen.handlePhotoImport(.success(payload), generation: generation)
            } catch {
                screen.handlePhotoImport(.failure(error), generation: generation)
            }
            pickerItem = nil
        }
    }

    private func openSystemSettings() {
        settingsUnavailable = false
        guard let url = URL(string: UIApplication.openSettingsURLString) else {
            settingsUnavailable = true
            return
        }
        UIApplication.shared.open(url, options: [:]) { opened in
            settingsUnavailable = !opened
        }
    }

#if DEBUG
    /// B20/B25：Debug 且显式传入 `-CamCardUITestFixtureCard` 时，用应用内合成名片图走真实链路。
    private func loadFixtureCard(variant: UITestB25FixtureVariant = .primary) {
        if variant == .primary, UITestB25CaptureHarness.consumePhotoFailureOnce() {
            // B25：只注入一次「所选图片读取失败」，走生产失败分支，不直接设置成功状态。
            guard let generation = screen.requestPhotoImport() else {
                return
            }
            screen.handlePhotoImport(.failure(AcquisitionIssue.invalidImage), generation: generation)
            return
        }

        let arguments = ProcessInfo.processInfo.arguments
        let data: Data?
        switch variant {
        case .primary:
            if arguments.contains("-CamCardUITestFixtureTiltedCard") {
                data = UITestB22CardFixture.tiltedCardPNGData()
            } else if arguments.contains("-CamCardUITestFixtureBlankPortrait") {
                data = UITestB22CardFixture.blankPortraitPNGData()
            } else if arguments.contains("-CamCardUITestControlledOCR") {
                data = UITestB22CardFixture.contactCardPNGData()
            } else {
                data = UITestCardFixture.pngData()
            }
        case .alternate:
            // 与默认夹具尺寸明显不同（1500×1000 对 1200×700），用于断言迟到回调未覆盖。
            data = UITestB22CardFixture.contactCardPNGData()
        }
        guard let data,
              let payload = try? PickedImageInspector.payload(from: data),
              let generation = screen.requestPhotoImport() else {
            return
        }

        // B25：可控屏障。第一次导入的回调被显式持有，待第二次导入展示后再释放。
        if UITestB25CaptureHarness.isLateImportEnabled, !UITestB25CaptureHarness.hasHeldImport {
            let model = screen
            UITestB25CaptureHarness.hold {
                model.handlePhotoImport(.success(payload), generation: generation)
            }
            // 选择器已收起：不再阻塞第二次导入，但本次回调的序号已作废。
            debugImportState = UITestB25CaptureHarness.stateDescription
            screen.pickerCancelled()
            return
        }

        screen.handlePhotoImport(.success(payload), generation: generation)
    }

    /// B25：调试面板只在显式开关下出现，普通启动与 Release 不包含。
    private var debugHarnessPanel: some View {
        VStack(spacing: 6) {
            HStack(spacing: 10) {
                if UITestB25CaptureHarness.isLateImportEnabled {
                    Button("导入B") {
                        loadFixtureCard(variant: .alternate)
                    }
                    .accessibilityIdentifier("capture.debugImportB")

                    Button("释放迟到A") {
                        UITestB25CaptureHarness.release()
                        debugImportState = UITestB25CaptureHarness.stateDescription
                    }
                    .accessibilityIdentifier("capture.debugReleaseLateImport")
                }
                if UITestB25CaptureHarness.isPhotoFailureEnabled {
                    Button("重选照片") {
                        loadFixtureCard()
                    }
                    .accessibilityIdentifier("capture.debugReselectButton")
                }
            }
            .buttonStyle(.bordered)

            Text(debugImportState)
                .font(.caption2.monospaced())
                .accessibilityIdentifier("capture.debugHarnessState")
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(Color.secondary.opacity(0.12))
    }
#endif
}

// MARK: - 桥接

/// 把可测状态机桥接成 SwiftUI 可观察对象，并持有相机会话。
final class CaptureScreenModel: ObservableObject {

    @Published private(set) var state: AcquisitionState = .idle

    @Published private(set) var ready = false
    private var inactive = false
    let controller = CameraSessionController()

    private let model: AcquisitionViewModel
#if DEBUG && targetEnvironment(simulator) && CAMCARD_CAMERA_TEST
    let cameraFixture: UITestCameraSource?
    @Published private(set) var returnedFrame = false
    private var heldFrame: (() -> Void)?
#endif

    var session: AVCaptureSession {
        controller.session
    }

    init() {
#if DEBUG && targetEnvironment(simulator) && CAMCARD_CAMERA_TEST
        let source = UITestCameraSource()
        cameraFixture = source
        let model: AcquisitionViewModel
        if let source {
            model = AcquisitionViewModel(permission: source, availability: source)
        } else {
            model = AcquisitionViewModel(permission: SystemCameraPermission(), availability: SystemCameraAvailability())
        }
#else
        let model = AcquisitionViewModel(
            permission: SystemCameraPermission(),
            availability: SystemCameraAvailability()
        )
#endif
        self.model = model
        model.onChange = { [weak self] in
            self?.publish()
        }
        controller.onInterrupted = { [weak self] in
            self?.model.handleSessionInterrupted()
        }
        controller.onInterruptionEnded = { [weak self] in
            guard let self, !self.inactive else { return }
            self.model.handleInterruptionEnded()
        }
        controller.onFailure = { [weak self] message in
            self?.model.handleSessionFailure(message)
        }
        controller.onReady = { [weak self] in
            self?.ready = true
        }
        publish()
    }

    private func publish() {
        state = model.state
#if DEBUG && targetEnvironment(simulator) && CAMCARD_CAMERA_TEST
        if cameraFixture != nil { ready = true; return }
#endif
        switch model.state {
        case .previewing:
            ready = false
            if inactive {
                model.handleSessionInterrupted()
            } else {
                controller.start()
            }
        case .capturing:
            break
        default:
            ready = false
            controller.stop()
        }
    }

    func startCamera() {
        model.startCamera()
    }

    func recheckPermission() {
        model.recheckPermission()
    }

    func sceneBecameActive() {
        inactive = false
        model.handleSceneBecameActive()
#if DEBUG && targetEnvironment(simulator) && CAMCARD_CAMERA_TEST
        if let finish = heldFrame {
            heldFrame = nil
            finish()
            returnedFrame = true
        }
#endif
    }

    func sceneBecameInactive() {
        inactive = true
        model.handleSceneBecameInactive()
    }

    func resumeFromInterruption() {
        model.handleInterruptionEnded()
    }

    func shutter() {
        guard ready, let generation = model.capturePressed() else {
            return
        }
#if DEBUG && targetEnvironment(simulator) && CAMCARD_CAMERA_TEST
        if let source = cameraFixture {
            let result = Result { try source.frame() }
            if source.holdFirst && !returnedFrame {
                heldFrame = { [weak self] in
                    self?.model.handleCaptureResult(result, generation: generation)
                }
                return
            }
            DispatchQueue.main.async { [weak self] in
                self?.model.handleCaptureResult(result, generation: generation)
            }
            return
        }
#endif
        controller.capture(generation: generation) { [weak self] result, generation in
            self?.model.handleCaptureResult(result, generation: generation)
        }
    }

    func requestPhotoImport() -> Int? {
        model.requestPhotoImport()
    }

    func handlePhotoImport(_ result: Result<PhotoImportPayload, Error>, generation: Int) {
        model.handlePhotoImport(result, generation: generation)
    }

    func pickerCancelled() {
        model.handlePhotoPickerCancelled()
    }

    func retake() {
        model.retake()
    }

    func confirm() {
        model.confirm()
    }

    func cancel() {
        model.cancel()
    }

    func restartFromHandOff() {
        model.restartFromHandOff()
    }

    func retry() {
        model.dismissFailure()
    }

    func releaseResources() {
        model.cancel()
        controller.stop()
    }
}

/// 结果预览图：解码放到后台，避免大图卡住主线程。
struct CapturedImageView: View {

    let input: CardImageInput

    @State private var image: UIImage?
    @State private var light: PhotoLightRange?
    @State private var unreadable = false

    var body: some View {
        VStack(spacing: 6) {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                if let light {
                    if light.dark {
                        Label("画面过暗，请检查镜头遮挡或移到亮处重拍。", systemImage: "sun.max")
                            .font(.footnote.weight(.medium))
                            .accessibilityIdentifier("capture.darkWarning")
                    }
                    Text("照片灰度 \(light.low)–\(light.high) / 255 · 缩略采样")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityIdentifier("capture.lightRange")
                }
            } else if unreadable {
                ContentUnavailableView("图片无法解码", systemImage: "photo.badge.exclamationmark",
                                       description: Text("请重拍或取消后换一张图片。"))
            } else {
                ZStack {
                    Color.secondary.opacity(0.08)
                    ProgressView()
                }
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: input.id) {
            image = nil
            light = nil
            unreadable = false
            let data = input.originalData
            let camera = input.source == .camera
            let (decoded, sample) = await Task.detached(priority: .userInitiated) {
                (UIImage(data: data), camera ? Self.measure(data) : nil)
            }.value
            guard !Task.isCancelled else { return }
            image = decoded
            light = sample
            unreadable = decoded == nil
        }
    }

    /// Decode a bounded derivative of the encoded still, independently of the preview layer.
    nonisolated private static func measure(_ data: Data) -> PhotoLightRange? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 96,
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        else { return nil }
        let w = image.width, h = image.height
        guard w > 0, h > 0, w <= 96, h <= 96 else { return nil }
        var pixels = [UInt8](repeating: 0, count: w * h)
        let ok = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h,
                bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? PhotoLightRange(pixels) : nil
    }
}

#if DEBUG
/// B20：无隐私的合成名片图，仅供 Debug UI 测试从采集确认开始走真实校正/Vision/抽取。
enum UITestCardFixture {

    static func pngData() -> Data? {
        let size = CGSize(width: 1200, height: 700)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(origin: .zero, size: size))

            let lines: [(text: String, font: UIFont, y: CGFloat)] = [
                ("林晓舟", .boldSystemFont(ofSize: 64), 70),
                ("晨光文具设计有限公司", .systemFont(ofSize: 40), 180),
                ("产品设计师", .systemFont(ofSize: 36), 250),
                ("手机 13800009999", .systemFont(ofSize: 32), 350),
                ("电话 021-55556666", .systemFont(ofSize: 32), 410),
                ("邮箱 lin@example.com", .systemFont(ofSize: 32), 470),
                ("www.example.com", .systemFont(ofSize: 32), 530)
            ]
            let attributes: [NSAttributedString.Key: Any] = [
                .foregroundColor: UIColor.black
            ]
            for line in lines {
                var item = attributes
                item[.font] = line.font
                line.text.draw(at: CGPoint(x: 70, y: line.y), withAttributes: item)
            }
        }
        return image.pngData()
    }
}
#endif

#if DEBUG && targetEnvironment(simulator) && CAMCARD_CAMERA_TEST
/// Only the permission response and the pixels are simulated. This provider
/// cannot run in an ordinary Debug build or on a physical device.
final class UITestCameraSource: CameraPermissionProviding, CameraAvailabilityProviding {
    let isCameraAvailable = true
    let holdFirst = ProcessInfo.processInfo.arguments.contains("-HoldFirstFrame")
    private(set) var status: CameraPermissionStatus
    private var pending: ((CameraPermissionStatus) -> Void)?
    private let data: Data
    let preview: UIImage

    init?() {
        let args = ProcessInfo.processInfo.arguments
        guard args.contains("-CamCardUITestRoot"), args.contains("-CamCardUITestSimulatedCamera"),
              let bytes = UITestB22CardFixture.contactCardPNGData(), let image = UIImage(data: bytes)
        else { return nil }
        data = bytes
        preview = image
        status = args.contains("-InitiallyDenied") ? .denied : .notDetermined
    }

    func request(_ completion: @escaping (CameraPermissionStatus) -> Void) {
        pending = completion
    }

    func respond(_ response: CameraPermissionStatus) {
        status = response
        let callback = pending
        pending = nil
        callback?(response)
    }

    func frame() throws -> CardImageInput {
        let image = try PickedImageInspector.payload(from: data)
        return try CardImageInput(source: .camera, originalData: data,
                                  pixelWidth: image.pixelWidth, pixelHeight: image.pixelHeight,
                                  orientation: image.orientation)
    }
}
#endif
