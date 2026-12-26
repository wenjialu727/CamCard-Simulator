import Foundation

/// 识别级别：与 Vision 的 fast / accurate 对应；Domain 不 import Vision。
public enum OCRRecognitionLevel: String, Codable, Equatable, CaseIterable {

    case accurate
    case fast
}

/// 识别请求配置（adapter 未执行前的声明值）。
public struct OCRRequestSettings: Equatable {

    /// 请求的识别语言，按优先级排列。
    public let languages: [String]
    public let recognitionLevel: OCRRecognitionLevel
    public let usesLanguageCorrection: Bool
    /// `nil` 表示使用适配器固定的 revision（当前为 3）。
    public let revision: Int?

    public init(
        languages: [String],
        recognitionLevel: OCRRecognitionLevel,
        usesLanguageCorrection: Bool,
        revision: Int?
    ) {
        self.languages = languages
        self.recognitionLevel = recognitionLevel
        self.usesLanguageCorrection = usesLanguageCorrection
        self.revision = revision
    }

    /// B08 固定口径：简体中文 + 英文、accurate、关闭语言纠正、revision 3。
    public static let chineseEnglishAccurate = OCRRequestSettings(
        languages: ["zh-Hans", "en-US"],
        recognitionLevel: .accurate,
        usesLanguageCorrection: false,
        revision: 3
    )
}

/// 实际生效的识别配置，写入证据。
public struct OCRConfiguration: Codable, Equatable {

    public let requestedLanguages: [String]
    public let effectiveLanguages: [String]
    public let recognitionLevel: OCRRecognitionLevel
    public let usesLanguageCorrection: Bool
    public let revision: Int

    public init(
        requestedLanguages: [String],
        effectiveLanguages: [String],
        recognitionLevel: OCRRecognitionLevel,
        usesLanguageCorrection: Bool,
        revision: Int
    ) {
        self.requestedLanguages = requestedLanguages
        self.effectiveLanguages = effectiveLanguages
        self.recognitionLevel = recognitionLevel
        self.usesLanguageCorrection = usesLanguageCorrection
        self.revision = revision
    }
}

/// 文本行外框：**左上原点**归一化坐标（0…1），与 B07 的 `CardQuad` 同一约定。
/// Vision 的原点在左下，翻转只发生在适配器内一次。
public struct OCRBoundingBox: Codable, Equatable {

    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// 引擎逐行原始输出的一条：`text` 原样保存，不做去空白、去重、排序或润色。
public struct OCRTextLine: Codable, Equatable {

    /// 从 0 递增，保持引擎输出顺序。
    public let index: Int
    public let text: String
    /// 引擎给出时记录（0…1）。
    public let confidence: Double?
    public let boundingBox: OCRBoundingBox?

    public init(index: Int, text: String, confidence: Double?, boundingBox: OCRBoundingBox?) {
        self.index = index
        self.text = text
        self.confidence = confidence
        self.boundingBox = boundingBox
    }
}

/// 会话级原始证据：配置、耗时、逐行原文与时间。
public struct OCRRawEvidence: Codable, Equatable {

    public let sessionID: UUID
    public let configuration: OCRConfiguration
    public let durationMilliseconds: Int
    public let lines: [OCRTextLine]
    /// 归整到整秒，保证 ISO 8601 存档往返后逐字段相等。
    public let recognizedAt: Date

    public init(
        sessionID: UUID,
        configuration: OCRConfiguration,
        durationMilliseconds: Int,
        lines: [OCRTextLine],
        recognizedAt: Date
    ) {
        self.sessionID = sessionID
        self.configuration = configuration
        self.durationMilliseconds = durationMilliseconds
        self.lines = lines
        self.recognizedAt = Date(timeIntervalSince1970: floor(recognizedAt.timeIntervalSince1970))
    }

    /// 原文只做逐行拼接，空行原样保留；不参与任何规范化。
    public var rawText: String {
        lines.map(\.text).joined(separator: "\n")
    }

    /// 仅用于区分「无文字」与「有文字」，不修改存档内容。
    public var hasText: Bool {
        lines.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}
