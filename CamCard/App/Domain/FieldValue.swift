import Foundation

/// 字段来源：区分「没识别到」「识别到且没改」「用户改写」「用户清空」。
public enum FieldOrigin: String, Codable, CaseIterable {
    /// 未识别：原始值与最终值都为空。
    case unrecognized
    /// 识别得到且未被人工修改：最终值等于校对前结构化值。
    case recognized
    /// 人工改写：最终值来自用户输入（手录字段也记为 edited，因为不存在识别阶段）。
    case edited
    /// 人工清空：最终值为空，但校对前值仍保留可追溯，且永不回填。
    case cleared
}

/// 单个字段的三层值：来源、校对前结构化值、最终值。
///
/// 不变量：
/// - `unrecognized` 时两层值均为空；
/// - `recognized` 时最终值等于校对前值且非空白；
/// - `edited` 时最终值非空白；
/// - `cleared` 时最终值为空，校对前值可保留但绝不参与回填。
public struct FieldValue: Codable, Equatable {

    public let origin: FieldOrigin
    public let rawStructuredValue: String?
    public let finalValue: String?

    private init(origin: FieldOrigin, rawStructuredValue: String?, finalValue: String?) {
        self.origin = origin
        self.rawStructuredValue = rawStructuredValue
        self.finalValue = finalValue
    }

    /// 未识别。
    public static let empty = FieldValue(origin: .unrecognized, rawStructuredValue: nil, finalValue: nil)

    /// 识别得到、未经人工修改。空白输入按「未识别」处理，避免用空串占位。
    public static func recognized(_ value: String) -> FieldValue {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .empty
        }
        return FieldValue(origin: .recognized, rawStructuredValue: value, finalValue: value)
    }

    /// 用户直接输入（手录路径），没有校对前值。
    public static func userInput(_ value: String) -> FieldValue {
        FieldValue.empty.edited(to: value)
    }

    /// 最终值是否为空（去掉首尾空白后为空即视为无值，但保存的仍是用户原文）。
    public var isBlank: Bool {
        guard let finalValue else {
            return true
        }
        return finalValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 人工改写：保留校对前值，最终值改为用户输入；输入为空白时等价于清空。
    public func edited(to value: String) -> FieldValue {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return cleared()
        }
        return FieldValue(origin: .edited, rawStructuredValue: rawStructuredValue, finalValue: value)
    }

    /// 人工清空：最终值置空，校对前值原样保留以便追溯，后续任何路径都不得回填。
    public func cleared() -> FieldValue {
        FieldValue(origin: .cleared, rawStructuredValue: rawStructuredValue, finalValue: nil)
    }

    /// 校验来源与值是否自洽，防止外部拼装出「已清空却仍有值」这类矛盾数据。
    public func validate() throws {
        switch origin {
        case .unrecognized:
            guard rawStructuredValue == nil, finalValue == nil else {
                throw BusinessCardValidationError.inconsistentFieldValue
            }
        case .recognized:
            guard let raw = rawStructuredValue, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw BusinessCardValidationError.inconsistentFieldValue
            }
            guard finalValue == raw else {
                throw BusinessCardValidationError.inconsistentFieldValue
            }
        case .edited:
            guard !isBlank else {
                throw BusinessCardValidationError.inconsistentFieldValue
            }
        case .cleared:
            guard finalValue == nil else {
                throw BusinessCardValidationError.inconsistentFieldValue
            }
        }
    }
}

/// 有序多值字段：同类第 2..n 个值一律保留，顺序即写入顺序；空白值不进入集合。
public struct MultiValueField: Codable, Equatable {

    public private(set) var values: [FieldValue]

    public init(_ values: [FieldValue] = []) {
        self.values = values.filter { !$0.isBlank }
    }

    public var isEmpty: Bool {
        values.isEmpty
    }

    public var count: Int {
        values.count
    }

    /// 最终值列表，供导出与展示使用。
    public var finalValues: [String] {
        values.compactMap { $0.finalValue }
    }

    /// 追加一个值；空白值被拒绝并返回 false，不占位。
    @discardableResult
    public mutating func append(_ value: FieldValue) -> Bool {
        guard !value.isBlank else {
            return false
        }
        values.append(value)
        return true
    }

    public func validate() throws {
        for value in values {
            try value.validate()
        }
    }
}
