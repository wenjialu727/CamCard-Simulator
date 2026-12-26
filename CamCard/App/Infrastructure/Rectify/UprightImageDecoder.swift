import CoreGraphics
import CoreImage
import Foundation
import ImageIO

/// 把「存储像素 + EXIF 方向 + 手动旋转」归正成一件正向 CGImage。
///
/// 这里是**唯一**执行方向变换的地方：检测、显示、渲染都用它的输出，后续环节不得再旋转或镜像。
/// 使用 Core Image 的 `oriented(forExifOrientation:)` 完成 EXIF 解释，避免手写 8 种翻转变换出错。
enum UprightImageDecoder {

    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    static func image(
        from data: Data,
        orientation: ExifOrientation,
        rotationSteps: Int = 0
    ) throws -> CGImage {
        guard !data.isEmpty else {
            throw RectifyIssue.decodeFailed
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let raw = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw RectifyIssue.decodeFailed
        }

        var image = CIImage(cgImage: raw).oriented(forExifOrientation: Int32(orientation.rawValue))

        let steps = ((rotationSteps % 4) + 4) % 4
        if steps > 0 {
            // 手动旋转：右转 90° 一次；连续调用即累计。
            for _ in 0..<steps {
                image = image.oriented(.right)
            }
        }

        guard let rendered = context.createCGImage(image, from: image.extent) else {
            throw RectifyIssue.decodeFailed
        }
        return rendered
    }
}
