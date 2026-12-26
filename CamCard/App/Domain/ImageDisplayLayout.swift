import Foundation

public struct Size2D: Equatable {

    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public struct Point2D: Equatable {

    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct Rect2D: Equatable {

    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// `aspectFit` 布局：把归一化坐标与视图坐标互转，留白由这里统一算出。
/// 视图里不再自行计算缩放或偏移，避免同一套换算出现两份实现。
public struct ImageDisplayLayout: Equatable {

    public let imageSize: Size2D
    public let viewSize: Size2D

    public init(imageSize: Size2D, viewSize: Size2D) {
        self.imageSize = imageSize
        self.viewSize = viewSize
    }

    /// 图像在视图中的实际矩形（居中，四周为留白）。
    public var imageFrame: Rect2D {
        guard imageSize.width > 0, imageSize.height > 0, viewSize.width > 0, viewSize.height > 0 else {
            return Rect2D(x: 0, y: 0, width: 0, height: 0)
        }
        let scale = min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        return Rect2D(
            x: (viewSize.width - width) / 2,
            y: (viewSize.height - height) / 2,
            width: width,
            height: height
        )
    }

    public func viewPoint(from normalized: NormalizedPoint) -> Point2D {
        let frame = imageFrame
        return Point2D(
            x: frame.x + normalized.x * frame.width,
            y: frame.y + normalized.y * frame.height
        )
    }

    /// 视图点 → 归一化坐标；不截断，越界由框校验负责拒绝。
    public func normalizedPoint(from viewPoint: Point2D) -> NormalizedPoint {
        let frame = imageFrame
        guard frame.width > 0, frame.height > 0 else {
            return NormalizedPoint(x: 0, y: 0)
        }
        return NormalizedPoint(
            x: (viewPoint.x - frame.x) / frame.width,
            y: (viewPoint.y - frame.y) / frame.height
        )
    }

    /// 拖动时把点夹到图像范围内，避免手指滑出留白产生负坐标。
    public func clampedNormalized(from viewPoint: Point2D) -> NormalizedPoint {
        let raw = normalizedPoint(from: viewPoint)
        return NormalizedPoint(
            x: min(max(raw.x, 0), 1),
            y: min(max(raw.y, 0), 1)
        )
    }
}
