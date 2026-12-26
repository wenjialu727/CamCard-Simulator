import Foundation
import ImageIO
import Vision

/// Vision 文本识别：输入 B07 已归正的处理图字节，输出逐行原文与左上原点坐标。
///
/// 处理图已是正向 JPEG，这里**不再应用 EXIF 方向或旋转**；Vision 的原点在左下，只在适配器内翻转一次。
final class VisionTextRecognizer: TextRecognizing {

    private let queue = DispatchQueue(label: "com.camcard.vision.ocr", qos: .userInitiated)

    func recognize(
        _ request: OCRRequest,
        completion: @escaping (Result<OCRRecognitionOutput, Error>) -> Void
    ) -> OCRTaskCancelling {
        let task = VisionOCRTask()
        queue.async {
            guard !task.isCancelled else {
                DispatchQueue.main.async {
                    completion(.failure(OCRIssue.recognitionFailed(message: "识别已取消。")))
                }
                return
            }
            let result = Self.run(request: request, task: task)
            DispatchQueue.main.async {
                completion(result)
            }
        }
        return task
    }

    private static func run(request: OCRRequest, task: VisionOCRTask) -> Result<OCRRecognitionOutput, Error> {
        let started = Date()
        do {
            guard let source = CGImageSourceCreateWithData(request.imageData as CFData, nil),
                  let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw OCRIssue.decodeFailed
            }
            guard !task.isCancelled else {
                throw OCRIssue.recognitionFailed(message: "识别已取消。")
            }

            let settings = request.settings
            let revision = settings.revision ?? VNRecognizeTextRequestRevision3
            let level = settings.recognitionLevel.visionLevel
            let supported = try VNRecognizeTextRequest.supportedRecognitionLanguages(for: level, revision: revision)
            let effectiveLanguages = settings.languages.filter { supported.contains($0) }
            guard !effectiveLanguages.isEmpty else {
                throw OCRIssue.recognitionFailed(message: "此设备不支持请求的中英文识别语言。")
            }

            let textRequest = VNRecognizeTextRequest()
            textRequest.recognitionLevel = level
            textRequest.usesLanguageCorrection = settings.usesLanguageCorrection
            textRequest.recognitionLanguages = effectiveLanguages
            textRequest.revision = revision
            if let progress = request.progress {
                // Vision 的真实进度；取消与迟到过滤由状态机按 generation 处理。
                textRequest.progressHandler = { _, fraction, _ in
                    progress(Double(fraction))
                }
            }
            task.attach(textRequest)

            let handler = VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:])
            try handler.perform([textRequest])

            guard !task.isCancelled else {
                throw OCRIssue.recognitionFailed(message: "识别已取消。")
            }

            var lines: [OCRTextLine] = []
            for observation in textRequest.results ?? [] {
                guard let candidate = observation.topCandidates(1).first else {
                    continue
                }
                let box = observation.boundingBox
                let boundingBox = OCRBoundingBox(
                    x: Double(box.origin.x),
                    y: Double(1 - box.origin.y - box.size.height),
                    width: Double(box.size.width),
                    height: Double(box.size.height)
                )
                lines.append(
                    OCRTextLine(
                        index: lines.count,
                        text: candidate.string,
                        confidence: Double(candidate.confidence),
                        boundingBox: boundingBox
                    )
                )
            }

            let duration = Int((Date().timeIntervalSince(started) * 1000).rounded())
            let configuration = OCRConfiguration(
                requestedLanguages: settings.languages,
                effectiveLanguages: effectiveLanguages,
                recognitionLevel: settings.recognitionLevel,
                usesLanguageCorrection: settings.usesLanguageCorrection,
                revision: revision
            )
            return .success(
                OCRRecognitionOutput(
                    configuration: configuration,
                    lines: lines,
                    durationMilliseconds: duration
                )
            )
        } catch {
            if let issue = error as? OCRIssue {
                return .failure(issue)
            }
            return .failure(OCRIssue.recognitionFailed(message: (error as NSError).localizedDescription))
        }
    }
}

private extension OCRRecognitionLevel {

    var visionLevel: VNRequestTextRecognitionLevel {
        switch self {
        case .accurate:
            return .accurate
        case .fast:
            return .fast
        }
    }
}

/// 底层请求取消令牌：先置标记，再取消已创建的 Vision 请求。
final class VisionOCRTask: OCRTaskCancelling {

    private let lock = NSLock()
    private var cancelled = false
    private var request: VNRecognizeTextRequest?

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    func attach(_ request: VNRecognizeTextRequest) {
        lock.lock()
        self.request = request
        let alreadyCancelled = cancelled
        lock.unlock()
        if alreadyCancelled {
            request.cancel()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let current = request
        lock.unlock()
        current?.cancel()
    }
}
