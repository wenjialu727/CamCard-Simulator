import Foundation

// MARK: - 交接输入

/// 从 B07 交给 OCR 的稳定输入：两图字节 + 元数据。字节在内存中，不依赖暂存文件是否还在。
public struct RecognizeInput: Equatable {

    public let sessionID: UUID
    /// 原图字节，未裁剪、未重新编码；保留供后续保存。
    public let originalImageData: Data
    /// B07 最终确认的处理图字节，OCR 只消费这一份。
    public let processedImageData: Data
    public let processedImageURL: URL?
    public let exifOrientation: ExifOrientation
    public let rotation: RectifyRotation
    public let fallbackReason: RectifyFallbackReason?
    public let quad: CardQuad?

    public init(draft: RectifiedDraft, originalImageData: Data) {
        self.sessionID = draft.sessionID
        self.originalImageData = originalImageData
        self.processedImageData = draft.processedImageData
        self.processedImageURL = draft.storedURL
        self.exifOrientation = draft.exifOrientation
        self.rotation = draft.rotation
        self.fallbackReason = draft.fallbackReason
        self.quad = draft.quad
    }
}

// MARK: - 识别请求与结果

public struct OCRRequest {

    public let sessionID: UUID
    public let imageData: Data
    public let settings: OCRRequestSettings
    /// 引擎真实进度（0…1）；不提供时界面保持不确定进度，不伪造百分比。
    public let progress: ((Double) -> Void)?

    public init(
        sessionID: UUID,
        imageData: Data,
        settings: OCRRequestSettings,
        progress: ((Double) -> Void)? = nil
    ) {
        self.sessionID = sessionID
        self.imageData = imageData
        self.settings = settings
        self.progress = progress
    }
}

/// 适配器产物：实际生效配置 + 逐行原文 + 本次耗时。
public struct OCRRecognitionOutput: Equatable {

    public let configuration: OCRConfiguration
    public let lines: [OCRTextLine]
    public let durationMilliseconds: Int

    public init(configuration: OCRConfiguration, lines: [OCRTextLine], durationMilliseconds: Int) {
        self.configuration = configuration
        self.lines = lines
        self.durationMilliseconds = durationMilliseconds
    }
}

public protocol OCRTaskCancelling {

    func cancel()
}

/// 文本识别适配器：实现方负责离开主线程、取消底层任务与切回主线程。
public protocol TextRecognizing {

    func recognize(
        _ request: OCRRequest,
        completion: @escaping (Result<OCRRecognitionOutput, Error>) -> Void
    ) -> OCRTaskCancelling
}

/// 超时调度：生产用主队列延时，测试可手动触发。
public protocol TimeoutScheduling {

    func schedule(after seconds: TimeInterval, _ work: @escaping () -> Void) -> OCRTaskCancelling
}

/// 生产实现：主队列延时，可取消。
public struct MainQueueTimeoutScheduler: TimeoutScheduling {

    public init() {}

    public func schedule(after seconds: TimeInterval, _ work: @escaping () -> Void) -> OCRTaskCancelling {
        let item = DispatchWorkItem(block: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
        return WorkItemCancellation(item: item)
    }
}

private struct WorkItemCancellation: OCRTaskCancelling {

    let item: DispatchWorkItem

    func cancel() {
        item.cancel()
    }
}

// MARK: - 会话存档

/// 扫描会话临时文件：原图、处理图与 OCR 原文证据，全部按会话 ID 读写与删除。
public protocol ScanSessionStoring {

    func storeScan(_ input: RecognizeInput) throws -> URL
    func readOriginal(sessionID: UUID) -> Data?
    func readProcessed(sessionID: UUID) -> Data?
    func storeEvidence(_ evidence: OCRRawEvidence, sessionID: UUID) throws -> URL
    func readEvidence(sessionID: UUID) -> OCRRawEvidence?
    func removeEvidence(sessionID: UUID)
    func remove(sessionID: UUID)
}

// MARK: - 问题与状态

public enum OCRIssue: Error, Equatable {

    case decodeFailed
    case recognitionFailed(message: String)
    case timeout
    case archiveFailed(message: String)

    public var message: String {
        switch self {
        case .decodeFailed:
            return "无法读取处理图，请返回校正页重拍或换一张。"
        case .recognitionFailed(let message):
            return "识别失败：\(message)"
        case .timeout:
            return "识别超时，请重试；也可以返回校正页重新取景。"
        case .archiveFailed(let message):
            return "识别原文保存失败：\(message)"
        }
    }

    public var isRetryable: Bool {
        switch self {
        case .decodeFailed:
            return false
        case .recognitionFailed, .timeout, .archiveFailed:
            return true
        }
    }
}

extension OCRIssue: LocalizedError {

    public var errorDescription: String? {
        message
    }
}

public enum OCRState: Equatable {

    case idle
    case preparing
    case recognizing
    case succeeded(OCRRawEvidence)
    case noText(OCRRawEvidence)
    case failed(OCRIssue)
    case cancelled

    public var evidence: OCRRawEvidence? {
        switch self {
        case .succeeded(let evidence), .noText(let evidence):
            return evidence
        default:
            return nil
        }
    }

    public var isBusy: Bool {
        switch self {
        case .preparing, .recognizing:
            return true
        default:
            return false
        }
    }

    public var canRetry: Bool {
        if case .failed(let issue) = self {
            return issue.isRetryable
        }
        return false
    }
}

/// 交给 B09 的结果：两图字节 + 原始证据 + 存档路径；B08 不落库。
public struct RecognizedCardScan: Equatable {

    public let sessionID: UUID
    public let originalImageData: Data
    public let processedImageData: Data
    public let processedImageURL: URL?
    public let evidence: OCRRawEvidence
    public let archiveURL: URL?

    public init(
        sessionID: UUID,
        originalImageData: Data,
        processedImageData: Data,
        processedImageURL: URL?,
        evidence: OCRRawEvidence,
        archiveURL: URL?
    ) {
        self.sessionID = sessionID
        self.originalImageData = originalImageData
        self.processedImageData = processedImageData
        self.processedImageURL = processedImageURL
        self.evidence = evidence
        self.archiveURL = archiveURL
    }
}

// MARK: - 状态机

/// OCR 状态机：准备会话文件、识别、超时、取消、存档与清理。只依赖 Foundation，便于在 Linux 上测试。
public final class OCRViewModel {

    /// 固定超时（秒）；测试可注入更短值。
    public static let defaultTimeout: TimeInterval = 20

    public private(set) var state: OCRState = .idle
    public private(set) var archiveURL: URL?
    /// 识别开始时间，供界面显示真实已用时；不提供伪造百分比。
    public private(set) var startedAt: Date?
    /// 引擎报告的真实进度（0…1）；`nil` 表示引擎未提供或尚未开始。
    public private(set) var progress: Double?
    /// 是否已把结果显式交给抽取会话；置位后页面消失不再清理本次会话文件。
    public private(set) var isHandedOff = false

    public var onChange: (() -> Void)?

    public let input: RecognizeInput
    public let settings: OCRRequestSettings

    public var sessionID: UUID {
        input.sessionID
    }

    private let recognizer: TextRecognizing
    private let sessionStore: ScanSessionStoring
    private let rectifiedStorage: RectifiedImageStoring
    private let dispatcher: ActionDispatching
    private let scheduler: TimeoutScheduling
    private let timeout: TimeInterval
    private let now: () -> Date

    private var generation = 0
    private var activeTask: OCRTaskCancelling?
    private var timeoutTask: OCRTaskCancelling?

    public init(
        input: RecognizeInput,
        settings: OCRRequestSettings = .chineseEnglishAccurate,
        recognizer: TextRecognizing,
        sessionStore: ScanSessionStoring,
        rectifiedStorage: RectifiedImageStoring,
        dispatcher: ActionDispatching = MainQueueDispatcher(),
        scheduler: TimeoutScheduling = MainQueueTimeoutScheduler(),
        timeout: TimeInterval = OCRViewModel.defaultTimeout,
        now: @escaping () -> Date = { Date() }
    ) {
        self.input = input
        self.settings = settings
        self.recognizer = recognizer
        self.sessionStore = sessionStore
        self.rectifiedStorage = rectifiedStorage
        self.dispatcher = dispatcher
        self.scheduler = scheduler
        self.timeout = timeout
        self.now = now
    }

    // MARK: 启动与重试

    public func start() {
        guard state == .idle else {
            return
        }
        begin()
    }

    /// 失败后的原地重试；仅可重试问题生效。
    public func retry() {
        guard case .failed(let issue) = state, issue.isRetryable else {
            return
        }
        begin()
    }

    /// 成功或无文字后重新识别同一份处理图。
    public func restart() {
        switch state {
        case .succeeded, .noText, .cancelled:
            begin()
        default:
            return
        }
    }

    private func begin() {
        generation += 1
        let current = generation
        archiveURL = nil
        startedAt = nil
        progress = nil
        state = .preparing
        onChange?()

        let input = self.input
        dispatcher.performInBackground { [weak self] in
            guard let self else {
                return
            }
            let result: Result<Void, Error>
            do {
                _ = try self.sessionStore.storeScan(input)
                guard self.sessionStore.readProcessed(sessionID: input.sessionID) == input.processedImageData else {
                    throw OCRIssue.archiveFailed(message: "处理图写入后读回不一致。")
                }
                guard self.sessionStore.readOriginal(sessionID: input.sessionID) == input.originalImageData else {
                    throw OCRIssue.archiveFailed(message: "原图写入后读回不一致。")
                }
                result = .success(())
            } catch {
                result = .failure(error)
            }
            self.dispatcher.performOnMain { [weak self] in
                guard let self, current == self.generation else {
                    return
                }
                switch result {
                case .success:
                    self.startRecognition(generation: current)
                case .failure(let error):
                    self.finish(.failure(error), generation: current)
                }
            }
        }
    }

    // MARK: 识别

    private func startRecognition(generation current: Int) {
        guard current == generation else {
            return
        }
        state = .recognizing
        startedAt = now()
        progress = nil
        onChange?()

        let request = OCRRequest(
            sessionID: sessionID,
            imageData: input.processedImageData,
            settings: settings,
            progress: { [weak self] fraction in
                guard let self else {
                    return
                }
                self.dispatcher.performOnMain { [weak self] in
                    guard let self, current == self.generation, self.state == .recognizing else {
                        return
                    }
                    self.progress = min(max(fraction, 0), 1)
                    self.onChange?()
                }
            }
        )
        let token = recognizer.recognize(request) { [weak self] result in
            guard let self else {
                return
            }
            self.dispatcher.performOnMain { [weak self] in
                guard let self, current == self.generation, self.state == .recognizing else {
                    return
                }
                self.finish(result, generation: current)
            }
        }

        guard current == generation else {
            token.cancel()
            return
        }
        if state != .recognizing {
            return
        }
        activeTask = token
        timeoutTask = scheduler.schedule(after: timeout) { [weak self] in
            guard let self else {
                return
            }
            self.dispatcher.performOnMain { [weak self] in
                guard let self, current == self.generation, self.state == .recognizing else {
                    return
                }
                // 让迟到结果与迟到超时都失效。
                self.generation += 1
                self.activeTask?.cancel()
                self.activeTask = nil
                self.timeoutTask = nil
                self.startedAt = nil
                self.progress = nil
                self.state = .failed(.timeout)
                self.onChange?()
            }
        }
    }

    private func finish(_ result: Result<OCRRecognitionOutput, Error>, generation current: Int) {
        guard current == generation else {
            return
        }
        timeoutTask?.cancel()
        timeoutTask = nil
        activeTask = nil
        startedAt = nil
        progress = nil

        switch result {
        case .failure(let error):
            state = .failed(Self.issue(from: error))
            onChange?()

        case .success(let output):
            let evidence = OCRRawEvidence(
                sessionID: sessionID,
                configuration: output.configuration,
                durationMilliseconds: output.durationMilliseconds,
                lines: output.lines,
                recognizedAt: now()
            )
            do {
                let url = try sessionStore.storeEvidence(evidence, sessionID: sessionID)
                guard let stored = sessionStore.readEvidence(sessionID: sessionID), stored == evidence else {
                    throw OCRIssue.archiveFailed(message: "识别原文写入后读回不一致。")
                }
                archiveURL = url
                state = evidence.hasText ? .succeeded(evidence) : .noText(evidence)
            } catch {
                if let issue = error as? OCRIssue {
                    state = .failed(issue)
                } else {
                    state = .failed(.archiveFailed(message: Self.describe(error)))
                }
            }
            onChange?()
        }
    }

    // MARK: 取消与清理

    /// 取消识别：取消底层任务并让所有迟到回调失效；不删除两图（用户可能还要返回校正）。
    public func cancel() {
        guard state.isBusy else {
            return
        }
        generation += 1
        activeTask?.cancel()
        activeTask = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        startedAt = nil
        progress = nil
        state = .cancelled
        onChange?()
    }

    /// 返回校正：取消任务、移除原文证据、保留原图与处理图。
    public func releaseForAdjustment() {
        generation += 1
        isHandedOff = false
        activeTask?.cancel()
        activeTask = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        sessionStore.removeEvidence(sessionID: sessionID)
        archiveURL = nil
        startedAt = nil
        progress = nil
        if state != .idle {
            state = .idle
            onChange?()
        }
    }

    /// 显式前进到字段抽取：返回交接结构并把本会话标记为已移交，不删除任何文件。
    /// 只有「下一步」路径会调用它；未前进时页面消失仍按返回校正清理。
    public func handOffForExtraction() -> RecognizedCardScan? {
        guard let scan = recognizedScan() else {
            return nil
        }
        generation += 1
        activeTask?.cancel()
        activeTask = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        startedAt = nil
        progress = nil
        isHandedOff = true
        onChange?()
        return scan
    }

    /// 识别页消失时的兜底：已显式移交则保留本次会话文件，否则按返回校正处理。
    public func handlePageDisappear() {
        guard !isHandedOff else {
            return
        }
        releaseForAdjustment()
    }

    /// 结束本次识别会话：只清理本会话的扫描文件与 B07 暂存文件。
    public func abandon() {
        generation += 1
        isHandedOff = false
        activeTask?.cancel()
        activeTask = nil
        timeoutTask?.cancel()
        timeoutTask = nil
        sessionStore.removeEvidence(sessionID: sessionID)
        sessionStore.remove(sessionID: sessionID)
        rectifiedStorage.remove(sessionID: sessionID)
        archiveURL = nil
        startedAt = nil
        progress = nil
        state = .cancelled
        onChange?()
    }

    /// B09 交接：仅在成功或无文字时可用。
    public func recognizedScan() -> RecognizedCardScan? {
        guard let evidence = state.evidence else {
            return nil
        }
        return RecognizedCardScan(
            sessionID: sessionID,
            originalImageData: input.originalImageData,
            processedImageData: input.processedImageData,
            processedImageURL: input.processedImageURL,
            evidence: evidence,
            archiveURL: archiveURL
        )
    }

    private static func issue(from error: Error) -> OCRIssue {
        if let issue = error as? OCRIssue {
            return issue
        }
        return .recognitionFailed(message: describe(error))
    }

    private static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            return text
        }
        return (error as NSError).localizedDescription
    }
}
