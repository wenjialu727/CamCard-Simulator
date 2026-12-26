import Foundation

/// 校对轨迹中的一个字段：抽取前值、用户终值、来源与标疑全部留档。
public struct ReviewedFieldSnapshot: Codable, Equatable {

    public let key: ContactFieldKey
    public let rawValues: [String]
    public let finalValues: [String]
    public let origin: FieldOrigin
    public let flags: [FieldReviewFlag]

    public init(
        key: ContactFieldKey,
        rawValues: [String],
        finalValues: [String],
        origin: FieldOrigin,
        flags: [FieldReviewFlag]
    ) {
        self.key = key
        self.rawValues = rawValues
        self.finalValues = finalValues
        self.origin = origin
        self.flags = flags
    }
}

/// 校对轨迹：保存后 `extraction.json` 与 `ocr.json` 会被清理，`BusinessCard` 又不含
/// 部门与邮编，因此抽取前结构化结果、逐字段原值/终值、被删除的多值条目与标疑原因
/// 必须随名片单独留档。存放于 `<root>/Reviews/<cardID>.json`，不进 `Cards/`。
public struct VerificationRecord: Codable, Equatable {

    public let cardID: CardID
    public let sessionID: UUID
    /// 归整到整秒，保证 ISO 8601 存档往返后逐字段相等。
    public let savedAt: Date
    public let extraction: ContactExtraction
    /// 固定 12 项，声明顺序。
    public let fields: [ReviewedFieldSnapshot]

    public init(
        cardID: CardID,
        sessionID: UUID,
        savedAt: Date,
        extraction: ContactExtraction,
        fields: [ReviewedFieldSnapshot]
    ) {
        self.cardID = cardID
        self.sessionID = sessionID
        self.savedAt = Date(timeIntervalSince1970: floor(savedAt.timeIntervalSince1970))
        self.extraction = extraction
        let byKey = Dictionary(fields.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        self.fields = ContactFieldKey.allCases.map { key in
            byKey[key] ?? ReviewedFieldSnapshot(
                key: key,
                rawValues: [],
                finalValues: [],
                origin: .unrecognized,
                flags: []
            )
        }
    }

    public func field(_ key: ContactFieldKey) -> ReviewedFieldSnapshot? {
        fields.first { $0.key == key }
    }
}

/// 校对轨迹存档：B10 的旧 `Reviews/<cardID>.json` 读写与清理。
/// B10.1 起产品写入改为内联信封，本协议只承担旧数据兼容与清理。
public protocol VerificationArchiving {

    func store(_ record: VerificationRecord) throws -> URL
    /// 不存在返回 nil；读取失败、解码失败或轨迹标识错配必须抛错，不得静默降级。
    func read(cardID: CardID) throws -> VerificationRecord?
    /// 只判断文件是否存在，不读取、不解码；用于删除与重试清理。
    func contains(cardID: CardID) -> Bool
    /// 删除失败必须抛出，不得静默忽略，以便诊断与重试。
    func remove(cardID: CardID) throws
}
