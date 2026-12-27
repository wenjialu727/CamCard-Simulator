import Foundation

/// 校对页中单个字段的可编辑状态。
///
/// 不变量：
/// - 单值字段最多一个 `FieldValue`；多值字段有序、不留空白；
/// - `rawValues` 是抽取前结构化值，只读，用于「原值/终值」追溯与撤销；
/// - 标疑带原因与行号，用户改写或清空后置为「已人工处理」，原因不删除。
public struct VerificationFieldDraft: Equatable {

    public let key: ContactFieldKey
    public private(set) var values: [FieldValue]
    public let rawValues: [String]
    /// 抽取阶段给出的来源行号，供界面显示「来源第 N 行」。
    public let sourceLineIndices: [Int]
    public private(set) var flags: [FieldReviewFlag]

    private let initialValues: [FieldValue]
    private let baseFlags: [FieldReviewFlag]

    init(
        key: ContactFieldKey,
        values: [FieldValue],
        rawValues: [String],
        sourceLineIndices: [Int] = [],
        flags: [FieldReviewFlag]
    ) {
        self.key = key
        let cleaned = values.filter { !$0.isBlank }
        self.values = key.isMultiValued ? cleaned : Array(cleaned.prefix(1))
        self.rawValues = rawValues
        self.sourceLineIndices = sourceLineIndices
        self.flags = flags
        self.initialValues = self.values
        self.baseFlags = flags
    }

    /// 无最终值即视为空：识别为空与人工清空都算空，但后者仍保留 `rawValues`。
    public var isEmpty: Bool {
        finalValues.isEmpty
    }

    /// 最终值列表（已清空的单值不计入）。
    public var finalValues: [String] {
        values.compactMap(\.finalValue)
    }

    /// 供输入框展示：清空的单值显示为空串，而不是 nil。
    public var editableValues: [String] {
        values.map { $0.finalValue ?? "" }
    }

    public var primaryOrigin: FieldOrigin {
        values.first?.origin ?? .unrecognized
    }

    /// 字段级来源摘要：区分未识别 / 识别 / 人工修改 / 人工清空。
    public var summaryOrigin: FieldOrigin {
        if finalValues.isEmpty {
            return rawValues.isEmpty ? .unrecognized : .cleared
        }
        return finalValues == rawValues ? .recognized : .edited
    }

    public var hasUnresolvedFlags: Bool {
        flags.contains { !$0.isResolved }
    }

    // MARK: 编辑（由 VerificationDraft 调用）

    mutating func setSingle(_ text: String) {
        guard !key.isMultiValued else {
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = values.first
        if trimmed.isEmpty {
            if let base, base.rawStructuredValue != nil {
                values = [base.cleared()]
            } else {
                values = []
            }
        } else {
            values = [(base ?? .empty).edited(to: text)]
        }
        syncFlagResolution()
    }

    mutating func appendValue(_ text: String) -> Bool {
        guard key.isMultiValued else {
            return false
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        values.append(FieldValue.empty.edited(to: text))
        syncFlagResolution()
        return true
    }

    mutating func updateValue(at index: Int, text: String) {
        guard key.isMultiValued, values.indices.contains(index) else {
            return
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            values.remove(at: index)
        } else {
            values[index] = values[index].edited(to: text)
        }
        syncFlagResolution()
    }

    mutating func removeValue(at index: Int) {
        guard key.isMultiValued, values.indices.contains(index) else {
            return
        }
        values.remove(at: index)
        syncFlagResolution()
    }

    /// 撤销本字段的局部编辑：恢复抽取前值与未处理标疑。
    mutating func revert() {
        values = initialValues
        flags = baseFlags
    }

    private mutating func syncFlagResolution() {
        let resolved = summaryOrigin == .edited || summaryOrigin == .cleared
        flags = flags.map { $0.withResolved(resolved) }
    }
}

/// 12 字段校对草稿：只承载用户可见的编辑结果，不写库、不推断、不补全。
public struct VerificationDraft: Equatable {

    public private(set) var fields: [VerificationFieldDraft]

    public init(extraction: ContactExtraction) {
        fields = ContactFieldKey.allCases.map { key in
            let field = extraction.field(key)
            return VerificationFieldDraft(
                key: key,
                values: field.values.map { FieldValue.recognized($0.text) },
                rawValues: field.values.map(\.text),
                sourceLineIndices: field.sourceLineIndices,
                flags: VerificationFlagBuilder.flags(for: field) + VerificationFlagBuilder.crossChecks(key, extraction)
            )
        }
    }

    public func field(_ key: ContactFieldKey) -> VerificationFieldDraft {
        fields.first { $0.key == key }
            ?? VerificationFieldDraft(key: key, values: [], rawValues: [], flags: [])
    }

    /// 与 `BusinessCard.hasContactInformation` 同义：标签、备注不构成有效名片。
    public var hasContactInformation: Bool {
        let singles: [ContactFieldKey] = [.name, .company, .jobTitle, .website, .address]
        let hasSingle = singles.contains { key in
            guard let value = field(key).values.first?.finalValue else {
                return false
            }
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if hasSingle {
            return true
        }
        let multis: [ContactFieldKey] = [.mobile, .phone, .fax, .email]
        return multis.contains { key in
            field(key).finalValues.contains {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
        }
    }

    public var flaggedFieldCount: Int {
        fields.filter { !$0.flags.isEmpty }.count
    }

    public var unresolvedFlagCount: Int {
        fields.reduce(0) { partial, field in
            partial + field.flags.filter { !$0.isResolved }.count
        }
    }

    public var editedFieldCount: Int {
        fields.filter { $0.summaryOrigin == .edited || $0.summaryOrigin == .cleared }.count
    }

    // MARK: 编辑入口

    public mutating func update(_ key: ContactFieldKey, text: String) {
        guard let index = fieldIndex(key) else {
            return
        }
        fields[index].setSingle(text)
    }

    @discardableResult
    public mutating func append(_ key: ContactFieldKey, text: String) -> Bool {
        guard let index = fieldIndex(key) else {
            return false
        }
        return fields[index].appendValue(text)
    }

    public mutating func update(_ key: ContactFieldKey, at index: Int, text: String) {
        guard let fieldIndex = fieldIndex(key) else {
            return
        }
        fields[fieldIndex].updateValue(at: index, text: text)
    }

    public mutating func remove(_ key: ContactFieldKey, at index: Int) {
        guard let fieldIndex = fieldIndex(key) else {
            return
        }
        fields[fieldIndex].removeValue(at: index)
    }

    public mutating func revert(_ key: ContactFieldKey) {
        guard let index = fieldIndex(key) else {
            return
        }
        fields[index].revert()
    }

    public mutating func revertAll() {
        for index in fields.indices {
            fields[index].revert()
        }
    }

    // MARK: 落库映射

    /// 只映射 `BusinessCard` 的 13 项字段；部门与邮编留在校对轨迹里。
    public func makeCard(
        images: CardImages,
        recognition: RecognitionEvidence,
        id: CardID = CardID(),
        createdAt: Date = Date()
    ) throws -> BusinessCard {
        var card = BusinessCard(id: id, recordSource: .scan, createdAt: createdAt)
        card.name = singleValue(.name)
        card.company = singleValue(.company)
        card.jobTitle = singleValue(.jobTitle)
        card.mobile = multiValue(.mobile)
        card.phone = multiValue(.phone)
        card.fax = multiValue(.fax)
        card.email = multiValue(.email)
        card.website = singleValue(.website)
        card.address = singleValue(.address)
        card.notes = singleValue(.notes)
        card.images = images
        card.recognition = recognition
        try card.validate()
        return card
    }

    public func makeRecord(
        cardID: CardID,
        sessionID: UUID,
        savedAt: Date,
        extraction: ContactExtraction
    ) -> VerificationRecord {
        VerificationRecord(
            cardID: cardID,
            sessionID: sessionID,
            savedAt: savedAt,
            extraction: extraction,
            fields: fields.map { field in
                ReviewedFieldSnapshot(
                    key: field.key,
                    rawValues: field.rawValues,
                    finalValues: field.finalValues,
                    origin: field.summaryOrigin,
                    flags: field.flags
                )
            }
        )
    }

    private func fieldIndex(_ key: ContactFieldKey) -> Int? {
        fields.firstIndex { $0.key == key }
    }

    private func singleValue(_ key: ContactFieldKey) -> FieldValue {
        field(key).values.first ?? .empty
    }

    private func multiValue(_ key: ContactFieldKey) -> MultiValueField {
        MultiValueField(field(key).values)
    }
}

/// 字段来源的界面文案：未识别 / 识别 / 人工修改 / 人工清空。
extension FieldOrigin {

    public var displayName: String {
        switch self {
        case .unrecognized:
            return "未识别"
        case .recognized:
            return "识别"
        case .edited:
            return "人工修改"
        case .cleared:
            return "人工清空"
        }
    }
}

// MARK: - 标疑生成

/// 只把抽取阶段已有的证据转成「字段级提示」，不做第二次识别，也不参与准确率统计。
enum VerificationFlagBuilder {

    /// 仅用于界面提示的展示阈值；S06 的误报/漏报仍按验收口径在冻结验证集上单独实测。
    static let lowConfidenceThreshold = 0.60

    static func crossChecks(_ key: ContactFieldKey, _ data: ContactExtraction) -> [FieldReviewFlag] {
        let mail = data.field(.email)
        if key == .name, data.texts(.name).isEmpty, !data.texts(.company).isEmpty,
           !data.texts(.jobTitle).isEmpty, !mail.values.isEmpty {
            return [FieldReviewFlag(kind: .ambiguity, reason: "已读到公司、职位和邮箱，请对照原图检查是否漏读姓名",
                                    lineIndices: data.field(.jobTitle).sourceLineIndices)]
        }
        guard key == .website, let address = data.texts(.website).first,
              let host = ContactHost.canonical(address) else { return [] }
        let domains = mail.values.compactMap { $0.text.lowercased().split(separator: "@").last.map(String.init) }
        guard !domains.contains(host), domains.contains(where: { domain in
            domain.count == host.count && domain.split(separator: ".").dropFirst().elementsEqual(host.split(separator: ".").dropFirst())
                && zip(domain, host).filter { $0 != $1 }.count == 1
        }) else { return [] }
        return [FieldReviewFlag(kind: .ambiguity, reason: "网址与邮箱域名相差一个字符，请对照原图核对",
                                lineIndices: data.field(.website).sourceLineIndices + mail.sourceLineIndices)]
    }

    static func flags(for field: ExtractedField) -> [FieldReviewFlag] {
        var flags: [FieldReviewFlag] = []
        let sourceLines = field.sourceLineIndices

        for ambiguity in field.ambiguities {
            flags.append(
                FieldReviewFlag(
                    kind: .ambiguity,
                    reason: ambiguityExplanation(ambiguity),
                    lineIndices: sourceLines
                )
            )
        }

        for candidate in field.candidates {
            flags.append(
                FieldReviewFlag(
                    kind: .candidate,
                    reason: "存在未采纳候选「\(candidate.text)」（第 \(candidate.lineIndex) 行 · "
                        + "\(candidate.reason.displayName)），请确认最终归属",
                    lineIndices: [candidate.lineIndex],
                    matchedText: candidate.text
                )
            )
        }

        for value in field.values {
            for evidence in value.evidence {
                guard let confidence = evidence.lineConfidence, confidence < lowConfidenceThreshold else {
                    continue
                }
                flags.append(
                    FieldReviewFlag(
                        kind: .lowConfidence,
                        reason: "第 \(evidence.lineIndex) 行置信度 "
                            + String(format: "%.2f", confidence)
                            + " 低于 " + String(format: "%.2f", lowConfidenceThreshold)
                            + "，请核对「\(evidence.matchedText)」",
                        lineIndices: [evidence.lineIndex],
                        matchedText: evidence.matchedText
                    )
                )
            }
        }

        var seen = Set<String>()
        return flags.filter { flag in
            let key = "\(flag.kind.rawValue)|\(flag.reason)|"
                + flag.lineIndices.map(String.init).joined(separator: ",")
            return seen.insert(key).inserted
        }
    }

    private static func ambiguityExplanation(_ reason: ExtractionAmbiguityReason) -> String {
        switch reason {
        case .companyOrJobTitle:
            return "公司/职位可能互换：同一行两种解释都可能，请确认归属"
        case .multipleCandidates:
            return "存在多个候选：请确认最终采用哪一个"
        case .unlabeledGuess:
            return "无标签，按格式推断：请核对字段归属"
        case .crossLineJoined:
            return "跨行合并：请核对合并结果是否完整"
        case .suspiciousNumber:
            return "号码形态可疑：可能缺少数字或分隔符，请对照原图核对"
        }
    }
}
