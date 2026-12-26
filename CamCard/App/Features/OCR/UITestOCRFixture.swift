#if DEBUG
import Foundation

/// B22：只替换字段组的引擎输出，后续 FieldExtractor 与 UI 全链仍为生产实现。
enum UITestOCRFixture {

    static func recognizerIfRequested() -> TextRecognizing? {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-CamCardUITestRoot"),
              arguments.contains("-CamCardUITestControlledOCR") else {
            return nil
        }
        return ControlledOCRRecognizer()
    }
}

private struct ControlledOCRRecognizer: TextRecognizing {

    func recognize(
        _ request: OCRRequest,
        completion: @escaping (Result<OCRRecognitionOutput, Error>) -> Void
    ) -> OCRTaskCancelling {
        let texts = [
            "姓名：沈青禾",
            "公司：霁川航线科技有限公司",
            "职位：服务质量分析师",
            "手机：13712345678",
            "手机：13987654321",
            "办公电话：0571-87654321",
            "传真：0571-87654322",
            "邮箱：shen.qinghe@example.net",
            "邮箱：qinghe.work@example.org",
            "地址：浙江省杭州市西湖区云栖路 28 号"
        ]
        let settings = request.settings
        let output = OCRRecognitionOutput(
            configuration: OCRConfiguration(
                requestedLanguages: settings.languages,
                effectiveLanguages: settings.languages,
                recognitionLevel: settings.recognitionLevel,
                usesLanguageCorrection: settings.usesLanguageCorrection,
                revision: settings.revision ?? 3
            ),
            lines: texts.enumerated().map { index, text in
                OCRTextLine(index: index, text: text, confidence: 0.99, boundingBox: nil)
            },
            durationMilliseconds: 0
        )
        completion(.success(output))
        return ControlledOCRToken()
    }
}

private struct ControlledOCRToken: OCRTaskCancelling {
    func cancel() {}
}
#endif
