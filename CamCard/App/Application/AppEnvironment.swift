import Foundation

/// 依赖装配：全 App 共享同一个仓库实例，持久根位于 Application Support。
public struct AppEnvironment {

    public let rootURL: URL
    public let repository: CardRepository
    /// B10 旧 `Reviews` 轨迹：现在只作为兼容读取与清理来源，新写入改为内联信封。
    public let reviewArchive: VerificationArchiving

    public init(rootURL: URL, fileStore: CardFileStore = FileSystemCardFileStore()) {
        let reviewArchive = FileVerificationArchive(rootURL: rootURL, fileStore: fileStore)
        self.rootURL = rootURL
        self.reviewArchive = reviewArchive
        self.repository = FileCardRepository(
            rootURL: rootURL,
            fileStore: fileStore,
            legacyReviewStore: reviewArchive
        )
    }
}

extension AppEnvironment {

    /// `Application Support/CamCard`：不随进程变化的持久根。
    public static func applicationSupportRoot(fileManager: FileManager = .default) throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return base.appendingPathComponent("CamCard", isDirectory: true)
    }

    /// 真实装配。根目录创建失败时抛错，由 App 显示启动错误，不静默改用临时目录。
    public static func live(fileManager: FileManager = .default) throws -> AppEnvironment {
#if DEBUG
        if let testRoot = uiTestRoot(fileManager: fileManager) {
            return AppEnvironment(rootURL: testRoot)
        }
#endif
        let root = try applicationSupportRoot(fileManager: fileManager)
        return AppEnvironment(rootURL: root)
    }

#if DEBUG
    /// B20：仅 Debug 且显式传入 `-CamCardUITestRoot <name>` 时启用隔离测试库。
    /// 同一 name 在 terminate/relaunch 后复用；真实库与其它测试库不受影响。
    private static func uiTestRoot(fileManager: FileManager) -> URL? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-CamCardUITestRoot"),
              index + 1 < arguments.count else {
            return nil
        }
        let name = arguments[index + 1]
        guard !name.isEmpty,
              name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else {
            return nil
        }
        guard let base = try? fileManager.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        ) else {
            return nil
        }
        let root = base
            .appendingPathComponent("CamCardUITests", isDirectory: true)
            .appendingPathComponent(name, isDirectory: true)
        try? fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
#endif
}

/// 后台执行 / 主线程交付的抽象，便于在测试中同步执行。
public protocol ActionDispatching {

    func performInBackground(_ work: @escaping () -> Void)
    func performOnMain(_ work: @escaping () -> Void)
}

public struct MainQueueDispatcher: ActionDispatching {

    public init() {}

    public func performInBackground(_ work: @escaping () -> Void) {
        let box = DispatchBox(closure: work)
        DispatchQueue.global(qos: .userInitiated).async {
            box.closure()
        }
    }

    public func performOnMain(_ work: @escaping () -> Void) {
        let box = DispatchBox(closure: work)
        DispatchQueue.main.async {
            box.closure()
        }
    }
}

/// 保证进队时不触发 Swift 6 的隐式 Sendable 告警；闭包本身仍只在对应队列执行。
private struct DispatchBox<Closure>: @unchecked Sendable {
    let closure: Closure
}

/// Run once before the first scene. Scan drafts are process-local and cannot
/// be resumed across launches. AppEnvironment creation itself never purges files.
enum ExpiredScanCleanup {
    static let atProcessStart: [String] = sweep(in: FileManager.default.temporaryDirectory)

    static func sweep(in temporary: URL, files: FileManager = .default) -> [String] {
        var errors: [String] = []
        func directory(_ url: URL) throws -> Bool {
            let info = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
            return info.isDirectory == true && info.isSymbolicLink == false
        }
        for name in ["CamCardScan", "CamCardRectify"] {
            let root = temporary.appendingPathComponent(name, isDirectory: true)
            do {
                guard try directory(root) else { continue }
                for item in try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
                    guard let id = UUID(uuidString: item.lastPathComponent),
                          id.uuidString == item.lastPathComponent else { continue }
                    do {
                        if try directory(item) { try files.removeItem(at: item) }
                    } catch {
                        errors.append(name + " session " + String((error as NSError).code))
                    }
                }
            } catch CocoaError.fileReadNoSuchFile {
                continue
            } catch {
                errors.append(name + " root " + String((error as NSError).code))
            }
        }
        return errors
    }
}
