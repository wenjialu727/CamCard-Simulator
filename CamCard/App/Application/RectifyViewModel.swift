import Foundation

// MARK: - 输入与协议

/// 手动旋转：以 90° 为步长的循环计数（0…3）。
public struct RectifyRotation: Equatable {

    public let steps: Int

    public init(steps: Int = 0) {
        self.steps = ((steps % 4) + 4) % 4
    }

    public static let none = RectifyRotation(steps: 0)

    public var degrees: Int {
        steps * 90
    }

    public func rotatedClockwise() -> RectifyRotation {
        RectifyRotation(steps: steps + 1)
    }
}

/// 待校正图像的纯值表示：原始字节 + EXIF 方向 + 归正后的像素尺寸。
public struct RectifiableImage: Equatable {

    public let encodedData: Data
    public let exifOrientation: ExifOrientation
    public let pixelWidth: Int
    public let pixelHeight: Int

    public init(encodedData: Data, exifOrientation: ExifOrientation, pixelWidth: Int, pixelHeight: Int) {
        self.encodedData = encodedData
        self.exifOrientation = exifOrientation
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
    }

    /// 从 B06 的交接物构造；空数据视为解码失败（返回 nil）。
    public init?(input: CardImageInput) {
        guard !input.originalData.isEmpty, input.pixelWidth > 0, input.pixelHeight > 0 else {
            return nil
        }
        let orientation = ExifOrientation.from(rawValue: input.orientation)
        let swapsAxis = orientation.clockwiseDegrees == 90 || orientation.clockwiseDegrees == 270
        self.init(
            encodedData: input.originalData,
            exifOrientation: orientation,
            pixelWidth: swapsAxis ? input.pixelHeight : input.pixelWidth,
            pixelHeight: swapsAxis ? input.pixelWidth : input.pixelHeight
        )
    }

    public var pixelSize: Size2D {
        Size2D(width: Double(pixelWidth), height: Double(pixelHeight))
    }
}

public struct RectifyRequest: Equatable {

    public let image: RectifiableImage
    public let rotation: RectifyRotation

    public init(image: RectifiableImage, rotation: RectifyRotation = .none) {
        self.image = image
        self.rotation = rotation
    }
}

/// 检测：返回归一化四角（左上原点）；`nil` 表示未检出，属正常结果。
public protocol CardDetecting {

    func detect(in request: RectifyRequest, completion: @escaping (Result<CardQuad?, Error>) -> Void)
}

/// 生成处理图字节（透视校正；`quad == nil` 表示整图）。
public protocol ImageRectifying {

    func rectify(_ request: RectifyRequest, quad: CardQuad?) throws -> Data
}

/// 处理图暂存：会话级读写与清理。
public protocol RectifiedImageStoring {

    func store(_ data: Data, sessionID: UUID) throws -> URL
    func read(sessionID: UUID) -> Data?
    func remove(sessionID: UUID)
}

// MARK: - 结果

public enum RectifyFallbackReason: String, Equatable {
    case notDetected
    case manualSnapToEdges
    case userSelectedFullFrame
}

/// 交给 B08 的结果：处理图字节 + 变换记录；本批不落库。
public struct RectifiedDraft: Equatable {

    public let sessionID: UUID
    public let processedImageData: Data
    public let storedURL: URL?
    public let quad: CardQuad?
    public let exifOrientation: ExifOrientation
    public let rotation: RectifyRotation
    public let fallbackReason: RectifyFallbackReason?

    public init(
        sessionID: UUID,
        processedImageData: Data,
        storedURL: URL?,
        quad: CardQuad?,
        exifOrientation: ExifOrientation,
        rotation: RectifyRotation,
        fallbackReason: RectifyFallbackReason?
    ) {
        self.sessionID = sessionID
        self.processedImageData = processedImageData
        self.storedURL = storedURL
        self.quad = quad
        self.exifOrientation = exifOrientation
        self.rotation = rotation
        self.fallbackReason = fallbackReason
    }

    /// 是否走了整图回退。
    public var isFullFrame: Bool {
        quad == nil
    }
}

public enum RectifyIssue: Error, Equatable {

    case decodeFailed
    case detectionFailed(message: String)
    case renderFailed(message: String)
    case storeFailed(message: String)
    case readBackMismatch

    public var message: String {
        switch self {
        case .decodeFailed:
            return "无法读取这张图片，请重拍或换一张。"
        case .detectionFailed(let message):
            return "检测失败：\(message)"
        case .renderFailed(let message):
            return "无法生成处理图：\(message)"
        case .storeFailed(let message):
            return "处理图暂存失败：\(message)"
        case .readBackMismatch:
            return "处理图写入后读回不一致，请重试。"
        }
    }

    public var isRetryable: Bool {
        switch self {
        case .decodeFailed:
            return false
        case .detectionFailed, .renderFailed, .storeFailed, .readBackMismatch:
            return true
        }
    }
}

extension RectifyIssue: LocalizedError {

    public var errorDescription: String? {
        message
    }
}

public enum RectifyState: Equatable {

    case idle
    case detecting
    case detected(CardQuad)
    case adjusting(CardQuad)
    case notDetected
    case processing
    case ready(RectifiedDraft)
    case failed(RectifyIssue)

    public var quad: CardQuad? {
        switch self {
        case .detected(let quad), .adjusting(let quad):
            return quad
        default:
            return nil
        }
    }

    public var isBusy: Bool {
        switch self {
        case .detecting, .processing:
            return true
        default:
            return false
        }
    }

    public var canConfirm: Bool {
        switch self {
        case .detected, .adjusting, .notDetected:
            return true
        default:
            return false
        }
    }
}

// MARK: - 状态机

/// 校正状态机：检测、调整、回退、生成与清理。只依赖 Foundation，便于在 Linux 上测试。
public final class RectifyViewModel {

    public private(set) var state: RectifyState = .idle
    /// 最近一次被拒绝的拖动原因；成功一次即清空。
    public private(set) var lastRejection: QuadValidationError?
    /// 处理图是否已移交给识别会话。移交后离开本页不再删除会话文件。
    public private(set) var isHandedOff = false

    public var onChange: (() -> Void)?
    public var onHandOff: ((RectifiedDraft) -> Void)?
    public var onCancel: (() -> Void)?

    public let image: RectifiableImage
    public let sessionID: UUID

    private let detector: CardDetecting
    private let rectifier: ImageRectifying
    private let storage: RectifiedImageStoring
    private let dispatcher: ActionDispatching

    private var generation = 0
    private var rotation: RectifyRotation = .none
    private var currentQuad: CardQuad?
    private var fallbackReason: RectifyFallbackReason?
    private var adjustOrigin: RectifyState = .idle

    public init(
        image: RectifiableImage,
        detector: CardDetecting,
        rectifier: ImageRectifying,
        storage: RectifiedImageStoring,
        dispatcher: ActionDispatching = MainQueueDispatcher(),
        sessionID: UUID = UUID()
    ) {
        self.image = image
        self.detector = detector
        self.rectifier = rectifier
        self.storage = storage
        self.dispatcher = dispatcher
        self.sessionID = sessionID
    }

    public var rotationSteps: RectifyRotation {
        rotation
    }

    // MARK: 检测

    public func start() {
        guard state == .idle else {
            return
        }
        detect()
    }

    public func retry() {
        guard case .failed(let issue) = state, issue.isRetryable else {
            return
        }
        detect()
    }

    /// 手动旋转：累计 90°，丢弃旧框并重新检测。
    public func rotate() {
        switch state {
        case .detecting, .processing, .ready:
            return
        default:
            break
        }
        rotation = rotation.rotatedClockwise()
        currentQuad = nil
        fallbackReason = nil
        detect()
    }

    private func detect() {
        generation += 1
        let currentGeneration = generation
        state = .detecting
        onChange?()

        detector.detect(in: RectifyRequest(image: image, rotation: rotation)) { [weak self] result in
            guard let self else {
                return
            }
            self.dispatcher.performOnMain { [weak self] in
                guard let self, currentGeneration == self.generation else {
                    return
                }
                switch result {
                case .success(let quad):
                    if let quad {
                        self.currentQuad = quad
                        self.fallbackReason = nil
                        self.state = .detected(quad)
                    } else {
                        self.currentQuad = nil
                        self.state = .notDetected
                    }
                case .failure(let error):
                    self.state = .failed(.detectionFailed(message: Self.describe(error)))
                }
                self.onChange?()
            }
        }
    }

    // MARK: 调整

    public func beginAdjust() {
        switch state {
        case .detected(let quad):
            adjustOrigin = .detected(quad)
            currentQuad = quad
            state = .adjusting(quad)
        case .notDetected:
            adjustOrigin = .notDetected
            currentQuad = .fullFrame
            state = .adjusting(.fullFrame)
        default:
            return
        }
        onChange?()
    }

    /// 拖动一个角：非法时保留上一次有效框，只记录拒绝原因。
    public func moveCorner(_ corner: QuadCorner, to point: NormalizedPoint) {
        guard case .adjusting(let quad) = state else {
            return
        }
        do {
            let updated = try quad.moving(corner, to: point)
            currentQuad = updated
            fallbackReason = nil
            lastRejection = nil
            state = .adjusting(updated)
        } catch let error as QuadValidationError {
            lastRejection = error
        } catch {
            lastRejection = .degenerate
        }
        onChange?()
    }

    /// 一键贴边：把框设为整幅图像，并记录回退原因。
    public func snapToEdges() {
        guard case .adjusting = state else {
            return
        }
        currentQuad = .fullFrame
        fallbackReason = .manualSnapToEdges
        lastRejection = nil
        state = .adjusting(.fullFrame)
        onChange?()
    }

    /// 取消调整：恢复进入调整时的框与预览。
    public func cancelAdjust() {
        switch adjustOrigin {
        case .detected(let quad):
            currentQuad = quad
            state = .detected(quad)
        case .notDetected:
            currentQuad = nil
            state = .notDetected
        default:
            return
        }
        fallbackReason = nil
        lastRejection = nil
        onChange?()
    }

    // MARK: 生成

    /// 整图继续：不框选，直接以整幅图像生成处理图。
    public func useFullFrame() {
        switch state {
        case .detected, .adjusting, .notDetected:
            break
        default:
            return
        }
        fallbackReason = state == .notDetected ? .notDetected : .userSelectedFullFrame
        currentQuad = nil
        confirm()
    }

    public func confirm() {
        guard state.canConfirm else {
            return
        }
        generation += 1
        let currentGeneration = generation
        let quad = currentQuad
        let reason = fallbackReason
        let request = RectifyRequest(image: image, rotation: rotation)
        let session = sessionID

        state = .processing
        onChange?()

        dispatcher.performInBackground { [weak self] in
            guard let self else {
                return
            }
            let result = Result { () -> (Data, URL) in
                let data = try self.rectifier.rectify(request, quad: quad)
                let url = try self.storage.store(data, sessionID: session)
                guard self.storage.read(sessionID: session) == data else {
                    throw RectifyIssue.readBackMismatch
                }
                return (data, url)
            }
            self.dispatcher.performOnMain { [weak self] in
                guard let self, currentGeneration == self.generation else {
                    return
                }
                switch result {
                case .success(let payload):
                    let draft = RectifiedDraft(
                        sessionID: session,
                        processedImageData: payload.0,
                        storedURL: payload.1,
                        quad: quad,
                        exifOrientation: self.image.exifOrientation,
                        rotation: self.rotation,
                        fallbackReason: reason
                    )
                    self.state = .ready(draft)
                    self.onHandOff?(draft)
                case .failure(let error):
                    // 半份文件不能留下。
                    self.storage.remove(sessionID: session)
                    self.state = .failed(Self.issue(from: error))
                }
                self.onChange?()
            }
        }
    }

    // MARK: 取消与清理

    /// 把 ready 结果移交给识别会话：返回草稿，并阻止离开页面时删除会话文件。
    /// 只做所有权标记，不复制字节；取消/重拍仍然走 `cancel()` 真正清理。
    public func handOff() -> RectifiedDraft? {
        guard case .ready(let draft) = state else {
            return nil
        }
        isHandedOff = true
        return draft
    }

    /// 从 ready 返回调整：识别无文字或方向不对时，允许重新调整四角或旋转。
    /// 交接标记被撤销，处理图重新生成后才可再次交接。
    public func reopenForAdjustment() {
        guard case .ready(let draft) = state else {
            return
        }
        isHandedOff = false
        lastRejection = nil
        if let quad = draft.quad {
            currentQuad = quad
            adjustOrigin = .detected(quad)
            state = .adjusting(quad)
        } else {
            currentQuad = nil
            fallbackReason = draft.fallbackReason
            state = .notDetected
        }
        onChange?()
    }

    /// 从 ready 直接旋转 90° 并重新检测（B-R03 的手动纠正路径）。
    public func rotateFromReady() {
        guard case .ready = state else {
            return
        }
        reopenForAdjustment()
        rotate()
    }

    /// 取消：清理会话临时文件，回到空闲。不写库、不影响旧数据。
    public func cancel() {
        generation += 1
        storage.remove(sessionID: sessionID)
        isHandedOff = false
        state = .idle
        currentQuad = nil
        fallbackReason = nil
        onChange?()
        onCancel?()
    }

    /// 离开页面时的兜底清理（不触发回调）。已移交给识别会话时不删除。
    public func discard() {
        guard !isHandedOff else {
            return
        }
        generation += 1
        storage.remove(sessionID: sessionID)
    }

    private static func issue(from error: Error) -> RectifyIssue {
        if let issue = error as? RectifyIssue {
            return issue
        }
        if error is CardImageInputError {
            return .decodeFailed
        }
        return .storeFailed(message: describe(error))
    }

    private static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            return text
        }
        return (error as NSError).localizedDescription
    }
}
