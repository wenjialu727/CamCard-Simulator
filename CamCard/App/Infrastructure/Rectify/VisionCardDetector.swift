import Foundation
import Vision

/// Vision 检测：输入已归正的正向图像，输出左上原点的归一化四角。
///
/// Vision 的归一化坐标原点在左下，这里**只在适配器内翻转一次**；Domain 与界面一律使用左上原点。
final class VisionCardDetector: CardDetecting {

    private let queue = DispatchQueue(label: "com.camcard.vision.detect", qos: .userInitiated)

    func detect(in request: RectifyRequest, completion: @escaping (Result<CardQuad?, Error>) -> Void) {
        let data = request.image.encodedData
        let orientation = request.image.exifOrientation
        let steps = request.rotation.steps

        queue.async {
            let result: Result<CardQuad?, Error> = Self.run(data: data, orientation: orientation, steps: steps)
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    private static func run(data: Data, orientation: ExifOrientation, steps: Int) -> Result<CardQuad?, Error> {
        do {
            let upright = try UprightImageDecoder.image(from: data, orientation: orientation, rotationSteps: steps)
            let handler = VNImageRequestHandler(cgImage: upright, orientation: .up, options: [:])

            let request = VNDetectRectanglesRequest()
            request.maximumObservations = 1
            request.minimumConfidence = 0.6
            request.minimumAspectRatio = 0.3
            request.minimumSize = 0.2
            request.quadratureTolerance = 30

            try handler.perform([request])

            guard let observation = request.results?.first else {
                return .success(nil)
            }

            let points = [
                observation.topLeft,
                observation.topRight,
                observation.bottomRight,
                observation.bottomLeft
            ].map { point in
                NormalizedPoint(x: Double(point.x), y: Double(1 - point.y))
            }

            let quad = try CardQuad.normalized(from: points)
            guard quad.omittedBand != nil else { return .success(quad) }
            // A dark header can look like the outside of the card. Inspect only a
            // suspicious result. Never forward this preliminary text to the parser.
            let probe = VNRecognizeTextRequest()
            probe.recognitionLevel = .accurate
            probe.recognitionLanguages = ["zh-Hans", "en-US"]
            probe.usesLanguageCorrection = false
            probe.revision = VNRecognizeTextRequestRevision3
            do {
                try handler.perform([probe])
            } catch {
                // The optional guard must not turn a valid detection into a failure.
                return .success(quad)
            }
            let boxes = (probe.results ?? []).compactMap { observation -> CGRect? in
                guard let text = observation.topCandidates(1).first,
                      text.confidence >= 0.45, text.string.count >= 2 else { return nil }
                let box = observation.boundingBox
                return CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
            }
            return .success(quad.preservingText(in: boxes))
        } catch {
            return .failure(error)
        }
    }
}
