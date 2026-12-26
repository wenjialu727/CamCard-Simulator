import Foundation

/// 文件级存储抽象：便于测试注入读写失败，而不必依赖修改目录权限。
public protocol CardFileStore {

    func createDirectory(at url: URL) throws
    func readData(at url: URL) throws -> Data
    /// 原子写入：先写同目录临时文件，再原子替换目标文件。
    func writeAtomically(_ data: Data, to url: URL) throws
    func removeItem(at url: URL) throws
    func fileExists(at url: URL) -> Bool
    func contentsOfDirectory(at url: URL) throws -> [URL]
}

/// 真实文件系统实现，仅此一处做文件 I/O。
public struct FileSystemCardFileStore: CardFileStore {

    private let fileManager: FileManager

    public init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
    }

    public func createDirectory(at url: URL) throws {
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
    }

    public func readData(at url: URL) throws -> Data {
        try Data(contentsOf: url)
    }

    public func writeAtomically(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        // 提交点：在目标同目录写临时文件后 rename 替换。
        // 不用 FileManager.replaceItemAt：Linux（swift-corelibs-foundation）上它抛
        // NSCocoaErrorDomain#4「文件不存在」，而 Data 的 .atomic 写入在两平台都由
        // 「同目录临时文件 + rename」实现，语义一致且不会先删旧文件。
        try data.write(to: url, options: .atomic)
    }

    public func removeItem(at url: URL) throws {
        try fileManager.removeItem(at: url)
    }

    public func fileExists(at url: URL) -> Bool {
        fileManager.fileExists(atPath: url.path)
    }

    public func contentsOfDirectory(at url: URL) throws -> [URL] {
        try fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
    }
}
