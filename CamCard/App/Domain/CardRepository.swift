import Foundation

/// 列表读取结果：正常记录与异常记录分开，异常不隐藏、不自动清理。
public struct CardLibrarySnapshot: Equatable {

    public let cards: [BusinessCard]
    public let corrupted: [CorruptedCardRecord]

    public init(cards: [BusinessCard], corrupted: [CorruptedCardRecord] = []) {
        self.cards = cards
        self.corrupted = corrupted
    }
}

/// 无法正常读取的记录：标识为文件名（不含扩展名），原文件保持不动。
public struct CorruptedCardRecord: Equatable {

    public let identifier: String
    public let reason: String

    public init(identifier: String, reason: String) {
        self.identifier = identifier
        self.reason = reason
    }
}

/// 持久化错误：分支互不相同，调用方可分别处理。
public enum CardRepositoryError: Error, Equatable {
    case invalidCard(BusinessCardValidationError)
    case duplicateID(CardID)
    case notFound(CardID)
    case missingImage(CardID)
    case corruptedRecord(identifier: String, reason: String)
    case unsupportedSchemaVersion(identifier: String, found: Int, supported: Int)
    case identityMismatch(identifier: String, embeddedID: CardID)
    case recordSourceDowngradeRejected(CardID)
    case writeFailed(operation: String, reason: String)
    case readFailed(operation: String, reason: String)
    /// 该仓库实现不支持携带校对轨迹写入；默认实现用它避免静默丢轨迹。
    case verificationTraceUnsupported
    /// 轨迹的 cardID 与名片不一致，拒绝写入。
    case verificationTraceMismatch(cardID: CardID, embeddedID: CardID)
    /// 名片已提交，但旧轨迹副本清理失败；记录与内联轨迹仍完整，可重试。
    case traceCleanupFailed(cardID: CardID, reason: String)
}

extension CardRepositoryError: LocalizedError {

    public var errorDescription: String? {
        switch self {
        case .invalidCard(let reason):
            return "名片无效：\(reason.rawValue)"
        case .duplicateID(let id):
            return "已存在同一标识的名片：\(id)"
        case .notFound(let id):
            return "未找到名片：\(id)"
        case .missingImage(let id):
            return "扫描记录缺少图像：\(id)"
        case .corruptedRecord(let identifier, let reason):
            return "记录损坏（\(identifier)）：\(reason)"
        case .unsupportedSchemaVersion(let identifier, let found, let supported):
            return "记录版本不受支持（\(identifier)）：实际 \(found)，支持 \(supported)"
        case .identityMismatch(let identifier, let embeddedID):
            return "记录身份错配（\(identifier)）：内部标识为 \(embeddedID)"
        case .recordSourceDowngradeRejected(let id):
            return "拒绝把扫描记录改为手录而丢失原图与识别证据：\(id)"
        case .writeFailed(let operation, let reason):
            return "写入失败（\(operation)）：\(reason)"
        case .readFailed(let operation, let reason):
            return "读取失败（\(operation)）：\(reason)"
        case .verificationTraceUnsupported:
            return "当前仓库不支持携带校对轨迹写入"
        case .verificationTraceMismatch(let cardID, let embeddedID):
            return "校对轨迹标识与名片不一致（名片 \(cardID)，轨迹 \(embeddedID)）"
        case .traceCleanupFailed(let cardID, let reason):
            return "记录已提交，但旧校对轨迹清理失败（\(cardID)）：\(reason)"
        }
    }
}

/// 名片仓库：领域层只依赖本协议，具体存储由基础设施层实现并在装配时注入。
public protocol CardRepository {

    /// 新增一条记录；校验失败或写入失败均抛错，且不留下半条记录。
    func insert(_ card: BusinessCard) throws
    /// 更新已有记录；写入失败时旧版本仍可读。
    func update(_ card: BusinessCard) throws
    /// 按 ID 读取；不存在返回 nil，损坏或缺图抛错。
    func card(id: CardID) throws -> BusinessCard?
    /// 读取全部正常记录（按 createdAt 倒序，同一时间按 id 升序）与异常记录。
    func snapshot() throws -> CardLibrarySnapshot
    /// 删除一条记录；只清理该记录自身的文件。
    func delete(id: CardID) throws

    /// 新增一条记录并把校对轨迹放在同一份原子信封里提交。
    /// 记录、双图、识别证据与轨迹必须完整提交或完全不提交。
    func insert(_ card: BusinessCard, verification: VerificationRecord?) throws
    /// 更新记录并保留已有轨迹；显式传入的轨迹优先于旧轨迹。
    func update(_ card: BusinessCard, verification: VerificationRecord?) throws
    /// 读取记录的校对轨迹：内联优先，兼容 B10 旧 `Reviews` 文件；不存在返回 nil。
    func verification(cardID: CardID) throws -> VerificationRecord?
}

extension CardRepository {

    /// 不具备信封能力的仓库拒绝带轨迹写入，避免静默丢失追溯数据。
    public func insert(_ card: BusinessCard, verification: VerificationRecord?) throws {
        guard verification == nil else {
            throw CardRepositoryError.verificationTraceUnsupported
        }
        try insert(card)
    }

    public func update(_ card: BusinessCard, verification: VerificationRecord?) throws {
        guard verification == nil else {
            throw CardRepositoryError.verificationTraceUnsupported
        }
        try update(card)
    }

    public func verification(cardID: CardID) throws -> VerificationRecord? {
        nil
    }
}
