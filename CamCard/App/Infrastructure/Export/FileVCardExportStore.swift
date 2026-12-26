import Foundation

/// 真实临时文件实现：每次导出一个唯一子目录，文件名净化且不含内部 ID。
public final class FileVCardExportStore: VCardExportStoring {

    private let fileStore: CardFileStore
    private let baseDirectory: URL
    private let makeDirectoryName: () -> String

    public init(
        baseDirectory: URL? = nil,
        fileStore: CardFileStore = FileSystemCardFileStore(),
        makeDirectoryName: @escaping () -> String = { UUID().uuidString }
    ) {
        self.baseDirectory = baseDirectory ?? FileManager.default.temporaryDirectory
        self.fileStore = fileStore
        self.makeDirectoryName = makeDirectoryName
    }

    public func writeTemporaryVCard(_ data: Data, contactName: String) throws -> URL {
        let directory = baseDirectory
            .appendingPathComponent("CamCardExport", isDirectory: true)
            .appendingPathComponent(makeDirectoryName(), isDirectory: true)
        let url = directory.appendingPathComponent(Self.fileName(for: contactName), isDirectory: false)
        do {
            try fileStore.createDirectory(at: directory)
            try fileStore.writeAtomically(data, to: url)
            return url
        } catch {
            throw VCardExportError.writeFailed(reason: Self.describe(error))
        }
    }

    public func removeTemporaryVCard(at url: URL) throws {
        guard fileStore.fileExists(at: url) else {
            return
        }
        do {
            try fileStore.removeItem(at: url)
        } catch {
            throw VCardExportError.cleanupFailed(reason: Self.describe(error))
        }
        // 子目录只在为空时清理；目录清理失败不影响已删除的导出文件。
        let directory = url.deletingLastPathComponent()
        if let remaining = try? fileStore.contentsOfDirectory(at: directory), remaining.isEmpty {
            try? fileStore.removeItem(at: directory)
        }
    }

    /// 供测试直接核对：路径分隔符、控制字符与结尾点/空格被替换，不含内部 ID。
    public static func fileName(for contactName: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|")
            .union(.controlCharacters)
        let cleanedScalars = contactName.unicodeScalars.map { scalar -> String in
            invalid.contains(scalar) ? "-" : String(scalar)
        }
        var base = cleanedScalars.joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix(".") || base.hasSuffix(" ") {
            base.removeLast()
        }
        if base.isEmpty {
            base = "名片"
        }
        if base.count > 60 {
            base = String(base.prefix(60))
        }
        return "名片-\(base).vcf"
    }

    private static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            return text
        }
        return (error as NSError).localizedDescription
    }
}
