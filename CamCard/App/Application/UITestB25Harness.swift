#if DEBUG
import Foundation

/// B25：仅在 Debug 且同时传入 `-CamCardUITestRoot` 与 `-CamCardUITestEvidence` 时启用。
///
/// 证据写在隔离测试库之外（`CamCardUITestsEvidence/<测试库名>/`），包含启动快照、
/// 关键路径事件与注入计数；普通启动不创建目录、不写文件，Release 不含本类型。
enum UITestB25Evidence {

    static let rootArgument = "-CamCardUITestRoot"
    static let evidenceArgument = "-CamCardUITestEvidence"
    static let snapshotArgument = "-CamCardUITestSnapshotOnLaunch"

    static var isEnabled: Bool {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains(evidenceArgument), let root = argumentValue(after: rootArgument) else { return false }
        return validComponent(root)
    }

    private static func validComponent(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
    }

    /// 读取 `flag` 后面紧跟的一个参数值。
    static func argumentValue(after flag: String) -> String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else {
            return nil
        }
        return arguments[index + 1]
    }

    static var directory: URL? {
        guard isEnabled, let name = argumentValue(after: rootArgument), !name.isEmpty else {
            return nil
        }
        guard let base = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else {
            return nil
        }
        let url = base
            .appendingPathComponent("CamCardUITestsEvidence", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// 追加一条事件；自动附带当时的临时扫描/校正会话清单。
    static func event(_ name: String, _ extra: [String: Any] = [:]) {
        guard let directory else {
            return
        }
        var payload = extra
        payload["event"] = name
        payload["at"] = timestamp()
        payload["tempSessions"] = tempSessions()
        appendLine(payload, to: directory.appendingPathComponent("events.jsonl"))
    }

    /// 启动时按 `-CamCardUITestSnapshotOnLaunch <label>` 写一次只读快照。
    static func snapshotIfRequested(rootURL: URL) {
        guard isEnabled,
              let directory,
              let label = argumentValue(after: snapshotArgument),
              validComponent(label) else {
            return
        }
        let payload = snapshot(rootURL: rootURL)
        write(payload, named: "snapshot-\(label).json", in: directory)
    }

    /// 生产持久化结果快照：逐卡身份、来源、字段条目、信封与双图摘要、留档存在性。
    static func snapshot(rootURL: URL) -> [String: Any] {
        let repository = FileCardRepository(rootURL: rootURL)
        let library = (try? repository.snapshot()) ?? CardLibrarySnapshot(cards: [], corrupted: [])
        let cardsDirectory = rootURL.appendingPathComponent("Cards", isDirectory: true)

        var cards: [[String: Any]] = []
        for card in library.cards {
            let uuid = card.id.rawValue.uuidString
            let relativePath = "Cards/\(uuid).json"
            let url = cardsDirectory.appendingPathComponent("\(uuid).json")
            let envelope = try? Data(contentsOf: url)
            var entry: [String: Any] = [
                "id": uuid,
                "source": card.recordSource.rawValue,
                "createdAt": timestamp(card.createdAt),
                "relativePath": relativePath,
                "byteSize": envelope?.count ?? 0,
                "sha256": envelope.map(sha256) ?? "",
                "fieldEntryCount": fieldEntryCount(card),
                "tagCount": card.tags.count,
                "tags": card.tags,
                "notes": card.notes.finalValue ?? "",
                "hasOriginalImage": !(card.images?.originalImage.isEmpty ?? true),
                "hasProcessedImage": !(card.images?.processedImage.isEmpty ?? true),
                "originalSHA256": card.images.map { sha256($0.originalImage) } ?? "",
                "processedSHA256": card.images.map { sha256($0.processedImage) } ?? "",
                "rawTextLength": card.recognition?.rawText.count ?? 0
            ]
            do {
                entry["hasVerificationTrace"] = try repository.verification(cardID: card.id) != nil
            } catch {
                entry["hasVerificationTrace"] = "unreadable"
            }
            cards.append(entry)
        }

        return [
            "label": argumentValue(after: snapshotArgument) ?? "",
            "at": timestamp(),
            "root": rootURL.path,
            "cardCount": library.cards.count,
            "corruptedCount": library.corrupted.count,
            "corrupted": library.corrupted.map { ["identifier": $0.identifier, "reason": $0.reason] },
            "cards": cards,
            "tempSessions": tempSessions()
        ]
    }

    /// 临时目录里本 App 的两类会话目录清单，用于证明「保留会话」与「清理会话」。
    static func tempSessions() -> [String: [String]] {
        var result: [String: [String]] = [:]
        let temporary = FileManager.default.temporaryDirectory
        for name in ["CamCardScan", "CamCardRectify"] {
            let directory = temporary.appendingPathComponent(name, isDirectory: true)
            let items = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            result[name] = items.sorted()
        }
        return result
    }

    static func sha256(_ data: Data) -> String {
        UITestB25Digest.hexDigest(of: data)
    }

    private static func fieldEntryCount(_ card: BusinessCard) -> Int {
        let singles = [card.name, card.company, card.jobTitle, card.website, card.address, card.notes]
        let multi = card.mobile.count + card.phone.count + card.fax.count + card.email.count
        return singles.filter { !$0.isBlank }.count + multi
    }

    private static func timestamp(_ date: Date = Date()) -> String {
        ISO8601DateFormatter().string(from: date)
    }

    private static func appendLine(_ payload: [String: Any], to url: URL) {
        guard let line = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]) else {
            return
        }
        var combined = (try? Data(contentsOf: url)) ?? Data()
        combined.append(line)
        combined.append(0x0A)
        try? combined.write(to: url, options: .atomic)
    }

    private static func write(_ payload: [String: Any], named name: String, in directory: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) else {
            return
        }
        try? data.write(to: directory.appendingPathComponent(name), options: .atomic)
    }
}

/// B25：一次性写失败注入，只作用于真实 I/O 边界；每个进程最多触发一次。
enum UITestB25WriteFault {

    enum Point: String {
        case sessionImage = "session-image"
        case cardEnvelope = "card-envelope"
    }

    static let flag = "-CamCardUITestFailWrite"

    private static let lock = NSLock()
    private static var consumedPoints: Set<String> = []

    /// 返回 true 表示本次写入必须失败；普通启动与 Release 永远返回 false。
    static func consume(_ point: Point) -> Bool {
        guard UITestB25Evidence.isEnabled,
              UITestB25Evidence.argumentValue(after: flag) == point.rawValue else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        guard !consumedPoints.contains(point.rawValue) else {
            return false
        }
        consumedPoints.insert(point.rawValue)
        UITestB25Evidence.event("injection-triggered", ["point": point.rawValue, "reachedWritePoint": true])
        return true
    }
}

/// B25：夹具种类；`alternate` 使用尺寸不同的另一张虚构卡，便于断言「未被覆盖」。
enum UITestB25FixtureVariant: Equatable {
    case primary
    case alternate
}

/// B25：采集页的确定性调试入口，只在显式开关下显示。
enum UITestB25CaptureHarness {

    static let holdLateImportFlag = "-CamCardUITestHoldLateImport"
    static let photoFailureOnceFlag = "-CamCardUITestFailPickedImageOnce"

    private static var heldImport: (() -> Void)?
    private static var heldCount = 0
    private static var releasedCount = 0
    private static var consumedPhotoFailure = false

    static var isLateImportEnabled: Bool {
        UITestB25Evidence.isEnabled && ProcessInfo.processInfo.arguments.contains(holdLateImportFlag)
    }

    static var isPhotoFailureEnabled: Bool {
        UITestB25Evidence.isEnabled && ProcessInfo.processInfo.arguments.contains(photoFailureOnceFlag)
    }

    static var showsPanel: Bool {
        isLateImportEnabled || isPhotoFailureEnabled
    }

    /// 面板状态文本：同时是迟到回调确实执行的界面证据。
    static var stateDescription: String {
        "held=\(heldCount) released=\(releasedCount) pending=\(heldImport == nil ? 0 : 1)"
    }

    static var hasHeldImport: Bool {
        heldImport != nil
    }

    /// 持有一次导入回调，等待显式释放；用于可控屏障，不依赖固定睡眠。
    static func hold(_ work: @escaping () -> Void) {
        heldImport = work
        heldCount += 1
        UITestB25Evidence.event("late-import-held")
    }

    static func release() {
        guard let work = heldImport else {
            return
        }
        heldImport = nil
        releasedCount += 1
        UITestB25Evidence.event("late-import-released", ["releasedCount": releasedCount])
        work()
    }

    /// 所选图片读取失败只注入一次。
    static func consumePhotoFailureOnce() -> Bool {
        guard isPhotoFailureEnabled, !consumedPhotoFailure else {
            return false
        }
        consumedPhotoFailure = true
        UITestB25Evidence.event("photo-read-failure-injected")
        return true
    }
}

/// 纯 Swift SHA-256：不依赖 CryptoKit，保证 iOS 与 Linux `swift test` 编译同一份取证代码。
enum UITestB25Digest {

    private static let constants: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
    ]

    private static let initialHash: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
    ]

    static func hexDigest(of data: Data) -> String {
        var message = [UInt8](data)
        let bitLength = UInt64(message.count) * 8
        message.append(0x80)
        while message.count % 64 != 56 {
            message.append(0)
        }
        for shift in stride(from: 56, through: 0, by: -8) {
            message.append(UInt8((bitLength >> UInt64(shift)) & 0xff))
        }

        var hash = initialHash
        var word = [UInt32](repeating: 0, count: 64)
        var offset = 0
        while offset < message.count {
            for index in 0..<16 {
                let base = offset + index * 4
                word[index] = (UInt32(message[base]) << 24)
                    | (UInt32(message[base + 1]) << 16)
                    | (UInt32(message[base + 2]) << 8)
                    | UInt32(message[base + 3])
            }
            for index in 16..<64 {
                let s0 = rotate(word[index - 15], 7) ^ rotate(word[index - 15], 18) ^ (word[index - 15] >> 3)
                let s1 = rotate(word[index - 2], 17) ^ rotate(word[index - 2], 19) ^ (word[index - 2] >> 10)
                word[index] = word[index - 16] &+ s0 &+ word[index - 7] &+ s1
            }

            var a = hash[0]
            var b = hash[1]
            var c = hash[2]
            var d = hash[3]
            var e = hash[4]
            var f = hash[5]
            var g = hash[6]
            var h = hash[7]

            for index in 0..<64 {
                let s1 = rotate(e, 6) ^ rotate(e, 11) ^ rotate(e, 25)
                let choice = (e & f) ^ (~e & g)
                let temp1 = h &+ s1 &+ choice &+ constants[index] &+ word[index]
                let s0 = rotate(a, 2) ^ rotate(a, 13) ^ rotate(a, 22)
                let majority = (a & b) ^ (a & c) ^ (b & c)
                let temp2 = s0 &+ majority
                h = g
                g = f
                f = e
                e = d &+ temp1
                d = c
                c = b
                b = a
                a = temp1 &+ temp2
            }

            hash[0] = hash[0] &+ a
            hash[1] = hash[1] &+ b
            hash[2] = hash[2] &+ c
            hash[3] = hash[3] &+ d
            hash[4] = hash[4] &+ e
            hash[5] = hash[5] &+ f
            hash[6] = hash[6] &+ g
            hash[7] = hash[7] &+ h
            offset += 64
        }

        return hash.map { String(format: "%08x", $0) }.joined()
    }

    private static func rotate(_ value: UInt32, _ amount: UInt32) -> UInt32 {
        (value >> amount) | (value << (32 - amount))
    }
}
#endif
