import Foundation

/// 详情页可调用的系统组件类别。
public enum ContactActionKind: String, CaseIterable, Equatable {

    case phone
    case email
    case website

    public var displayName: String {
        switch self {
        case .phone:
            return "电话"
        case .email:
            return "邮箱"
        case .website:
            return "网址"
        }
    }
}

/// 校验失败原因：分支互不相同，界面按类别给出中文提示。
public enum ContactLinkError: Error, Equatable {

    case emptyValue
    case invalidPhone
    case invalidEmail
    case invalidWebsite
}

extension ContactLinkError: LocalizedError {

    public var errorDescription: String? {
        switch self {
        case .emptyValue:
            return "该字段没有可打开的值。"
        case .invalidPhone:
            return "该值不是有效的电话号码，已取消拨号。"
        case .invalidEmail:
            return "该值不是有效的邮箱地址，已取消发信。"
        case .invalidWebsite:
            return "该值不是有效的网址，已取消打开。"
        }
    }
}

/// 系统组件链接的纯函数构造：只做校验与 URL 生成，不打开任何东西。
public enum ContactLink {

    public static func url(for kind: ContactActionKind, value: String) -> Result<URL, ContactLinkError> {
        switch kind {
        case .phone:
            return phoneURL(value)
        case .email:
            return emailURL(value)
        case .website:
            return websiteURL(value)
        }
    }

    /// 电话：全角折半角后去掉空格、连字符、括号与点；保留前导 `+` 与数字，至少 3 位。
    public static func phoneNumber(from raw: String) -> String? {
        let folded = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCompatibilityMapping
        guard !folded.isEmpty else {
            return nil
        }

        var digits = ""
        var hasLeadingPlus = false
        for (index, character) in folded.enumerated() {
            switch character {
            case "+", "＋":
                guard index == 0, !hasLeadingPlus else {
                    return nil
                }
                hasLeadingPlus = true
            case "0"..."9":
                digits.append(character)
            case " ", "-", "–", "—", "(", ")", "（", "）", ".", "·":
                continue
            default:
                return nil
            }
        }
        guard digits.count >= 3 else {
            return nil
        }
        return (hasLeadingPlus ? "+" : "") + digits
    }

    public static func phoneURL(_ raw: String) -> Result<URL, ContactLinkError> {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(.emptyValue)
        }
        guard let number = phoneNumber(from: raw), let url = URL(string: "tel:\(number)") else {
            return .failure(.invalidPhone)
        }
        return .success(url)
    }

    /// 邮箱：单个 `@`、本地部分与域名非空、域名含 `.`、不含空白。
    public static func emailAddress(from raw: String) -> String? {
        let folded = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .precomposedStringWithCompatibilityMapping
        guard !folded.isEmpty, !folded.contains(where: { $0.isWhitespace }) else {
            return nil
        }
        let parts = folded.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2 else {
            return nil
        }
        let local = parts[0]
        let domain = parts[1]
        guard !local.isEmpty, !domain.isEmpty, domain.contains(".") else {
            return nil
        }
        guard !domain.hasPrefix("."), !domain.hasSuffix("."), !domain.contains("..") else {
            return nil
        }
        return folded
    }

    public static func emailURL(_ raw: String) -> Result<URL, ContactLinkError> {
        guard !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(.emptyValue)
        }
        guard let address = emailAddress(from: raw), let url = URL(string: "mailto:\(address)") else {
            return .failure(.invalidEmail)
        }
        return .success(url)
    }

    /// 网址：缺省 scheme 补 `https://`，只接受 http/https 且 host 含 `.`。
    public static func websiteURL(_ raw: String) -> Result<URL, ContactLinkError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return .failure(.emptyValue)
        }
        guard !trimmed.contains(where: { $0.isWhitespace }) else {
            return .failure(.invalidWebsite)
        }

        let folded = trimmed.precomposedStringWithCompatibilityMapping
        let candidate: String
        if folded.lowercased().hasPrefix("http://") || folded.lowercased().hasPrefix("https://") {
            candidate = folded
        } else if folded.contains("://") {
            return .failure(.invalidWebsite)
        } else {
            candidate = "https://" + folded
        }

        guard let components = URLComponents(string: candidate),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              host.contains(".")
        else {
            return .failure(.invalidWebsite)
        }
        guard let url = components.url else {
            return .failure(.invalidWebsite)
        }
        return .success(url)
    }
}
