import Foundation

/// 记录来源：决定图片与识别证据是否必填。
public enum RecordSource: String, Codable, CaseIterable {
    /// 拍摄或相册导入：必须有原图、处理图与识别证据。
    case scan
    /// 手录：不得携带图片与识别证据。
    case manual
}

/// 一张名片的两张图：原图与「实际送入 OCR 的处理图」。
public struct CardImages: Codable, Equatable {

    public let originalImage: Data
    public let processedImage: Data

    public init(originalImage: Data, processedImage: Data) {
        self.originalImage = originalImage
        self.processedImage = processedImage
    }

    public var hasBothImages: Bool {
        !originalImage.isEmpty && !processedImage.isEmpty
    }
}

/// 卡片级识别证据：原始 OCR 文本与元数据，与字段值分开存储以便三层追溯。
public struct RecognitionEvidence: Codable, Equatable {

    public let rawText: String
    public let languages: [String]
    public let engineIdentifier: String
    public let recognizedAt: Date
    public let durationMilliseconds: Int?

    public init(
        rawText: String,
        languages: [String],
        engineIdentifier: String,
        recognizedAt: Date,
        durationMilliseconds: Int? = nil
    ) {
        self.rawText = rawText
        self.languages = languages
        self.engineIdentifier = engineIdentifier
        self.recognizedAt = recognizedAt
        self.durationMilliseconds = durationMilliseconds
    }
}

/// 模型层校验失败原因，均可在测试中断言具体分支。
public enum BusinessCardValidationError: String, Error, Equatable {
    case noContactInformation
    case scanMissingImages
    case scanMissingOriginalImage
    case scanMissingProcessedImage
    case scanMissingRecognitionEvidence
    case manualHasImages
    case manualHasRecognitionEvidence
    case blankTag
    case duplicateTag
    case inconsistentFieldValue
}

/// 名片记录。课程 §十 的 13 项字段全部存在（构成集合的字段以集合类型存在），并额外携带
/// 稳定 `id`、`recordSource` 与可选 Fax。
public struct BusinessCard: Codable, Equatable, Identifiable {

    public let id: CardID
    public let recordSource: RecordSource
    public let createdAt: Date

    public var name: FieldValue
    public var company: FieldValue
    public var jobTitle: FieldValue

    public var mobile: MultiValueField
    public var phone: MultiValueField
    public var fax: MultiValueField
    public var email: MultiValueField

    public var website: FieldValue
    public var address: FieldValue

    public var tags: [String]
    public var notes: FieldValue

    public var images: CardImages?
    public var recognition: RecognitionEvidence?

    public init(id: CardID = CardID(), recordSource: RecordSource, createdAt: Date = Date()) {
        self.id = id
        self.recordSource = recordSource
        self.createdAt = createdAt
        self.name = .empty
        self.company = .empty
        self.jobTitle = .empty
        self.mobile = MultiValueField()
        self.phone = MultiValueField()
        self.fax = MultiValueField()
        self.email = MultiValueField()
        self.website = .empty
        self.address = .empty
        self.tags = []
        self.notes = .empty
        self.images = nil
        self.recognition = nil
    }

    /// 参与有效性判定的联系信息字段；标签、备注、时间、图像、识别证据都不构成有效名片。
    public var hasContactInformation: Bool {
        if !name.isBlank || !company.isBlank || !jobTitle.isBlank || !website.isBlank || !address.isBlank {
            return true
        }
        return !mobile.isEmpty || !phone.isEmpty || !fax.isEmpty || !email.isEmpty
    }

    private var singleValueFields: [FieldValue] {
        [name, company, jobTitle, website, address, notes]
    }

    /// 保存前置校验：来源约束 → 字段自洽 → 标签 → 有效性。
    public func validate() throws {
        switch recordSource {
        case .scan:
            guard let images else {
                throw BusinessCardValidationError.scanMissingImages
            }
            guard !images.originalImage.isEmpty else {
                throw BusinessCardValidationError.scanMissingOriginalImage
            }
            guard !images.processedImage.isEmpty else {
                throw BusinessCardValidationError.scanMissingProcessedImage
            }
            guard recognition != nil else {
                throw BusinessCardValidationError.scanMissingRecognitionEvidence
            }
        case .manual:
            guard images == nil else {
                throw BusinessCardValidationError.manualHasImages
            }
            guard recognition == nil else {
                throw BusinessCardValidationError.manualHasRecognitionEvidence
            }
        }

        for field in singleValueFields {
            try field.validate()
        }
        try mobile.validate()
        try phone.validate()
        try fax.validate()
        try email.validate()
        try validateTags()

        guard hasContactInformation else {
            throw BusinessCardValidationError.noContactInformation
        }
    }

    private func validateTags() throws {
        var seen = Set<String>()
        for tag in tags {
            let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw BusinessCardValidationError.blankTag
            }
            guard seen.insert(trimmed).inserted else {
                throw BusinessCardValidationError.duplicateTag
            }
        }
    }

    /// 追加标签：去首尾空白、拒绝空白与重复（精确匹配，区分大小写）。
    @discardableResult
    public mutating func addTag(_ tag: String) -> Bool {
        let trimmed = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return false
        }
        guard !tags.contains(trimmed) else {
            return false
        }
        tags.append(trimmed)
        return true
    }

    public mutating func removeTag(_ tag: String) {
        tags.removeAll { $0 == tag }
    }
}
