import Foundation

// MARK: - 问题与状态

public enum VerificationIssue: Error, Equatable {

    case imagesMissing(message: String)
    case sessionMismatch(message: String)
    case evidenceMismatch(message: String)
    case noContactInformation
    case saveFailed(message: String)
    case readBackMismatch(message: String)
    /// 提交点之前被取消；正常情况下不展示，仅用于后台提前退出。
    case cancelled

    public var message: String {
        switch self {
        case .imagesMissing(let message):
            return "本次扫描缺少可用的原图或处理图（\(message)）。请返回校正页重新取景，未写入任何记录。"
        case .sessionMismatch(let message):
            return "抽取结果不属于当前扫描会话（\(message)），已拒绝保存。"
        case .evidenceMismatch(let message):
            return "识别证据不一致（\(message)），已拒绝保存。"
        case .noContactInformation:
            return "至少填写一项联系信息（姓名、公司、职位、电话、邮箱、网址或地址）后才能保存。"
        case .saveFailed(let message):
            return "保存失败：\(message)。草稿与会话证据已保留，可重试。"
        case .readBackMismatch(let message):
            return "记录已提交，但读回校验失败：\(message)。未删除该记录，请重试或重新打开确认。"
        case .cancelled:
            return "保存已在提交前取消。"
        }
    }

    /// 结构性拒绝需要用户改数据或返回上一步；写入类失败可原地重试。
    public var isRetryable: Bool {
        switch self {
        case .saveFailed, .readBackMismatch:
            return true
        case .imagesMissing, .sessionMismatch, .evidenceMismatch, .noContactInformation, .cancelled:
            return false
        }
    }
}

extension VerificationIssue: LocalizedError {

    public var errorDescription: String? {
        message
    }
}

public enum VerificationState: Equatable {

    case editing
    case saving
    case saved(BusinessCard)
    case failed(VerificationIssue)
    /// 返回上一步：不落库、不清理，可再次进入校对。
    case exited
    /// 最终取消 / 侧滑退出：不落库，已按会话清理临时文件。
    case cancelled
}

// MARK: - 状态机

/// 人工校对与保存：消费 B09 的 `ContactExtraction` 与 `RecognizedCardScan`。
///
/// - 进入本会话不调用 `abandon`、不删除任何文件；
/// - 只有显式 `save()` 才写库；
/// - 成功提交后才按会话清理临时文件；
/// - 失败保留草稿与会话证据，可原地重试。
public final class VerificationViewModel {

    public private(set) var state: VerificationState = .editing
    public private(set) var draft: VerificationDraft
    public private(set) var savedCard: BusinessCard?

    public var onChange: (() -> Void)?
    public var onSaved: ((BusinessCard) -> Void)?

    public let scan: RecognizedCardScan
    public let extraction: ContactExtraction

    public var sessionID: UUID {
        scan.sessionID
    }

    private let repository: CardRepository
    private let extractionArchiver: ExtractionArchiving
    private let sessionStore: ScanSessionStoring
    private let rectifiedStorage: RectifiedImageStoring
    private let dispatcher: ActionDispatching
    private let makeID: () -> CardID
    private let now: () -> Date

    private var generation = 0
    /// 一次保存事务的固定身份：失败重试沿用，保证信封逐字节相同、落库幂等。
    private var pendingCommit: CommitIdentity?
    private var activeAttempt: SaveAttempt?

    public init(
        scan: RecognizedCardScan,
        extraction: ContactExtraction,
        repository: CardRepository,
        extractionArchiver: ExtractionArchiving,
        sessionStore: ScanSessionStoring,
        rectifiedStorage: RectifiedImageStoring,
        dispatcher: ActionDispatching = MainQueueDispatcher(),
        makeID: @escaping () -> CardID = { CardID() },
        now: @escaping () -> Date = Date.init
    ) {
        self.scan = scan
        self.extraction = extraction
        self.repository = repository
        self.extractionArchiver = extractionArchiver
        self.sessionStore = sessionStore
        self.rectifiedStorage = rectifiedStorage
        self.dispatcher = dispatcher
        self.makeID = makeID
        self.now = now
        self.draft = VerificationDraft(extraction: extraction)
    }

    // MARK: 可编辑性

    public var canEdit: Bool {
        switch state {
        case .editing, .failed:
            return true
        case .saving, .saved, .exited, .cancelled:
            return false
        }
    }

    public var canSave: Bool {
        canEdit && savedCard == nil
    }

    // MARK: 编辑动作（只改草稿，不写库）

    public func update(_ key: ContactFieldKey, text: String) {
        guard canEdit else {
            return
        }
        draft.update(key, text: text)
        didEdit()
    }

    @discardableResult
    public func append(_ key: ContactFieldKey, text: String) -> Bool {
        guard canEdit else {
            return false
        }
        let appended = draft.append(key, text: text)
        if appended {
            didEdit()
        }
        return appended
    }

    public func update(_ key: ContactFieldKey, at index: Int, text: String) {
        guard canEdit else {
            return
        }
        draft.update(key, at: index, text: text)
        didEdit()
    }

    public func remove(_ key: ContactFieldKey, at index: Int) {
        guard canEdit else {
            return
        }
        draft.remove(key, at: index)
        didEdit()
    }

    /// 撤销局部编辑：恢复该字段抽取前值。
    public func revert(_ key: ContactFieldKey) {
        guard canEdit else {
            return
        }
        draft.revert(key)
        didEdit()
    }

    public func revertAll() {
        guard canEdit else {
            return
        }
        draft.revertAll()
        didEdit()
    }

    private func didEdit() {
        if case .failed = state {
            state = .editing
        }
        onChange?()
    }

    // MARK: 保存

    /// 仅在用户显式确认时调用；返回是否受理本次保存请求。
    @discardableResult
    public func save() -> Bool {
        guard canSave else {
            return false
        }
        guard draft.hasContactInformation else {
            state = .failed(.noContactInformation)
            onChange?()
            return false
        }

        let identity = pendingCommit ?? CommitIdentity(
            cardID: makeID(),
            createdAt: now(),
            savedAt: now()
        )
        pendingCommit = identity
        let attempt = SaveAttempt()
        activeAttempt = attempt

        generation += 1
        let current = generation
        let draft = self.draft
        let scan = self.scan
        let extraction = self.extraction
        let makeRecognition = Self.makeRecognition(from:)

        state = .saving
        onChange?()

        dispatcher.performInBackground { [weak self] in
            guard let self else {
                return
            }
            let result: Result<BusinessCard, VerificationIssue>
            do {
                guard !scan.originalImageData.isEmpty, !scan.processedImageData.isEmpty else {
                    throw VerificationIssue.imagesMissing(message: "原图或处理图为空")
                }
                guard let original = self.sessionStore.readOriginal(sessionID: scan.sessionID),
                      original == scan.originalImageData
                else {
                    throw VerificationIssue.imagesMissing(message: "原图暂存不可读或与本次扫描不一致")
                }
                guard let processed = self.sessionStore.readProcessed(sessionID: scan.sessionID),
                      processed == scan.processedImageData
                else {
                    throw VerificationIssue.imagesMissing(message: "处理图暂存不可读或与本次扫描不一致")
                }
                guard extraction.sessionID == scan.sessionID else {
                    throw VerificationIssue.sessionMismatch(
                        message: "抽取会话 \(extraction.sessionID.uuidString) 与扫描会话 \(scan.sessionID.uuidString) 不一致"
                    )
                }
                guard extraction.rawText == scan.evidence.rawText else {
                    throw VerificationIssue.evidenceMismatch(message: "抽取结果原文与 OCR 原文不一致")
                }
                guard let storedExtraction = self.extractionArchiver.readExtraction(sessionID: scan.sessionID),
                      storedExtraction == extraction
                else {
                    throw VerificationIssue.evidenceMismatch(message: "extraction.json 读回与内存结果不一致")
                }

                let card: BusinessCard
                do {
                    card = try draft.makeCard(
                        images: CardImages(
                            originalImage: scan.originalImageData,
                            processedImage: scan.processedImageData
                        ),
                        recognition: makeRecognition(scan.evidence),
                        id: identity.cardID,
                        createdAt: identity.createdAt
                    )
                } catch {
                    throw VerificationIssue.saveFailed(message: "名片校验未通过：\(Self.describe(error))")
                }

                let record = draft.makeRecord(
                    cardID: identity.cardID,
                    sessionID: scan.sessionID,
                    savedAt: identity.savedAt,
                    extraction: extraction
                )

                // 提交门：只有仍处于 pending 才允许进入唯一一次原子写入。
                guard attempt.beginCommit() else {
                    throw VerificationIssue.cancelled
                }
                do {
                    try self.repository.insert(card, verification: record)
                } catch {
                    attempt.failCommit()
                    throw VerificationIssue.saveFailed(message: Self.describe(error))
                }
                attempt.finishCommit()

                do {
                    guard let storedCard = try self.repository.card(id: identity.cardID) else {
                        throw VerificationIssue.readBackMismatch(message: "提交后未能读回名片")
                    }
                    guard Self.matches(storedCard, expected: card) else {
                        throw VerificationIssue.readBackMismatch(
                            message: "双图、原文或字段与提交值不一致"
                        )
                    }
                    guard let storedRecord = try self.repository.verification(cardID: identity.cardID),
                          storedRecord == record
                    else {
                        throw VerificationIssue.readBackMismatch(message: "校对轨迹与提交值不一致")
                    }
                } catch {
                    // 已过提交点：先核实已提交状态，不删除、不重复新建。
                    if let issue = error as? VerificationIssue {
                        throw issue
                    }
                    throw VerificationIssue.readBackMismatch(message: Self.describe(error))
                }

                self.cleanupSession()
                result = .success(card)
            } catch let issue as VerificationIssue {
                result = .failure(issue)
            } catch {
                result = .failure(.saveFailed(message: Self.describe(error)))
            }

            self.dispatcher.performOnMain { [weak self] in
                // 只有提交点之前取消成功才会改变代际；此时后台必然没有写入。
                guard let self, current == self.generation else {
                    return
                }
                self.activeAttempt = nil
                switch result {
                case .success(let card):
                    self.pendingCommit = nil
                    self.savedCard = card
                    self.state = .saved(card)
                    self.onChange?()
                    self.onSaved?(card)
                case .failure(let issue):
                    self.state = .failed(issue)
                    self.onChange?()
                }
            }
        }
        return true
    }

    // MARK: 离开路径

    /// 返回上一步：提交点之前取消并保留会话；已进入提交则取消无效，保存继续完成。
    public func prepareForPreviousStep() {
        guard savedCard == nil, state != .cancelled else {
            return
        }
        if let attempt = activeAttempt, !attempt.cancel() {
            return
        }
        activeAttempt = nil
        generation += 1
        state = .exited
        onChange?()
    }

    /// 最终取消 / 放弃：提交点之前取消才生效；生效后不落库并只按本会话清理临时文件。
    public func abandon() {
        guard savedCard == nil, state != .cancelled else {
            return
        }
        if let attempt = activeAttempt, !attempt.cancel() {
            return
        }
        activeAttempt = nil
        generation += 1
        cleanupSession()
        state = .cancelled
        onChange?()
    }

    /// 页面消失的兜底：未保存的编辑态、失败态与保存中都按最终取消处理；
    /// 已保存或已显式离开时为空操作。
    public func handlePageDisappear() {
        switch state {
        case .editing, .failed, .saving:
            abandon()
        case .saved, .exited, .cancelled:
            return
        }
    }

    // MARK: 内部

    private func cleanupSession() {
        extractionArchiver.removeExtraction(sessionID: scan.sessionID)
        sessionStore.removeEvidence(sessionID: scan.sessionID)
        sessionStore.remove(sessionID: scan.sessionID)
        rectifiedStorage.remove(sessionID: scan.sessionID)
    }

    static func makeRecognition(from evidence: OCRRawEvidence) -> RecognitionEvidence {
        let configuration = evidence.configuration
        return RecognitionEvidence(
            rawText: evidence.rawText,
            languages: configuration.effectiveLanguages,
            engineIdentifier: "vision.rev\(configuration.revision)",
            recognizedAt: evidence.recognizedAt,
            durationMilliseconds: evidence.durationMilliseconds
        )
    }

    /// 保存后读回校验：双图字节、原文与元数据、逐字段原值/终值、多值数量与顺序。
    static func matches(_ actual: BusinessCard, expected: BusinessCard) -> Bool {
        guard actual.id == expected.id, actual.recordSource == expected.recordSource else {
            return false
        }
        guard actual.images == expected.images else {
            return false
        }
        guard let actualRecognition = actual.recognition, let expectedRecognition = expected.recognition else {
            return false
        }
        guard actualRecognition.rawText == expectedRecognition.rawText,
              actualRecognition.languages == expectedRecognition.languages,
              actualRecognition.engineIdentifier == expectedRecognition.engineIdentifier,
              actualRecognition.durationMilliseconds == expectedRecognition.durationMilliseconds
        else {
            return false
        }

        let singleValues: [(FieldValue, FieldValue)] = [
            (actual.name, expected.name),
            (actual.company, expected.company),
            (actual.jobTitle, expected.jobTitle),
            (actual.website, expected.website),
            (actual.address, expected.address),
            (actual.notes, expected.notes)
        ]
        guard singleValues.allSatisfy({ $0.0 == $0.1 }) else {
            return false
        }

        let multiValues: [(MultiValueField, MultiValueField)] = [
            (actual.mobile, expected.mobile),
            (actual.phone, expected.phone),
            (actual.fax, expected.fax),
            (actual.email, expected.email)
        ]
        guard multiValues.allSatisfy({ $0.0.values == $0.1.values }) else {
            return false
        }

        return actual.tags == expected.tags
    }

    private static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            return text
        }
        return (error as NSError).localizedDescription
    }
}

// MARK: - 提交身份与提交门

/// 一次保存事务的固定身份：失败重试沿用同一组值，保证信封逐字节相同。
private struct CommitIdentity {

    let cardID: CardID
    let createdAt: Date
    let savedAt: Date
}

/// 提交门：`pending` 可被取消；进入 `committing` 后取消无效，避免误删已提交记录。
private final class SaveAttempt {

    private enum Phase {
        case pending
        case committing
        case committed
        case cancelled
    }

    private let lock = NSLock()
    private var phase: Phase = .pending

    /// 返回是否成功进入提交；已取消则返回 false，后台必须零写入退出。
    func beginCommit() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard case .pending = phase else {
            return false
        }
        phase = .committing
        return true
    }

    func finishCommit() {
        lock.lock()
        defer { lock.unlock() }
        if case .committing = phase {
            phase = .committed
        }
    }

    /// 写入失败：回到 pending，允许同一身份重试。
    func failCommit() {
        lock.lock()
        defer { lock.unlock() }
        if case .committing = phase {
            phase = .pending
        }
    }

    /// 仅 pending 可取消；committing/committed 时返回 false。
    func cancel() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard case .pending = phase else {
            return false
        }
        phase = .cancelled
        return true
    }
}
