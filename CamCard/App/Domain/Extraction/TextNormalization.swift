import Foundation

/// 规范化只用于比对、去重与计分，任何路径都不得用它覆盖原始值。
/// 规则冻结在本类型，抽取器、去重与评估计分共用同一份实现。
public enum TextNormalization {

    public static func comparison(_ text: String, for key: ContactFieldKey) -> String {
        switch key {
        case .mobile, .phone, .fax:
            return phone(text)
        case .email:
            return email(text)
        case .website:
            return website(text)
        default:
            return general(text)
        }
    }

    /// 去首尾空白、折叠连续空白、全角 ASCII 转半角。
    public static func general(_ text: String) -> String {
        let converted = halfWidth(text)
        let pieces = converted.split(whereSeparator: { $0.isWhitespace })
        return pieces.joined(separator: " ")
    }

    /// 电话只保留数字：国家码、区号、分机数字按出现顺序拼接。
    public static func phone(_ text: String) -> String {
        halfWidth(text).filter { $0.isNumber }
    }

    /// 邮箱去空白后整体小写。
    public static func email(_ text: String) -> String {
        general(text).lowercased()
    }

    /// 网址只统一 scheme 与主机名大小写；路径、查询、片段与尾斜杠保留，
    /// http 与 https 视为不同。
    public static func website(_ text: String) -> String {
        let trimmed = halfWidth(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ""
        }
        if let schemeRange = trimmed.range(of: "://") {
            let scheme = trimmed[..<schemeRange.lowerBound].lowercased()
            let remainder = String(trimmed[schemeRange.upperBound...])
            let splitIndex = remainder.firstIndex { $0 == "/" || $0 == "?" || $0 == "#" } ?? remainder.endIndex
            let authority = remainder[..<splitIndex].lowercased()
            let tail = String(remainder[splitIndex...])
            return "\(scheme)://\(authority)\(tail)"
        }
        let splitIndex = trimmed.firstIndex { $0 == "/" || $0 == "?" || $0 == "#" } ?? trimmed.endIndex
        let authority = trimmed[..<splitIndex].lowercased()
        let tail = String(trimmed[splitIndex...])
        return "\(authority)\(tail)"
    }

    /// 全角 ASCII（U+FF01…U+FF5E）与全角空格转半角；其余字符原样保留。
    public static func halfWidth(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0xFF01...0xFF5E:
                scalars.append(Unicode.Scalar(scalar.value - 0xFEE0) ?? scalar)
            case 0x3000:
                scalars.append(" ")
            default:
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }
}
