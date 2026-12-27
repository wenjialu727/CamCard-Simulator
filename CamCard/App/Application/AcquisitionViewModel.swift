import Foundation

// MARK: - 权限与设备

/// 相机权限状态：与系统四态一一对应，另留 `unknown` 表示读取失败。
public enum CameraPermissionStatus: String, Equatable, CaseIterable {
    case notDetermined
    case authorized
    case denied
    case restricted
    case unknown
}

/// 权限读取与请求。适配器在 Infrastructure，测试注入固定结果。
public protocol CameraPermissionProviding {

    var status: CameraPermissionStatus { get }
    func request(_ completion: @escaping (CameraPermissionStatus) -> Void)
}

/// 设备是否有可用相机。模拟器与无摄像头设备为 false。
public protocol CameraAvailabilityProviding {

    var isCameraAvailable: Bool { get }
}

// MARK: - 问题与状态

/// 采集失败的具体原因；每条都有独立的可恢复动作，不用一句「出错了」覆盖。
public enum AcquisitionIssue: Error, Equatable {

    case cameraUnavailable
    case permissionDenied
    case permissionRestricted
    case captureFailed(message: String)
    case photoLoadFailed(message: String)
    case invalidImage

    public var message: String {
        switch self {
        case .cameraUnavailable:
            return "此设备没有可用的相机。可以从相册导入，或手动录入。"
        case .permissionDenied:
            return "相机权限已关闭。可在「设置」中允许访问相机，或改用相册导入、手动录入。"
        case .permissionRestricted:
            return "相机访问受限（例如家长控制）。可改用相册导入或手动录入。"
        case .captureFailed(let message):
            return "拍摄失败：\(message)"
        case .photoLoadFailed(let message):
            return "无法读取所选照片：\(message)"
        case .invalidImage:
            return "无法读取所选图片，请换一张。"
        }
    }

    /// 是否值得原地重试（区分「可重试」与「必须换路径」）。
    public var isRetryable: Bool {
        switch self {
        case .captureFailed, .photoLoadFailed, .invalidImage:
            return true
        case .cameraUnavailable, .permissionDenied, .permissionRestricted:
            return false
        }
    }
}

extension AcquisitionIssue: LocalizedError {

    public var errorDescription: String? {
        message
    }
}

/// 采集状态：互斥枚举，避免「又是拒绝又是取景」的组合。
public enum AcquisitionState: Equatable {

    case idle
    case checkingPermission
    case requestingPermission
    case previewing
    case capturing
    case captured(CardImageInput)
    case handedOff(CardImageInput)
    case permissionDenied
    case permissionRestricted
    case cameraUnavailable
    case interrupted
    case failed(AcquisitionIssue)

    public var capturedInput: CardImageInput? {
        switch self {
        case .captured(let input), .handedOff(let input):
            return input
        default:
            return nil
        }
    }

    /// 是否处于「已经拿到一张图，等用户确认」的阶段。
    public var isAwaitingDecision: Bool {
        if case .captured = self {
            return true
        }
        return false
    }
}

// MARK: - 状态机

/// 采集状态机：只依赖 Foundation。相机与相册的具体实现在适配器里，通过回调进入这里。
public final class AcquisitionViewModel {

    public private(set) var state: AcquisitionState = .idle

    public var onChange: (() -> Void)?
    /// 用户确认后把图像交接给校正页；本类不写库。
    public var onHandOff: ((CardImageInput) -> Void)?
    public var onCancel: (() -> Void)?

    private let permission: CameraPermissionProviding
    private let availability: CameraAvailabilityProviding
    private let dispatcher: ActionDispatching

    private var captureGeneration = 0
    private var photoGeneration = 0
    private var isPhotoImportPending = false
    private var permissionGeneration = 0

    public init(
        permission: CameraPermissionProviding,
        availability: CameraAvailabilityProviding,
        dispatcher: ActionDispatching = MainQueueDispatcher()
    ) {
        self.permission = permission
        self.availability = availability
        self.dispatcher = dispatcher
    }

    // MARK: 进入与权限

    /// 进入拍摄：先看硬件，再决定是否需要请求权限。仅在用户主动进入时调用。
    public func startCamera() {
        switch state {
        case .checkingPermission, .requestingPermission, .previewing, .capturing,
             .captured, .handedOff, .interrupted:
            return
        case .failed, .permissionDenied, .permissionRestricted, .cameraUnavailable, .idle:
            break
        }

        guard availability.isCameraAvailable else {
            state = .cameraUnavailable
            onChange?()
            return
        }

        state = .checkingPermission
        onChange?()

        switch permission.status {
        case .authorized:
            state = .previewing
        case .notDetermined:
            requestPermission()
            return
        case .denied:
            state = .permissionDenied
        case .restricted:
            state = .permissionRestricted
        case .unknown:
            // 无法确认权限时不进入取景，按拒绝处理并给出设置路径，避免黑屏。
            state = .permissionDenied
        }
        onChange?()
    }

    /// 用户从系统设置返回后重新检查（也可由「重试」按钮调用）。
    public func recheckPermission() {
        guard !isPhotoImportPending else { return }
        switch state {
        case .capturing, .captured, .handedOff, .requestingPermission: return
        default: break
        }
        guard availability.isCameraAvailable else {
            state = .cameraUnavailable
            onChange?()
            return
        }
        switch permission.status {
        case .authorized:
            state = .previewing
        case .notDetermined:
            state = .idle
        case .denied, .unknown:
            state = .permissionDenied
        case .restricted:
            state = .permissionRestricted
        }
        onChange?()
    }

    /// 应用回到前台：拒绝/受限时重新读权限，中断时尝试恢复取景。
    public func handleSceneBecameActive() {
        switch state {
        case .permissionDenied, .permissionRestricted:
            recheckPermission()
        case .interrupted:
            resumeAfterInterruption()
        default:
            break
        }
    }

    /// 应用退到后台：停止取景，但保留已拍摄待确认的图像。
    public func handleSceneBecameInactive() {
        // The system may background the app before reporting an interrupted capture.
        handleSessionInterrupted()
    }

    /// 会话被系统中断（来电、其他应用占用）。
    public func handleSessionInterrupted() {
        switch state {
        case .previewing, .capturing:
            state = .interrupted
            onChange?()
        default:
            break
        }
    }

    /// 中断结束：回到取景，等待用户重新拍摄。
    public func handleInterruptionEnded() {
        resumeAfterInterruption()
    }

    private func requestPermission() {
        permissionGeneration += 1
        let ticket = permissionGeneration
        state = .requestingPermission
        onChange?()

        permission.request { [weak self] status in
            guard let self else {
                return
            }
            self.dispatcher.performOnMain { [weak self] in
                guard let self else {
                    return
                }
                guard self.state == .requestingPermission, self.permissionGeneration == ticket else { return }
                self.applyPermissionResult(status)
            }
        }
    }

    private func applyPermissionResult(_ status: CameraPermissionStatus) {
        switch status {
        case .authorized:
            state = .previewing
        case .restricted:
            state = .permissionRestricted
        case .denied, .notDetermined, .unknown:
            // 已询问仍未决定时不重复弹窗，按拒绝处理并给出设置入口。
            state = .permissionDenied
        }
        onChange?()
    }

    private func resumeAfterInterruption() {
        guard state == .interrupted else {
            return
        }
        if availability.isCameraAvailable, permission.status == .authorized {
            state = .previewing
        } else {
            recheckPermission()
            return
        }
        onChange?()
    }

    // MARK: 拍摄

    /// Session failures never replace a photo or revive a closed screen.
    public func handleSessionFailure(_ message: String) {
        guard state == .previewing || state == .capturing else { return }
        captureGeneration += 1
        state = .failed(.captureFailed(message: message))
        onChange?()
    }

    /// 快门：返回本次捕获的序号，适配器必须在回调时原样带回。
    @discardableResult
    public func capturePressed() -> Int? {
        guard state == .previewing else {
            return nil
        }
        captureGeneration += 1
        state = .capturing
        onChange?()
        return captureGeneration
    }

    /// 相机回调进入。序号不匹配或状态已变（重拍、取消、中断）时丢弃，避免旧结果覆盖。
    public func handleCaptureResult(_ result: Result<CardImageInput, Error>, generation: Int) {
        guard generation == captureGeneration, state == .capturing else {
            return
        }
        switch result {
        case .success(let input):
            state = .captured(input)
        case .failure(let error):
            state = .failed(.captureFailed(message: Self.describe(error)))
        }
        onChange?()
    }

    /// 重拍：丢弃上一张，回到取景；同时作废所有在途拍摄回调。
    public func retake() {
        guard state.isAwaitingDecision else {
            return
        }
        captureGeneration += 1
        state = .previewing
        onChange?()
    }

    /// 失败后重试：回到取景（相机仍可用且已授权）或回到入口。
    public func dismissFailure() {
        guard case .failed = state else {
            return
        }
        if availability.isCameraAvailable, permission.status == .authorized {
            state = .previewing
        } else {
            state = .idle
        }
        onChange?()
    }

    // MARK: 相册

    /// 请求打开系统选择器：返回本次导入序号；忙碌或已有待确认图像时返回 nil。
    @discardableResult
    public func requestPhotoImport() -> Int? {
        if isPhotoImportPending {
            return nil
        }
        switch state {
        case .capturing, .requestingPermission, .checkingPermission:
            return nil
        case .captured, .handedOff:
            // 已有待确认图像时不叠加第二张，避免覆盖用户刚拍的那张。
            return nil
        default:
            break
        }
        isPhotoImportPending = true
        photoGeneration += 1
        return photoGeneration
    }

    public func handlePhotoPickerCancelled() {
        isPhotoImportPending = false
    }

    /// 选择器结果：只接受最新一次请求的回调。
    public func handlePhotoImport(_ result: Result<PhotoImportPayload, Error>, generation: Int) {
        guard isPhotoImportPending, generation == photoGeneration else {
            return
        }
        isPhotoImportPending = false
        switch result {
        case .success(let payload):
            do {
                let input = try CardImageInput(
                    source: .photoLibrary,
                    originalData: payload.data,
                    pixelWidth: payload.pixelWidth,
                    pixelHeight: payload.pixelHeight,
                    orientation: payload.orientation
                )
                state = .captured(input)
            } catch {
                state = .failed(.invalidImage)
            }
        case .failure(let error):
            if let issue = error as? AcquisitionIssue, issue == .invalidImage {
                state = .failed(.invalidImage)
            } else {
                state = .failed(.photoLoadFailed(message: Self.describe(error)))
            }
        }
        onChange?()
    }

    // MARK: 确认与取消

    /// 确认：把临时输入交给下一步。返回是否真的交接成功（供防重复点击断言）。
    @discardableResult
    public func confirm() -> Bool {
        guard let input = state.capturedInput, state.isAwaitingDecision else {
            return false
        }
        state = .handedOff(input)
        onChange?()
        onHandOff?(input)
        return true
    }

    /// 取消：丢弃临时数据，回到空闲；不写盘、不留草稿。
    public func cancel() {
        permissionGeneration += 1
        captureGeneration += 1
        photoGeneration += 1
        isPhotoImportPending = false
        state = .idle
        onChange?()
        onCancel?()
    }

    /// 从交接页返回重拍：丢弃已交接的临时输入，回到取景。
    public func restartFromHandOff() {
        guard case .handedOff = state else {
            return
        }
        captureGeneration += 1
        state = .previewing
        onChange?()
    }

    private static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            return text
        }
        return (error as NSError).localizedDescription
    }
}

/// Confined to the camera session queue. A system capture can finish without
/// a processing callback. Its terminal notification is the commit point.
struct CameraRequestSlot {
    typealias Photo = Result<CardImageInput, Error>
    typealias Completion = (Photo, Int) -> Void
    private var pending: (id: Int64, generation: Int, receive: Completion, image: Photo?)?

    mutating func begin(id: Int64, generation: Int, receive: @escaping Completion) -> Bool {
        guard pending == nil else { return false }
        pending = (id, generation, receive, nil)
        return true
    }

    mutating func processed(id: Int64, image: Photo) {
        guard pending?.id == id, pending?.image == nil else { return }
        pending?.image = image
    }

    mutating func finish(id: Int64, error: Error?, missing: Error) -> (() -> Void)? {
        guard let ticket = pending, ticket.id == id else { return nil }
        pending = nil
        let result: Photo
        if let error { result = .failure(error) }
        else { result = ticket.image ?? .failure(missing) }
        return { ticket.receive(result, ticket.generation) }
    }

    mutating func abandon() { pending = nil }
}

/// Range of an 8-bit monochrome thumbnail. Not an exposure or OCR confidence estimate.
struct PhotoLightRange: Equatable {
    let low: UInt8
    let high: UInt8
    var dark: Bool { high < 32 }

    init?(_ samples: [UInt8]) {
        guard let minimum = samples.min(), let maximum = samples.max() else { return nil }
        low = minimum
        high = maximum
    }
}
