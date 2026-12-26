import Foundation

/// EXIF 方向（1–8）。语义：从「存储像素」到「正向显示」的一次性变换。
///
/// 本批的坐标约定：方向只在适配器里应用一次得到正向像素空间，之后检测、显示、渲染都不再旋转或镜像。
/// `clockwiseDegrees` 用于记录与界面提示（例如「已按 90° 归正」），不参与第二次像素变换。
public enum ExifOrientation: Int, CaseIterable, Equatable {

    case up = 1
    case upMirrored = 2
    case down = 3
    case downMirrored = 4
    case leftMirrored = 5
    case right = 6
    case rightMirrored = 7
    case left = 8

    /// 元数据缺失或越界时按 1（正常方向）处理，不抛错吞掉整张图。
    public static func from(rawValue: Int) -> ExifOrientation {
        ExifOrientation(rawValue: rawValue) ?? .up
    }

    public var isMirrored: Bool {
        switch self {
        case .up, .down, .right, .left:
            return false
        case .upMirrored, .downMirrored, .leftMirrored, .rightMirrored:
            return true
        }
    }

    /// 归正所需的顺时针旋转角度。
    public var clockwiseDegrees: Int {
        switch self {
        case .up, .upMirrored:
            return 0
        case .right, .rightMirrored:
            return 90
        case .down, .downMirrored:
            return 180
        case .left, .leftMirrored:
            return 270
        }
    }

    public var displayName: String {
        switch self {
        case .up: return "正常"
        case .upMirrored: return "水平镜像"
        case .down: return "180°"
        case .downMirrored: return "垂直镜像"
        case .leftMirrored: return "镜像 + 270°"
        case .right: return "90°"
        case .rightMirrored: return "镜像 + 90°"
        case .left: return "270°"
        }
    }
}
