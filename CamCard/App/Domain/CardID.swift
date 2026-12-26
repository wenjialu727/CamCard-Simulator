import Foundation

/// 名片稳定标识：跨重启、跨导出保持同一个值。
public struct CardID: Hashable, Comparable, CustomStringConvertible {

    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public init?(string: String) {
        guard let uuid = UUID(uuidString: string) else {
            return nil
        }
        self.rawValue = uuid
    }

    public var description: String {
        rawValue.uuidString
    }

    public static func < (lhs: CardID, rhs: CardID) -> Bool {
        lhs.rawValue.uuidString < rhs.rawValue.uuidString
    }
}

extension CardID: Codable {

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard let uuid = UUID(uuidString: text) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "非法的名片 ID：\(text)")
        }
        self.rawValue = uuid
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue.uuidString)
    }
}
