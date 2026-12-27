import Foundation

/// 抽取器协议：纯函数，输入只有原始 OCR 证据，不接触文件名、路径、样本编号或 GT。
public protocol CardExtracting {

    func extract(_ evidence: OCRRawEvidence) throws -> ContactExtraction
}

/// 空间贡献开关：两种模式除该开关外完全相同。
public enum LayoutContributionMode: String, Codable, Equatable, CaseIterable {

    /// 完整实现：文本规则 + 版面关系 + 空间贡献。
    case full
    /// 只保留新文本规则；相邻判断与空间贡献退回 B18。
    case textOnly
}

/// 非持久化诊断：只记录实际决策，不改变抽取结果与存储结构。
public struct ExtractionDiagnostics: Codable, Equatable {

    public struct LayoutSummary: Codable, Equatable {

        public let isGeometryAvailable: Bool
        public let usableLineCount: Int
        public let totalLineCount: Int
        public let rowBandCount: Int
        public let blockCount: Int
        public let degradedLineIndices: [Int]
    }

    public struct CandidateTrace: Codable, Equatable {

        public let field: String
        public let text: String
        public let lineIndex: Int
        public let score: Int
        public let accepted: Bool
        public let reasons: [String]
        public let rejectReason: String?
    }

    public let layout: LayoutSummary
    public let candidates: [CandidateTrace]
    public let fallbacks: [String]
}

public struct ExtractionDiagnosticResult: Equatable {

    public let extraction: ContactExtraction
    public let diagnostics: ExtractionDiagnostics
}

/// 12 字段抽取规则。所有判断只依赖行文本、行序、可选行框与格式；同一输入必须得到同一结果。
public struct FieldExtractor: CardExtracting {

    public static let ruleVersion = ContactExtraction.currentRuleVersion

    private let now: () -> Date
    private let layoutMode: LayoutContributionMode

    public init(
        now: @escaping () -> Date = { Date() },
        layoutMode: LayoutContributionMode = .full
    ) {
        self.now = now
        self.layoutMode = layoutMode
    }

    public func extract(_ evidence: OCRRawEvidence) throws -> ContactExtraction {
        try extractWithDiagnostics(evidence).extraction
    }

    public func extractWithDiagnostics(_ evidence: OCRRawEvidence) throws -> ExtractionDiagnosticResult {
        let builder = ExtractionBuilder(evidence: evidence, layoutMode: layoutMode)
        return builder.build(extractedAt: now())
    }
}

// MARK: - 标签与关键词

private struct LabelEntry {

    let label: String
    let key: ContactFieldKey
    let isLatin: Bool
}

private enum ExtractionRules {

    static let labels: [LabelEntry] = {
        let raw: [(String, ContactFieldKey)] = [
            ("姓名", .name), ("名字", .name), ("联系人", .name), ("name", .name),
            ("公司名称", .company), ("公司", .company), ("单位", .company), ("机构", .company),
            ("企业", .company), ("company", .company), ("organization", .company), ("organisation", .company),
            ("职位", .jobTitle), ("职务", .jobTitle), ("岗位", .jobTitle),
            ("job title", .jobTitle), ("title", .jobTitle), ("position", .jobTitle),
            ("部门", .department), ("department", .department), ("dept", .department),
            ("手机号码", .mobile), ("手机号", .mobile), ("手机", .mobile), ("移动电话", .mobile),
            ("mobile", .mobile), ("cellphone", .mobile), ("cell", .mobile),
            ("办公电话", .phone), ("联系电话", .phone), ("座机", .phone), ("电话", .phone),
            ("telephone", .phone), ("phone", .phone), ("tel", .phone), ("office", .phone),
            ("传真", .fax), ("fax", .fax),
            ("电子邮箱", .email), ("邮箱", .email), ("邮件", .email),
            ("e-mail", .email), ("email", .email), ("mail", .email),
            ("网址", .website), ("网站", .website), ("官网", .website),
            ("website", .website), ("web", .website), ("url", .website),
            ("地址", .address), ("address", .address), ("addr", .address),
            ("邮政编码", .postalCode), ("邮编", .postalCode),
            ("postal code", .postalCode), ("zipcode", .postalCode), ("zip", .postalCode),
            ("备注", .notes), ("说明", .notes), ("notes", .notes), ("note", .notes)
        ]
        return raw
            .map { label, key in
                LabelEntry(
                    label: label,
                    key: key,
                    isLatin: label.unicodeScalars.allSatisfy { $0.isASCII && CharacterSet.letters.contains($0) }
                )
            }
            .sorted { lhs, rhs in
                lhs.label.count == rhs.label.count ? lhs.label < rhs.label : lhs.label.count > rhs.label.count
            }
    }()

    static let jobKeywords: [String] = [
        "ceo", "cto", "cfo", "coo", "cio", "president", "director", "manager", "engineer",
        "advisor", "analyst", "consultant", "specialist", "coordinator", "designer", "architect",
        "developer", "sales", "marketing", "accountant", "lawyer", "professor", "doctor",
        "supervisor", "assistant", "officer", "head", "lead", "chief", "founder", "scientist",
        "researcher", "editor", "producer", "planner", "executive", "representative",
        "chairman", "chairwoman", "partner", "owner",
        "vp", "svp", "evp", "avp",
        "经理", "总监", "主管", "工程师", "顾问", "主任", "董事", "总裁", "总经理", "专员",
        "助理", "设计师", "分析师", "会计", "律师", "教授", "医生", "组长", "队长", "负责人",
        "代表", "销售", "市场", "运营", "研发", "创始人", "合伙人", "秘书", "翻译", "摄影师",
        "编辑", "记者", "研究员", "架构师", "产品经理", "项目经理",
        "董事长", "副总裁", "财务官", "执行官", "运营官", "技术官", "信息官", "营销官", "人事官",
        "cofounder", "co-founder"
    ]

    static let companyKeywords: [String] = [
        "inc", "ltd", "llc", "corp", "corporation", "co", "company", "group", "limited",
        "technologies", "technology", "solutions", "systems", "financial", "bank", "insurance",
        "holdings", "enterprises", "studio", "studios", "labs", "laboratory", "consulting",
        "industries", "international", "trading", "media", "networks", "software", "digital",
        "capital", "ventures", "partners",
        "有限公司", "有限责任公司", "股份有限公司", "公司", "集团", "银行", "科技", "技术",
        "实业", "事务所", "研究院", "研究所", "中心", "工厂", "企业", "机构", "商店", "酒店",
        "宾馆", "学校", "大学", "医院", "出版社", "传媒", "工作室"
    ]

    static let addressKeywords: [String] = [
        "省", "市", "区", "县", "镇", "路", "街", "道", "巷", "号", "楼", "室", "层", "栋",
        "单元", "院", "大厦", "广场",
        "road", "street", "avenue", "ave", "boulevard", "blvd", "lane", "drive", "suite",
        "floor", "room", "city", "district", "province", "zip", "p.o. box"
    ]

    /// 行政后缀：两个及以上可作为无门牌号地址的强起始。
    static let addressAdminSuffixes: [String] = ["省", "市", "区", "县", "镇"]

    /// 街道与门牌后缀：单独出现只作为续行线索，不能单独判地址。
    static let addressStreetSuffixes: [String] = [
        "路", "街", "道", "巷", "号", "楼", "室", "层", "栋", "单元", "院", "大厦", "广场", "座"
    ]

    /// 拉丁街道词：用于无标签地址的起始与续行。
    static let latinStreetWords: [String] = [
        "road", "street", "avenue", "ave", "boulevard", "blvd", "lane", "drive",
        "highway", "suite", "floor", "room", "building", "plaza"
    ]

    static let trimCharacters = CharacterSet.whitespacesAndNewlines.union(
        CharacterSet(charactersIn: ":：|/·,，;；。")
    )

    /// B23：行首图标伪影的方框/符号字符。只用于「整行已不是强地址时」的局部去噪。
    static let addressDecorationGlyphs: Set<Character> = [
        "口", "囗", "日", "目", "回", "○", "●", "■", "□", "|", "#", "*", "·", "•", "~", "_"
    ]

    /// B23：可出现在伪影里的低信息字符；单独出现不算伪影，必须与方框/符号同时出现。
    static let addressDecorationFillers: Set<Character> = ["0", "1", "8", "o", "O", "a", "A", "x", "X"]
}

// MARK: - B18 身份字段规则

/// 姓名/公司/职位的可解释评分规则。只依赖文本结构，不读取 OCR 置信度、文件名或 GT。
private enum IdentityRules {

    static let legalForms: [String] = [
        "inc", "ltd", "llc", "corp", "corporation", "co", "company", "limited", "group",
        "gmbh", "plc", "ag", "sa", "srl", "pty", "kk", "bv",
        "有限公司", "有限责任公司", "股份有限公司", "集团", "公司", "事务所"
    ]

    static let industryWords: [String] = [
        "technologies", "technology", "solutions", "systems", "financial", "bank", "insurance",
        "holdings", "enterprises", "studio", "studios", "labs", "laboratory", "consulting",
        "industries", "international", "trading", "media", "networks", "software", "digital",
        "capital", "ventures", "partners", "university", "college", "institute", "academy",
        "hospital", "foundation", "association", "agency", "council", "bureau", "ministry",
        "chamber", "authority", "school",
        "logistics", "shipping", "manufacturing", "biotech", "pharma", "semiconductor",
        "electronics", "energy", "motors", "airlines", "publishing", "press", "federation",
        "society", "gallery", "museum", "restaurant", "properties", "construction",
        "advisory", "audit", "accounting", "wealth", "securities", "asset", "investment",
        "clinic", "retail",
        "科技", "技术", "实业", "事务所", "研究院", "研究所", "科学院", "学院", "大学", "学校",
        "医院", "出版社", "报社", "电视台", "广播电台", "传媒", "工作室", "银行", "投资", "资本",
        "证券", "基金", "协会", "学会", "委员会", "基金会", "酒店", "宾馆", "工厂", "商店",
        "企业", "机构", "中心",
        "控股", "贸易", "电子", "软件", "信息", "网络", "生物", "医药", "制药", "医疗",
        "教育", "文化", "广告", "咨询", "物流", "供应链", "地产", "置业", "建设", "制造",
        "能源", "汽车", "航空", "旅游", "食品", "农业", "环保", "半导体"
    ]

    static let departmentWords: [String] = [
        "产品", "市场", "销售", "研发", "运营", "技术", "财务", "人事", "行政",
        "设计", "采购", "客服", "工程", "质量", "生产"
    ]

    static let latinDepartmentWords: [String] = ["department", "dept", "division", "team"]

    static let titleModifiersLatin: [String] = [
        "chief", "senior", "junior", "deputy", "vice", "assistant", "executive",
        "principal", "lead", "head", "regional", "global", "interim", "acting"
    ]

    static let titleModifiersCJK: [String] = [
        "高级", "资深", "首席", "副", "执行", "常务", "名誉", "代理"
    ]

    static let nameParticles: Set<String> = [
        "van", "von", "de", "der", "da", "del", "della", "di", "la", "le",
        "bin", "ibn", "al", "dos", "das", "ten", "ter", "den"
    ]

    static let compoundSurnames: [String] = [
        "欧阳", "司马", "上官", "诸葛", "东方", "皇甫", "尉迟", "公孙",
        "慕容", "令狐", "宇文", "长孙", "司徒", "司空"
    ]

    static let publicEmailDomains: Set<String> = [
        "gmail", "googlemail", "qq", "163", "126", "139", "hotmail", "outlook", "yahoo",
        "icloud", "sina", "sohu", "foxmail", "live", "msn", "aliyun", "tom", "yeah",
        "21cn", "vip", "protonmail", "proton", "gmx", "yandex", "zoho"
    ]

    static let genericDomainLabels: Set<String> = [
        "com", "net", "org", "edu", "gov", "co", "cn", "mail", "email", "info", "smtp", "www"
    ]

    static let nameThreshold = 50
    static let companyThreshold = 40
    static let titleThreshold = 50
}

// MARK: - 构建器

private final class ExtractionBuilder {

    private struct SourceLine {

        let line: OCRTextLine
        let working: String
    }

    private struct TokenRange {

        let start: Int
        let end: Int
    }

    /// 一个待写入字段的文本片段：原始形态 + 半角形态 + 在原始行内的起始偏移。
    private struct ValueSpan {

        let line: OCRTextLine
        let text: String
        let workingText: String
        let lineStart: Int

        func tokenText(_ token: TokenRange) -> String {
            let characters = Array(text)
            let start = min(token.start, characters.count)
            let end = min(token.end, characters.count)
            guard start < end else {
                return ""
            }
            return String(characters[start..<end])
        }

        func evidence(_ token: TokenRange? = nil) -> ExtractionEvidence {
            if let token {
                let text = tokenText(token)
                return ExtractionEvidence(
                    lineIndex: line.index,
                    lineText: line.text,
                    lineConfidence: line.confidence,
                    matchedText: text,
                    characterRange: ExtractionTextRange(location: lineStart + token.start, length: text.count)
                )
            }
            return ExtractionEvidence(
                lineIndex: line.index,
                lineText: line.text,
                lineConfidence: line.confidence,
                matchedText: text,
                characterRange: ExtractionTextRange(location: lineStart, length: text.count)
            )
        }
    }

    private let evidence: OCRRawEvidence
    private let sourceLines: [SourceLine]

    private var values: [ContactFieldKey: [ExtractedValue]] = [:]
    private var candidates: [ContactFieldKey: [ExtractionCandidate]] = [:]
    private var ambiguities: [ContactFieldKey: Set<ExtractionAmbiguityReason>] = [:]
    private var labeledLineIndices: Set<Int> = []
    /// 只有标签、没有值的身份行：下一有效行整行作为该字段的值（最多跨一行）。
    private var pendingIdentityLabels: [Int: ContactFieldKey] = [:]
    /// B18：姓名/公司/职位的候选片段，收集完再联合判断。
    private var identitySegments: [IdentitySegment] = []
    private var emailDomainLabels: Set<String> = []
    private var emailLocalParts: [String] = []
    private let layoutMode: LayoutContributionMode
    private let layout: CardTextLayout
    private var fallbacks: [String] = []

    init(evidence: OCRRawEvidence, layoutMode: LayoutContributionMode) {
        self.evidence = evidence
        self.layoutMode = layoutMode
        self.layout = CardTextLayout(lines: evidence.lines)
        self.sourceLines = evidence.lines
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .map { SourceLine(line: $0, working: TextNormalization.halfWidth($0.text)) }
        if layoutMode == .full {
            if !layout.isGeometryAvailable {
                fallbacks.append("layout.unavailable")
            }
            if !layout.verticalLineIndices.isEmpty {
                fallbacks.append("layout.verticalText")
            }
        } else {
            fallbacks.append("layout.textOnly")
        }
        collectEmailHints()
    }

    func build(extractedAt: Date) -> ExtractionDiagnosticResult {
        runLabelPass()
        runUnlabeledPass()
        finalizeIdentity()

        let fields = ContactFieldKey.allCases.map { key in
            ExtractedField(
                key: key,
                values: values[key] ?? [],
                candidates: candidates[key] ?? [],
                ambiguities: Array(ambiguities[key] ?? []).sorted { $0.rawValue < $1.rawValue }
            )
        }
        let normalizedLines = evidence.lines.map {
            NormalizedTextLine(index: $0.index, text: TextNormalization.general($0.text))
        }
        let extraction = ContactExtraction(
            sessionID: evidence.sessionID,
            extractedAt: extractedAt,
            rawText: evidence.rawText,
            rawLines: evidence.lines,
            normalizedLines: normalizedLines,
            fields: fields
        )
        let diagnostics = ExtractionDiagnostics(
            layout: ExtractionDiagnostics.LayoutSummary(
                isGeometryAvailable: layout.isGeometryAvailable,
                usableLineCount: layout.usableLineCount,
                totalLineCount: sourceLines.count,
                rowBandCount: layout.rowBandCount,
                blockCount: layout.blockCount,
                degradedLineIndices: layout.degradedLineIndices
            ),
            candidates: identityTraces(),
            fallbacks: fallbacks
        )
        return ExtractionDiagnosticResult(extraction: extraction, diagnostics: diagnostics)
    }

    // MARK: 标签优先

    private func runLabelPass() {
        for source in sourceLines {
            let hits = labelHits(in: source.working)
            guard !hits.isEmpty else {
                continue
            }
            labeledLineIndices.insert(source.line.index)

            for (position, hit) in hits.enumerated() {
                let valueEnd = position + 1 < hits.count ? hits[position + 1].start : source.working.count
                guard hit.end < valueEnd, let span = makeSpan(source, start: hit.end, end: valueEnd) else {
                    if hit.key == .name || hit.key == .company || hit.key == .jobTitle {
                        pendingIdentityLabels[source.line.index] = hit.key
                    }
                    continue
                }
                switch hit.key {
                case .mobile, .phone, .fax:
                    for token in phoneTokenRanges(in: span.workingText, labeled: true) {
                        appendNumber(hit.key, span: span, token: token)
                    }
                case .email:
                    for candidate in emailCandidates(in: span.workingText) {
                        let token = TokenRange(start: candidate.start, end: candidate.end)
                        appendMulti(.email, text: candidate.text, evidence: span.evidence(token))
                    }
                case .website:
                    guard let websiteSpan = makeSpan(
                        source,
                        start: hit.end,
                        end: valueEnd,
                        preservingTrailingSlash: true
                    ) else {
                        break
                    }
                    for token in tokenRanges(websiteRanges(in: websiteSpan.workingText), in: websiteSpan.workingText) {
                        appendSingle(.website, span: websiteSpan, token: token)
                    }
                case .address:
                    appendAddress(span: span)
                case .postalCode:
                    appendPostalCode(span: span)
                case .name, .company, .jobTitle, .department, .notes:
                    appendSingle(hit.key, text: span.text, evidence: span.evidence(), candidateReason: .extraValue)
                }
            }
        }
    }

    private struct LabelHit {

        let key: ContactFieldKey
        let start: Int
        let end: Int
    }

    private func labelHits(in working: String) -> [LabelHit] {
        var hits: [(key: ContactFieldKey, range: Range<String.Index>)] = []
        // 标签词可能出现在邮箱或网址内部（如 alice@name.com），不能让这些词抢走整行。
        let tokenRanges = emailRanges(in: working) + websiteRanges(in: working)
        for entry in ExtractionRules.labels {
            var searchStart = working.startIndex
            while searchStart < working.endIndex,
                  let range = working.range(
                      of: entry.label,
                      options: [.caseInsensitive],
                      range: searchStart..<working.endIndex
                  ) {
                let insideToken = tokenRanges.contains { $0.overlaps(range) }
                if !insideToken, !overlaps(range, in: hits), hasBoundary(range, in: working, isLatin: entry.isLatin) {
                    hits.append((entry.key, range))
                }
                searchStart = working.index(after: range.lowerBound)
            }
        }
        return hits
            .map { hit -> LabelHit in
                let offsets = Self.offsets(of: hit.range, in: working)
                return LabelHit(key: hit.key, start: offsets.start, end: offsets.end)
            }
            .sorted { lhs, rhs in
                lhs.start == rhs.start ? lhs.end > rhs.end : lhs.start < rhs.start
            }
            .reduce(into: [LabelHit]()) { accepted, hit in
                if let last = accepted.last, hit.start < last.end {
                    return
                }
                accepted.append(hit)
            }
    }

    private func overlaps(_ range: Range<String.Index>, in hits: [(key: ContactFieldKey, range: Range<String.Index>)]) -> Bool {
        hits.contains { $0.range.overlaps(range) }
    }

    private func hasBoundary(_ range: Range<String.Index>, in text: String, isLatin: Bool) -> Bool {
        if range.lowerBound > text.startIndex {
            let before = text[text.index(before: range.lowerBound)]
            if isLatin {
                if before.isASCII, before.isLetter || before.isNumber {
                    return false
                }
            } else if !isBoundarySeparator(before) {
                // 中文标签要求前面是行首、空白或分隔符，避免把值里的「公司」「电话」当成新标签。
                return false
            }
        }
        if isLatin, range.upperBound < text.endIndex {
            let after = text[range.upperBound]
            if after.isASCII, after.isLetter || after.isNumber {
                return false
            }
        }
        return true
    }

    private func isBoundarySeparator(_ character: Character) -> Bool {
        character.isWhitespace || ":：|/·,，;；()（）-".contains(character)
    }

    // MARK: 无标签兜底与身份字段

    private struct IdentitySegment {

        let line: OCRTextLine
        let span: ValueSpan
        let start: Int
        let end: Int
        var nameScore: Int = 0
        var companyScore: Int = 0
        var titleScore: Int = 0
        var excludedName = false
        var excludedCompany = false
        var excludedTitle = false
        var nameReasons: [String] = []
        var companyReasons: [String] = []
        var titleReasons: [String] = []
        var acceptedFields: Set<ContactFieldKey> = []
    }

    private func runUnlabeledPass() {
        var addressLineIndex: Int?
        var previousLineIndex: Int?

        for source in sourceLines {
            let previous = previousLineIndex
            previousLineIndex = source.line.index

            if labeledLineIndices.contains(source.line.index) {
                addressLineIndex = labelHits(in: source.working).contains { $0.key == .address }
                    ? source.line.index
                    : nil
                continue
            }

            // 网址断行：仅当上一行整行是不完整网址片段、下一行整行是续段且同栏直接相邻。
            if let previous,
               let previousSource = sourceLines.first(where: { $0.line.index == previous }),
               let joined = websiteJoinCandidate(previous: previousSource, current: source) {
                appendSingle(.website, text: joined.text, evidences: joined.evidence, candidateReason: .extraValue)
                ambiguities[.website, default: []].insert(.crossLineJoined)
                addressLineIndex = nil
                continue
            }

            let emailMatches = emailCandidates(in: source.working)
            if let lineSpan = makeSpan(source, start: 0, end: source.working.count) {
                for candidate in emailMatches {
                    let token = TokenRange(start: candidate.start, end: candidate.end)
                    appendMulti(.email, text: candidate.text, evidence: lineSpan.evidence(token))
                }
            }
            let emails = emailMatches.map { TokenRange(start: $0.start, end: $0.end) }

            let lineWebsiteRanges = websiteRanges(in: source.working)
            let damagedURL = hasDamagedURLFragment(in: source.working, validRanges: lineWebsiteRanges)
            let websites = tokenRanges(lineWebsiteRanges, in: source.working)
                .filter { token in
                    !emails.contains { $0.start < token.end && token.start < $0.end }
                }
                .filter { token in
                    guard damagedURL else {
                        return true
                    }
                    return isAnchoredWebsite(source.working, token: token)
                }
            for token in websites {
                guard let span = makeSpan(
                    source,
                    start: token.start,
                    end: token.end,
                    preservingTrailingSlash: true
                ) else {
                    continue
                }
                appendSingle(.website, span: span, token: TokenRange(start: 0, end: span.workingText.count))
            }

            var maskedRanges = emails.map { $0.start..<$0.end }
            maskedRanges.append(contentsOf: websites.map { $0.start..<$0.end })
            let masked = mask(source.working, ranges: maskedRanges)
            let numbers = phoneTokenRanges(in: masked, labeled: false)
            for token in numbers {
                let span = makeSpan(source, start: token.start, end: token.end)!
                let type = classifyUnlabeledNumber(span.text)
                appendNumber(type, span: span, token: TokenRange(start: 0, end: span.workingText.count))
                // A number without a label is not proof of its contact type.
                ambiguities[type, default: []].insert(.unlabeledGuess)
            }

            let hasToken = !emails.isEmpty || !websites.isEmpty || !numbers.isEmpty

            // 标签与值分行：上一行只有「姓名/公司/职位」标签时，本行整行作为该字段的值。
            if let previous, let key = pendingIdentityLabels[previous] {
                pendingIdentityLabels.removeValue(forKey: previous)
                if !hasToken, !isAddressLike(source.working),
                   let span = makeSpan(source, start: 0, end: source.working.count) {
                    appendSingle(key, text: span.text, evidence: span.evidence(), candidateReason: .extraValue)
                    addressLineIndex = nil
                    continue
                }
            }

            if let addressIndex = addressLineIndex,
               canContinueAddress(from: addressIndex, to: source.line, text: source.working, hasToken: hasToken) {
                appendAddress(span: makeSpan(source, start: 0, end: source.working.count)!)
                addressLineIndex = source.line.index
                continue
            }
            addressLineIndex = nil

            if !hasToken, !isNameLike(source.working), let span = unlabeledAddressSpan(source) {
                appendAddress(span: span)
                addressLineIndex = source.line.index
                continue
            }

            let tokenSpans = emails.map { $0.start..<$0.end }
                + websites.map { $0.start..<$0.end }
                + numbers.map { $0.start..<$0.end }
            collectIdentitySegments(from: source, tokenSpans: tokenSpans)
        }
    }

    // MARK: 身份字段联合判断

    private func collectIdentitySegments(from source: SourceLine, tokenSpans: [Range<Int>]) {
        let characters = Array(source.working)
        var separators = identitySeparatorRanges(in: characters)
        separators.append(contentsOf: tokenSpans.map { ($0.lowerBound, $0.upperBound) })
        separators.sort { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }

        var mergedSeparators: [(Int, Int)] = []
        for separator in separators where separator.0 < separator.1 {
            if let last = mergedSeparators.last, separator.0 <= last.1 {
                mergedSeparators[mergedSeparators.count - 1].1 = max(last.1, separator.1)
            } else {
                mergedSeparators.append(separator)
            }
        }

        var ranges: [(Int, Int)] = []
        var cursor = 0
        for separator in mergedSeparators {
            if cursor < separator.0 {
                ranges.append((cursor, separator.0))
            }
            cursor = max(cursor, separator.1)
        }
        if cursor < characters.count {
            ranges.append((cursor, characters.count))
        }

        var mergedRanges: [(Int, Int)] = []
        for range in ranges {
            let text = String(characters[range.0..<range.1])
                .trimmingCharacters(in: ExtractionRules.trimCharacters)
            if !mergedRanges.isEmpty, isLegalSuffixOnly(text) {
                mergedRanges[mergedRanges.count - 1].1 = range.1
            } else {
                mergedRanges.append(range)
            }
        }

        for range in mergedRanges {
            for part in splitMixedIdentity(range: range, in: characters) {
                guard let span = makeSpan(source, start: part.0, end: part.1) else {
                    continue
                }
                let working = span.workingText
                guard !working.isEmpty, !isDepartmentLike(working) else {
                    continue
                }
                var segment = IdentitySegment(
                    line: source.line,
                    span: span,
                    start: part.0,
                    end: part.1
                )
                score(&segment)
                identitySegments.append(segment)
            }
        }
    }

    private func identitySeparatorRanges(in characters: [Character]) -> [(Int, Int)] {
        var separators: [(Int, Int)] = []
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if "|｜;；,，\t".contains(character) || character == "—" || character == "–" {
                separators.append((index, index + 1))
                index += 1
            } else if character == " " {
                var end = index
                while end < characters.count, characters[end] == " " {
                    end += 1
                }
                if end - index >= 2 {
                    separators.append((index, end))
                }
                index = end
            } else {
                index += 1
            }
        }
        return separators
    }

    private func isLegalSuffixOnly(_ text: String) -> Bool {
        let cleaned = text.trimmingCharacters(in: ExtractionRules.trimCharacters)
        guard !cleaned.isEmpty else {
            return false
        }
        let lower = cleaned.lowercased()
        if IdentityRules.legalForms.contains(where: { form in
            form.unicodeScalars.allSatisfy { $0.isASCII } ? form == lower : form == cleaned
        }) {
            return true
        }
        let words = lower.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "," }).map(String.init)
        return !words.isEmpty && words.allSatisfy { word in
            IdentityRules.legalForms.contains { form in
                form.unicodeScalars.allSatisfy { $0.isASCII } && form == word
            }
        }
    }

    /// 法定后缀后仍有职位词、或姓名与职位同段时，按原文边界拆成两个片段。
    private func splitMixedIdentity(range: (Int, Int), in characters: [Character]) -> [(Int, Int)] {
        var lower = range.0
        var upper = range.1
        while lower < upper, isTrimCharacter(characters[lower]) {
            lower += 1
        }
        while upper > lower, isTrimCharacter(characters[upper - 1]) {
            upper -= 1
        }
        guard lower < upper else {
            return []
        }
        let text = String(characters[lower..<upper])

        if let legal = lastLegalFormRange(in: text), legal.end < text.count {
            let remainderStart = trimLeadingOffset(in: text, from: legal.end)
            let remainder = String(Array(text)[remainderStart...])
            if !remainder.isEmpty, endsWithJobKeyword(remainder) {
                return [(lower, lower + legal.end), (lower + remainderStart, upper)]
            }
        }

        if let job = lastJobKeywordRangeEndingText(in: text) {
            let separatedBySpace = job.start > 0 && Array(text)[job.start - 1].isWhitespace
            let prefix = String(Array(text)[0..<job.start])
                .trimmingCharacters(in: ExtractionRules.trimCharacters)
            if separatedBySpace, isNamePrefixForTitleSplit(prefix) {
                let titleStart = trimLeadingOffset(in: text, from: job.start)
                let nameEnd = trimTrailingOffset(in: text, before: job.start)
                guard nameEnd > 0 else {
                    return [(lower, upper)]
                }
                return [(lower, lower + nameEnd), (lower + titleStart, upper)]
            }
        }
        return [(lower, upper)]
    }

    private func trimLeadingOffset(in text: String, from offset: Int) -> Int {
        let characters = Array(text)
        var start = min(max(offset, 0), characters.count)
        while start < characters.count, isTrimCharacter(characters[start]) {
            start += 1
        }
        return start
    }

    private func trimTrailingOffset(in text: String, before offset: Int) -> Int {
        let characters = Array(text)
        var end = min(max(offset, 0), characters.count)
        while end > 0, isTrimCharacter(characters[end - 1]) {
            end -= 1
        }
        return end
    }

    private func isNamePrefixForTitleSplit(_ prefix: String) -> Bool {
        guard !prefix.isEmpty else {
            return false
        }
        if isLatinNameShape(prefix) {
            return true
        }
        if isCJKNameShape(prefix) {
            return !startsWithTitleModifier(prefix)
                && !containsDepartmentWord(prefix)
                && !containsAnyJobKeyword(prefix)
        }
        return false
    }

    // MARK: 评分

    private func score(_ segment: inout IdentitySegment) {
        let text = segment.span.workingText
        let hasLegal = containsLegalForm(text)
        let hasIndustry = containsIndustryWord(text)
        let hasJob = containsAnyJobKeyword(text)
        let endsJob = endsWithJobKeyword(text)
        let hasDomain = emailDomainMatches(text)
        let looksLikeName = isCJKNameShape(text) || isLatinNameShape(text) || isMixedNameShape(text)

        var name = 0
        var nameReasons: [String] = []
        if isCJKNameShape(text) {
            name += 60
            nameReasons.append("name.cjkShape")
            if hasCompoundSurname(text) {
                name += 10
                nameReasons.append("name.compoundSurname")
            }
        }
        if isLatinNameShape(text) {
            name += 60
            nameReasons.append("name.latinShape")
        }
        if isMixedNameShape(text) {
            // 拉丁名在前、中文姓氏在后的写法是 B18 起的强形状；中文名在前的混排需职位/标签佐证。
            name += mixedNameStartsWithLatin(text) ? 60 : 45
            nameReasons.append(mixedNameStartsWithLatin(text) ? "name.mixedLatinFirst" : "name.mixedShape")
        }
        if name > 0, emailLocalPartMatches(text) {
            name += 25
            nameReasons.append("name.emailLocalPart")
        }
        if hasLegal || hasIndustry {
            name -= 100
            nameReasons.append("name.companyEvidence")
        }
        if hasJob {
            name -= 100
            nameReasons.append("name.titleEvidence")
        }
        segment.nameScore = name
        segment.nameReasons = nameReasons
        segment.excludedName = hasLegal || hasIndustry || hasJob || containsDigit(text)

        var company = 0
        var companyReasons: [String] = []
        if hasLegal {
            company += 70
            companyReasons.append("company.legalForm")
        }
        if hasIndustry {
            company += 45
            companyReasons.append("company.industry")
        }
        if latinCapitalizedWordCount(text) >= 2 {
            company += 15
            companyReasons.append("company.multiWord")
        }
        if hasDomain {
            if hasLegal || hasIndustry || !looksLikeName {
                company += 30
                companyReasons.append("company.emailDomain")
            } else {
                company += 15
                companyReasons.append("company.emailDomainWeak")
            }
        }
        if endsJob, !hasLegal {
            company -= 60
            companyReasons.append("company.titleEnding")
        }
        segment.companyScore = company
        segment.companyReasons = companyReasons
        // 含数字不再一票排除：只有缺少法定后缀、行业词与企业域名佐证时才排除。
        segment.excludedCompany = containsDigit(text) && !(hasLegal || hasIndustry || hasDomain)

        var title = 0
        var titleReasons: [String] = []
        var bestRunScore = 0
        var bestRunReasons: [String] = []
        for run in languageRuns(in: text) {
            var candidateScore = 0
            var candidateReasons: [String] = []
            if run.isCJK {
                if endsWithJobKeyword(run.text) {
                    candidateScore = 70
                    candidateReasons.append("title.cjkEnding")
                } else if cjkTitleInside(run.text) {
                    candidateScore = 55
                    candidateReasons.append("title.cjkInside")
                }
            } else {
                if endsWithJobKeyword(run.text) {
                    candidateScore = 70
                    candidateReasons.append("title.latinEnding")
                } else if latinTitleLeadingOf(run.text) {
                    candidateScore = 55
                    candidateReasons.append("title.latinLeadingOf")
                } else if latinTitleLeadingAbbreviation(run.text) {
                    candidateScore = 55
                    candidateReasons.append("title.latinLeadingAbbreviation")
                }
            }
            if candidateScore > bestRunScore {
                bestRunScore = candidateScore
                bestRunReasons = candidateReasons
            }
        }
        if bestRunScore > 0 {
            title = bestRunScore
            titleReasons.append(contentsOf: bestRunReasons)
        } else if hasJob {
            title = 25
            titleReasons.append("title.keywordInside")
            if startsWithJobKeywordFollowedByOf(text) {
                title += 30
                titleReasons.append("title.keywordOf")
            }
        }
        if startsWithTitleModifier(text) {
            title += 15
            titleReasons.append("title.modifier")
        }
        if hasLegal {
            title -= 60
            titleReasons.append("title.legalForm")
        }
        if hasIndustry {
            title -= 20
            titleReasons.append("title.industry")
        }
        segment.titleScore = title
        segment.titleReasons = titleReasons
        segment.excludedTitle = containsDigit(text) || hasLegal
    }

    private func finalizeIdentity() {
        guard !identitySegments.isEmpty else {
            return
        }

        let titleLines = identitySegments
            .filter { !$0.excludedTitle && $0.titleScore >= IdentityRules.titleThreshold }
            .map(\.line)

        // 姓名邻接：直接相邻 +40；同一块但不相邻 +15，避免品牌行靠行号抢走姓名。
        for index in identitySegments.indices where !identitySegments[index].excludedName {
            var proximity = 0
            for titleLine in titleLines where titleLine.index != identitySegments[index].line.index {
                proximity = max(proximity, identityProximity(identitySegments[index].line, titleLine))
            }
            if proximity >= 2 {
                identitySegments[index].nameScore += 40
                identitySegments[index].nameReasons.append("name.nextToTitle")
            } else if proximity == 1 {
                identitySegments[index].nameScore += 15
                identitySegments[index].nameReasons.append("name.nearTitleBlock")
            }
            if isBrandContained(at: index) {
                identitySegments[index].nameScore -= 50
                identitySegments[index].nameReasons.append("name.brandContained")
            }
        }

        // 公司空间证据先于姓名选择应用：同块的企业行先获得公司分，
        // 随后会被姓名选择排除，避免「无后缀公司被当成姓名」。
        if layoutMode == .full {
            applyCompanyLayoutEvidence(
                anchorNameIndex: provisionalNameIndex(),
                titleLines: titleLines
            )
        }

        var usedSegments = Set<Int>()
        var chosenName: Int?
        var chosenCompany: Int?
        var chosenTitle: Int?

        if (values[.name] ?? []).isEmpty, let index = bestSegment(.name, excluding: usedSegments) {
            writeIdentity(.name, at: index, used: &usedSegments)
            ambiguities[.name, default: []].insert(.unlabeledGuess)
            addAlternates(.name, chosen: index, used: usedSegments)
            chosenName = index
        }

        // 公司结构证据：紧邻「紧邻职位的姓名」的候选更像公司全称（如品牌行在姓名上方）。
        if let nameIndex = chosenName {
            let nameLine = identitySegments[nameIndex].line
            if titleLines.contains(where: { isAdjacent(nameLine, $0) }) {
                for index in identitySegments.indices
                    where index != nameIndex && !usedSegments.contains(index) && !identitySegments[index].excludedCompany {
                    if isAdjacent(identitySegments[index].line, nameLine) {
                        identitySegments[index].companyScore += 30
                        identitySegments[index].companyReasons.append("company.adjacentToName")
                    }
                }
            }
        }

        if (values[.company] ?? []).isEmpty {
            // 姓名已单独落位时，允许两个独立渠道为无后缀机构名作证。
            if !(values[.name] ?? []).isEmpty, !titleLines.isEmpty,
               let label = sharedOrganizationLabel() {
                let matches = identitySegments.indices.filter { i in
                    let part = identitySegments[i]
                    let words = part.span.workingText.split(whereSeparator: { $0.isWhitespace })
                    return !usedSegments.contains(i) && !part.excludedCompany
                        && part.titleScore < IdentityRules.titleThreshold
                        && words.count >= 2 && words.allSatisfy {
                            $0.first?.isUppercase == true && $0.allSatisfy { $0.isASCII && $0.isLetter }
                        } && compactIdentity(part.span.workingText) == label
                }
                if matches.count == 1, let i = matches.first {
                    identitySegments[i].companyScore = max(identitySegments[i].companyScore, IdentityRules.companyThreshold)
                    identitySegments[i].companyReasons.append("company.independentHosts")
                }
            }
            if let merged = mergedCompanyCandidate() {
                values[.company] = [merged.value]
                usedSegments.formUnion(merged.indices)
                for index in merged.indices {
                    identitySegments[index].acceptedFields.insert(.company)
                }
                chosenCompany = merged.indices.min()
                ambiguities[.company, default: []].insert(.crossLineJoined)
            } else if let index = bestSegment(.company, excluding: usedSegments) {
                writeIdentity(.company, at: index, used: &usedSegments)
                addAlternates(.company, chosen: index, used: usedSegments)
                chosenCompany = index
            }
        }

        if (values[.jobTitle] ?? []).isEmpty, let index = bestSegment(.title, excluding: usedSegments) {
            writeIdentity(.jobTitle, at: index, used: &usedSegments)
            addAlternates(.jobTitle, chosen: index, used: usedSegments)
            chosenTitle = index
        }

        recordCompanyTitleAmbiguity(at: chosenCompany, key: .company)
        recordCompanyTitleAmbiguity(at: chosenTitle, key: .jobTitle)
    }

    /// 暂定姓名：忽略「公司分达阈值」这道门，只用于确定身份块锚点。
    private func provisionalNameIndex() -> Int? {
        bestSegment(.name, excluding: [], ignoringCompanyGate: true)
    }

    /// 公司空间贡献：同块 +30；身份块上方同栏的独立行 +20；标题区相对字号 +10；合计上限 +40。
    private func applyCompanyLayoutEvidence(anchorNameIndex: Int?, titleLines: [OCRTextLine]) {
        var anchors: [OCRTextLine] = []
        if let anchorNameIndex {
            anchors.append(identitySegments[anchorNameIndex].line)
        }
        for line in titleLines where !anchors.contains(where: { $0.index == line.index }) {
            anchors.append(line)
        }
        guard !anchors.isEmpty else {
            return
        }
        // 没有职位证据时无法可靠区分「品牌行」与「第二个人名」，宁可不加空间分。
        guard !titleLines.isEmpty else {
            return
        }
        let anchorBands = anchors.compactMap { layout.placement(of: $0.index)?.rowBand }
        let minAnchorBand = anchorBands.min()
        let titleIndices = Set(titleLines.map(\.index))

        for index in identitySegments.indices {
            let segment = identitySegments[index]
            guard !segment.excludedCompany else {
                continue
            }
            guard !titleIndices.contains(segment.line.index) else {
                continue
            }
            let text = segment.span.workingText
            guard hasOrganizationShape(text), !isDepartmentLike(text), !isAddressLike(text) else {
                continue
            }
            guard !isLikelyPersonSegment(segment, titleLines: titleLines) else {
                continue
            }
            let titleLike = !segment.excludedTitle
                && segment.titleScore >= IdentityRules.titleThreshold
                && !containsLegalForm(text)
            guard !titleLike else {
                continue
            }
            guard let placement = layout.placement(of: segment.line.index),
                  placement.isGeometryUsable,
                  let band = placement.rowBand else {
                continue
            }

            var bonus = 0
            var reasons: [String] = []
            var sharesIdentityBlock = false
            for anchor in anchors where anchor.index != segment.line.index {
                guard let anchorBand = layout.placement(of: anchor.index)?.rowBand else {
                    continue
                }
                if abs(anchorBand - band) <= 2, isAdjacent(segment.line, anchor) {
                    sharesIdentityBlock = true
                    break
                }
            }
            if sharesIdentityBlock {
                bonus += 30
                reasons.append("company.identityBlock")
            } else if let minAnchorBand, band < minAnchorBand, placement.isAloneInRowBand {
                let aligned = anchors.contains {
                    layout.sharesColumn(segment.line.index, $0.index)
                }
                if aligned {
                    bonus += 20
                    reasons.append("company.adjacentBlock")
                    if (placement.relativeHeight ?? 1) >= 1.1 {
                        bonus += 10
                        reasons.append("company.emphasis")
                    }
                }
            }
            guard bonus > 0 else {
                continue
            }
            identitySegments[index].companyScore += min(bonus, 40)
            identitySegments[index].companyReasons.append(contentsOf: reasons)
        }
    }

    /// 与职位直接相邻、又无法定后缀/行业词/企业域名的候选按人名处理，不给公司空间分。
    private func isLikelyPersonSegment(_ segment: IdentitySegment, titleLines: [OCRTextLine]) -> Bool {
        let text = segment.span.workingText
        if containsLegalForm(text) || containsIndustryWord(text) || emailDomainMatches(text) {
            return false
        }
        return titleLines.contains { $0.index != segment.line.index && identityProximity(segment.line, $0) >= 2 }
    }

    private enum IdentityField {

        case name
        case company
        case title
    }

    private func bestSegment(
        _ field: IdentityField,
        excluding used: Set<Int>,
        ignoringCompanyGate: Bool = false
    ) -> Int? {
        var best: (index: Int, score: Int)?
        for index in identitySegments.indices where !used.contains(index) {
            let segment = identitySegments[index]
            let score: Int
            let excluded: Bool
            let threshold: Int
            switch field {
            case .name:
                score = segment.nameScore
                excluded = segment.excludedName
                    || (!ignoringCompanyGate && segment.companyScore >= IdentityRules.companyThreshold)
                threshold = IdentityRules.nameThreshold
            case .company:
                score = segment.companyScore
                // 强文本职位证据且无法定后缀的片段先留给职位，避免「双语职位行被公司抢走」。
                excluded = segment.excludedCompany
                    || (!containsLegalForm(segment.span.workingText)
                        && segment.titleScore >= IdentityRules.titleThreshold)
                threshold = IdentityRules.companyThreshold
            case .title:
                score = segment.titleScore
                excluded = segment.excludedTitle
                threshold = IdentityRules.titleThreshold
            }
            guard !excluded, score >= threshold else {
                continue
            }
            if let current = best {
                if score > current.score {
                    best = (index, score)
                } else if score == current.score {
                    let candidate = identitySegments[index]
                    let incumbent = identitySegments[current.index]
                    if candidate.line.index < incumbent.line.index
                        || (candidate.line.index == incumbent.line.index && candidate.start < incumbent.start) {
                        best = (index, score)
                    }
                }
            } else {
                best = (index, score)
            }
        }
        return best?.index
    }

    private func identityScore(_ key: ContactFieldKey, of segment: IdentitySegment) -> (score: Int, excluded: Bool, threshold: Int) {
        switch key {
        case .name:
            return (segment.nameScore, segment.excludedName, IdentityRules.nameThreshold)
        case .company:
            return (segment.companyScore, segment.excludedCompany, IdentityRules.companyThreshold)
        default:
            return (segment.titleScore, segment.excludedTitle, IdentityRules.titleThreshold)
        }
    }

    private func writeIdentity(_ key: ContactFieldKey, at index: Int, used: inout Set<Int>) {
        let segment = identitySegments[index]
        values[key] = [
            ExtractedValue(
                text: segment.span.text,
                normalized: TextNormalization.comparison(segment.span.text, for: key),
                evidence: [segment.span.evidence()],
                confidence: segment.line.confidence
            )
        ]
        used.insert(index)
        identitySegments[index].acceptedFields.insert(key)
    }

    private func addAlternates(_ key: ContactFieldKey, chosen: Int, used: Set<Int>) {
        var added = 0
        for index in identitySegments.indices where index != chosen && !used.contains(index) {
            let score = identityScore(key, of: identitySegments[index])
            guard !score.excluded, score.score >= score.threshold else {
                continue
            }
            candidates[key, default: []].append(
                ExtractionCandidate(
                    text: identitySegments[index].span.text,
                    lineIndex: identitySegments[index].line.index,
                    reason: .anotherLine
                )
            )
            added += 1
        }
        if added > 0 {
            ambiguities[key, default: []].insert(.multipleCandidates)
        }
    }

    /// 跨行公司合并：阅读顺序相邻、逐对同栏直接相邻、后段以法定后缀/行业词开头、
    /// 前段不以法定后缀结尾、两段互不包含，最多 3 行。
    private func mergedCompanyCandidate() -> (value: ExtractedValue, indices: Set<Int>)? {
        let eligible = identitySegments.indices.filter {
            !identitySegments[$0].excludedCompany
                && (containsLegalForm(identitySegments[$0].span.workingText)
                    || identitySegments[$0].titleScore < IdentityRules.titleThreshold)
                && identitySegments[$0].companyScore >= IdentityRules.companyThreshold
        }
        guard (2...3).contains(eligible.count) else {
            return nil
        }
        let ordered = eligible.sorted { lhs, rhs in
            let leftRank = layoutMode == .full && layout.isGeometryAvailable
                ? layout.readingRank(identitySegments[lhs].line.index)
                : identitySegments[lhs].line.index
            let rightRank = layoutMode == .full && layout.isGeometryAvailable
                ? layout.readingRank(identitySegments[rhs].line.index)
                : identitySegments[rhs].line.index
            if leftRank != rightRank {
                return leftRank < rightRank
            }
            return lhs < rhs
        }

        for offset in 1..<ordered.count {
            let upper = identitySegments[ordered[offset - 1]]
            let lower = identitySegments[ordered[offset]]
            guard isDirectlyAdjacent(upper.line, lower.line) else {
                return nil
            }
            let lowerText = lower.span.workingText
            guard startsWithLegalForm(lowerText) || startsWithIndustryWord(lowerText) else {
                return nil
            }
            guard !endsWithLegalForm(upper.span.workingText) else {
                return nil
            }
            let upperCompact = compactIdentity(upper.span.text)
            let lowerCompact = compactIdentity(lower.span.text)
            guard !upperCompact.isEmpty,
                  !lowerCompact.isEmpty,
                  !upperCompact.contains(lowerCompact),
                  !lowerCompact.contains(upperCompact) else {
                return nil
            }
        }

        let mergedText = ordered.map { identitySegments[$0].span.text }.joined(separator: " ")
        let evidence = ordered.map { identitySegments[$0].span.evidence() }
        let confidence = ordered.compactMap { identitySegments[$0].line.confidence }.min()
        for index in ordered {
            identitySegments[index].companyReasons.append("company.mergedLines")
        }
        return (
            ExtractedValue(
                text: mergedText,
                normalized: TextNormalization.comparison(mergedText, for: .company),
                evidence: evidence,
                confidence: confidence
            ),
            Set(ordered)
        )
    }

    private func recordCompanyTitleAmbiguity(at index: Int?, key: ContactFieldKey) {
        guard let index else {
            return
        }
        let text = identitySegments[index].span.workingText
        guard containsAnyJobKeyword(text), containsLegalForm(text) || containsIndustryWord(text) else {
            return
        }
        ambiguities[key, default: []].insert(.companyOrJobTitle)
        candidates[key, default: []].append(
            ExtractionCandidate(
                text: identitySegments[index].span.text,
                lineIndex: identitySegments[index].line.index,
                reason: .companyOrJobTitle
            )
        )
    }

    // MARK: 诊断

    private func identityTraces() -> [ExtractionDiagnostics.CandidateTrace] {
        var traces: [ExtractionDiagnostics.CandidateTrace] = []
        for segment in identitySegments {
            traces.append(trace(
                .name,
                segment: segment,
                score: segment.nameScore,
                excluded: segment.excludedName,
                reasons: segment.nameReasons
            ))
            traces.append(trace(
                .company,
                segment: segment,
                score: segment.companyScore,
                excluded: segment.excludedCompany,
                reasons: segment.companyReasons
            ))
            traces.append(trace(
                .jobTitle,
                segment: segment,
                score: segment.titleScore,
                excluded: segment.excludedTitle,
                reasons: segment.titleReasons
            ))
        }
        return traces
    }

    private func trace(
        _ key: ContactFieldKey,
        segment: IdentitySegment,
        score: Int,
        excluded: Bool,
        reasons: [String]
    ) -> ExtractionDiagnostics.CandidateTrace {
        let threshold: Int
        switch key {
        case .name:
            threshold = IdentityRules.nameThreshold
        case .company:
            threshold = IdentityRules.companyThreshold
        default:
            threshold = IdentityRules.titleThreshold
        }
        let accepted = segment.acceptedFields.contains(key)
        let rejectReason: String?
        if excluded {
            rejectReason = "reject.excluded"
        } else if score < threshold {
            rejectReason = "reject.belowThreshold"
        } else if accepted {
            rejectReason = nil
        } else if key == .name, segment.companyScore >= IdentityRules.companyThreshold {
            rejectReason = "reject.companyShape"
        } else {
            rejectReason = "reject.usedSegment"
        }
        return ExtractionDiagnostics.CandidateTrace(
            field: key.rawValue,
            text: segment.span.text,
            lineIndex: segment.line.index,
            score: score,
            accepted: accepted,
            reasons: reasons,
            rejectReason: rejectReason
        )
    }

    // MARK: 身份字段结构判断

    private func containsLegalForm(_ text: String) -> Bool {
        lastLegalFormRange(in: text) != nil
    }

    private func lastLegalFormRange(in text: String) -> (start: Int, end: Int)? {
        var best: (start: Int, end: Int)?
        for form in IdentityRules.legalForms {
            if form.unicodeScalars.allSatisfy({ $0.isASCII }) {
                let pattern = "(?<![A-Za-z])" + NSRegularExpression.escapedPattern(for: form) + "(?![A-Za-z])"
                guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                    continue
                }
                let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
                for match in expression.matches(in: text, range: fullRange) {
                    guard let range = Range(match.range, in: text) else {
                        continue
                    }
                    let start = text.distance(from: text.startIndex, to: range.lowerBound)
                    let end = text.distance(from: text.startIndex, to: range.upperBound)
                    if best == nil || end > (best?.end ?? 0) {
                        best = (start, end)
                    }
                }
            } else if let range = text.range(of: form, options: [.backwards]) {
                let start = text.distance(from: text.startIndex, to: range.lowerBound)
                let end = text.distance(from: text.startIndex, to: range.upperBound)
                if best == nil || end > (best?.end ?? 0) {
                    best = (start, end)
                }
            }
        }
        return best
    }

    private func startsWithLegalForm(_ text: String) -> Bool {
        if text.hasPrefix("集团") || text.hasPrefix("有限公司") || text.hasPrefix("公司") {
            return true
        }
        let first = text.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "," }).first.map(String.init)?.lowercased()
        guard let first else {
            return false
        }
        return IdentityRules.legalForms.contains { form in
            form.unicodeScalars.allSatisfy { $0.isASCII } && form == first
        }
    }

    private func containsIndustryWord(_ text: String) -> Bool {
        let lower = text.lowercased()
        return IdentityRules.industryWords.contains { word in
            word.unicodeScalars.allSatisfy { $0.isASCII } ? containsWord(lower, word) : lower.contains(word)
        }
    }

    private func isDepartmentLike(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: ExtractionRules.trimCharacters)
        guard !trimmed.isEmpty else {
            return false
        }
        if let last = trimmed.last, "部处科组室".contains(last) {
            return true
        }
        let words = trimmed.lowercased()
            .split(whereSeparator: { $0 == " " || $0 == "&" || $0 == "," })
            .map(String.init)
        if let last = words.last, IdentityRules.latinDepartmentWords.contains(last) {
            return true
        }
        return false
    }

    private func containsDepartmentWord(_ text: String) -> Bool {
        let lower = text.lowercased()
        return IdentityRules.departmentWords.contains { word in
            word.unicodeScalars.allSatisfy { $0.isASCII } ? containsWord(lower, word) : lower.contains(word)
        }
    }

    private func isCJKNameShape(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: ExtractionRules.trimCharacters)
        guard !trimmed.isEmpty else {
            return false
        }
        if trimmed.contains("·") {
            let parts = trimmed.split(separator: "·").map(String.init)
            guard (2...3).contains(parts.count) else {
                return false
            }
            let total = parts.reduce(0) { $0 + $1.count }
            guard (2...7).contains(total) else {
                return false
            }
            return parts.allSatisfy { part in
                (1...4).contains(part.count) && part.allSatisfy { isCJK($0) }
            }
        }
        // 两个及以上空格分隔的中文全名按双人处理，不拼成一个姓名。
        let spaced = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        if spaced.count >= 2 {
            let looksLikeTwoNames = spaced.allSatisfy { part in
                (2...4).contains(part.count) && part.allSatisfy { isCJK($0) }
            }
            if looksLikeTwoNames {
                return false
            }
        }
        let compact = trimmed.replacingOccurrences(of: " ", with: "")
        guard (2...4).contains(compact.count) else {
            return false
        }
        return compact.allSatisfy { isCJK($0) }
    }

    private func hasCompoundSurname(_ text: String) -> Bool {
        let compact = text.replacingOccurrences(of: " ", with: "")
        return IdentityRules.compoundSurnames.contains { compact.hasPrefix($0) }
    }

    private func isLatinNameShape(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: ExtractionRules.trimCharacters)
        let words = trimmed.split(whereSeparator: { $0 == " " }).map(String.init)
        guard (2...4).contains(words.count) else {
            return false
        }
        var contentWords = 0
        for (index, word) in words.enumerated() {
            let lower = word.lowercased()
            if IdentityRules.nameParticles.contains(lower) {
                guard index > 0, index < words.count - 1 else {
                    return false
                }
                continue
            }
            guard let first = word.first, first.isUppercase else {
                return false
            }
            guard word.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "'" || $0 == "’" || $0 == "." }) else {
                return false
            }
            guard !IdentityRules.titleModifiersLatin.contains(lower) else {
                return false
            }
            guard !IdentityRules.legalForms.contains(where: { form in
                form.unicodeScalars.allSatisfy { $0.isASCII } && form == lower
            }) else {
                return false
            }
            contentWords += 1
        }
        return contentWords >= 2
    }

    private func isMixedNameShape(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: ExtractionRules.trimCharacters)
        guard !trimmed.isEmpty else {
            return false
        }
        let normalized = trimmed
            .replacingOccurrences(of: "（", with: " ")
            .replacingOccurrences(of: "）", with: " ")
            .replacingOccurrences(of: "(", with: " ")
            .replacingOccurrences(of: ")", with: " ")
        let parts = normalized.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard (2...5).contains(parts.count) else {
            return false
        }
        var cjkNames: [String] = []
        var latinWords: [String] = []
        for part in parts {
            if isCJKNameToken(part) {
                cjkNames.append(part)
            } else if isLatinNameWord(part) {
                latinWords.append(part)
            } else {
                return false
            }
        }
        guard cjkNames.count == 1, (1...3).contains(latinWords.count) else {
            return false
        }
        let compactCJK = cjkNames[0].replacingOccurrences(of: "·", with: "")
        guard !containsAnyKeyword(
            compactCJK.lowercased(),
            ExtractionRules.companyKeywords + ExtractionRules.jobKeywords + IdentityRules.departmentWords
        ) else {
            return false
        }
        for word in latinWords {
            let lower = word.lowercased()
            if IdentityRules.titleModifiersLatin.contains(lower) {
                return false
            }
            if IdentityRules.latinDepartmentWords.contains(lower) {
                return false
            }
            if IdentityRules.legalForms.contains(where: {
                $0.unicodeScalars.allSatisfy { $0.isASCII } && $0 == lower
            }) {
                return false
            }
        }
        return true
    }

    private func isCJKNameToken(_ token: String) -> Bool {
        if token.contains("·") {
            let parts = token.split(separator: "·").map(String.init)
            guard (2...3).contains(parts.count) else {
                return false
            }
            let total = parts.reduce(0) { $0 + $1.count }
            guard (2...7).contains(total) else {
                return false
            }
            return parts.allSatisfy { (1...4).contains($0.count) && $0.allSatisfy { isCJK($0) } }
        }
        return (1...4).contains(token.count) && token.allSatisfy { isCJK($0) }
    }

    private func isLatinNameWord(_ word: String) -> Bool {
        guard word.count >= 2, let first = word.first, first.isUppercase else {
            return false
        }
        return word.allSatisfy { $0.isLetter || $0 == "-" || $0 == "'" || $0 == "." }
    }

    private func mixedNameStartsWithLatin(_ text: String) -> Bool {
        let normalized = text
            .trimmingCharacters(in: ExtractionRules.trimCharacters)
            .replacingOccurrences(of: "（", with: " ")
            .replacingOccurrences(of: "）", with: " ")
            .replacingOccurrences(of: "(", with: " ")
            .replacingOccurrences(of: ")", with: " ")
        guard let first = normalized.split(whereSeparator: { $0.isWhitespace }).first else {
            return false
        }
        return isLatinNameWord(String(first))
    }

    private func latinCapitalizedWordCount(_ text: String) -> Int {
        text.split(whereSeparator: { $0 == " " }).filter { word in
            guard let first = word.first, first.isUppercase else {
                return false
            }
            return word.dropFirst().allSatisfy { $0.isLetter || $0 == "-" || $0 == "'" || $0 == "." }
        }.count
    }

    private func startsWithTitleModifier(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: ExtractionRules.trimCharacters)
        let lower = trimmed.lowercased()
        let firstWord = lower.split(whereSeparator: { $0 == " " }).first.map(String.init) ?? ""
        if IdentityRules.titleModifiersLatin.contains(firstWord) {
            return true
        }
        return IdentityRules.titleModifiersCJK.contains { lower.hasPrefix($0) }
    }

    private func startsWithJobKeywordFollowedByOf(_ text: String) -> Bool {
        let words = text.lowercased().split(whereSeparator: { $0 == " " }).map(String.init)
        guard words.count >= 3, words[1] == "of" else {
            return false
        }
        return ExtractionRules.jobKeywords.contains { $0 == words[0] }
    }

    private func endsWithJobKeyword(_ text: String) -> Bool {
        lastJobKeywordRangeEndingText(in: text) != nil
    }

    private func lastJobKeywordRangeEndingText(in text: String) -> (start: Int, end: Int)? {
        let end = trimmedEndOffset(text)
        guard end > 0 else {
            return nil
        }
        let ranges = keywordRanges(in: text, keywords: ExtractionRules.jobKeywords)
        guard let ending = ranges.filter({ $0.end == end }).min(by: { $0.start < $1.start }) else {
            return nil
        }
        return (ending.start, ending.end)
    }

    private func trimmedEndOffset(_ text: String) -> Int {
        let characters = Array(text)
        var end = characters.count
        while end > 0, isTrimCharacter(characters[end - 1]) || characters[end - 1] == "." || characters[end - 1] == "!" {
            end -= 1
        }
        return end
    }

    private func containsAnyJobKeyword(_ text: String) -> Bool {
        !keywordRanges(in: text, keywords: ExtractionRules.jobKeywords).isEmpty
    }

    private func keywordRanges(
        in text: String,
        keywords: [String]
    ) -> [(start: Int, end: Int, keyword: String)] {
        var results: [(Int, Int, String)] = []
        for keyword in keywords {
            if keyword.unicodeScalars.allSatisfy({ $0.isASCII }) {
                let pattern = "(?<![A-Za-z])" + NSRegularExpression.escapedPattern(for: keyword) + "(?![A-Za-z])"
                guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
                    continue
                }
                let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
                for match in expression.matches(in: text, range: fullRange) {
                    guard let range = Range(match.range, in: text) else {
                        continue
                    }
                    results.append((
                        text.distance(from: text.startIndex, to: range.lowerBound),
                        text.distance(from: text.startIndex, to: range.upperBound),
                        keyword
                    ))
                }
            } else {
                var searchStart = text.startIndex
                while searchStart < text.endIndex,
                      let range = text.range(of: keyword, range: searchStart..<text.endIndex) {
                    results.append((
                        text.distance(from: text.startIndex, to: range.lowerBound),
                        text.distance(from: text.startIndex, to: range.upperBound),
                        keyword
                    ))
                    searchStart = text.index(after: range.lowerBound)
                }
            }
        }
        return results.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
    }

    // MARK: 邮箱提示与品牌包含

    private func sharedOrganizationLabel() -> String? {
        let emailHosts = Set((values[.email] ?? []).compactMap { email -> String? in
            let parts = email.text.lowercased().split(separator: "@")
            return parts.count == 2 ? String(parts[1]) : nil
        })
        guard emailHosts.count == 1, let host = emailHosts.first,
              let label = host.split(separator: ".").first.map(String.init),
              label.count >= 6, emailDomainLabels.contains(label),
              let site = values[.website]?.first?.text,
              ContactHost.canonical(site) == host else { return nil }
        return label
    }

    private func collectEmailHints() {
        for source in sourceLines {
            for range in emailRanges(in: source.working) {
                let email = String(source.working[range]).lowercased()
                guard let at = email.firstIndex(of: "@") else {
                    continue
                }
                let local = String(email[email.startIndex..<at])
                emailLocalParts.append(String(local.filter { $0.isLetter || $0.isNumber }))
                let domain = String(email[email.index(after: at)...])
                let labels = domain.split(separator: ".").map(String.init)
                for label in labels.dropLast()
                    where label.count >= 3
                        && !IdentityRules.publicEmailDomains.contains(label)
                        && !IdentityRules.genericDomainLabels.contains(label) {
                    emailDomainLabels.insert(label)
                }
            }
        }
    }

    private func emailDomainMatches(_ text: String) -> Bool {
        guard !emailDomainLabels.isEmpty else {
            return false
        }
        let compact = compactIdentity(text)
        return emailDomainLabels.contains { compact.contains($0) }
    }

    private func emailLocalPartMatches(_ text: String) -> Bool {
        let target = compactIdentity(text)
        guard target.count >= 4, target.unicodeScalars.allSatisfy({ $0.isASCII }) else {
            return false
        }
        return emailLocalParts.contains { $0.contains(target) }
    }

    private func isBrandContained(at index: Int) -> Bool {
        let target = compactIdentity(identitySegments[index].span.workingText)
        guard target.count >= 2 else {
            return false
        }
        for other in identitySegments.indices where other != index {
            let corpus = compactIdentity(identitySegments[other].span.workingText)
            if corpus.count > target.count, corpus.contains(target) {
                return true
            }
        }
        for value in values[.company] ?? [] {
            let corpus = compactIdentity(value.text)
            if corpus.count > target.count, corpus.contains(target) {
                return true
            }
        }
        for label in emailDomainLabels where label.count >= 3 {
            if target == label || (target.count <= label.count && label.contains(target)) {
                return true
            }
        }
        return false
    }

    private func compactIdentity(_ text: String) -> String {
        let lowered = text.lowercased()
        return String(lowered.filter { $0.isLetter || $0.isNumber })
    }

    private func isAdjacent(_ lhs: OCRTextLine, _ rhs: OCRTextLine) -> Bool {
        identityProximity(lhs, rhs) > 0
    }

    /// 0 = 不相邻；1 = 同一块但不相邻；2 = 直接相邻。
    private func identityProximity(_ lhs: OCRTextLine, _ rhs: OCRTextLine) -> Int {
        if lhs.index == rhs.index {
            return 0
        }
        if layoutMode == .full, layout.isGeometryAvailable {
            switch layout.relation(lhs.index, rhs.index) {
            case .sameRow, .adjacentRow:
                return 2
            case .sameBlock:
                return 1
            case .other:
                return 0
            case .unavailable:
                return legacyAdjacency(lhs, rhs) ? 2 : 0
            }
        }
        return legacyAdjacency(lhs, rhs) ? 2 : 0
    }

    /// 跨行合并只接受同一行或同一栏连续的上下行。
    private func isDirectlyAdjacent(_ lhs: OCRTextLine, _ rhs: OCRTextLine) -> Bool {
        if lhs.index == rhs.index {
            return false
        }
        if layoutMode == .full,
           layout.isGeometryAvailable,
           layout.isUsable(lhs.index),
           layout.isUsable(rhs.index) {
            return layout.isDirectlyAdjacent(lhs.index, rhs.index)
        }
        return abs(lhs.index - rhs.index) == 1
    }

    /// B18 的相邻规则：行号差 1，或有框时中心接近且投影重叠。仅用于降级与 textOnly 模式。
    private func legacyAdjacency(_ lhs: OCRTextLine, _ rhs: OCRTextLine) -> Bool {
        if abs(lhs.index - rhs.index) == 1 {
            return true
        }
        guard let left = lhs.boundingBox, let right = rhs.boundingBox else {
            return false
        }
        let leftCenter = left.y + left.height / 2
        let rightCenter = right.y + right.height / 2
        let height = max(left.height, max(right.height, 0.01))
        guard abs(leftCenter - rightCenter) < height * 0.6 else {
            return false
        }
        let overlap = min(left.x + left.width, right.x + right.width) - max(left.x, right.x)
        let minWidth = max(min(left.width, right.width), 0.01)
        return overlap / minWidth >= 0.3
    }

    // MARK: B19 语言片段与组织形状

    /// 按中文/拉丁字母切成语言片段；数字、标点与空白并入当前片段，没有当前片段时忽略。
    private func languageRuns(in text: String) -> [(text: String, isCJK: Bool)] {
        var runs: [(String, Bool)] = []
        var buffer = ""
        var bufferIsCJK: Bool?

        func flush() {
            guard let kind = bufferIsCJK else {
                return
            }
            let trimmed = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                runs.append((trimmed, kind))
            }
            buffer = ""
            bufferIsCJK = nil
        }

        for character in text {
            if isCJK(character) {
                if bufferIsCJK == false {
                    flush()
                }
                bufferIsCJK = true
                buffer.append(character)
            } else if character.isLetter {
                if bufferIsCJK == true {
                    flush()
                }
                bufferIsCJK = false
                buffer.append(character)
            } else if bufferIsCJK != nil {
                buffer.append(character)
            }
        }
        flush()
        return runs
    }

    /// 中文片段中部出现职位词，且其后是 1–6 个汉字的业务方向时成立。
    private func cjkTitleInside(_ run: String) -> Bool {
        let ranges = keywordRanges(in: run, keywords: ExtractionRules.jobKeywords)
            .filter { $0.keyword.contains(where: { isCJK($0) }) }
        guard let rightmost = ranges.max(by: { $0.end < $1.end }) else {
            return false
        }
        let characters = Array(run)
        var suffixStart = rightmost.end
        while suffixStart < characters.count, characters[suffixStart].isWhitespace {
            suffixStart += 1
        }
        guard suffixStart < characters.count else {
            return false
        }
        let suffix = String(characters[suffixStart...])
        guard (1...6).contains(suffix.count) else {
            return false
        }
        guard !suffix.contains(where: { "部处科组室".contains($0) }) else {
            return false
        }
        guard !containsDepartmentWord(suffix), !containsIndustryWord(suffix), !containsAnyJobKeyword(suffix) else {
            return false
        }
        return true
    }

    private func latinTitleLeadingOf(_ run: String) -> Bool {
        let words = run.lowercased().split(whereSeparator: { $0 == " " }).map(String.init)
        guard words.count >= 3, words[1] == "of" else {
            return false
        }
        return ExtractionRules.jobKeywords.contains { $0 == words[0] }
    }

    private func latinTitleLeadingAbbreviation(_ run: String) -> Bool {
        let words = run.lowercased().split(whereSeparator: { $0 == " " }).map(String.init)
        guard words.count >= 2 else {
            return false
        }
        return ["vp", "svp", "evp", "avp"].contains(words[0])
    }

    /// 组织形状：有法定后缀、行业词、企业域名、≥2 个首字母大写英文词或 ≥4 个汉字。
    private func hasOrganizationShape(_ text: String) -> Bool {
        if containsLegalForm(text) || containsIndustryWord(text) || emailDomainMatches(text) {
            return true
        }
        if latinCapitalizedWordCount(text) >= 2 {
            return true
        }
        return text.filter { isCJK($0) }.count >= 4
    }

    private func startsWithIndustryWord(_ text: String) -> Bool {
        let first = text.split(whereSeparator: { $0 == " " || $0 == "." || $0 == "," })
            .first.map(String.init)?.lowercased()
        guard let first else {
            return false
        }
        return IdentityRules.industryWords.contains { word in
            word.unicodeScalars.allSatisfy { $0.isASCII } ? word == first : text.hasPrefix(word)
        }
    }

    private func endsWithLegalForm(_ text: String) -> Bool {
        guard let range = lastLegalFormRange(in: text) else {
            return false
        }
        return range.end == trimmedEndOffset(text)
    }

    // MARK: 片段与值写入

    private func makeSpan(
        _ source: SourceLine,
        start: Int,
        end: Int,
        preservingTrailingSlash: Bool = false
    ) -> ValueSpan? {
        let workingCharacters = Array(source.working)
        let originalCharacters = Array(source.line.text)
        let clampedStart = min(max(start, 0), workingCharacters.count)
        let clampedEnd = min(max(end, clampedStart), workingCharacters.count)
        guard clampedStart < clampedEnd else {
            return nil
        }
        let workingSlice = Array(workingCharacters[clampedStart..<clampedEnd])
        let originalSlice = Array(originalCharacters[min(clampedStart, originalCharacters.count)..<min(clampedEnd, originalCharacters.count)])

        var leading = 0
        var trailing = originalSlice.count
        while leading < trailing, isTrimCharacter(originalSlice[leading]) {
            leading += 1
        }
        while trailing > leading, isTrimCharacter(originalSlice[trailing - 1]) {
            if preservingTrailingSlash, originalSlice[trailing - 1] == "/" {
                break
            }
            trailing -= 1
        }
        guard leading < trailing else {
            return nil
        }
        let workingStart = min(leading, workingSlice.count)
        let workingEnd = min(trailing, workingSlice.count)
        guard workingStart < workingEnd else {
            return nil
        }
        return ValueSpan(
            line: source.line,
            text: String(originalSlice[leading..<trailing]),
            workingText: String(workingSlice[workingStart..<workingEnd]),
            lineStart: clampedStart + leading
        )
    }

    private func isTrimCharacter(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { ExtractionRules.trimCharacters.contains($0) }
    }

    private func appendSingle(
        _ key: ContactFieldKey,
        span: ValueSpan,
        token: TokenRange
    ) {
        appendSingle(key, text: span.tokenText(token), evidence: span.evidence(token), candidateReason: .extraValue)
    }

    private func appendSingle(
        _ key: ContactFieldKey,
        text: String,
        evidence: ExtractionEvidence,
        candidateReason: ExtractionCandidateReason
    ) {
        appendSingle(key, text: text, evidences: [evidence], candidateReason: candidateReason)
    }

    private func appendSingle(
        _ key: ContactFieldKey,
        text: String,
        evidences: [ExtractionEvidence],
        candidateReason: ExtractionCandidateReason
    ) {
        guard let firstEvidence = evidences.first else {
            return
        }
        let trimmed = key == .website
            ? text.trimmingCharacters(in: .whitespacesAndNewlines)
            : text.trimmingCharacters(in: ExtractionRules.trimCharacters)
        guard !trimmed.isEmpty else {
            return
        }
        let value = ExtractedValue(
            text: trimmed,
            normalized: TextNormalization.comparison(trimmed, for: key),
            evidence: evidences,
            confidence: evidences.compactMap(\.lineConfidence).min()
        )
        guard let existing = values[key]?.first else {
            values[key] = [value]
            return
        }
        if existing.normalized == value.normalized, existing.text == value.text {
            values[key] = [
                ExtractedValue(
                    text: existing.text,
                    normalized: existing.normalized,
                    evidence: existing.evidence + value.evidence,
                    confidence: minConfidence(existing.confidence, value.confidence)
                )
            ]
            return
        }
        candidates[key, default: []].append(
            ExtractionCandidate(text: value.text, lineIndex: firstEvidence.lineIndex, reason: candidateReason)
        )
        ambiguities[key, default: []].insert(.multipleCandidates)
    }

    private func appendMulti(_ key: ContactFieldKey, span: ValueSpan, token: TokenRange) {
        appendMulti(key, text: span.tokenText(token), evidence: span.evidence(token))
    }

    private func appendMulti(_ key: ContactFieldKey, text: String, evidence: ExtractionEvidence) {
        let trimmed = text.trimmingCharacters(in: ExtractionRules.trimCharacters)
        guard !trimmed.isEmpty else {
            return
        }
        let normalized = TextNormalization.comparison(trimmed, for: key)
        if let index = values[key]?.firstIndex(where: { $0.text == trimmed && $0.normalized == normalized }) {
            let existing = values[key]![index]
            values[key]![index] = ExtractedValue(
                text: existing.text,
                normalized: existing.normalized,
                evidence: existing.evidence + [evidence],
                confidence: minConfidence(existing.confidence, evidence.lineConfidence)
            )
            return
        }
        values[key, default: []].append(
            ExtractedValue(
                text: trimmed,
                normalized: normalized,
                evidence: [evidence],
                confidence: evidence.lineConfidence
            )
        )
    }

    private func appendNumber(_ key: ContactFieldKey, span: ValueSpan, token: TokenRange) {
        let text = span.tokenText(token)
        appendMulti(key, text: text, evidence: span.evidence(token))
        if text.contains(":") || text.contains("：") {
            ambiguities[key, default: []].insert(.suspiciousNumber)
        }
    }

    private func appendAddress(span: ValueSpan) {
        guard let existing = values[.address]?.first else {
            values[.address] = [makeAddressValue(text: span.text, evidence: [span.evidence()])]
            return
        }
        let joined = existing.text + " " + span.text
        values[.address] = [
            makeAddressValue(text: joined, evidence: existing.evidence + [span.evidence()])
        ]
        ambiguities[.address, default: []].insert(.crossLineJoined)
    }

    private func makeAddressValue(text: String, evidence: [ExtractionEvidence]) -> ExtractedValue {
        ExtractedValue(
            text: text,
            normalized: TextNormalization.comparison(text, for: .address),
            evidence: evidence,
            confidence: evidence.compactMap(\.lineConfidence).min()
        )
    }

    private func appendPostalCode(span: ValueSpan) {
        let tokens = tokenRanges(postalTokenRanges(in: span.workingText), in: span.workingText)
        guard !tokens.isEmpty else {
            appendSingle(.postalCode, text: span.text, evidence: span.evidence(), candidateReason: .extraValue)
            return
        }
        for token in tokens {
            appendSingle(.postalCode, span: span, token: token)
        }
    }

    private func minConfidence(_ lhs: Double?, _ rhs: Double?) -> Double? {
        switch (lhs, rhs) {
        case let (left?, right?):
            return min(left, right)
        case let (left?, nil):
            return left
        case let (nil, right?):
            return right
        case (nil, nil):
            return nil
        }
    }

    // MARK: 格式识别

    private static func offsets(of range: Range<String.Index>, in text: String) -> (start: Int, end: Int) {
        (
            text.distance(from: text.startIndex, to: range.lowerBound),
            text.distance(from: text.startIndex, to: range.upperBound)
        )
    }

    private func tokenRanges(_ ranges: [Range<String.Index>], in text: String) -> [TokenRange] {
        ranges.map { range in
            let offsets = Self.offsets(of: range, in: text)
            return TokenRange(start: offsets.start, end: offsets.end)
        }
    }

    private func emailRanges(in text: String) -> [Range<String.Index>] {
        matches(pattern: "[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}", in: text)
    }

    /// B23：邮箱候选。严格模式之外再容忍 `@` 与点两侧被 OCR 插入的空格；
    /// 只对已经存在 `@` 的片段生效，不补 `@`、不补字母；双 `@` 一律拒绝。
    private func emailCandidates(in text: String) -> [(text: String, start: Int, end: Int)] {
        var accepted: [(text: String, start: Int, end: Int)] = []
        func overlaps(_ start: Int, _ end: Int) -> Bool {
            accepted.contains { $0.start < end && start < $0.end }
        }
        // 先尝试完整的点分段，再用严格命中补漏，避免只保留用户名后半段或域名前半段。
        // 每段不含点，分隔符只消费一次。没有 @ 的普通行无需执行邮箱正则。
        guard text.contains("@") else { return [] }
        // 用户名之前的“单词. 空格”可能是缩写或前句结尾，不能覆盖后面独立合法的地址。
        let tolerant = "(?i)[A-Za-z0-9_%+\\-]+(?:(?:\\.|\\s+\\.\\s*)[A-Za-z0-9_%+\\-]+)*\\s*@\\s*"
            + "[A-Za-z0-9\\-]+(?:\\s*\\.\\s*[A-Za-z0-9\\-]+)+"
        for range in matches(pattern: tolerant, in: text) {
            let offsets = Self.offsets(of: range, in: text)
            guard !overlaps(offsets.start, offsets.end),
                  atSignCount(around: offsets.start, end: offsets.end, in: text) == 1 else {
                continue
            }
            let compact = String(text[range].filter { !$0.isWhitespace })
            guard matches(pattern: "^[A-Za-z0-9._%+\\-]+@[A-Za-z0-9.\\-]+\\.[A-Za-z]{2,}$", in: compact).count == 1 else {
                continue
            }
            accepted.append((compact, offsets.start, offsets.end))
        }
        for range in emailRanges(in: text) {
            let offsets = Self.offsets(of: range, in: text)
            guard atSignCount(around: offsets.start, end: offsets.end, in: text) == 1,
                  !overlaps(offsets.start, offsets.end) else {
                continue
            }
            accepted.append((String(text[range]), offsets.start, offsets.end))
        }
        return accepted.sorted { $0.start < $1.start }
    }

    /// 扩到最近空白或列表分隔符边界后统计 `@`，用于拒绝 `a@b@c` 这类双 `@` 片段。
    private func atSignCount(around start: Int, end: Int, in text: String) -> Int {
        let characters = Array(text)
        var lower = min(max(start, 0), characters.count)
        var upper = min(max(end, lower), characters.count)
        func boundary(_ c: Character) -> Bool {
            c.isWhitespace || ",;，；、|｜/".contains(c)
        }
        while lower > 0, !boundary(characters[lower - 1]) {
            lower -= 1
        }
        while upper < characters.count, !boundary(characters[upper]) {
            upper += 1
        }
        return characters[lower..<upper].filter { $0 == "@" }.count
    }

    /// B23：行内是否含被拆断的网址/域名碎片（含两个以上点或以 ww/http 开头，本身却不构成合法网址）。
    private func hasDamagedURLFragment(in text: String, validRanges: [Range<String.Index>]) -> Bool {
        let validOffsets = validRanges.map { Self.offsets(of: $0, in: text) }
        for range in matches(pattern: "\\S+", in: text) {
            let offsets = Self.offsets(of: range, in: text)
            if validOffsets.contains(where: { $0.start <= offsets.start && offsets.end <= $0.end }) {
                continue
            }
            let piece = String(text[range])
            guard piece.count >= 3, !piece.contains("@") else {
                continue
            }
            if piece.filter({ $0 == "." }).count >= 2 {
                // Ph.D. 或 U.S. 之类的点分缩写本身不是断开的域名。
                if !matches(pattern: #"^(?:[A-Za-z]{1,3}\.){2,}$"#, in: piece).isEmpty {
                    continue
                }
                return true
            }
            let lower = piece.lowercased()
            if lower.hasPrefix("ww") || lower.hasPrefix("http") {
                return true
            }
        }
        return false
    }

    /// 带 `www` 或协议的网址，在行内存在损坏碎片时仍可独立成立。
    private func isAnchoredWebsite(_ text: String, token: TokenRange) -> Bool {
        let characters = Array(text)
        guard token.start < token.end, token.end <= characters.count else {
            return false
        }
        let value = String(characters[token.start..<token.end]).lowercased()
        return value.hasPrefix("http://") || value.hasPrefix("https://") || value.hasPrefix("www.")
    }

    private func websiteRanges(in text: String) -> [Range<String.Index>] {
        let pattern = "(?i)(?<![A-Za-z0-9@._%+\\-])(?:https?://[^\\s<>\\\"“”]+|"
            + "(?:[A-Za-z0-9\\-]+\\.)+(?:com|cn|net|org|io|co|edu|gov|info|biz|me|ai|dev)"
            + "(?![A-Za-z])(?:\\.[A-Za-z]{2})?(?![A-Za-z])(?::[0-9]{1,5})?"
            + "(?:[/?#][^\\s<>\\\"“”]*)?)"
        return matches(pattern: pattern, in: text)
            .compactMap { trimWebsiteRange($0, in: text) }
            .filter { !String(text[$0]).contains("@") }
    }

    /// 修剪网址尾部的中英文标点；右括号/右引号仅在不成对时修剪，保留 URL 内部成对括号。
    private func trimWebsiteRange(_ range: Range<String.Index>, in text: String) -> Range<String.Index>? {
        let offsets = Self.offsets(of: range, in: text)
        let characters = Array(text)
        var end = offsets.end
        let start = offsets.start
        let punctuation = ".,;:!?'\"”’、。，；：！？…·"
        let pairs: [Character: Character] = [
            ")": "(", "）": "（", "]": "[", "】": "【",
            "}": "{", "》": "《", "」": "「", "』": "『", ">": "<"
        ]
        while end > start {
            let character = characters[end - 1]
            if punctuation.contains(character) {
                end -= 1
                continue
            }
            if let opener = pairs[character] {
                let body = characters[start..<end]
                let opens = body.filter { $0 == opener }.count
                let closes = body.filter { $0 == character }.count
                if closes > opens {
                    end -= 1
                    continue
                }
            }
            break
        }
        guard end > start else {
            return nil
        }
        let lower = text.index(text.startIndex, offsetBy: start)
        let upper = text.index(text.startIndex, offsetBy: end)
        return lower..<upper
    }

    private func postalTokenRanges(in text: String) -> [Range<String.Index>] {
        matches(pattern: "[0-9]{5,6}", in: text)
    }

    private func matches(pattern: String, in text: String) -> [Range<String.Index>] {
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            return []
        }
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.matches(in: text, range: fullRange).compactMap { Range($0.range, in: text) }
    }

    private func mask(_ text: String, ranges: [Range<Int>]) -> String {
        guard !ranges.isEmpty else {
            return text
        }
        var characters = Array(text)
        for range in ranges {
            guard range.lowerBound < range.upperBound, range.upperBound <= characters.count else {
                continue
            }
            for index in range {
                characters[index] = " "
            }
        }
        return String(characters)
    }

    /// 电话候选：支持国际区号、括号区号、连字符/空格、冒号与分机。
    private func phoneTokenRanges(in text: String, labeled: Bool) -> [TokenRange] {
        let pattern = "(?i)(?<![0-9A-Za-z])(\\(?\\+?[0-9][0-9\\s\\-().:]{4,25}[0-9])"
            + "(?![0-9A-Za-z])(?:\\s*(?:转|分机|ext\\.?|x|#)\\s*[0-9]{1,6})?"
        var result: [TokenRange] = []
        for match in matches(pattern: pattern, in: text) {
            let token = String(text[match])
            for number in splitPhoneNumbers(token) {
                guard let range = phoneRange(for: number, in: text, labeled: labeled) else {
                    continue
                }
                result.append(range)
            }
        }
        return result.sorted { $0.start < $1.start }
    }

    private func splitPhoneNumbers(_ token: String) -> [String] {
        let characters = Array(token)
        var numbers: [String] = []
        var current = ""
        var currentDigits = 0
        var pendingSeparators = ""
        var index = 0

        while index < characters.count {
            if isASCIIDigit(characters[index]) {
                var group = ""
                while index < characters.count, isASCIIDigit(characters[index]) {
                    group.append(characters[index])
                    index += 1
                }
                if currentDigits > 0, currentDigits + group.count > 15, currentDigits >= 7 {
                    numbers.append((current + pendingSeparators).trimmingCharacters(in: .whitespacesAndNewlines))
                    current = ""
                    currentDigits = 0
                    pendingSeparators = ""
                }
                current += pendingSeparators + group
                pendingSeparators = ""
                currentDigits += group.count
            } else {
                if currentDigits > 0 {
                    pendingSeparators.append(characters[index])
                } else {
                    current.append(characters[index])
                }
                index += 1
            }
        }
        if currentDigits > 0 {
            numbers.append((current + pendingSeparators).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return numbers.filter { !$0.isEmpty }
    }

    private func phoneRange(for number: String, in text: String, labeled: Bool) -> TokenRange? {
        let trimmed = number.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let range = text.range(of: trimmed) else {
            return nil
        }
        let offsets = Self.offsets(of: range, in: text)
        let mainPart = trimmed.components(separatedBy: CharacterSet(charactersIn: "转分机#xX")).first ?? trimmed
        let digits = mainPart.filter { isASCIIDigit($0) }.count
        guard (7...15).contains(digits) else {
            return nil
        }
        if !labeled {
            let hasPlus = trimmed.hasPrefix("+")
            let hasSeparator = trimmed.contains { "-(). :".contains($0) }
            guard isStrictPhone(trimmed, digits: digits, hasPlus: hasPlus, hasSeparator: hasSeparator) else {
                return nil
            }
        }
        return TokenRange(start: offsets.start, end: offsets.end)
    }

    /// 未打标签时的保守判定：只接受常见手机、带区号座机、400/800 与带 `+` 的国际号码。
    private func isStrictPhone(_ text: String, digits: Int, hasPlus: Bool, hasSeparator: Bool) -> Bool {
        let compact = text.filter { isASCIIDigit($0) }
        if hasPlus {
            return digits >= 7
        }
        if digits == 11, compact.hasPrefix("1") {
            let second = compact.dropFirst().first
            return second.map { "3456789".contains($0) } ?? false
        }
        if digits == 13, compact.hasPrefix("861") {
            let fourth = compact.dropFirst(3).first
            return fourth.map { "3456789".contains($0) } ?? false
        }
        if hasSeparator, compact.hasPrefix("0"), (10...12).contains(digits) {
            return true
        }
        if digits == 10, compact.hasPrefix("400") || compact.hasPrefix("800") {
            return true
        }
        return false
    }

    private func classifyUnlabeledNumber(_ text: String) -> ContactFieldKey {
        let compact = text.filter { isASCIIDigit($0) }
        if compact.hasPrefix("861"), compact.count == 13 {
            return .mobile
        }
        if compact.hasPrefix("1"), compact.count == 11 {
            return .mobile
        }
        return .phone
    }

    private func isAddressLike(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ExtractionRules.addressKeywords.contains { keyword in
            keyword.unicodeScalars.allSatisfy({ $0.isASCII })
                ? containsWord(lower, keyword)
                : lower.contains(keyword)
        }
    }

    // MARK: B20 地址起始、续行与网址断行

    private func isUnlabeledAddressStart(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: ExtractionRules.trimCharacters)
        guard !trimmed.isEmpty else {
            return false
        }
        if isStrongAddressLine(trimmed) {
            return true
        }
        return isStreetAnchoredAddress(trimmed)
    }

    /// B23：行首「1–4 个图标伪影字符 + 空白」之后的下标；不满足条件时返回 nil。
    /// 必须至少含一个方框/符号字符，因此 `1 Market Street` 这类真实门牌不会被剥掉。
    private func leadingDecorationEnd(in text: String) -> Int? {
        let characters = Array(text)
        var index = 0
        var glyphCount = 0
        while index < characters.count, index < 5 {
            let character = characters[index]
            if ExtractionRules.addressDecorationGlyphs.contains(character) {
                glyphCount += 1
            } else if !ExtractionRules.addressDecorationFillers.contains(character) {
                break
            }
            index += 1
        }
        guard glyphCount >= 1, (1...4).contains(index), index < characters.count else {
            return nil
        }
        guard characters[index].isWhitespace else {
            return nil
        }
        var end = index
        while end < characters.count, characters[end].isWhitespace {
            end += 1
        }
        return end < characters.count ? end : nil
    }

    // 页脚只容许两枚重复的小写装饰字，且要求同列、等序的邮箱与网址。
    private func decoratedFooter(_ source: SourceLine) -> ValueSpan? {
        guard let i = sourceLines.firstIndex(where: { $0.line.index == source.line.index }), i >= 2,
              let end = source.working.firstIndex(where: { $0.isWhitespace }) else { return nil }
        let prefix = source.working[..<end]
        guard prefix.count == 2, prefix.first == prefix.last, let glyph = prefix.first,
              glyph.isLowercase, ExtractionRules.addressDecorationFillers.contains(glyph),
              let span = makeSpan(source, start: prefix.count, end: source.working.count),
              isIsolatedCityLine(span.workingText, line: source.line) else { return nil }
        let mail = sourceLines[i - 2], site = sourceLines[i - 1]
        guard !emailRanges(in: mail.working).isEmpty, !websiteRanges(in: site.working).isEmpty,
              !site.working.contains("@"), let a = mail.line.boundingBox, let b = site.line.boundingBox,
              let c = source.line.boundingBox, abs(a.x - c.x) <= 0.055, abs(b.x - c.x) <= 0.055,
              a.y < b.y, b.y < c.y, b.y - a.y <= 0.16, c.y - b.y <= 0.16 else { return nil }
        return span
    }

    /// B23：未标注行的地址候选。先去伪影后判强地址，再退回整行强地址，最后才考虑孤立城市。
    private func unlabeledAddressSpan(_ source: SourceLine) -> ValueSpan? {
        if let span = decoratedFooter(source) { return span }
        let fullEnd = source.working.count
        if let start = leadingDecorationEnd(in: source.working),
           let span = makeSpan(source, start: start, end: fullEnd),
           isStrongAddressLine(span.workingText) {
            return span
        }
        if isUnlabeledAddressStart(source.working) {
            return makeSpan(source, start: 0, end: fullEnd)
        }
        if let start = leadingDecorationEnd(in: source.working),
           let span = makeSpan(source, start: start, end: fullEnd),
           isIsolatedCityLine(span.workingText, line: source.line) {
            return span
        }
        if isIsolatedCityLine(source.working, line: source.line) {
            return makeSpan(source, start: 0, end: fullEnd)
        }
        return nil
    }

    /// B23：纯城市行。只在同栏底部、单 token、首字母大写、至少 4 个字母、无数字、
    /// 不含公司/职位关键词、不像姓名且行框可用时成立；几何缺失一律回退基线。
    private func isIsolatedCityLine(_ text: String, line: OCRTextLine) -> Bool {
        guard layoutMode == .full, layout.isGeometryAvailable, let box = line.boundingBox else {
            return false
        }
        guard box.y >= 0.55, box.x <= 0.45 else {
            return false
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !containsDigit(trimmed), !trimmed.isEmpty else {
            return false
        }
        let words = trimmed.split(whereSeparator: { $0.isWhitespace })
        guard words.count == 1, let word = words.first, word.count >= 4 else {
            return false
        }
        guard word.first?.isUppercase == true, word.allSatisfy({ $0.isLetter }) else {
            return false
        }
        guard !containsAnyKeyword(
            trimmed.lowercased(),
            ExtractionRules.companyKeywords + ExtractionRules.jobKeywords + ExtractionRules.addressKeywords
        ) else {
            return false
        }
        return !isNameLike(trimmed)
    }

    /// 无门牌号也可成立的强地址行：行政后缀组合、行政+街道、拉丁街道短语或 City, ST。
    private func isStrongAddressLine(_ text: String) -> Bool {
        let lower = text.lowercased()
        let adminCount = ExtractionRules.addressAdminSuffixes.filter { lower.contains($0) }.count
        if adminCount >= 2 {
            return true
        }
        let streetCount = ExtractionRules.addressStreetSuffixes.filter { lower.contains($0) }.count
        if adminCount >= 1, streetCount >= 1 {
            return true
        }
        if isLatinAddressLine(text) {
            return true
        }
        return !matches(
            pattern: "^[A-Z][A-Za-z.'-]+(?: [A-Z][A-Za-z.'-]+)*,\\s*[A-Z]{2}$",
            in: text
        ).isEmpty
    }

    /// 有数字时的保守起始：必须带街道名（路/街/道/巷）或拉丁街道词；楼/室/号单独不算。
    private func isStreetAnchoredAddress(_ text: String) -> Bool {
        guard containsDigit(text) else {
            return false
        }
        let lower = text.lowercased()
        if ["路", "街", "道", "巷"].contains(where: { lower.contains($0) }) {
            return true
        }
        return ExtractionRules.latinStreetWords.contains { containsWord(lower, $0) }
    }

    private func isLatinAddressLine(_ text: String) -> Bool {
        let lower = text.lowercased()
        guard ExtractionRules.latinStreetWords.contains(where: { containsWord(lower, $0) }) else {
            return false
        }
        let wordCount = text.split(whereSeparator: { $0.isWhitespace }).count
        return containsDigit(text) || wordCount >= 4
    }

    /// 续行：同栏直接相邻、无令牌、不是新字段、不像姓名/公司/职位，且具备地址或续行线索。
    private func canContinueAddress(
        from previousIndex: Int,
        to line: OCRTextLine,
        text: String,
        hasToken: Bool
    ) -> Bool {
        guard !hasToken, !labeledLineIndices.contains(line.index), !isNameLike(text) else {
            return false
        }
        guard !containsAnyKeyword(
            text.lowercased(),
            ExtractionRules.companyKeywords + ExtractionRules.jobKeywords
        ) else {
            return false
        }
        guard isAddressLike(text) || isStrongAddressLine(text) else {
            return false
        }
        return isSameColumnAdjacent(previousIndex, line)
    }

    /// 同栏直接相邻；几何不可用时退回行号差 1。
    private func isSameColumnAdjacent(_ first: Int, _ second: OCRTextLine) -> Bool {
        if layoutMode == .full,
           layout.isGeometryAvailable,
           layout.isUsable(first),
           layout.isUsable(second.index) {
            return layout.sharesColumn(first, second.index)
                && layout.isDirectlyAdjacent(first, second.index)
        }
        return abs(first - second.index) == 1
    }

    /// 断行网址：上一行整行是不完整片段，下一行整行是续段，同栏直接相邻且拼合后完整。
    private func websiteJoinCandidate(
        previous: SourceLine,
        current: SourceLine
    ) -> (text: String, evidence: [ExtractionEvidence])? {
        guard !labeledLineIndices.contains(previous.line.index),
              !labeledLineIndices.contains(current.line.index) else {
            return nil
        }
        let left = previous.working.trimmingCharacters(in: .whitespacesAndNewlines)
        let right = current.working.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isWebsitePrefixFragment(left), isWebsiteContinuation(right) else {
            return nil
        }
        // B23：下一行本身已是完整网址时是独立值，不是断行续段，禁止跨行拼接。
        guard websiteRanges(in: right).isEmpty else {
            return nil
        }
        let combined = left + right
        guard emailRanges(in: combined).isEmpty,
              let range = websiteRanges(in: combined).first else {
            return nil
        }
        let offsets = Self.offsets(of: range, in: combined)
        guard offsets.start == 0, offsets.end == combined.count else {
            return nil
        }
        guard isSameColumnAdjacent(previous.line.index, current.line),
              let leftSpan = makeSpan(previous, start: 0, end: previous.working.count, preservingTrailingSlash: true),
              let rightSpan = makeSpan(current, start: 0, end: current.working.count, preservingTrailingSlash: true) else {
            return nil
        }
        return (combined, [leftSpan.evidence(), rightSpan.evidence()])
    }

    private func isWebsitePrefixFragment(_ text: String) -> Bool {
        guard !text.isEmpty, websiteRanges(in: text).isEmpty else {
            return false
        }
        return !matches(
            pattern: "(?i)^(?:https?://[A-Za-z0-9.\\-]*|(?:[A-Za-z0-9\\-]+\\.)+[A-Za-z0-9\\-]*|[A-Za-z0-9\\-]+\\.)$",
            in: text
        ).isEmpty
    }

    private func isWebsiteContinuation(_ text: String) -> Bool {
        guard !text.isEmpty, !text.contains(where: { $0.isWhitespace }) else {
            return false
        }
        guard !containsAnyKeyword(
            text.lowercased(),
            ExtractionRules.companyKeywords + ExtractionRules.jobKeywords
        ) else {
            return false
        }
        return !matches(
            pattern: "(?i)^[A-Za-z0-9][A-Za-z0-9\\-]*(?:\\.[A-Za-z0-9\\-]+)*(?:[/?#][^\\s]*)?$",
            in: text
        ).isEmpty
    }

    private func containsDigit(_ text: String) -> Bool {
        // 只认 ASCII 数字：中日韩汉字里的「三」「四」也满足 Character.isNumber，
        // 若用 isNumber 会把「张三」「李四」这类姓名误判为含数字。
        text.contains { isASCIIDigit($0) }
    }

    private func isASCIIDigit(_ character: Character) -> Bool {
        character.isASCII && character.isNumber
    }

    private func isNameLike(_ text: String) -> Bool {
        let normalized = TextNormalization.general(text)
        guard !normalized.isEmpty, normalized.count <= 40, !containsDigit(normalized) else {
            return false
        }
        if containsCJK(normalized) {
            let compact = normalized.replacingOccurrences(of: " ", with: "")
            guard (2...6).contains(compact.count), compact.allSatisfy({ isCJK($0) || $0 == "·" }) else {
                return false
            }
            return !containsAnyKeyword(
                compact.lowercased(),
                ExtractionRules.companyKeywords + ExtractionRules.jobKeywords + ExtractionRules.addressKeywords
            )
        }
        let words = normalized.split(separator: " ").map(String.init)
        guard (2...3).contains(words.count) else {
            return false
        }
        for word in words {
            guard word.first?.isUppercase == true else {
                return false
            }
            guard word.allSatisfy({ $0.isLetter || $0 == "." || $0 == "-" || $0 == "'" }) else {
                return false
            }
        }
        return !containsAnyKeyword(normalized.lowercased(), ExtractionRules.companyKeywords + ExtractionRules.jobKeywords)
    }

    private func containsCJK(_ text: String) -> Bool {
        text.contains { isCJK($0) }
    }

    private func isCJK(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) || (0x3400...0x4DBF).contains(scalar.value)
        }
    }

    private func containsAnyKeyword(_ text: String, _ keywords: [String]) -> Bool {
        keywords.contains { keyword in
            keyword.unicodeScalars.allSatisfy({ $0.isASCII })
                ? containsWord(text, keyword)
                : text.contains(keyword)
        }
    }

    private func containsWord(_ text: String, _ word: String) -> Bool {
        let pattern = "(?<![A-Za-z])" + NSRegularExpression.escapedPattern(for: word) + "(?![A-Za-z])"
        guard let expression = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return false
        }
        let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return expression.firstMatch(in: text, range: fullRange) != nil
    }
}
