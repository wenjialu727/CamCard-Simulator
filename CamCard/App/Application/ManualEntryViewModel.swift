import Foundation

public enum ManualEntryMode: Equatable {
    case create
    case edit(CardID)
}

public enum ManualEntryError: String, Error, Equatable {
    case missingRecord
    case noContactInformation
    case saveFailed
}

/// 表单草稿：只承载用户输入，不参与存储；空行由转换逻辑丢弃。
public struct ManualCardDraft: Equatable {

    public var name: String
    public var company: String
    public var jobTitle: String
    public var mobiles: [String]
    public var phones: [String]
    public var faxes: [String]
    public var emails: [String]
    public var website: String
    public var address: String
    public var notes: String

    public init() {
        name = ""
        company = ""
        jobTitle = ""
        mobiles = [""]
        phones = [""]
        faxes = [""]
        emails = [""]
        website = ""
        address = ""
        notes = ""
    }

    public init(card: BusinessCard) {
        name = card.name.finalValue ?? ""
        company = card.company.finalValue ?? ""
        jobTitle = card.jobTitle.finalValue ?? ""
        mobiles = Self.rows(from: card.mobile)
        phones = Self.rows(from: card.phone)
        faxes = Self.rows(from: card.fax)
        emails = Self.rows(from: card.email)
        website = card.website.finalValue ?? ""
        address = card.address.finalValue ?? ""
        notes = card.notes.finalValue ?? ""
    }

    /// 所有文本（含备注）都为空时为空白草稿；是否构成有效名片由模型校验决定。
    public var isBlank: Bool {
        let singleValues = [name, company, jobTitle, website, address, notes]
        let multiValues = mobiles + phones + faxes + emails
        return (singleValues + multiValues).allSatisfy {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private static func rows(from field: MultiValueField) -> [String] {
        let values = field.finalValues
        return values.isEmpty ? [""] : values
    }
}

/// 手录流程：校验 → 写入 → 成功回调；两道闸保证不重复写入。
public final class ManualEntryViewModel {

    public let mode: ManualEntryMode
    public let initialDraft: ManualCardDraft
    public private(set) var isSaving = false
    public private(set) var errorMessage: String?
    public private(set) var savedCard: BusinessCard?
    public var onChange: (() -> Void)?
    public var onSaved: ((BusinessCard) -> Void)?

    private let repository: CardRepository
    private let existingCard: BusinessCard?
    private let makeID: () -> CardID
    private let now: () -> Date

    public init(
        repository: CardRepository,
        mode: ManualEntryMode,
        existing: BusinessCard? = nil,
        makeID: @escaping () -> CardID = { CardID() },
        now: @escaping () -> Date = Date.init
    ) {
        self.repository = repository
        self.mode = mode
        self.existingCard = existing
        self.makeID = makeID
        self.now = now
        if let existing {
            self.initialDraft = ManualCardDraft(card: existing)
        } else {
            self.initialDraft = ManualCardDraft()
        }
    }

    /// 保存：已保存过或正在保存时直接返回 false，避免连点与「刷新失败后重复新建」。
    @discardableResult
    public func save(_ draft: ManualCardDraft) -> Bool {
        guard !isSaving, savedCard == nil else {
            return false
        }

        let card: BusinessCard
        do {
            card = try buildCard(from: draft)
            try card.validate()
        } catch {
            errorMessage = Self.message(for: error)
            onChange?()
            return false
        }

        isSaving = true
        errorMessage = nil
        onChange?()

        do {
            switch mode {
            case .create:
                try repository.insert(card)
            case .edit:
                try repository.update(card)
            }
        } catch {
            isSaving = false
            errorMessage = Self.message(for: error)
            onChange?()
            return false
        }

        isSaving = false
        savedCard = card
        onChange?()
        onSaved?(card)
        return true
    }

    private func buildCard(from draft: ManualCardDraft) throws -> BusinessCard {
        switch mode {
        case .create:
            var card = BusinessCard(id: makeID(), recordSource: .manual, createdAt: now())
            apply(draft, to: &card)
            return card
        case .edit:
            guard var card = existingCard else {
                throw ManualEntryError.missingRecord
            }
            apply(draft, to: &card)
            return card
        }
    }

    /// 只替换可编辑字段；`id`、`createdAt`、`tags`、图片与识别证据保持原样。
    /// 清空已有单值字段记为 `cleared`，保留校对前值但绝不回填。
    private func apply(_ draft: ManualCardDraft, to card: inout BusinessCard) {
        card.name = Self.singleValue(draft.name, previous: card.name)
        card.company = Self.singleValue(draft.company, previous: card.company)
        card.jobTitle = Self.singleValue(draft.jobTitle, previous: card.jobTitle)
        card.mobile = Self.multiValue(draft.mobiles)
        card.phone = Self.multiValue(draft.phones)
        card.fax = Self.multiValue(draft.faxes)
        card.email = Self.multiValue(draft.emails)
        card.website = Self.singleValue(draft.website, previous: card.website)
        card.address = Self.singleValue(draft.address, previous: card.address)
        card.notes = Self.singleValue(draft.notes, previous: card.notes)
    }

    static func singleValue(_ text: String, previous: FieldValue = .empty) -> FieldValue {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return previous.isBlank ? .empty : previous.cleared()
        }
        return .userInput(text)
    }

    static func multiValue(_ rows: [String]) -> MultiValueField {
        let values = rows.compactMap { row -> FieldValue? in
            guard !row.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            return .userInput(row)
        }
        return MultiValueField(values)
    }

    static func message(for error: Error) -> String {
        if let entryError = error as? ManualEntryError {
            switch entryError {
            case .missingRecord:
                return "要编辑的记录不存在，可能已被删除"
            case .noContactInformation:
                return "请至少填写一项联系信息"
            case .saveFailed:
                return "保存失败，请重试"
            }
        }
        if let validation = error as? BusinessCardValidationError {
            switch validation {
            case .noContactInformation:
                return "请至少填写一项联系信息"
            default:
                return "内容有误：\(validation.rawValue)"
            }
        }
        if let repositoryError = error as? CardRepositoryError {
            switch repositoryError {
            case .invalidCard(let validation):
                return message(for: validation)
            default:
                return "保存失败，请重试"
            }
        }
        return "保存失败，请重试"
    }
}
