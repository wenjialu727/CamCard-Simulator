import Foundation

/// 处理图暂存：每次校正一个会话目录，写入、读回、整目录删除。
/// 位于临时目录，系统可回收；本批离开校正页即删除，B08 接手后由保存事务决定长期位置。
final class FileRectifiedImageStore: RectifiedImageStoring {

    private let rootURL: URL
    private let fileManager: FileManager

    init(
        rootURL: URL = FileManager.default.temporaryDirectory.appendingPathComponent("CamCardRectify", isDirectory: true),
        fileManager: FileManager = .default
    ) {
        self.rootURL = rootURL
        self.fileManager = fileManager
    }

    private func directory(for sessionID: UUID) -> URL {
        rootURL.appendingPathComponent(sessionID.uuidString, isDirectory: true)
    }

    private func fileURL(for sessionID: UUID) -> URL {
        directory(for: sessionID).appendingPathComponent("processed.jpg", isDirectory: false)
    }

    func store(_ data: Data, sessionID: UUID) throws -> URL {
        do {
            try fileManager.createDirectory(at: directory(for: sessionID), withIntermediateDirectories: true)
            let url = fileURL(for: sessionID)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            throw RectifyIssue.storeFailed(message: (error as NSError).localizedDescription)
        }
    }

    func read(sessionID: UUID) -> Data? {
        try? Data(contentsOf: fileURL(for: sessionID))
    }

    func remove(sessionID: UUID) {
        try? fileManager.removeItem(at: directory(for: sessionID))
    }
}
