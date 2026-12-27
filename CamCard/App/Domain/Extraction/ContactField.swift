import Foundation

enum ContactHost {
    static func canonical(_ text: String) -> String? {
        let url = text.contains("://") ? text : "https://" + text
        guard let host = URLComponents(string: url)?.host?.lowercased(), !host.isEmpty else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// 课程 §七.5 的 12 个可抽取字段。声明顺序即结果与界面的固定顺序。
public enum ContactFieldKey: String, Codable, Equatable, CaseIterable {

    case name
    case company
    case jobTitle
    case department
    case mobile
    case phone
    case fax
    case email
    case website
    case address
    case postalCode
    case notes

    /// 课程要求的 8 个必需字段；「必需」指字段必须存在，值可以为空。
    public static let requiredKeys: [ContactFieldKey] = [
        .name, .company, .jobTitle, .mobile, .phone, .email, .website, .address
    ]

    public static let optionalKeys: [ContactFieldKey] = [
        .department, .fax, .postalCode, .notes
    ]

    public var isRequired: Bool {
        Self.requiredKeys.contains(self)
    }

    /// 手机、办公电话、传真与邮箱为有序多值；其余为单值可空。
    public var isMultiValued: Bool {
        switch self {
        case .mobile, .phone, .fax, .email:
            return true
        default:
            return false
        }
    }

    public var displayName: String {
        switch self {
        case .name:
            return "姓名"
        case .company:
            return "公司"
        case .jobTitle:
            return "职位"
        case .department:
            return "部门"
        case .mobile:
            return "手机"
        case .phone:
            return "办公电话"
        case .fax:
            return "传真"
        case .email:
            return "邮箱"
        case .website:
            return "网址"
        case .address:
            return "地址"
        case .postalCode:
            return "邮编"
        case .notes:
            return "备注"
        }
    }
}

/// 命中文本在原始行内的字符范围（按 Character 计），仅用于人工核对。
public struct ExtractionTextRange: Codable, Equatable {

    public let location: Int
    public let length: Int

    public init(location: Int, length: Int) {
        self.location = location
        self.length = length
    }
}

/// 单个值的来源证据：行号 + 原行 + 命中文本 + 可得范围与置信度。
public struct ExtractionEvidence: Codable, Equatable {

    public let lineIndex: Int
    /// 原始行文本，逐字符保留，不做规范化。
    public let lineText: String
    public let lineConfidence: Double?
    /// 行内命中的子串，原样保留。
    public let matchedText: String
    public let characterRange: ExtractionTextRange?

    public init(
        lineIndex: Int,
        lineText: String,
        lineConfidence: Double?,
        matchedText: String,
        characterRange: ExtractionTextRange?
    ) {
        self.lineIndex = lineIndex
        self.lineText = lineText
        self.lineConfidence = lineConfidence
        self.matchedText = matchedText
        self.characterRange = characterRange
    }
}

/// 未被采纳的冲突候选及依据，供 B10 人工选择。
public enum ExtractionCandidateReason: String, Codable, Equatable, CaseIterable {

    /// 同一行既可解释为公司、也可解释为职位。
    case companyOrJobTitle
    /// 同一字段来自另一行。
    case anotherLine
    /// 规范化后相同但原始形态不同，未合并。
    case duplicateForm
    /// 单值字段出现多余值。
    case extraValue

    public var displayName: String {
        switch self {
        case .companyOrJobTitle:
            return "公司或职位"
        case .anotherLine:
            return "另一行候选"
        case .duplicateForm:
            return "写法不同的重复值"
        case .extraValue:
            return "多余值"
        }
    }
}

public struct ExtractionCandidate: Codable, Equatable {

    public let text: String
    public let lineIndex: Int
    public let reason: ExtractionCandidateReason

    public init(text: String, lineIndex: Int, reason: ExtractionCandidateReason) {
        self.text = text
        self.lineIndex = lineIndex
        self.reason = reason
    }
}

/// 歧义原因：只描述「为什么需要人工看」，不猜测用户意图。
public enum ExtractionAmbiguityReason: String, Codable, Equatable, CaseIterable {

    case companyOrJobTitle
    case multipleCandidates
    case unlabeledGuess
    case crossLineJoined
    case suspiciousNumber

    public var displayName: String {
        switch self {
        case .companyOrJobTitle:
            return "公司/职位可能互换"
        case .multipleCandidates:
            return "存在多个候选"
        case .unlabeledGuess:
            return "无标签，按格式推断"
        case .crossLineJoined:
            return "跨行合并"
        case .suspiciousNumber:
            return "号码形态可疑"
        }
    }
}

/// 一个抽取值：原始形态 + 仅用于比对的规范化副本 + 证据。
public struct ExtractedValue: Codable, Equatable {

    /// 原始形态，展示与后续落库都使用它。
    public let text: String
    /// 仅用于比对/去重，不替代原始形态。
    public let normalized: String
    public let evidence: [ExtractionEvidence]
    public let confidence: Double?

    public init(
        text: String,
        normalized: String,
        evidence: [ExtractionEvidence],
        confidence: Double?
    ) {
        self.text = text
        self.normalized = normalized
        self.evidence = evidence
        self.confidence = confidence
    }
}

/// 一个字段的抽取结果：有值或明确为空，冲突候选与歧义单列。
public struct ExtractedField: Codable, Equatable {

    public let key: ContactFieldKey
    public let values: [ExtractedValue]
    public let candidates: [ExtractionCandidate]
    public let ambiguities: [ExtractionAmbiguityReason]

    public init(
        key: ContactFieldKey,
        values: [ExtractedValue] = [],
        candidates: [ExtractionCandidate] = [],
        ambiguities: [ExtractionAmbiguityReason] = []
    ) {
        self.key = key
        if key.isMultiValued {
            self.values = values
        } else {
            self.values = Array(values.prefix(1))
        }
        self.candidates = candidates
        self.ambiguities = ambiguities
    }

    public static func empty(_ key: ContactFieldKey) -> ExtractedField {
        ExtractedField(key: key)
    }

    public var isEmpty: Bool {
        values.isEmpty
    }

    /// 只读展示：单值直接展示，多值按写入顺序用「 / 」连接。
    public var displayText: String {
        values.map(\.text).joined(separator: " / ")
    }

    /// 证据行号（去重后按升序），供界面显示「来源行」。
    public var sourceLineIndices: [Int] {
        Array(Set(values.flatMap { $0.evidence.map(\.lineIndex) })).sorted()
    }
}

/// 逐行规范化副本；只用于比对与去重，不进入展示值。
public struct NormalizedTextLine: Codable, Equatable {

    public let index: Int
    public let text: String

    public init(index: Int, text: String) {
        self.index = index
        self.text = text
    }
}

/// 抽取结果：原文段、规范化副本段、结构化段明确分开。
public struct ContactExtraction: Codable, Equatable {

    /// 规则版本冻结在结果里，便于报告绑定口径。
    public static let currentRuleVersion = "b33-rules-1"

    public let sessionID: UUID
    public let ruleVersion: String
    /// 归整到整秒，保证 ISO 8601 存档往返后逐字段相等。
    public let extractedAt: Date

    /// 原文段：与 `OCRRawEvidence.rawText` 逐字符一致，不参与规范化。
    public let rawText: String
    /// 逐行原文、顺序、置信度与坐标，原样复制。
    public let rawLines: [OCRTextLine]
    /// 仅比对/去重用的规范化副本，行数与原行一一对应。
    public let normalizedLines: [NormalizedTextLine]
    /// 固定 12 项，声明顺序，空字段也必须在。
    public let fields: [ExtractedField]

    public init(
        sessionID: UUID,
        ruleVersion: String = ContactExtraction.currentRuleVersion,
        extractedAt: Date,
        rawText: String,
        rawLines: [OCRTextLine],
        normalizedLines: [NormalizedTextLine],
        fields: [ExtractedField]
    ) {
        self.sessionID = sessionID
        self.ruleVersion = ruleVersion
        self.extractedAt = Date(timeIntervalSince1970: floor(extractedAt.timeIntervalSince1970))
        self.rawText = rawText
        self.rawLines = rawLines
        self.normalizedLines = normalizedLines
        let byKey = Dictionary(fields.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        self.fields = ContactFieldKey.allCases.map { byKey[$0] ?? .empty($0) }
    }

    public func field(_ key: ContactFieldKey) -> ExtractedField {
        fields.first { $0.key == key } ?? .empty(key)
    }

    public func texts(_ key: ContactFieldKey) -> [String] {
        field(key).values.map(\.text)
    }

    public var hasAnyValue: Bool {
        fields.contains { !$0.isEmpty }
    }

    public var requiredFieldsPresent: Bool {
        ContactFieldKey.requiredKeys.allSatisfy { key in
            fields.contains { $0.key == key }
        }
    }

    /// 只生成内存草稿供 B10 使用，不落库、不校验、不补值。
    ///
    /// `BusinessCard` 的 13 项结构没有部门与邮编；这两个可选字段保留在
    /// `extraction.json` 与计分中，不塞进备注，也不伪造字段。
    public func makeCardDraft(
        images: CardImages,
        recognition: RecognitionEvidence,
        id: CardID = CardID(),
        createdAt: Date = Date()
    ) -> BusinessCard {
        var card = BusinessCard(id: id, recordSource: .scan, createdAt: createdAt)
        card.name = singleFieldValue(.name)
        card.company = singleFieldValue(.company)
        card.jobTitle = singleFieldValue(.jobTitle)
        card.mobile = multiFieldValue(.mobile)
        card.phone = multiFieldValue(.phone)
        card.fax = multiFieldValue(.fax)
        card.email = multiFieldValue(.email)
        card.website = singleFieldValue(.website)
        card.address = singleFieldValue(.address)
        card.notes = singleFieldValue(.notes)
        card.images = images
        card.recognition = recognition
        return card
    }

    private func singleFieldValue(_ key: ContactFieldKey) -> FieldValue {
        guard let text = field(key).values.first?.text else {
            return .empty
        }
        return .recognized(text)
    }

    private func multiFieldValue(_ key: ContactFieldKey) -> MultiValueField {
        MultiValueField(field(key).values.map { .recognized($0.text) })
    }
}
