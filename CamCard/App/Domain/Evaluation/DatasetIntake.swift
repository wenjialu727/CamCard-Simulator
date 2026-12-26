import Foundation

// B13：历史数据集摄入。把「46 张 PNG + 旧格式 GT + 随附哈希清单」变成可复现的版本清单、
// 校验报告与候选 GT 快照。全部为纯函数，输入字节由调用方读入，本层不碰文件系统。

// MARK: - 输入

public struct DatasetIntakeInput {

    /// 目录标识，例如 `workspace` / `submission`；用于在哈希清单里定位条目。
    public let identifier: String
    public let groundTruthData: Data
    /// 文件名 → 字节；只含图像文件。
    public let images: [String: Data]
    /// 随附哈希清单：`"<identifier>/<fileName>" -> sha256`。
    public let hashManifest: [String: String]

    public init(
        identifier: String,
        groundTruthData: Data,
        images: [String: Data],
        hashManifest: [String: String]
    ) {
        self.identifier = identifier
        self.groundTruthData = groundTruthData
        self.images = images
        self.hashManifest = hashManifest
    }
}

// MARK: - 旧格式 GT

enum LegacyValue: Decodable, Equatable {

    case text(String)
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else {
            self = .text(try container.decode(String.self))
        }
    }

    var text: String? {
        if case let .text(value) = self {
            return value
        }
        return nil
    }
}

struct LegacyCard: Decodable {

    let id: String
    let category: String
    let layout: String
    let groundTruth: [String: LegacyValue]
    let notes: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case category
        case layout
        case groundTruth = "ground_truth"
        case notes
    }
}

struct LegacyDocument: Decodable {

    let datasetVersion: String
    let generated: String?
    let count: Int?
    let description: String?
    let cards: [LegacyCard]

    private enum CodingKeys: String, CodingKey {
        case datasetVersion = "dataset_version"
        case generated
        case count
        case description
        case cards
    }
}

// MARK: - 清单与校验

public struct DatasetFileRecord: Codable, Equatable {

    public let fileName: String
    public let sha256: String
    public let byteCount: Int
    public let width: Int?
    public let height: Int?
    public let structureOK: Bool
    public let expectedSHA256: String?
    public let hashMatched: Bool
}

public struct ManifestSample: Codable, Equatable {

    public let sampleID: String
    public let legacyID: String
    public let category: String
    public let layout: String
    public let file: DatasetFileRecord
}

public struct ManifestVariant: Codable, Equatable {

    public let identifier: String
    public let legacyID: String
    public let fileName: String
    public let sha256: String
    public let byteCount: Int
    public let width: Int?
    public let height: Int?
    public let structureOK: Bool
    public let expectedSHA256: String?
    public let hashMatched: Bool
    /// 同源变体固定为 false：不进入任何分母。
    public let scored: Bool
    public let note: String
}

public struct DatasetCounts: Codable, Equatable {

    public let totalCards: Int
    public let imageFileCount: Int
    public let landscapeCount: Int
    public let portraitCount: Int
    public let squareOrUnknownCount: Int
    public let duplicateIDCount: Int
    public let duplicateHashCount: Int
    public let hashMismatchCount: Int
    public let hashMissingCount: Int
    public let structureInvalidCount: Int
    public let unknownCategoryCount: Int
    public let email2CardCount: Int
    public let notesContaminatedCardCount: Int
    public let declaredCount: Int?
    public let declaredCountMatches: Bool
}

public struct DenominatorRecord: Codable, Equatable {

    public let gtEntryCount: Int
    public let imageFileCount: Int
    public let landscapeCount: Int
    public let portraitCount: Int
    /// 历史报告出现过的分母及其来源说明；本批只声明清单实际口径。
    public let historicalNotes: [String]
}

public enum DatasetIssueKind: String, Codable, Equatable {

    case unparseableGroundTruth
    case duplicateID
    case duplicateHash
    case missingImageFile
    case extraImageFile
    case hashMismatch
    case hashEntryMissing
    case imageStructureInvalid
    case layoutDimensionMismatch
    case declaredCountMismatch
    case descriptionCountMismatch
    case missingGroundTruthKey
    case unknownGroundTruthKey
    case email2Merged
    case notesAttributeContamination
    case directionClaimUnverified
    case unknownCategory
    case unfictionalEmailDomain
    case unfictionalWebsiteDomain
    /// 号码格式无法自动判定真伪：只提示，不阻断整批候选。
    case phoneNumberNeedsReview
    case provisionalSampleID
}

public enum IssueSeverity: String, Codable, Equatable {

    case blocking
    case warning
    case info
}

public struct DatasetIssue: Codable, Equatable {

    public let sampleID: String?
    public let kind: DatasetIssueKind
    public let severity: IssueSeverity
    public let detail: String
}

public struct PrivacyScan: Codable, Equatable {

    public let fictionalOnly: Bool
    public let emailDomains: [String]
    public let flaggedEmails: [String]
    public let flaggedWebsites: [String]
    public let flaggedPhones: [String]
}

public struct VariantComparison: Codable, Equatable {

    public let identifier: String
    public let gtSHA256: String
    public let cardCount: Int
    public let imageFileCount: Int
    public let identicalGroundTruthCards: Int
    public let differingGroundTruthCards: [String]
    public let notesDifferences: [String]
    public let descriptionClaimedCount: Int?
    public let descriptionCountMatches: Bool
    public let scoredInThisRun: Bool
    public let note: String
}

public struct DatasetManifest: Codable, Equatable {

    public let datasetID: String
    public let gtVersion: String
    public let candidateVersion: String
    public let legacyDatasetVersion: String
    public let legacyGenerated: String?
    public let sourceDescription: String?
    public let sourceIdentifier: String
    public let gtSHA256: String
    public let reviewed: Bool
    public let frozen: Bool
    public let group: EvaluationGroup
    public let inputImagesSHA256: String
    public let samples: [ManifestSample]
    public let variants: [ManifestVariant]
    public let counts: DatasetCounts
}

public struct DatasetValidationReport: Codable, Equatable {

    public let datasetID: String
    public let gtVersion: String
    public let candidateVersion: String
    public let primaryIdentifier: String
    public let gtSHA256: String
    public let counts: DatasetCounts
    public let denominators: DenominatorRecord
    public let privacy: PrivacyScan
    public let variants: [VariantComparison]
    public let issues: [DatasetIssue]
    public let blockingIssueCount: Int
    public let candidateUsable: Bool
    public let reviewNotes: [String]
}

// MARK: - 候选快照

public struct CandidateField: Codable, Equatable {

    public let key: ContactFieldKey
    public let values: [String]
    public let presence: FieldPresence
    public let rawValue: String?
    public let reviewStatus: String?
}

public struct OrientationRecord: Codable, Equatable {

    public let declaredRotation: String?
    public let observed: String
    public let layoutExpectation: String
    public let consistentWithLayout: Bool
    public let reviewStatus: String
}

public struct CandidateSample: Codable, Equatable {

    public let sampleID: String
    public let legacyID: String
    public let fileName: String
    public let group: EvaluationGroup
    public let cardType: EvaluationCardType
    public let category: String
    public let layout: String
    public let file: DatasetFileRecord
    public let orientation: OrientationRecord
    public let fields: [CandidateField]
    public let reviewFlags: [String]
    public let sourceNotes: String?
}

public struct CandidateDataset: Codable, Equatable {

    public let datasetID: String
    public let gtVersion: String
    public let candidateVersion: String
    public let sourceIdentifier: String
    public let sourceGTSHA256: String
    public let sourceDescription: String?
    public let reviewed: Bool
    public let frozen: Bool
    public let group: EvaluationGroup
    public let samples: [CandidateSample]
    public let notes: [String]

    /// 聚合输入图像哈希：按文件名排序后逐行 `文件名:哈希` 再取 SHA-256。
    public var inputImagesSHA256: String {
        let lines = samples.map { "\($0.fileName):\($0.file.sha256)" }.sorted()
        return SHA256.hexDigest(of: Data(lines.joined(separator: "\n").utf8))
    }
}

public struct DatasetIntakeResult: Codable, Equatable {

    public let manifest: DatasetManifest
    public let validation: DatasetValidationReport
    public let candidate: CandidateDataset
}

// MARK: - 摄入

public enum DatasetIntake {

    public static let gtVersion = "gt-legacy-v3"
    public static let candidateVersion = "candidate-1"

    private static let knownGroundTruthKeys: Set<String> = [
        "name", "company", "jobTitle", "department", "mobile", "phone", "fax",
        "email", "email2", "website", "address", "postalCode", "notes"
    ]

    public static func build(
        primary: DatasetIntakeInput,
        variants: [DatasetIntakeInput] = [],
        datasetID: String = "camcard-legacy-v3"
    ) -> DatasetIntakeResult {
        var issues: [DatasetIssue] = []
        let document: LegacyDocument
        do {
            document = try JSONDecoder().decode(LegacyDocument.self, from: primary.groundTruthData)
        } catch {
            let failure = DatasetIssue(
                sampleID: nil,
                kind: .unparseableGroundTruth,
                severity: .blocking,
                detail: "无法解析主候选 GT：\(error)"
            )
            let emptyCounts = DatasetCounts(
                totalCards: 0, imageFileCount: primary.images.count,
                landscapeCount: 0, portraitCount: 0, squareOrUnknownCount: 0,
                duplicateIDCount: 0, duplicateHashCount: 0,
                hashMismatchCount: 0, hashMissingCount: 0, structureInvalidCount: 0,
                unknownCategoryCount: 0, email2CardCount: 0, notesContaminatedCardCount: 0,
                declaredCount: nil, declaredCountMatches: false
            )
            let privacy = PrivacyScan(
                fictionalOnly: false, emailDomains: [], flaggedEmails: [],
                flaggedWebsites: [], flaggedPhones: []
            )
            let denominators = DenominatorRecord(
                gtEntryCount: 0, imageFileCount: primary.images.count,
                landscapeCount: 0, portraitCount: 0,
                historicalNotes: ["GT 不可解析，未建立分母。"]
            )
            let validation = DatasetValidationReport(
                datasetID: datasetID, gtVersion: gtVersion, candidateVersion: candidateVersion,
                primaryIdentifier: primary.identifier,
                gtSHA256: SHA256.hexDigest(of: primary.groundTruthData),
                counts: emptyCounts, denominators: denominators, privacy: privacy,
                variants: [], issues: [failure], blockingIssueCount: 1,
                candidateUsable: false, reviewNotes: ["主候选 GT 不可解析，候选快照为空。"]
            )
            let manifest = DatasetManifest(
                datasetID: datasetID, gtVersion: gtVersion, candidateVersion: candidateVersion,
                legacyDatasetVersion: "unparseable", legacyGenerated: nil, sourceDescription: nil,
                sourceIdentifier: primary.identifier,
                gtSHA256: SHA256.hexDigest(of: primary.groundTruthData),
                reviewed: false, frozen: false, group: .regression,
                inputImagesSHA256: SHA256.hexDigest(of: Data()),
                samples: [], variants: [], counts: emptyCounts
            )
            let candidate = CandidateDataset(
                datasetID: datasetID, gtVersion: gtVersion, candidateVersion: candidateVersion,
                sourceIdentifier: primary.identifier,
                sourceGTSHA256: SHA256.hexDigest(of: primary.groundTruthData),
                sourceDescription: nil, reviewed: false, frozen: false, group: .regression,
                samples: [], notes: ["主候选 GT 不可解析，未生成候选样本。"]
            )
            return DatasetIntakeResult(manifest: manifest, validation: validation, candidate: candidate)
        }

        // 1. 文件记录与哈希核对
        var records: [String: DatasetFileRecord] = [:]
        var duplicateHashCount = 0
        var hashMismatchCount = 0
        var hashEntryMissingCount = 0
        var structureInvalidCount = 0
        var seenHashes: [String: String] = [:]
        for fileName in primary.images.keys.sorted() {
            let data = primary.images[fileName]!
            let digest = SHA256.hexDigest(of: data)
            let structure = PNGStructure.inspect(data)
            let info: PNGStructureInfo?
            if case let .success(value) = structure {
                info = value
            } else {
                info = nil
                structureInvalidCount += 1
                issues.append(
                    DatasetIssue(
                        sampleID: legacyID(fromFileName: fileName),
                        kind: .imageStructureInvalid,
                        severity: .blocking,
                        detail: "PNG 结构不可用：\(fileName)"
                    )
                )
            }
            if let previous = seenHashes[digest] {
                duplicateHashCount += 1
                issues.append(
                    DatasetIssue(
                        sampleID: legacyID(fromFileName: fileName),
                        kind: .duplicateHash,
                        severity: .warning,
                        detail: "\(fileName) 与 \(previous) 的 SHA-256 相同：\(digest)"
                    )
                )
            } else {
                seenHashes[digest] = fileName
            }
            let expected = primary.hashManifest["\(primary.identifier)/\(fileName)"]
            if expected == nil {
                hashEntryMissingCount += 1
                issues.append(
                    DatasetIssue(
                        sampleID: legacyID(fromFileName: fileName),
                        kind: .hashEntryMissing,
                        severity: .warning,
                        detail: "哈希清单缺少条目：\(primary.identifier)/\(fileName)"
                    )
                )
            } else if expected != digest {
                hashMismatchCount += 1
                issues.append(
                    DatasetIssue(
                        sampleID: legacyID(fromFileName: fileName),
                        kind: .hashMismatch,
                        severity: .blocking,
                        detail: "\(fileName) 哈希不符：清单 \(expected ?? "")，实际 \(digest)"
                    )
                )
            }
            records[fileName] = DatasetFileRecord(
                fileName: fileName,
                sha256: digest,
                byteCount: data.count,
                width: info?.width,
                height: info?.height,
                structureOK: info != nil,
                expectedSHA256: expected,
                hashMatched: expected == digest
            )
        }

        // 2. ID 与文件集合
        var seenIDs = Set<String>()
        var duplicateIDCount = 0
        for card in document.cards {
            if seenIDs.contains(card.id) {
                duplicateIDCount += 1
                issues.append(
                    DatasetIssue(
                        sampleID: card.id,
                        kind: .duplicateID,
                        severity: .blocking,
                        detail: "GT 中样本 ID 重复：\(card.id)"
                    )
                )
            } else {
                seenIDs.insert(card.id)
            }
        }
        let cardFileNames = Set(document.cards.map { "\($0.id).png" })
        for fileName in primary.images.keys.sorted() where !cardFileNames.contains(fileName) {
            issues.append(
                DatasetIssue(
                    sampleID: legacyID(fromFileName: fileName),
                    kind: .extraImageFile,
                    severity: .warning,
                    detail: "图像 \(fileName) 在 GT 中没有对应条目"
                )
            )
        }
        for card in document.cards where primary.images["\(card.id).png"] == nil {
            issues.append(
                DatasetIssue(
                    sampleID: card.id,
                    kind: .missingImageFile,
                    severity: .blocking,
                    detail: "GT 条目 \(card.id) 缺少对应图像 \(card.id).png"
                )
            )
        }

        // 3. 声明数量与说明
        if let declared = document.count, declared != document.cards.count {
            issues.append(
                DatasetIssue(
                    sampleID: nil,
                    kind: .declaredCountMismatch,
                    severity: .warning,
                    detail: "GT 声明 count=\(declared)，实际条目 \(document.cards.count) 条"
                )
            )
        }
        let descriptionCount = claimedCardCount(in: document.description)
        if let description = document.description,
           let descriptionCount,
           descriptionCount != document.cards.count {
            issues.append(
                DatasetIssue(
                    sampleID: nil,
                    kind: .descriptionCountMismatch,
                    severity: .warning,
                    detail: "数据集说明声称 \(descriptionCount) 张，实际 \(document.cards.count) 条：\(description)"
                )
            )
        }

        // 4. 逐卡映射
        var samples: [ManifestSample] = []
        var candidateSamples: [CandidateSample] = []
        var missingKeyCounts: [ContactFieldKey: Int] = [:]
        var email2CardCount = 0
        var notesContaminatedCardCount = 0
        var unknownCategoryCount = 0
        var layoutMismatchCount = 0
        var directionClaimCount = 0

        for card in document.cards {
            guard let cardType = cardType(for: card.category) else {
                unknownCategoryCount += 1
                issues.append(
                    DatasetIssue(
                        sampleID: card.id,
                        kind: .unknownCategory,
                        severity: .blocking,
                        detail: "未知名片类别：\(card.category)"
                    )
                )
                continue
            }
            guard let record = records["\(card.id).png"] else {
                continue
            }
            let sampleID = "R-LEGACY-\(card.id)"
            var reviewFlags: [String] = ["provisionalID"]

            var fields: [CandidateField] = []
            let rawKeys = Set(card.groundTruth.keys)
            let unknownKeys = rawKeys.subtracting(knownGroundTruthKeys)
            for key in unknownKeys.sorted() {
                issues.append(
                    DatasetIssue(
                        sampleID: card.id,
                        kind: .unknownGroundTruthKey,
                        severity: .warning,
                        detail: "GT 含未识别的字段键 `\(key)`"
                    )
                )
            }

            for key in ContactFieldKey.allCases {
                switch key {
                case .email:
                    fields.append(
                        emailField(
                            card: card,
                            issues: &issues,
                            email2CardCount: &email2CardCount
                        )
                    )
                case .notes:
                    let field = notesField(card: card)
                    if field.presence == .unknown, !(field.rawValue ?? "").isEmpty {
                        notesContaminatedCardCount += 1
                        reviewFlags.append("attributeContaminationSuspected")
                        issues.append(
                            DatasetIssue(
                                sampleID: card.id,
                                kind: .notesAttributeContamination,
                                severity: .warning,
                                detail: "notes 值疑似采集属性而非卡面文字，已置 unknown 待人工核实：\(field.rawValue ?? "")"
                            )
                        )
                    } else if field.presence == .unknown {
                        missingKeyCounts[.notes, default: 0] += 1
                    }
                    fields.append(field)
                default:
                    let field = singleField(key: key, card: card)
                    if field.presence == .unknown {
                        missingKeyCounts[key, default: 0] += 1
                    }
                    fields.append(field)
                }
            }

            let orientation = orientationRecord(card: card, record: record)
            if !orientation.consistentWithLayout {
                layoutMismatchCount += 1
                issues.append(
                    DatasetIssue(
                        sampleID: card.id,
                        kind: .layoutDimensionMismatch,
                        severity: .warning,
                        detail: "版式 \(card.layout) 与像素 \(record.width ?? -1)×\(record.height ?? -1) 不一致"
                    )
                )
            }
            if orientation.declaredRotation != nil {
                directionClaimCount += 1
                reviewFlags.append("directionClaimUnverified")
                issues.append(
                    DatasetIssue(
                        sampleID: card.id,
                        kind: .directionClaimUnverified,
                        severity: .warning,
                        detail: "备注声明旋转，但历史 GT 无 orientation 字段，方向待人工核实：\(orientation.declaredRotation ?? "")"
                    )
                )
            }

            issues.append(
                DatasetIssue(
                    sampleID: card.id,
                    kind: .provisionalSampleID,
                    severity: .info,
                    detail: "候选 ID \(sampleID) 为映射占位；未按 dataset-plan §2 重命名为 R-<语言><版式>"
                )
            )

            samples.append(
                ManifestSample(
                    sampleID: sampleID,
                    legacyID: card.id,
                    category: card.category,
                    layout: card.layout,
                    file: record
                )
            )
            candidateSamples.append(
                CandidateSample(
                    sampleID: sampleID,
                    legacyID: card.id,
                    fileName: record.fileName,
                    group: .regression,
                    cardType: cardType,
                    category: card.category,
                    layout: card.layout,
                    file: record,
                    orientation: orientation,
                    fields: fields,
                    reviewFlags: reviewFlags,
                    sourceNotes: card.notes
                )
            )
        }

        // 5. 缺键聚合（缺键 ≠ 空）
        for key in missingKeyCounts.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
            let count = missingKeyCounts[key] ?? 0
            issues.append(
                DatasetIssue(
                    sampleID: nil,
                    kind: .missingGroundTruthKey,
                    severity: .info,
                    detail: "字段 `\(key.rawValue)` 在 \(count) 张中缺键，按 unknown 处理，不计入任何分母"
                )
            )
        }

        // 6. 隐私扫描
        let privacy = privacyScan(candidateSamples: candidateSamples)
        if !privacy.flaggedEmails.isEmpty {
            for value in privacy.flaggedEmails {
                issues.append(
                    DatasetIssue(
                        sampleID: nil,
                        kind: .unfictionalEmailDomain,
                        severity: .blocking,
                        detail: "邮箱域名非 example.com：\(value)"
                    )
                )
            }
        }
        if !privacy.flaggedWebsites.isEmpty {
            for value in privacy.flaggedWebsites {
                issues.append(
                    DatasetIssue(
                        sampleID: nil,
                        kind: .unfictionalWebsiteDomain,
                        severity: .blocking,
                        detail: "网址域名非 example.com：\(value)"
                    )
                )
            }
        }
        if !privacy.flaggedPhones.isEmpty {
            for value in privacy.flaggedPhones {
                issues.append(
                    DatasetIssue(
                        sampleID: nil,
                        kind: .phoneNumberNeedsReview,
                        severity: .warning,
                        detail: "电话号码不在可识别的保留/示例位（555、重复位）内，列为待人工核实：\(value)"
                    )
                )
            }
        }

        // 7. 变体比对
        var variantManifests: [ManifestVariant] = []
        var variantComparisons: [VariantComparison] = []
        for variant in variants {
            let comparison = compareVariant(
                variant,
                primaryDocument: document,
                primaryRecords: records,
                primaryIdentifier: primary.identifier
            )
            variantComparisons.append(comparison.comparison)
            variantManifests.append(contentsOf: comparison.manifests)
            issues.append(contentsOf: comparison.issues)
        }

        // 8. 汇总
        let counts = DatasetCounts(
            totalCards: document.cards.count,
            imageFileCount: primary.images.count,
            landscapeCount: records.values.filter { ($0.width ?? 0) > ($0.height ?? 0) }.count,
            portraitCount: records.values.filter { ($0.height ?? 0) > ($0.width ?? 0) }.count,
            squareOrUnknownCount: records.values.filter { ($0.width ?? 0) == ($0.height ?? 0) }.count,
            duplicateIDCount: duplicateIDCount,
            duplicateHashCount: duplicateHashCount,
            hashMismatchCount: hashMismatchCount,
            hashMissingCount: hashEntryMissingCount,
            structureInvalidCount: structureInvalidCount,
            unknownCategoryCount: unknownCategoryCount,
            email2CardCount: email2CardCount,
            notesContaminatedCardCount: notesContaminatedCardCount,
            declaredCount: document.count,
            declaredCountMatches: document.count == document.cards.count
        )

        let blocking = issues.filter { $0.severity == .blocking }.count
        let denominators = DenominatorRecord(
            gtEntryCount: document.cards.count,
            imageFileCount: primary.images.count,
            landscapeCount: counts.landscapeCount,
            portraitCount: counts.portraitCount,
            historicalNotes: [
                "40：旧报告口径，本批未在输入中找到 40 条清单，来源待人工核实",
                "44：submission 数据集说明声称的张数，但其 GT 实际含 \(document.cards.count) 条",
                "46：workspace 图像文件数与 GT 条目数（本批采用，作为分母上限）"
            ]
        )

        var reviewNotes: [String] = [
            "候选快照 reviewed=false：未人工核实方向、ID 命名与数据集身份，不得宣称教师集或已冻结。",
            "workspace 为主候选（regression）；submission 的 C45 为同源变体，单报且不重复计分。",
            "layoutMismatch=\(layoutMismatchCount)，directionClaim=\(directionClaimCount)；方向结论待人工核实。",
            "历史分母 40/44/46 的来源分歧已记录，本批只绑定清单实际口径。"
        ]
        if counts.notesContaminatedCardCount > 0 {
            reviewNotes.append("notes 疑似属性污染 \(counts.notesContaminatedCardCount) 张，已置 unknown 待审，原值保留。")
        }

        let validation = DatasetValidationReport(
            datasetID: datasetID,
            gtVersion: gtVersion,
            candidateVersion: candidateVersion,
            primaryIdentifier: primary.identifier,
            gtSHA256: SHA256.hexDigest(of: primary.groundTruthData),
            counts: counts,
            denominators: denominators,
            privacy: privacy,
            variants: variantComparisons,
            issues: issues,
            blockingIssueCount: blocking,
            candidateUsable: blocking == 0,
            reviewNotes: reviewNotes
        )

        let aggregateImagesSHA256 = SHA256.hexDigest(
            of: Data(
                candidateSamples
                    .map { "\($0.fileName):\($0.file.sha256)" }
                    .sorted()
                    .joined(separator: "\n")
                    .utf8
            )
        )

        let manifest = DatasetManifest(
            datasetID: datasetID,
            gtVersion: gtVersion,
            candidateVersion: candidateVersion,
            legacyDatasetVersion: document.datasetVersion,
            legacyGenerated: document.generated,
            sourceDescription: document.description,
            sourceIdentifier: primary.identifier,
            gtSHA256: SHA256.hexDigest(of: primary.groundTruthData),
            reviewed: false,
            frozen: false,
            group: .regression,
            inputImagesSHA256: aggregateImagesSHA256,
            samples: samples,
            variants: variantManifests,
            counts: counts
        )

        let candidate = CandidateDataset(
            datasetID: datasetID,
            gtVersion: gtVersion,
            candidateVersion: candidateVersion,
            sourceIdentifier: primary.identifier,
            sourceGTSHA256: SHA256.hexDigest(of: primary.groundTruthData),
            sourceDescription: document.description,
            reviewed: false,
            frozen: false,
            group: .regression,
            samples: candidateSamples,
            notes: reviewNotes
        )

        return DatasetIntakeResult(manifest: manifest, validation: validation, candidate: candidate)
    }

    // MARK: 字段映射

    private static func singleField(key: ContactFieldKey, card: LegacyCard) -> CandidateField {
        guard let raw = card.groundTruth[key.rawValue] else {
            return CandidateField(key: key, values: [], presence: .unknown, rawValue: nil, reviewStatus: "缺键 → unknown")
        }
        guard let text = raw.text else {
            return CandidateField(key: key, values: [], presence: .unknown, rawValue: nil, reviewStatus: "值为 null → unknown")
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return CandidateField(key: key, values: [], presence: .absent, rawValue: text, reviewStatus: nil)
        }
        return CandidateField(key: key, values: [text], presence: .present, rawValue: text, reviewStatus: nil)
    }

    private static func emailField(
        card: LegacyCard,
        issues: inout [DatasetIssue],
        email2CardCount: inout Int
    ) -> CandidateField {
        let primaryRaw = card.groundTruth["email"]
        let secondaryRaw = card.groundTruth["email2"]
        guard primaryRaw != nil || secondaryRaw != nil else {
            return CandidateField(key: .email, values: [], presence: .unknown, rawValue: nil, reviewStatus: "缺键 → unknown")
        }
        var values: [String] = []
        var rawParts: [String] = []
        for raw in [primaryRaw, secondaryRaw] {
            guard let text = raw?.text else {
                continue
            }
            rawParts.append(text)
            if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                values.append(text)
            }
        }
        if secondaryRaw != nil,
           let secondary = secondaryRaw?.text,
           !secondary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            email2CardCount += 1
            issues.append(
                DatasetIssue(
                    sampleID: card.id,
                    kind: .email2Merged,
                    severity: .info,
                    detail: "email2 合并进 Email 多值，不另立字段：\(secondary)"
                )
            )
        }
        let presence: FieldPresence = values.isEmpty ? .absent : .present
        return CandidateField(
            key: .email,
            values: values,
            presence: presence,
            rawValue: rawParts.joined(separator: " | "),
            reviewStatus: nil
        )
    }

    private static func notesField(card: LegacyCard) -> CandidateField {
        guard let raw = card.groundTruth["notes"] else {
            return CandidateField(key: .notes, values: [], presence: .unknown, rawValue: nil, reviewStatus: "缺键 → unknown")
        }
        guard let text = raw.text else {
            return CandidateField(key: .notes, values: [], presence: .unknown, rawValue: nil, reviewStatus: "值为 null → unknown")
        }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return CandidateField(key: .notes, values: [], presence: .absent, rawValue: text, reviewStatus: nil)
        }
        return CandidateField(
            key: .notes,
            values: [],
            presence: .unknown,
            rawValue: text,
            reviewStatus: "疑似采集属性写入内容字段 → unknown 待人工核实"
        )
    }

    private static func orientationRecord(card: LegacyCard, record: DatasetFileRecord) -> OrientationRecord {
        let observed: String
        if let width = record.width, let height = record.height {
            if width > height {
                observed = "landscape"
            } else if height > width {
                observed = "portrait"
            } else {
                observed = "square"
            }
        } else {
            observed = "unknown"
        }
        let expectation: String
        switch card.layout {
        case "horizontal":
            expectation = "landscape"
        case "vertical":
            expectation = "portrait"
        default:
            expectation = "unknown"
        }
        let declared: String?
        if let notes = card.notes, notes.contains("旋转") || notes.lowercased().contains("rotat") {
            declared = notes
        } else {
            declared = nil
        }
        return OrientationRecord(
            declaredRotation: declared,
            observed: observed,
            layoutExpectation: expectation,
            consistentWithLayout: expectation == "unknown" || observed == expectation,
            reviewStatus: "待人工核实（历史 GT 无 orientation 字段，仅按版式与像素推断）"
        )
    }

    // MARK: 变体

    private struct VariantOutcome {
        let comparison: VariantComparison
        let manifests: [ManifestVariant]
        let issues: [DatasetIssue]
    }

    private static func compareVariant(
        _ variant: DatasetIntakeInput,
        primaryDocument: LegacyDocument,
        primaryRecords: [String: DatasetFileRecord],
        primaryIdentifier: String
    ) -> VariantOutcome {
        var issues: [DatasetIssue] = []
        var manifests: [ManifestVariant] = []
        let document: LegacyDocument?
        do {
            document = try JSONDecoder().decode(LegacyDocument.self, from: variant.groundTruthData)
        } catch {
            document = nil
            issues.append(
                DatasetIssue(
                    sampleID: nil,
                    kind: .unparseableGroundTruth,
                    severity: .blocking,
                    detail: "变体 \(variant.identifier) 的 GT 无法解析"
                )
            )
        }

        for fileName in variant.images.keys.sorted() {
            let data = variant.images[fileName]!
            let digest = SHA256.hexDigest(of: data)
            let info: PNGStructureInfo?
            if case let .success(value) = PNGStructure.inspect(data) {
                info = value
            } else {
                info = nil
            }
            let expected = variant.hashManifest["\(variant.identifier)/\(fileName)"]
            if let expected, expected != digest {
                issues.append(
                    DatasetIssue(
                        sampleID: legacyID(fromFileName: fileName),
                        kind: .hashMismatch,
                        severity: .blocking,
                        detail: "变体 \(variant.identifier)/\(fileName) 哈希不符：清单 \(expected)，实际 \(digest)"
                    )
                )
            }
            manifests.append(
                ManifestVariant(
                    identifier: variant.identifier,
                    legacyID: legacyID(fromFileName: fileName),
                    fileName: fileName,
                    sha256: digest,
                    byteCount: data.count,
                    width: info?.width,
                    height: info?.height,
                    structureOK: info != nil,
                    expectedSHA256: expected,
                    hashMatched: expected == digest,
                    scored: false,
                    note: "同源变体：单报，不重复计分"
                )
            )
        }

        guard let document else {
            let failure = VariantComparison(
                identifier: variant.identifier,
                gtSHA256: SHA256.hexDigest(of: variant.groundTruthData),
                cardCount: 0,
                imageFileCount: variant.images.count,
                identicalGroundTruthCards: 0,
                differingGroundTruthCards: [],
                notesDifferences: [],
                descriptionClaimedCount: nil,
                descriptionCountMatches: false,
                scoredInThisRun: false,
                note: "GT 不可解析，仅记录哈希"
            )
            return VariantOutcome(comparison: failure, manifests: manifests, issues: issues)
        }

        let primaryCards = Dictionary(primaryDocument.cards.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var identical = 0
        var differing: [String] = []
        var notesDifferences: [String] = []
        for card in document.cards {
            guard let primaryCard = primaryCards[card.id] else {
                differing.append(card.id)
                continue
            }
            if textValues(primaryCard.groundTruth) == textValues(card.groundTruth) {
                identical += 1
            } else {
                differing.append(card.id)
            }
            if primaryCard.notes != card.notes {
                notesDifferences.append("\(card.id) 备注不同：主候选=\(primaryCard.notes ?? "nil")；变体=\(card.notes ?? "nil")")
            }
        }

        let descriptionCount = claimedCardCount(in: document.description)
        let descriptionMatches = descriptionCount == document.cards.count
        var notes = [
            "两版字段真值相同（\(identical) 张一致，\(differing.count) 张不同）",
            "变体不计分，分母唯一来源是 \(primaryIdentifier)"
        ]
        if !descriptionMatches {
            notes.append("变体说明声称 \(descriptionCount.map(String.init) ?? "未声明") 张，实际 \(document.cards.count) 条，内部不一致")
        }

        let comparison = VariantComparison(
            identifier: variant.identifier,
            gtSHA256: SHA256.hexDigest(of: variant.groundTruthData),
            cardCount: document.cards.count,
            imageFileCount: variant.images.count,
            identicalGroundTruthCards: identical,
            differingGroundTruthCards: differing.sorted(),
            notesDifferences: notesDifferences,
            descriptionClaimedCount: descriptionCount,
            descriptionCountMatches: descriptionMatches,
            scoredInThisRun: false,
            note: notes.joined(separator: "；")
        )
        return VariantOutcome(comparison: comparison, manifests: manifests, issues: issues)
    }

    private static func textValues(_ values: [String: LegacyValue]) -> [String: String] {
        var result: [String: String] = [:]
        for (key, value) in values {
            switch value {
            case let .text(text):
                result[key] = text
            case .null:
                result[key] = "<null>"
            }
        }
        return result
    }

    // MARK: 工具

    private static func legacyID(fromFileName fileName: String) -> String {
        String(fileName.split(separator: ".").first ?? Substring(fileName))
    }

    static func cardType(for category: String) -> EvaluationCardType? {
        switch category {
        case "chinese":
            return .chinese
        case "english":
            return .english
        case "bilingual":
            return .bilingual
        case "vertical":
            return .vertical
        case "multi-phone":
            return .multiValue
        case "missing-field":
            return .missingField
        case "low-quality":
            return .poorQuality
        case "complex-background":
            return .complexBackground
        case "detection":
            return .detection
        default:
            return nil
        }
    }

    static func claimedCardCount(in description: String?) -> Int? {
        guard let description else {
            return nil
        }
        let digits = description.prefix { $0 >= "0" && $0 <= "9" }
        return Int(digits)
    }

    private static func privacyScan(candidateSamples: [CandidateSample]) -> PrivacyScan {
        var domains = Set<String>()
        var flaggedEmails: [String] = []
        var flaggedWebsites: [String] = []
        var flaggedPhones: [String] = []

        for sample in candidateSamples {
            for field in sample.fields {
                switch field.key {
                case .email:
                    for value in field.values {
                        guard let domain = value.split(separator: "@").last.map(String.init)?.lowercased() else {
                            flaggedEmails.append(value)
                            continue
                        }
                        domains.insert(domain)
                        if domain != "example.com", !domain.hasSuffix(".example.com") {
                            flaggedEmails.append(value)
                        }
                    }
                case .website:
                    for value in field.values {
                        let host = websiteHost(value)
                        if host != "example.com", !host.hasSuffix(".example.com") {
                            flaggedWebsites.append(value)
                        }
                    }
                case .mobile, .phone, .fax:
                    for value in field.values {
                        let digits = value.filter { $0.isASCII && $0.isNumber }
                        if !digits.contains("555"), !containsRepeatedRun(digits) {
                            flaggedPhones.append(value)
                        }
                    }
                default:
                    continue
                }
            }
        }

        return PrivacyScan(
            fictionalOnly: flaggedEmails.isEmpty && flaggedWebsites.isEmpty,
            emailDomains: domains.sorted(),
            flaggedEmails: flaggedEmails.sorted(),
            flaggedWebsites: flaggedWebsites.sorted(),
            flaggedPhones: flaggedPhones.sorted()
        )
    }

    /// 连续 4 位以上相同数字视为示例位（0000、1111、6666 等）。
    private static func containsRepeatedRun(_ digits: String) -> Bool {
        let characters = Array(digits)
        guard characters.count >= 4 else {
            return false
        }
        for start in 0...(characters.count - 4) {
            let window = characters[start..<(start + 4)]
            if window.allSatisfy({ $0 == window.first }) {
                return true
            }
        }
        return false
    }

    private static func websiteHost(_ value: String) -> String {
        var text = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let range = text.range(of: "://") {
            text = String(text[range.upperBound...])
        }
        let host = text.split(whereSeparator: { $0 == "/" || $0 == "?" || $0 == "#" }).first.map(String.init) ?? text
        if host.hasPrefix("www.") {
            return String(host.dropFirst(4))
        }
        return host
    }
}
