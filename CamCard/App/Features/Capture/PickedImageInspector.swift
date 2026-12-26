import Foundation
import ImageIO

/// 只读取像素尺寸与方向，不做整图解码；真正的解码留给预览层按需进行。
enum PickedImageInspector {

    static func payload(from data: Data) throws -> PhotoImportPayload {
        guard !data.isEmpty else {
            throw AcquisitionIssue.invalidImage
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0,
              height > 0 else {
            throw AcquisitionIssue.invalidImage
        }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return PhotoImportPayload(
            data: data,
            pixelWidth: width,
            pixelHeight: height,
            orientation: orientation
        )
    }
}
