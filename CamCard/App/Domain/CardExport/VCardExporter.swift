import Foundation

/// 导出失败原因：生成与临时文件分开，界面可分别提示。
public enum VCardExportError: Error, Equatable {

    /// vCard 3.0 的 N/FN 必填，但记录没有姓名；拒绝生成而不是编造。
    case missingName
    case cardNotFound(CardID)
    case writeFailed(reason: String)
    case cleanupFailed(reason: String)
}

extension VCardExportError: LocalizedError {

    public var errorDescription: String? {
        switch self {
        case .missingName:
            return "该名片缺少姓名，vCard 3.0 要求 N 与 FN 必填；请先补充姓名后再导出。"
        case .cardNotFound(let id):
            return "未找到要导出的名片：\(id)"
        case .writeFailed(let reason):
            return "生成导出文件失败：\(reason)"
        case .cleanupFailed(let reason):
            return "清理导出临时文件失败：\(reason)"
        }
    }
}

/// 一张名片的 vCard 结果：文本与 UTF-8 字节共用同一来源，避免两处生成不一致。
public struct VCardDocument: Equatable {

    public let text: String
    public let data: Data

    public init(text: String) {
        self.text = text
        self.data = Data(text.utf8)
    }
}

/// vCard 3.0 生成器（RFC 2426 / RFC 2425），只做纯字符串转换，不读写文件。
public enum VCardExporter {

    public static let version = "3.0"
    public static let lineBreak = "\r\n"
    /// 每个物理行（不含 CRLF）的最大字节数。
    public static let maximumLineBytes = 75

    /// 按 B00 §8 映射生成单张 vCard；缺姓名直接拒绝，不产生任何字节。
    public static func makeVCard(for card: BusinessCard) throws -> VCardDocument {
        guard let name = nonBlank(card.name.finalValue) else {
            throw VCardExportError.missingName
        }

        var lines: [String] = [
            "BEGIN:VCARD",
            "VERSION:\(version)",
            "N:;\(escapeText(name));;;",
            "FN:\(escapeText(name))"
        ]

        if let company = nonBlank(card.company.finalValue) {
            lines.append("ORG:\(escapeText(company))")
        }
        if let jobTitle = nonBlank(card.jobTitle.finalValue) {
            lines.append("TITLE:\(escapeText(jobTitle))")
        }

        appendTelephone(card.mobile.finalValues, type: "CELL", to: &lines)
        appendTelephone(card.phone.finalValues, type: "WORK", to: &lines)
        appendTelephone(card.fax.finalValues, type: "FAX", to: &lines)

        for email in nonBlankValues(card.email.finalValues) {
            lines.append("EMAIL:\(escapeText(email))")
        }

        if let website = nonBlank(card.website.finalValue) {
            lines.append("URL:\(escapeURI(website))")
        }
        if let address = nonBlank(card.address.finalValue) {
            lines.append("ADR:;;\(escapeText(address));;;;")
        }

        lines.append("END:VCARD")

        let folded = lines.flatMap { fold($0) }
        let text = folded.joined(separator: lineBreak) + lineBreak
        return VCardDocument(text: text)
    }

    // MARK: - 映射辅助

    private static func appendTelephone(_ values: [String], type: String, to lines: inout [String]) {
        for value in nonBlankValues(values) {
            lines.append("TEL;TYPE=\(type):\(escapeText(value))")
        }
    }

    /// 只去掉空槽位，保留原值与顺序；不做号码、邮箱或网址规范化。
    private static func nonBlankValues(_ values: [String]) -> [String] {
        values.filter { nonBlank($0) != nil }
    }

    private static func nonBlank(_ value: String?) -> String? {
        guard let value else {
            return nil
        }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        return value
    }

    // MARK: - 转义

    /// TEXT 类属性：反斜线、分号、逗号与换行；CRLF 先归一为单个换行再转义。
    public static func escapeText(_ value: String) -> String {
        let normalized = value
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var result = ""
        result.reserveCapacity(normalized.utf8.count)
        for scalar in normalized.unicodeScalars {
            switch scalar {
            case "\\":
                result += "\\\\"
            case ";":
                result += "\\;"
            case ",":
                result += "\\,"
            case "\n":
                result += "\\n"
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// URL 是 URI 值，不套用 TEXT 反斜线转义；只把 CR、LF、NUL 百分号编码以防注入。
    public static func escapeURI(_ value: String) -> String {
        var result = ""
        result.reserveCapacity(value.utf8.count)
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x00:
                result += "%00"
            case 0x0A:
                result += "%0A"
            case 0x0D:
                result += "%0D"
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    // MARK: - 折行

    /// RFC 2426 §2.6：首行最多 75 字节，续行以空格开头且内容最多 74 字节；
    /// 按 UTF-8 边界回退，绝不切断多字节字符。
    public static func fold(_ line: String) -> [String] {
        let bytes = Array(line.utf8)
        guard bytes.count > maximumLineBytes else {
            return [line]
        }

        var result: [String] = []
        var index = 0
        var isFirstLine = true

        while index < bytes.count {
            let limit = isFirstLine ? maximumLineBytes : maximumLineBytes - 1
            var end = min(index + limit, bytes.count)
            while end < bytes.count && (bytes[end] & 0xC0) == 0x80 {
                end -= 1
            }
            // 正常输入不会走到这里；保守起见避免空块死循环。
            if end <= index {
                end = min(index + limit, bytes.count)
            }
            let chunk = String(decoding: bytes[index..<end], as: UTF8.self)
            result.append(isFirstLine ? chunk : " " + chunk)
            index = end
            isFirstLine = false
        }
        return result
    }
}
