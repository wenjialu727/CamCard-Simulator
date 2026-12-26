import Foundation

// MARK: - 评估输入

/// 数据集分组；只有 debug 允许调参。
public enum EvaluationGroup: String, Codable, Equatable, CaseIterable {

    case debug
    case validation
    case regression
    case teacher
}

/// 三阶段分开评估：原始 OCR、自动抽取、人工校对。
public enum EvaluationStage: String, Codable, Equatable, CaseIterable {

    case rawOCR
    case structured
    case manual

    public var displayName: String {
        switch self {
        case .rawOCR:
            return "原始 OCR"
        case .structured:
            return "自动抽取"
        case .manual:
            return "人工校对"
        }
    }
}

public enum EvaluationCardType: String, Codable, Equatable, CaseIterable {

    case chinese
    case english
    case bilingual
    case vertical
    case multiValue
    case missingField
    case poorQuality
    case complexBackground
    /// B13：历史数据集把「名片置于桌面背景、用于区域检测」单列一类；只扩展分组维度，不改计分。
    case detection

    public var displayName: String {
        switch self {
        case .chinese:
            return "中文"
        case .english:
            return "英文"
        case .bilingual:
            return "中英双语"
        case .vertical:
            return "竖版"
        case .multiValue:
            return "多值"
        case .missingField:
            return "缺字段"
        case .poorQuality:
            return "差质量"
        case .complexBackground:
            return "复杂背景"
        case .detection:
            return "区域检测"
        }
    }
}

/// GT 字段状态：unknown/unreadable 不进入任何分母。
public enum FieldPresence: String, Codable, Equatable, CaseIterable {

    case present
    case absent
    case unreadable
    case unknown
}

public struct EvaluationFieldValue: Codable, Equatable {

    public let key: ContactFieldKey
    public let values: [String]
    /// 仅 GT 使用；预测值忽略此字段。
    public let presence: FieldPresence?

    public init(key: ContactFieldKey, values: [String], presence: FieldPresence? = nil) {
        self.key = key
        self.values = values
        self.presence = presence
    }

    private enum CodingKeys: String, CodingKey {
        case key
        case values
        case presence
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(ContactFieldKey.self, forKey: .key)
        values = try container.decodeIfPresent([String].self, forKey: .values) ?? []
        presence = try container.decodeIfPresent(FieldPresence.self, forKey: .presence)
    }
}

public struct ExtractionGroundTruth: Codable, Equatable {

    public let fields: [EvaluationFieldValue]

    public init(fields: [EvaluationFieldValue]) {
        self.fields = fields
    }
}

public struct ExtractionPrediction: Codable, Equatable {

    public let fields: [EvaluationFieldValue]

    public init(fields: [EvaluationFieldValue]) {
        self.fields = fields
    }
}

public struct ExtractionEvaluationSample: Codable, Equatable {

    public let sampleID: String
    public let group: EvaluationGroup
    public let cardType: EvaluationCardType
    public let stage: EvaluationStage
    /// false 的样本不进入任何分母（虚构样例必须为 false）。
    public let scored: Bool
    public let fictional: Bool
    public let note: String?
    /// 错误类型标注，用于「错误类型 × 名片类型」分组。
    public let errorTypes: [String]
    public let groundTruth: ExtractionGroundTruth
    public let predicted: ExtractionPrediction

    public init(
        sampleID: String,
        group: EvaluationGroup,
        cardType: EvaluationCardType,
        stage: EvaluationStage,
        scored: Bool,
        fictional: Bool = false,
        note: String? = nil,
        errorTypes: [String] = [],
        groundTruth: ExtractionGroundTruth,
        predicted: ExtractionPrediction
    ) {
        self.sampleID = sampleID
        self.group = group
        self.cardType = cardType
        self.stage = stage
        self.scored = scored
        self.fictional = fictional
        self.note = note
        self.errorTypes = errorTypes
        self.groundTruth = groundTruth
        self.predicted = predicted
    }

    private enum CodingKeys: String, CodingKey {
        case sampleID
        case group
        case cardType
        case stage
        case scored
        case fictional
        case note
        case errorTypes
        case groundTruth
        case predicted
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sampleID = try container.decode(String.self, forKey: .sampleID)
        group = try container.decode(EvaluationGroup.self, forKey: .group)
        cardType = try container.decode(EvaluationCardType.self, forKey: .cardType)
        stage = try container.decode(EvaluationStage.self, forKey: .stage)
        scored = try container.decodeIfPresent(Bool.self, forKey: .scored) ?? false
        fictional = try container.decodeIfPresent(Bool.self, forKey: .fictional) ?? false
        note = try container.decodeIfPresent(String.self, forKey: .note)
        errorTypes = try container.decodeIfPresent([String].self, forKey: .errorTypes) ?? []
        groundTruth = try container.decode(ExtractionGroundTruth.self, forKey: .groundTruth)
        predicted = try container.decode(ExtractionPrediction.self, forKey: .predicted)
    }
}

// MARK: - 评估输出

public struct FieldScore: Codable, Equatable {

    public let key: ContactFieldKey
    public let truePositives: Int
    public let falsePositives: Int
    public let falseNegatives: Int
    public let duplicateOutputs: Int
    /// 分母为 0 时为 nil，输出 N/A，不写 0% 或 100%。
    public let precision: Double?
    public let recall: Double?
    public let emptyGroundTruthFields: Int
    public let falseFilledFields: Int
    public let falseFillRate: Double?
    public let exactSetCards: Int
    public let exactSetDenominator: Int
    public let exactSetRate: Double?
}

public struct HardConstraintResult: Codable, Equatable {

    public enum Rule: String, Codable, Equatable {

        case t09MissingField
        case t10MultiValue
    }

    public let sampleID: String
    public let rule: Rule
    public let passed: Bool
    public let offendingFields: [ContactFieldKey]
    public let missedValues: [String]
}

public struct StageReport: Codable, Equatable {

    public let stage: EvaluationStage
    public let scoredSampleCount: Int
    public let fieldScores: [FieldScore]
    public let cardLevelExactMatches: Int
    public let cardLevelDenominator: Int
    public let cardLevelExactRate: Double?
    public let hardConstraints: [HardConstraintResult]
}

public struct CardTypeGroupReport: Codable, Equatable {

    public let stage: EvaluationStage
    public let cardType: EvaluationCardType
    public let scoredSampleCount: Int
    public let fieldScores: [FieldScore]
}

public struct ErrorTypeGroupReport: Codable, Equatable {

    public let stage: EvaluationStage
    public let errorType: String
    public let sampleCount: Int
    public let truePositives: Int
    public let falsePositives: Int
    public let falseNegatives: Int
}

/// 「错误类型 × 名片类型」交叉分组；每格只统计该阶段内同时命中的样本。
public struct ErrorCardTypeGroupReport: Codable, Equatable {

    public let stage: EvaluationStage
    public let errorType: String
    public let cardType: EvaluationCardType
    public let sampleCount: Int
    public let truePositives: Int
    public let falsePositives: Int
    public let falseNegatives: Int
}

public struct ExtractionEvaluationReport: Codable, Equatable {

    public let totalSampleCount: Int
    public let scoredSampleCount: Int
    public let excludedSampleCount: Int
    public let fictionalSampleCount: Int
    public let stages: [StageReport]
    public let groupsByCardType: [CardTypeGroupReport]
    public let groupsByErrorType: [ErrorTypeGroupReport]
    public let groupsByErrorTypeAndCardType: [ErrorCardTypeGroupReport]
    public let notes: [String]
}

// MARK: - 计分

/// acceptance §2 的唯一计分实现：UI 与 CLI 都调用它，避免出现第二套口径。
public enum ExtractionScorer {

    public static func score(_ samples: [ExtractionEvaluationSample]) -> ExtractionEvaluationReport {
        let fictional = samples.filter(\.fictional)
        let eligible = samples.filter { $0.scored && !$0.fictional }
        let excluded = samples.filter { !$0.scored || $0.fictional }

        var stageReports: [StageReport] = []
        var cardTypeGroups: [CardTypeGroupReport] = []
        var errorTypeGroups: [ErrorTypeGroupReport] = []
        var errorCardTypeGroups: [ErrorCardTypeGroupReport] = []

        for stage in EvaluationStage.allCases {
            let stageSamples = eligible.filter { $0.stage == stage }
            guard !stageSamples.isEmpty else {
                continue
            }
            stageReports.append(makeStageReport(stage: stage, samples: stageSamples))

            for cardType in EvaluationCardType.allCases {
                let grouped = stageSamples.filter { $0.cardType == cardType }
                guard !grouped.isEmpty else {
                    continue
                }
                cardTypeGroups.append(
                    CardTypeGroupReport(
                        stage: stage,
                        cardType: cardType,
                        scoredSampleCount: grouped.count,
                        fieldScores: fieldScores(for: grouped)
                    )
                )
            }

            var errorTypes: [String] = []
            for sample in stageSamples {
                if sample.errorTypes.isEmpty {
                    if !errorTypes.contains("（未标注）") {
                        errorTypes.append("（未标注）")
                    }
                } else {
                    for type in sample.errorTypes where !errorTypes.contains(type) {
                        errorTypes.append(type)
                    }
                }
            }
            for type in errorTypes {
                let grouped = stageSamples.filter { matches(errorType: type, sample: $0) }
                let totals = valueTotals(for: grouped)
                errorTypeGroups.append(
                    ErrorTypeGroupReport(
                        stage: stage,
                        errorType: type,
                        sampleCount: grouped.count,
                        truePositives: totals.truePositives,
                        falsePositives: totals.falsePositives,
                        falseNegatives: totals.falseNegatives
                    )
                )
                for cardType in EvaluationCardType.allCases {
                    let crossGrouped = grouped.filter { $0.cardType == cardType }
                    guard !crossGrouped.isEmpty else {
                        continue
                    }
                    let crossTotals = valueTotals(for: crossGrouped)
                    errorCardTypeGroups.append(
                        ErrorCardTypeGroupReport(
                            stage: stage,
                            errorType: type,
                            cardType: cardType,
                            sampleCount: crossGrouped.count,
                            truePositives: crossTotals.truePositives,
                            falsePositives: crossTotals.falsePositives,
                            falseNegatives: crossTotals.falseNegatives
                        )
                    )
                }
            }
        }

        var notes: [String] = []
        if eligible.isEmpty {
            notes.append("无计分样本：所有指标为 N/A，不得作为真实准确率引用。")
        }
        if !fictional.isEmpty {
            notes.append("已排除 \(fictional.count) 个虚构样例，不计入任何分母。")
        }
        if samples.contains(where: { sample in
            sample.groundTruth.fields.contains { field in
                field.presence == .absent && normalizedValues(field.values, key: field.key).isEmpty == false
            }
        }) {
            notes.append("存在「状态为 absent 但 GT 仍有值」的样本，请先修正 GT 再计分。")
        }
        if eligible.contains(where: { $0.stage == .manual }) {
            notes.append("人工校对结果只说明 HITL 效果，不得当作识别能力。")
        }

        return ExtractionEvaluationReport(
            totalSampleCount: samples.count,
            scoredSampleCount: eligible.count,
            excludedSampleCount: excluded.count,
            fictionalSampleCount: fictional.count,
            stages: stageReports,
            groupsByCardType: cardTypeGroups,
            groupsByErrorType: errorTypeGroups,
            groupsByErrorTypeAndCardType: errorCardTypeGroups,
            notes: notes
        )
    }

    private static func matches(errorType: String, sample: ExtractionEvaluationSample) -> Bool {
        if sample.errorTypes.isEmpty {
            return errorType == "（未标注）"
        }
        return sample.errorTypes.contains(errorType)
    }

    // MARK: 单阶段

    private static func makeStageReport(stage: EvaluationStage, samples: [ExtractionEvaluationSample]) -> StageReport {
        var hardConstraints: [HardConstraintResult] = []
        for sample in samples {
            hardConstraints.append(t09Result(sample))
            hardConstraints.append(t10Result(sample))
        }

        let exactCards = samples.filter { sample in
            ContactFieldKey.allCases.allSatisfy { key in
                guard let field = groundTruthField(key, in: sample),
                      let presence = effectivePresence(field) else {
                    return true
                }
                guard presence == .present || presence == .absent else {
                    return true
                }
                let gt = normalizedValues(field.values, key: key)
                let predicted = normalizedValues(predictedField(key, in: sample)?.values ?? [], key: key)
                return multiset(gt) == multiset(predicted)
            }
        }.count

        return StageReport(
            stage: stage,
            scoredSampleCount: samples.count,
            fieldScores: fieldScores(for: samples),
            cardLevelExactMatches: exactCards,
            cardLevelDenominator: samples.count,
            cardLevelExactRate: rate(exactCards, samples.count),
            hardConstraints: hardConstraints
        )
    }

    private static func fieldScores(for samples: [ExtractionEvaluationSample]) -> [FieldScore] {
        ContactFieldKey.allCases.map { key in
            var truePositives = 0
            var falsePositives = 0
            var falseNegatives = 0
            var duplicateOutputs = 0
            var emptyGroundTruthFields = 0
            var falseFilledFields = 0
            var exactSetCards = 0
            var exactSetDenominator = 0

            for sample in samples {
                guard let gtField = groundTruthField(key, in: sample),
                      let presence = effectivePresence(gtField),
                      presence == .present || presence == .absent else {
                    continue
                }
                let gtValues = normalizedValues(gtField.values, key: key)
                let predicted = normalizedValues(predictedField(key, in: sample)?.values ?? [], key: key)
                let gtCounts = multiset(gtValues)
                let predictedCounts = multiset(predicted)

                for (value, count) in gtCounts {
                    let matched = min(count, predictedCounts[value] ?? 0)
                    truePositives += matched
                    falseNegatives += count - matched
                }
                for (value, count) in predictedCounts {
                    let matched = min(count, gtCounts[value] ?? 0)
                    falsePositives += count - matched
                }
                duplicateOutputs += predicted.count - predictedCounts.count

                if presence == .absent {
                    emptyGroundTruthFields += 1
                    if !predicted.isEmpty {
                        falseFilledFields += 1
                    }
                }

                exactSetDenominator += 1
                if gtCounts == predictedCounts {
                    exactSetCards += 1
                }
            }

            let precisionDenominator = truePositives + falsePositives
            let recallDenominator = truePositives + falseNegatives
            return FieldScore(
                key: key,
                truePositives: truePositives,
                falsePositives: falsePositives,
                falseNegatives: falseNegatives,
                duplicateOutputs: duplicateOutputs,
                precision: rate(truePositives, precisionDenominator),
                recall: rate(truePositives, recallDenominator),
                emptyGroundTruthFields: emptyGroundTruthFields,
                falseFilledFields: falseFilledFields,
                falseFillRate: rate(falseFilledFields, emptyGroundTruthFields),
                exactSetCards: exactSetCards,
                exactSetDenominator: exactSetDenominator,
                exactSetRate: rate(exactSetCards, exactSetDenominator)
            )
        }
    }

    private static func valueTotals(for samples: [ExtractionEvaluationSample]) -> (truePositives: Int, falsePositives: Int, falseNegatives: Int) {
        var tp = 0
        var fp = 0
        var fn = 0
        for key in ContactFieldKey.allCases {
            for sample in samples {
                guard let gtField = groundTruthField(key, in: sample),
                      let presence = effectivePresence(gtField),
                      presence == .present || presence == .absent else {
                    continue
                }
                let gtCounts = multiset(normalizedValues(gtField.values, key: key))
                let predictedCounts = multiset(normalizedValues(predictedField(key, in: sample)?.values ?? [], key: key))
                for (value, count) in gtCounts {
                    let matched = min(count, predictedCounts[value] ?? 0)
                    tp += matched
                    fn += count - matched
                }
                for (value, count) in predictedCounts {
                    fp += count - min(count, gtCounts[value] ?? 0)
                }
            }
        }
        return (tp, fp, fn)
    }

    // MARK: 硬约束

    private static func t09Result(_ sample: ExtractionEvaluationSample) -> HardConstraintResult {
        var offending: [ContactFieldKey] = []
        for key in ContactFieldKey.allCases {
            guard let gtField = groundTruthField(key, in: sample),
                  effectivePresence(gtField) == .absent else {
                continue
            }
            let predicted = normalizedValues(predictedField(key, in: sample)?.values ?? [], key: key)
            if !predicted.isEmpty {
                offending.append(key)
            }
        }
        return HardConstraintResult(
            sampleID: sample.sampleID,
            rule: .t09MissingField,
            passed: offending.isEmpty,
            offendingFields: offending,
            missedValues: []
        )
    }

    private static func t10Result(_ sample: ExtractionEvaluationSample) -> HardConstraintResult {
        let multiKeys: [ContactFieldKey] = [.mobile, .phone, .fax, .email]
        var offending: [ContactFieldKey] = []
        var missed: [String] = []
        for key in multiKeys {
            guard let gtField = groundTruthField(key, in: sample),
                  effectivePresence(gtField) == .present else {
                continue
            }
            let gtValues = normalizedValues(gtField.values, key: key)
            let predictedCounts = multiset(normalizedValues(predictedField(key, in: sample)?.values ?? [], key: key))
            let gtCounts = multiset(gtValues)
            var fieldMissed = false
            for (value, count) in gtCounts {
                let matched = min(count, predictedCounts[value] ?? 0)
                if matched < count {
                    fieldMissed = true
                    missed.append(value)
                }
            }
            if fieldMissed {
                offending.append(key)
            }
        }
        return HardConstraintResult(
            sampleID: sample.sampleID,
            rule: .t10MultiValue,
            passed: offending.isEmpty,
            offendingFields: offending,
            missedValues: missed
        )
    }

    // MARK: 工具

    private static func groundTruthField(_ key: ContactFieldKey, in sample: ExtractionEvaluationSample) -> EvaluationFieldValue? {
        sample.groundTruth.fields.first { $0.key == key }
    }

    private static func predictedField(_ key: ContactFieldKey, in sample: ExtractionEvaluationSample) -> EvaluationFieldValue? {
        sample.predicted.fields.first { $0.key == key }
    }

    private static func effectivePresence(_ field: EvaluationFieldValue) -> FieldPresence? {
        if let presence = field.presence {
            return presence
        }
        return field.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } ? .present : .absent
    }

    private static func normalizedValues(_ values: [String], key: ContactFieldKey) -> [String] {
        values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { TextNormalization.comparison($0, for: key) }
            .filter { !$0.isEmpty }
    }

    private static func multiset(_ values: [String]) -> [String: Int] {
        values.reduce(into: [:]) { counts, value in
            counts[value, default: 0] += 1
        }
    }

    private static func rate(_ numerator: Int, _ denominator: Int) -> Double? {
        guard denominator > 0 else {
            return nil
        }
        return Double(numerator) / Double(denominator)
    }
}
