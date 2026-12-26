import Foundation

// B13：从运行明细重建评估报告。只消费「候选 GT 快照 + 明细」，不读 GT 当识别输入，
// 不手填任何数字；计分数学一律复用 B09 的 ExtractionScorer。

// MARK: - 明细输入

public struct EvaluationEnvironment: Codable, Equatable {

    public let platform: String
    public let osVersion: String
    public let appBuild: String
    public let ocrEngine: String
    public let recognitionLanguages: [String]
    public let note: String?

    public init(
        platform: String,
        osVersion: String,
        appBuild: String,
        ocrEngine: String,
        recognitionLanguages: [String],
        note: String? = nil
    ) {
        self.platform = platform
        self.osVersion = osVersion
        self.appBuild = appBuild
        self.ocrEngine = ocrEngine
        self.recognitionLanguages = recognitionLanguages
        self.note = note
    }
}

public enum SampleStatus: String, Codable, Equatable {

    case hasResult
    case noResult

    public var displayName: String {
        switch self {
        case .hasResult:
            return "有结果"
        case .noResult:
            return "已运行无结果"
        }
    }
}

public struct EvaluationSampleResult: Codable, Equatable {

    public let sampleID: String
    public let stage: EvaluationStage
    public let status: SampleStatus
    public let inputSHA256: String?
    public let outputArtifactSHA256: String?
    public let rawText: String?
    public let predicted: ExtractionPrediction?
    public let flaggedFields: [ContactFieldKey]
    public let errorTypes: [String]
    public let note: String?

    public init(
        sampleID: String,
        stage: EvaluationStage,
        status: SampleStatus,
        inputSHA256: String? = nil,
        outputArtifactSHA256: String? = nil,
        rawText: String? = nil,
        predicted: ExtractionPrediction? = nil,
        flaggedFields: [ContactFieldKey] = [],
        errorTypes: [String] = [],
        note: String? = nil
    ) {
        self.sampleID = sampleID
        self.stage = stage
        self.status = status
        self.inputSHA256 = inputSHA256
        self.outputArtifactSHA256 = outputArtifactSHA256
        self.rawText = rawText
        self.predicted = predicted
        self.flaggedFields = flaggedFields
        self.errorTypes = errorTypes
        self.note = note
    }

    private enum CodingKeys: String, CodingKey {
        case sampleID
        case stage
        case status
        case inputSHA256
        case outputArtifactSHA256
        case rawText
        case predicted
        case flaggedFields
        case errorTypes
        case note
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        sampleID = try container.decode(String.self, forKey: .sampleID)
        stage = try container.decode(EvaluationStage.self, forKey: .stage)
        status = try container.decode(SampleStatus.self, forKey: .status)
        inputSHA256 = try container.decodeIfPresent(String.self, forKey: .inputSHA256)
        outputArtifactSHA256 = try container.decodeIfPresent(String.self, forKey: .outputArtifactSHA256)
        rawText = try container.decodeIfPresent(String.self, forKey: .rawText)
        predicted = try container.decodeIfPresent(ExtractionPrediction.self, forKey: .predicted)
        flaggedFields = try container.decodeIfPresent([ContactFieldKey].self, forKey: .flaggedFields) ?? []
        errorTypes = try container.decodeIfPresent([String].self, forKey: .errorTypes) ?? []
        note = try container.decodeIfPresent(String.self, forKey: .note)
    }
}

public struct EvaluationDetail: Codable, Equatable {

    public let runID: String?
    public let gtVersion: String
    public let gtSHA256: String
    public let entries: [EvaluationSampleResult]

    public init(runID: String?, gtVersion: String, gtSHA256: String, entries: [EvaluationSampleResult]) {
        self.runID = runID
        self.gtVersion = gtVersion
        self.gtSHA256 = gtSHA256
        self.entries = entries
    }
}

// MARK: - 报告输出

public struct EvaluationRunHeader: Codable, Equatable {

    public let runID: String
    public let datasetID: String
    public let gtVersion: String
    public let gtSHA256: String
    public let candidateSHA256: String
    public let inputImagesSHA256: String
    public let environment: EvaluationEnvironment?
    public let generatedAt: String?
    public let detailSHA256: String?
}

public struct CandidateSummary: Codable, Equatable {

    public let datasetID: String
    public let sourceIdentifier: String
    public let candidateVersion: String
    public let gtVersion: String
    public let sampleCount: Int
    public let reviewed: Bool
    public let frozen: Bool
    public let group: EvaluationGroup
}

public enum ExclusionReason: String, Codable, Equatable {

    case noResult
    case missingInputHash
    case inputHashMismatch
    case missingArtifactHash
    case missingPrediction
    case suspectedGroundTruthPaste
    case unknownSampleID

    public var displayName: String {
        switch self {
        case .noResult:
            return "已运行无结果"
        case .missingInputHash:
            return "缺输入哈希"
        case .inputHashMismatch:
            return "输入哈希不符"
        case .missingArtifactHash:
            return "缺产物哈希"
        case .missingPrediction:
            return "缺输出内容"
        case .suspectedGroundTruthPaste:
            return "疑似 GT 拼接"
        case .unknownSampleID:
            return "未知样本 ID"
        }
    }
}

public struct SampleTrace: Codable, Equatable {

    /// `scored` / `noResult` / `notRun` / `excluded`
    public let status: String
    public let sampleID: String
    public let stage: EvaluationStage
    public let exclusionReason: ExclusionReason?
    public let artifactSHA256: String?
    public let detail: String?
}

public struct StageCoverage: Codable, Equatable {

    public let stage: EvaluationStage
    public let totalSamples: Int
    public let scored: Int
    public let noResult: Int
    public let notRun: Int
    public let excludedCounts: [String: Int]
}

public struct GroupEvaluation: Codable, Equatable {

    public let group: EvaluationGroup
    public let sampleCount: Int
    public let scoredSampleCount: Int
    public let tuningAllowed: Bool
    public let scoring: ExtractionEvaluationReport
    public let note: String
}

public struct RawOCRLineRecord: Codable, Equatable {

    public let sampleID: String
    public let gtLines: Int
    public let matchedLines: Int
    public let gtCharacters: Int
    public let ocrCharacters: Int
    public let matchedCharacters: Int
}

public struct RawOCRMetrics: Codable, Equatable {

    public let stage: EvaluationStage
    public let scoredSamples: Int
    public let gtLines: Int
    public let matchedLines: Int
    public let lineRate: Double?
    public let gtCharacters: Int
    public let ocrCharacters: Int
    public let matchedCharacters: Int
    public let characterAccuracy: Double?
    public let samples: [RawOCRLineRecord]
}

public struct HardConstraintTally: Codable, Equatable {

    public let stage: EvaluationStage
    public let rule: HardConstraintResult.Rule
    /// `未评估` / `全部通过` / `存在失败`
    public let status: String
    public let evaluatedSamples: Int
    public let passedSamples: Int
    public let failedSamples: Int
    public let failedSampleIDs: [String]
}

public struct SuspicionMetrics: Codable, Equatable {

    /// `已计算` / `N/A`
    public let status: String
    public let reason: String
    public let group: EvaluationGroup?
    public let frozenSet: Bool
    public let correctFields: Int
    public let flaggedCorrectFields: Int
    public let falsePositiveRate: Double?
    public let errorFields: Int
    public let unflaggedErrorFields: Int
    public let falseNegativeRate: Double?
}

public struct TuningPolicy: Codable, Equatable {

    public let debugTunable: Bool
    public let validationTunable: Bool
    public let regressionTunable: Bool
    public let teacherTunable: Bool
    public let statement: String
}

public struct EvaluationRunReport: Codable, Equatable {

    public let header: EvaluationRunHeader
    public let candidate: CandidateSummary
    public let coverage: [StageCoverage]
    public let groups: [GroupEvaluation]
    public let rawOCR: [RawOCRMetrics]
    public let hardConstraints: [HardConstraintTally]
    public let suspicion: SuspicionMetrics
    public let tuningPolicy: TuningPolicy
    public let traces: [SampleTrace]
    public let notes: [String]
}

public enum EvaluationRunError: Error, Equatable, CustomStringConvertible {

    case gtVersionMismatch(expected: String, actual: String)
    case gtHashMismatch(expected: String, actual: String)
    case duplicateEntry(sampleID: String, stage: EvaluationStage)
    case emptyCandidate(String)

    public var description: String {
        switch self {
        case let .gtVersionMismatch(expected, actual):
            return "明细 GT 版本不符：期望 \(expected)，明细为 \(actual)"
        case let .gtHashMismatch(expected, actual):
            return "明细 GT 哈希不符：期望 \(expected)，明细为 \(actual)"
        case let .duplicateEntry(sampleID, stage):
            return "明细中样本 \(sampleID) 的阶段 \(stage.rawValue) 出现重复条目"
        case let .emptyCandidate(detail):
            return detail
        }
    }
}

// MARK: - 报告构建

public enum EvaluationRunner {

    public static func build(
        candidate: CandidateDataset,
        candidateSHA256: String,
        detail: EvaluationDetail?,
        environment: EvaluationEnvironment?,
        runID: String,
        generatedAt: String? = nil,
        detailSHA256: String? = nil,
        suspicionSetFrozen: Bool = false
    ) throws -> EvaluationRunReport {
        guard !candidate.samples.isEmpty else {
            throw EvaluationRunError.emptyCandidate("候选快照没有样本，无法生成报告")
        }
        if let detail {
            guard detail.gtVersion == candidate.gtVersion else {
                throw EvaluationRunError.gtVersionMismatch(expected: candidate.gtVersion, actual: detail.gtVersion)
            }
            guard detail.gtSHA256 == candidate.sourceGTSHA256 else {
                throw EvaluationRunError.gtHashMismatch(expected: candidate.sourceGTSHA256, actual: detail.gtSHA256)
            }
        }

        var entriesByKey: [String: EvaluationSampleResult] = [:]
        if let detail {
            for entry in detail.entries {
                let key = traceKey(sampleID: entry.sampleID, stage: entry.stage)
                if entriesByKey[key] != nil {
                    throw EvaluationRunError.duplicateEntry(sampleID: entry.sampleID, stage: entry.stage)
                }
                entriesByKey[key] = entry
            }
        }

        let sampleByID = Dictionary(candidate.samples.map { ($0.sampleID, $0) }, uniquingKeysWith: { first, _ in first })

        var traces: [SampleTrace] = []
        var scoredSamplesByStage: [EvaluationStage: [ExtractionEvaluationSample]] = [:]
        var rawOCRRecords: [RawOCRLineRecord] = []

        for sample in candidate.samples {
            for stage in EvaluationStage.allCases {
                let entry = entriesByKey[traceKey(sampleID: sample.sampleID, stage: stage)]
                switch evaluate(sample: sample, stage: stage, entry: entry) {
                case let .scored(evaluationSample, rawRecord):
                    // 原始 OCR 阶段只出行/字符指标；字段级计分只认结构化与人工修订。
                    if let evaluationSample {
                        scoredSamplesByStage[stage, default: []].append(evaluationSample)
                    }
                    if let rawRecord {
                        rawOCRRecords.append(rawRecord)
                    }
                    traces.append(
                        SampleTrace(
                            status: "scored",
                            sampleID: sample.sampleID,
                            stage: stage,
                            exclusionReason: nil,
                            artifactSHA256: entry?.outputArtifactSHA256,
                            detail: nil
                        )
                    )
                case let .excluded(reason, detail):
                    traces.append(
                        SampleTrace(
                            status: "excluded",
                            sampleID: sample.sampleID,
                            stage: stage,
                            exclusionReason: reason,
                            artifactSHA256: entry?.outputArtifactSHA256,
                            detail: detail
                        )
                    )
                case .noResult:
                    traces.append(
                        SampleTrace(
                            status: "noResult",
                            sampleID: sample.sampleID,
                            stage: stage,
                            exclusionReason: .noResult,
                            artifactSHA256: entry?.outputArtifactSHA256,
                            detail: "已运行但无结果"
                        )
                    )
                case .notRun:
                    traces.append(
                        SampleTrace(
                            status: "notRun",
                            sampleID: sample.sampleID,
                            stage: stage,
                            exclusionReason: nil,
                            artifactSHA256: nil,
                            detail: nil
                        )
                    )
                }
            }
        }

        let unknownEntries = entriesByKey.values
            .filter { !sampleByID.keys.contains($0.sampleID) }
            .sorted { lhs, rhs in
                lhs.sampleID == rhs.sampleID
                    ? lhs.stage.rawValue < rhs.stage.rawValue
                    : lhs.sampleID < rhs.sampleID
            }
        for entry in unknownEntries {
            traces.append(
                SampleTrace(
                    status: "excluded",
                    sampleID: entry.sampleID,
                    stage: entry.stage,
                    exclusionReason: .unknownSampleID,
                    artifactSHA256: entry.outputArtifactSHA256,
                    detail: "明细样本不在候选快照中"
                )
            )
        }

        let coverage = EvaluationStage.allCases.map { stage -> StageCoverage in
            let stageTraces = traces.filter { $0.stage == stage && sampleByID.keys.contains($0.sampleID) }
            var excludedCounts: [String: Int] = [:]
            for trace in stageTraces {
                guard trace.status == "excluded", let reason = trace.exclusionReason else {
                    continue
                }
                excludedCounts[reason.rawValue, default: 0] += 1
            }
            return StageCoverage(
                stage: stage,
                totalSamples: candidate.samples.count,
                scored: stageTraces.filter { $0.status == "scored" }.count,
                noResult: stageTraces.filter { $0.status == "noResult" }.count,
                notRun: stageTraces.filter { $0.status == "notRun" }.count,
                excludedCounts: excludedCounts
            )
        }

        var groups: [GroupEvaluation] = []
        for group in EvaluationGroup.allCases {
            let groupSamples = EvaluationStage.allCases.flatMap { scoredSamplesByStage[$0] ?? [] }
                .filter { $0.group == group }
            let memberCount = candidate.samples.filter { $0.group == group }.count
            let note: String
            switch group {
            case .debug:
                note = "唯一允许调参的分组"
            case .validation:
                note = "冻结后只跑一次；不得据其结果回调阈值"
            case .regression:
                note = "回归集：只防退化，不用于调参"
            case .teacher:
                note = "教师集：权威口径，单独成表；缺失时 N/A"
            }
            groups.append(
                GroupEvaluation(
                    group: group,
                    sampleCount: memberCount,
                    scoredSampleCount: groupSamples.count,
                    tuningAllowed: group == .debug,
                    scoring: ExtractionScorer.score(groupSamples),
                    note: note
                )
            )
        }

        let rawOCR = makeRawOCRMetrics(records: rawOCRRecords)

        var tallies: [HardConstraintTally] = []
        for stage in EvaluationStage.allCases {
            for rule in [HardConstraintResult.Rule.t09MissingField, .t10MultiValue] {
                let results = groups.flatMap { group -> [HardConstraintResult] in
                    group.scoring.stages
                        .filter { $0.stage == stage }
                        .flatMap { $0.hardConstraints }
                }
                let relevant = results.filter { $0.rule == rule }
                let failed = relevant.filter { !$0.passed }
                let status: String
                if relevant.isEmpty {
                    status = "未评估"
                } else if failed.isEmpty {
                    status = "全部通过"
                } else {
                    status = "存在失败"
                }
                tallies.append(
                    HardConstraintTally(
                        stage: stage,
                        rule: rule,
                        status: status,
                        evaluatedSamples: relevant.count,
                        passedSamples: relevant.count - failed.count,
                        failedSamples: failed.count,
                        failedSampleIDs: failed.map(\.sampleID).sorted()
                    )
                )
            }
        }

        let structuredScoredIDs = Set(
            traces
                .filter { $0.stage == .structured && $0.status == "scored" }
                .map(\.sampleID)
        )
        let suspicion = makeSuspicion(
            candidate: candidate,
            entries: entriesByKey,
            scoredStructured: scoredSamplesByStage[.structured] ?? [],
            scoredSampleIDs: structuredScoredIDs,
            frozenSet: suspicionSetFrozen
        )

        let header = EvaluationRunHeader(
            runID: runID,
            datasetID: candidate.datasetID,
            gtVersion: candidate.gtVersion,
            gtSHA256: candidate.sourceGTSHA256,
            candidateSHA256: candidateSHA256,
            inputImagesSHA256: candidate.inputImagesSHA256,
            environment: environment,
            generatedAt: generatedAt,
            detailSHA256: detailSHA256
        )

        let summary = CandidateSummary(
            datasetID: candidate.datasetID,
            sourceIdentifier: candidate.sourceIdentifier,
            candidateVersion: candidate.candidateVersion,
            gtVersion: candidate.gtVersion,
            sampleCount: candidate.samples.count,
            reviewed: candidate.reviewed,
            frozen: candidate.frozen,
            group: candidate.group
        )

        var notes: [String] = []
        let scoredTotal = coverage.reduce(0) { $0 + $1.scored }
        if scoredTotal == 0 {
            notes.append("无真实输出：覆盖 0/\(candidate.samples.count)，所有指标 N/A，T09/T10 未评估。")
        } else {
            notes.append("计分样本 \(scoredTotal) 条；数字全部由明细现算，未手填。")
        }
        if candidate.reviewed == false {
            notes.append("候选快照 reviewed=false：不得宣称教师集、已人工冻结或人工核实通过。")
        }
        notes.append("regression 与 teacher 只报数，不得用于调参；validation 冻结后只跑一次。")
        notes.append("S06 标疑指标只在 validation 组且标疑集冻结时计算。")
        if traces.contains(where: { $0.exclusionReason == .unknownSampleID }) {
            notes.append("明细含候选快照之外的样本 ID，已排除并单独列出。")
        }
        if let environment {
            notes.append("环境已绑定：\(environment.platform) / \(environment.osVersion) / \(environment.appBuild)。")
        } else {
            notes.append("未提供运行环境：环境字段为空，报告不得用于跨环境比较。")
        }

        return EvaluationRunReport(
            header: header,
            candidate: summary,
            coverage: coverage,
            groups: groups,
            rawOCR: rawOCR,
            hardConstraints: tallies,
            suspicion: suspicion,
            tuningPolicy: TuningPolicy(
                debugTunable: true,
                validationTunable: false,
                regressionTunable: false,
                teacherTunable: false,
                statement: "只有 debug 可调参；validation 冻结后只跑一次；regression 与 teacher 只报数。"
            ),
            traces: traces,
            notes: notes
        )
    }

    // MARK: 单样本判定

    private enum Decision {
        case scored(ExtractionEvaluationSample?, RawOCRLineRecord?)
        case excluded(ExclusionReason, String)
        case noResult
        case notRun
    }

    private static func evaluate(
        sample: CandidateSample,
        stage: EvaluationStage,
        entry: EvaluationSampleResult?
    ) -> Decision {
        guard let entry else {
            return .notRun
        }
        if entry.status == .noResult {
            return .noResult
        }
        guard let inputSHA = entry.inputSHA256 else {
            return .excluded(.missingInputHash, "明细未提供输入图像哈希")
        }
        guard inputSHA == sample.file.sha256 else {
            return .excluded(.inputHashMismatch, "输入哈希 \(inputSHA) 与清单 \(sample.file.sha256) 不符")
        }
        guard let artifact = entry.outputArtifactSHA256, !artifact.isEmpty else {
            return .excluded(.missingArtifactHash, "明细未提供产物哈希")
        }

        var rawRecord: RawOCRLineRecord?
        if stage == .rawOCR {
            guard let rawText = entry.rawText else {
                return .excluded(.missingPrediction, "原始 OCR 阶段缺少 rawText")
            }
            if isGroundTruthPaste(rawText: rawText, sample: sample) {
                return .excluded(.suspectedGroundTruthPaste, "原始 OCR 文本与 GT 字段拼接在规范化后相同")
            }
            rawRecord = rawOCRRecord(sampleID: sample.sampleID, rawText: rawText, sample: sample)
        } else {
            guard entry.predicted != nil else {
                return .excluded(.missingPrediction, "缺少结构化输出")
            }
        }

        let gtFields = sample.fields.map {
            EvaluationFieldValue(key: $0.key, values: $0.values, presence: $0.presence)
        }
        let prediction = entry.predicted ?? ExtractionPrediction(fields: [])
        let evaluationSample = ExtractionEvaluationSample(
            sampleID: sample.sampleID,
            group: sample.group,
            cardType: sample.cardType,
            stage: stage,
            scored: true,
            fictional: false,
            note: nil,
            errorTypes: entry.errorTypes,
            groundTruth: ExtractionGroundTruth(fields: gtFields),
            predicted: prediction
        )
        return .scored(stage == .rawOCR ? nil : evaluationSample, rawRecord)
    }

    private static func isGroundTruthPaste(rawText: String, sample: CandidateSample) -> Bool {
        let normalizedText = TextNormalization.general(rawText).replacingOccurrences(of: " ", with: "")
        guard !normalizedText.isEmpty else {
            return false
        }
        var pieces: [String] = []
        for key in ContactFieldKey.allCases {
            guard let field = sample.fields.first(where: { $0.key == key }),
                  field.presence == .present else {
                continue
            }
            for value in field.values {
                let normalized = TextNormalization.comparison(value, for: key)
                    .replacingOccurrences(of: " ", with: "")
                if !normalized.isEmpty {
                    pieces.append(normalized)
                }
            }
        }
        guard !pieces.isEmpty else {
            return false
        }
        return normalizedText == pieces.joined()
    }

    // MARK: 行/字符

    private static func rawOCRRecord(sampleID: String, rawText: String, sample: CandidateSample) -> RawOCRLineRecord {
        var gtLines: [String] = []
        var gtCharacters: [Character] = []
        for key in ContactFieldKey.allCases {
            guard let field = sample.fields.first(where: { $0.key == key }),
                  field.presence == .present else {
                continue
            }
            for value in field.values {
                let normalized = TextNormalization.general(value)
                guard !normalized.isEmpty else {
                    continue
                }
                gtLines.append(normalized)
                gtCharacters.append(contentsOf: normalized.filter { !$0.isWhitespace })
            }
        }

        var remaining = rawText
            .components(separatedBy: .newlines)
            .map { TextNormalization.general($0) }
            .filter { !$0.isEmpty }
        var matched = 0
        for line in gtLines {
            if let index = remaining.firstIndex(of: line) {
                remaining.remove(at: index)
                matched += 1
            }
        }

        let ocrCharacters = Array(TextNormalization.general(rawText).filter { !$0.isWhitespace })
        let distance = levenshtein(gtCharacters, ocrCharacters)
        let matchedCharacters = max(0, gtCharacters.count - distance)
        return RawOCRLineRecord(
            sampleID: sampleID,
            gtLines: gtLines.count,
            matchedLines: matched,
            gtCharacters: gtCharacters.count,
            ocrCharacters: ocrCharacters.count,
            matchedCharacters: matchedCharacters
        )
    }

    private static func makeRawOCRMetrics(records: [RawOCRLineRecord]) -> [RawOCRMetrics] {
        guard !records.isEmpty else {
            return []
        }
        let gtLines = records.reduce(0) { $0 + $1.gtLines }
        let matchedLines = records.reduce(0) { $0 + $1.matchedLines }
        let gtCharacters = records.reduce(0) { $0 + $1.gtCharacters }
        let ocrCharacters = records.reduce(0) { $0 + $1.ocrCharacters }
        let matchedCharacters = records.reduce(0) { $0 + $1.matchedCharacters }
        return [
            RawOCRMetrics(
                stage: .rawOCR,
                scoredSamples: records.count,
                gtLines: gtLines,
                matchedLines: matchedLines,
                lineRate: rate(matchedLines, gtLines),
                gtCharacters: gtCharacters,
                ocrCharacters: ocrCharacters,
                matchedCharacters: matchedCharacters,
                characterAccuracy: rate(matchedCharacters, gtCharacters),
                samples: records
            )
        ]
    }

    private static func levenshtein(_ lhs: [Character], _ rhs: [Character]) -> Int {
        if lhs.isEmpty {
            return rhs.count
        }
        if rhs.isEmpty {
            return lhs.count
        }
        var previous = Array(0...rhs.count)
        var current = [Int](repeating: 0, count: rhs.count + 1)
        for i in 1...lhs.count {
            current[0] = i
            for j in 1...rhs.count {
                let cost = lhs[i - 1] == rhs[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            previous = current
        }
        return previous[rhs.count]
    }

    // MARK: S06

    private static func makeSuspicion(
        candidate: CandidateDataset,
        entries: [String: EvaluationSampleResult],
        scoredStructured: [ExtractionEvaluationSample],
        scoredSampleIDs: Set<String>,
        frozenSet: Bool
    ) -> SuspicionMetrics {
        let validationMembers = candidate.samples.filter { $0.group == .validation }
        guard frozenSet, !validationMembers.isEmpty, !scoredStructured.isEmpty else {
            let reason: String
            if !frozenSet {
                reason = "标疑集未冻结或无独立验证集：S06 不计算（回归集不得代替）"
            } else if validationMembers.isEmpty {
                reason = "候选快照没有 validation 组样本：N/A"
            } else {
                reason = "validation 组没有结构化结果：N/A"
            }
            return SuspicionMetrics(
                status: "N/A",
                reason: reason,
                group: nil,
                frozenSet: frozenSet,
                correctFields: 0,
                flaggedCorrectFields: 0,
                falsePositiveRate: nil,
                errorFields: 0,
                unflaggedErrorFields: 0,
                falseNegativeRate: nil
            )
        }

        var correctFields = 0
        var flaggedCorrectFields = 0
        var errorFields = 0
        var unflaggedErrorFields = 0
        var unknownExcluded = 0

        for sample in validationMembers {
            guard scoredSampleIDs.contains(sample.sampleID),
                  let entry = entries[traceKey(sampleID: sample.sampleID, stage: .structured)],
                  entry.status == .hasResult,
                  let prediction = entry.predicted else {
                continue
            }
            for field in sample.fields {
                guard field.presence == .present || field.presence == .absent else {
                    unknownExcluded += 1
                    continue
                }
                let gtValues = normalized(field.values, key: field.key)
                let predictedValues = normalized(
                    prediction.fields.first(where: { $0.key == field.key })?.values ?? [],
                    key: field.key
                )
                let isCorrect = multiset(gtValues) == multiset(predictedValues)
                let isFlagged = entry.flaggedFields.contains(field.key)
                if isCorrect {
                    correctFields += 1
                    if isFlagged {
                        flaggedCorrectFields += 1
                    }
                } else {
                    errorFields += 1
                    if !isFlagged {
                        unflaggedErrorFields += 1
                    }
                }
            }
        }

        return SuspicionMetrics(
            status: "已计算",
            reason: "仅 validation 组 + 冻结集 + 结构化阶段；unknown 字段排除 \(unknownExcluded) 个",
            group: .validation,
            frozenSet: true,
            correctFields: correctFields,
            flaggedCorrectFields: flaggedCorrectFields,
            falsePositiveRate: rate(flaggedCorrectFields, correctFields),
            errorFields: errorFields,
            unflaggedErrorFields: unflaggedErrorFields,
            falseNegativeRate: rate(unflaggedErrorFields, errorFields)
        )
    }

    // MARK: 工具

    private static func traceKey(sampleID: String, stage: EvaluationStage) -> String {
        "\(sampleID)|\(stage.rawValue)"
    }

    private static func normalized(_ values: [String], key: ContactFieldKey) -> [String] {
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
