import CoreImage
import Foundation

/// Core Image 透视校正：在正向像素空间按最终四角裁剪；`quad == nil` 时输出整图。
final class CoreImageRectifier: ImageRectifying {

    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    func rectify(_ request: RectifyRequest, quad: CardQuad?) throws -> Data {
        let upright = try UprightImageDecoder.image(
            from: request.image.encodedData,
            orientation: request.image.exifOrientation,
            rotationSteps: request.rotation.steps
        )
        let source = CIImage(cgImage: upright)
        let extent = source.extent

        let corrected: CIImage
        if let quad {
            // NormalizedPoint 原点在左上；CIImage 原点在左下，这里做唯一一次翻转。
            func vector(_ point: NormalizedPoint) -> CIVector {
                CIVector(
                    x: extent.minX + point.x * extent.width,
                    y: extent.minY + (1 - point.y) * extent.height
                )
            }
            corrected = source
                .clampedToExtent()
                .applyingFilter(
                    "CIPerspectiveCorrection",
                    parameters: [
                        "inputTopLeft": vector(quad.topLeft),
                        "inputTopRight": vector(quad.topRight),
                        "inputBottomRight": vector(quad.bottomRight),
                        "inputBottomLeft": vector(quad.bottomLeft)
                    ]
                )
        } else {
            corrected = source
        }

        guard let cgImage = Self.context.createCGImage(corrected, from: corrected.extent)
                ?? Self.context.createCGImage(corrected, from: source.extent) else {
            throw RectifyIssue.renderFailed(message: "无法生成校正后的图像")
        }

        guard let data = Self.context.jpegRepresentation(
            of: CIImage(cgImage: cgImage),
            colorSpace: CGColorSpaceCreateDeviceRGB(),
            options: [:]
        ) else {
            throw RectifyIssue.renderFailed(message: "无法编码为 JPEG")
        }
        guard !data.isEmpty else {
            throw RectifyIssue.renderFailed(message: "输出图像为空")
        }
        return data
    }
}
