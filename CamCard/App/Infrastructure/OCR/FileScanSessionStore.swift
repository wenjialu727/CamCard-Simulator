import Foundation

/// 扫描会话临时存储：原图、处理图、识别原文证据与抽取结果，按会话目录组织。
/// 位于临时目录，由识别/抽取会话持有；结束或返回校正时按会话 ID 清理。
final class FileScanSessionStore: ScanSessionStoring, ExtractionArchiving {

    private let rootURL: URL
    private let fileManager: FileManager

    init(
        rootURL: URL = FileManager.default.temporaryDirectory.appendingPathComponent("CamCardScan", isDirectory: true),
        fileManager: FileManager = .default
    ) {
        self.rootURL = rootURL
        self.fileManager = fileManager
    }

    private func directory(for sessionID: UUID) -> URL {
        rootURL.appendingPathComponent(sessionID.uuidString, isDirectory: true)
    }

    private func originalURL(for sessionID: UUID) -> URL {
        directory(for: sessionID).appendingPathComponent("original.data", isDirectory: false)
    }

    private func processedURL(for sessionID: UUID) -> URL {
        directory(for: sessionID).appendingPathComponent("processed.jpg", isDirectory: false)
    }

    private func evidenceURL(for sessionID: UUID) -> URL {
        directory(for: sessionID).appendingPathComponent("ocr.json", isDirectory: false)
    }

    private func extractionURL(for sessionID: UUID) -> URL {
        directory(for: sessionID).appendingPathComponent("extraction.json", isDirectory: false)
    }

    func storeScan(_ input: RecognizeInput) throws -> URL {
        do {
            let directory = directory(for: input.sessionID)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try input.originalImageData.write(to: originalURL(for: input.sessionID), options: .atomic)
#if DEBUG
            if UITestB25WriteFault.consume(.sessionImage) {
                throw OCRIssue.archiveFailed(message: "B25 注入：处理图临时写入失败")
            }
#endif
            try input.processedImageData.write(to: processedURL(for: input.sessionID), options: .atomic)
            return directory
        } catch {
            throw OCRIssue.archiveFailed(message: (error as NSError).localizedDescription)
        }
    }

    func readOriginal(sessionID: UUID) -> Data? {
        try? Data(contentsOf: originalURL(for: sessionID))
    }

    func readProcessed(sessionID: UUID) -> Data? {
        try? Data(contentsOf: processedURL(for: sessionID))
    }

    func storeEvidence(_ evidence: OCRRawEvidence, sessionID: UUID) throws -> URL {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(evidence)
            try fileManager.createDirectory(at: directory(for: sessionID), withIntermediateDirectories: true)
            let url = evidenceURL(for: sessionID)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            throw OCRIssue.archiveFailed(message: (error as NSError).localizedDescription)
        }
    }

    func readEvidence(sessionID: UUID) -> OCRRawEvidence? {
        guard let data = try? Data(contentsOf: evidenceURL(for: sessionID)) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(OCRRawEvidence.self, from: data)
    }

    func removeEvidence(sessionID: UUID) {
        try? fileManager.removeItem(at: evidenceURL(for: sessionID))
    }

    // MARK: 抽取结果（ExtractionArchiving）

    func storeExtraction(_ extraction: ContactExtraction, sessionID: UUID) throws -> URL {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let data = try encoder.encode(extraction)
            try fileManager.createDirectory(at: directory(for: sessionID), withIntermediateDirectories: true)
            let url = extractionURL(for: sessionID)
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            throw ExtractionIssue.archiveFailed(message: (error as NSError).localizedDescription)
        }
    }

    func readExtraction(sessionID: UUID) -> ContactExtraction? {
        guard let data = try? Data(contentsOf: extractionURL(for: sessionID)) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(ContactExtraction.self, from: data)
    }

    func removeExtraction(sessionID: UUID) {
        try? fileManager.removeItem(at: extractionURL(for: sessionID))
    }

    func remove(sessionID: UUID) {
        try? fileManager.removeItem(at: directory(for: sessionID))
    }
}
