import Foundation

/// 课程 §十一 的五类搜索字段（Q6 项目决定：不扩展网址、地址、备注与标签名）。
public enum CardSearchField: String, CaseIterable, Equatable {

    case name
    case company
    case jobTitle
    case phone
    case email

    public var displayName: String {
        switch self {
        case .name:
            return "姓名"
        case .company:
            return "公司"
        case .jobTitle:
            return "职位"
        case .phone:
            return "电话"
        case .email:
            return "邮箱"
        }
    }
}

/// 搜索与标签筛选的唯一实现：界面、测试与后续导出都只走这里。
///
/// 匹配规则（规格固定为一条）：
/// 1. 去首尾空白 → Unicode 兼容分解（全角折半角）→ 小写；
/// 2. 关键词为空时视为无关键词；
/// 3. 字段最终值包含关键词即命中，内部空格保留。
public enum CardSearch {

    public static func normalize(_ text: String) -> String {
        text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCompatibilityMapping
            .lowercased()
    }

    /// 某张名片在指定搜索类别下的全部候选值（多值字段返回每一项）。
    public static func searchableValues(of card: BusinessCard, field: CardSearchField) -> [String] {
        switch field {
        case .name:
            return singleValues(card.name)
        case .company:
            return singleValues(card.company)
        case .jobTitle:
            return singleValues(card.jobTitle)
        case .phone:
            return card.mobile.finalValues + card.phone.finalValues + card.fax.finalValues
        case .email:
            return card.email.finalValues
        }
    }

    public static func matches(_ card: BusinessCard, query: String) -> Bool {
        let needle = normalize(query)
        guard !needle.isEmpty else {
            return true
        }
        return CardSearchField.allCases.contains { field in
            searchableValues(of: card, field: field).contains { normalize($0).contains(needle) }
        }
    }

    /// 关键词与标签同时作用：两者都满足才保留；标签为 nil 表示不筛选。
    public static func filter(_ cards: [BusinessCard], query: String, tag: String?) -> [BusinessCard] {
        cards.filter { card in
            if let tag, !card.tags.contains(tag) {
                return false
            }
            return matches(card, query: query)
        }
    }

    public static func filter(_ cards: [BusinessCard], query: String) -> [BusinessCard] {
        filter(cards, query: query, tag: nil)
    }

    /// 标签目录：各名片标签的并集，去重后按 Unicode 顺序排序（跨平台一致）。
    public static func tagCatalog(from cards: [BusinessCard]) -> [String] {
        var seen = Set<String>()
        var tags: [String] = []
        for card in cards {
            for tag in card.tags where seen.insert(tag).inserted {
                tags.append(tag)
            }
        }
        return tags.sorted()
    }

    private static func singleValues(_ field: FieldValue) -> [String] {
        guard let value = field.finalValue,
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            return []
        }
        return [value]
    }
}
