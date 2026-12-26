import Foundation

/// 单条字段标疑：必须带可读原因与定位信息，不能只靠颜色表达。
public enum FieldReviewFlagKind: String, Codable, Equatable, CaseIterable {

    case ambiguity
    case candidate
    case lowConfidence

    public var displayName: String {
        switch self {
        case .ambiguity:
            return "歧义"
        case .candidate:
            return "未采纳候选"
        case .lowConfidence:
            return "低置信"
        }
    }
}

public struct FieldReviewFlag: Codable, Equatable {

    public let kind: FieldReviewFlagKind
    /// 面向用户的原因文本，含字段归属、行号或命中文案。
    public let reason: String
    /// 定位用行号，可多个；空表示只能定位到字段本身。
    public let lineIndices: [Int]
    public let matchedText: String?
    /// 用户改写或清空该字段后置位；原因文本仍保留可查。
    public let isResolved: Bool

    public init(
        kind: FieldReviewFlagKind,
        reason: String,
        lineIndices: [Int] = [],
        matchedText: String? = nil,
        isResolved: Bool = false
    ) {
        self.kind = kind
        self.reason = reason
        self.lineIndices = lineIndices
        self.matchedText = matchedText
        self.isResolved = isResolved
    }

    public func withResolved(_ resolved: Bool) -> FieldReviewFlag {
        FieldReviewFlag(
            kind: kind,
            reason: reason,
            lineIndices: lineIndices,
            matchedText: matchedText,
            isResolved: resolved
        )
    }

    /// VoiceOver 与界面共用的完整描述：原因 + 位置 + 处理状态。
    public var accessibilityDescription: String {
        var parts: [String] = ["\(kind.displayName)：\(reason)"]
        if !lineIndices.isEmpty {
            parts.append("来源第 \(lineIndices.map(String.init).joined(separator: "、")) 行")
        }
        parts.append(isResolved ? "已人工处理" : "待核对")
        return parts.joined(separator: "，")
    }
}
