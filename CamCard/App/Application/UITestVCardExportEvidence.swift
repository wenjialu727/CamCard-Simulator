#if DEBUG
import Foundation

/// B22：只在显式 UI 测试开关下复制生产导出文件；Release 编译不包含本类型。
enum UITestVCardExportEvidence {

    private static let directoryName = "B22ExportEvidence"
    private static let snapshotName = "shared.vcf"
    private static let manifestName = "manifest.json"

    static func captureIfRequested(cardID: CardID, sourceURL: URL) throws {
        guard let directory = try requestedDirectory() else {
            return
        }
        _ = try capture(cardID: cardID, sourceURL: sourceURL, directory: directory)
    }

    static func recordCleanupIfRequested(cardID: CardID, sourceURL: URL) throws {
        guard let directory = try requestedDirectory() else {
            return
        }
        try recordCleanup(cardID: cardID, sourceURL: sourceURL, directory: directory)
    }

    @discardableResult
    static func capture(cardID: CardID, sourceURL: URL, directory: URL) throws -> URL {
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: directory.path) {
            try fileManager.removeItem(at: directory)
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let snapshot = directory.appendingPathComponent(snapshotName)
        try Data(contentsOf: sourceURL).write(to: snapshot, options: .atomic)
        let manifest: [String: Any] = [
            "cardID": cardID.rawValue.uuidString,
            "sourcePath": sourceURL.path,
            "snapshotFile": snapshotName,
            "capturedAt": ISO8601DateFormatter().string(from: Date()),
            "temporaryFileExistsAfterCleanup": NSNull()
        ]
        try writeManifest(manifest, to: directory)
        return snapshot
    }

    static func recordCleanup(cardID: CardID, sourceURL: URL, directory: URL) throws {
        let manifestURL = directory.appendingPathComponent(manifestName)
        let data = try Data(contentsOf: manifestURL)
        guard var manifest = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              manifest["cardID"] as? String == cardID.rawValue.uuidString,
              manifest["sourcePath"] as? String == sourceURL.path else {
            throw EvidenceError.manifestMismatch
        }
        manifest["temporaryFileExistsAfterCleanup"] = FileManager.default.fileExists(atPath: sourceURL.path)
        try writeManifest(manifest, to: directory)
    }

    private static func requestedDirectory() throws -> URL? {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-CamCardUITestRoot"),
              arguments.contains("-CamCardUITestExportEvidence") else {
            return nil
        }
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return base
            .appendingPathComponent("CamCardUITests", isDirectory: true)
            .appendingPathComponent(directoryName, isDirectory: true)
    }

    private static func writeManifest(_ manifest: [String: Any], to directory: URL) throws {
        let data = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: directory.appendingPathComponent(manifestName), options: .atomic)
    }

    private enum EvidenceError: LocalizedError {
        case manifestMismatch

        var errorDescription: String? {
            "导出取证清单与本次名片或临时文件不一致。"
        }
    }
}
#endif
