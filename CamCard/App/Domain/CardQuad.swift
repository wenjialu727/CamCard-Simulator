import Foundation

/// 归一化坐标点：原点在左上，x 向右、y 向下，取值约定 0…1（允许容差外的值被校验层拒绝）。
public struct NormalizedPoint: Equatable {

    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    public func distance(to other: NormalizedPoint) -> Double {
        let dx = x - other.x
        let dy = y - other.y
        return (dx * dx + dy * dy).squareRoot()
    }
}

/// 四个角的稳定标识，顺序与屏幕上的顺时针一致。
public enum QuadCorner: Int, CaseIterable, Equatable {
    case topLeft
    case topRight
    case bottomRight
    case bottomLeft
}

/// 框不合法时的具体原因，界面据此给提示而不改状态。
public enum QuadValidationError: String, Error, Equatable {
    case outOfBounds
    case degenerate
    case selfIntersecting
    case concave
    case wrongOrder
}

/// 卡片四边形：左上原点的归一化坐标，固定按 TL → TR → BR → BL 存储。
public struct CardQuad: Equatable {

    public var topLeft: NormalizedPoint
    public var topRight: NormalizedPoint
    public var bottomRight: NormalizedPoint
    public var bottomLeft: NormalizedPoint

    public init(
        topLeft: NormalizedPoint,
        topRight: NormalizedPoint,
        bottomRight: NormalizedPoint,
        bottomLeft: NormalizedPoint
    ) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    /// 整幅图像：未检出或一键贴边时使用。
    public static let fullFrame = CardQuad(
        topLeft: NormalizedPoint(x: 0, y: 0),
        topRight: NormalizedPoint(x: 1, y: 0),
        bottomRight: NormalizedPoint(x: 1, y: 1),
        bottomLeft: NormalizedPoint(x: 0, y: 1)
    )

    public func point(for corner: QuadCorner) -> NormalizedPoint {
        switch corner {
        case .topLeft: return topLeft
        case .topRight: return topRight
        case .bottomRight: return bottomRight
        case .bottomLeft: return bottomLeft
        }
    }

    public var points: [NormalizedPoint] {
        [topLeft, topRight, bottomRight, bottomLeft]
    }

    /// 鞋带公式面积（归一化单位，最大 1）。
    public var area: Double {
        let ordered = points
        var sum = 0.0
        for index in 0..<ordered.count {
            let current = ordered[index]
            let next = ordered[(index + 1) % ordered.count]
            sum += current.x * next.y - next.x * current.y
        }
        return abs(sum) / 2
    }

    /// 从任意顺序的四个点构造：按质心角度排序后以左上角起始。
    /// 适配器负责把 Vision 的左下原点翻成左上原点，这里只处理顺序。
    public static func normalized(from points: [NormalizedPoint], tolerance: Double = 0.02) throws -> CardQuad {
        guard points.count == 4 else {
            throw QuadValidationError.degenerate
        }
        let centroidX = points.reduce(0) { $0 + $1.x } / 4
        let centroidY = points.reduce(0) { $0 + $1.y } / 4
        var sorted = points.sorted {
            atan2($0.y - centroidY, $0.x - centroidX) < atan2($1.y - centroidY, $1.x - centroidX)
        }

        // 以「左上角」为起点：x+y 最小者。
        if let startIndex = sorted.indices.min(by: { lhs, rhs in
            (sorted[lhs].x + sorted[lhs].y) < (sorted[rhs].x + sorted[rhs].y)
        }) {
            sorted = Array(sorted[startIndex...] + sorted[..<startIndex])
        }

        // 保证顺时针（y 向下时叉积为正）。
        let cross = Self.cross(sorted[0], sorted[1], sorted[2])
        if cross < 0 {
            sorted = [sorted[0], sorted[3], sorted[2], sorted[1]]
        }

        let quad = CardQuad(
            topLeft: sorted[0],
            topRight: sorted[1],
            bottomRight: sorted[2],
            bottomLeft: sorted[3]
        )
        try quad.validate(tolerance: tolerance)
        return quad
    }

    /// 拖动一个角后的新框；不合法时抛错，由调用方保留旧值。
    public func moving(
        _ corner: QuadCorner,
        to point: NormalizedPoint,
        tolerance: Double = 0
    ) throws -> CardQuad {
        var quad = self
        switch corner {
        case .topLeft: quad.topLeft = point
        case .topRight: quad.topRight = point
        case .bottomRight: quad.bottomRight = point
        case .bottomLeft: quad.bottomLeft = point
        }
        try quad.validate(tolerance: tolerance)
        return quad
    }

    /// 校验顺序：越界 → 退化 → 自交 → 凸性 → 顺序。
    public func validate(tolerance: Double = 0) throws {
        let lower = -tolerance
        let upper = 1 + tolerance
        for point in points where point.x < lower || point.x > upper || point.y < lower || point.y > upper {
            throw QuadValidationError.outOfBounds
        }
        guard area >= 0.02 else {
            throw QuadValidationError.degenerate
        }

        // 对角不相交（非相邻边）。
        if Self.segmentsIntersect(topLeft, topRight, bottomRight, bottomLeft)
            || Self.segmentsIntersect(topRight, bottomRight, bottomLeft, topLeft) {
            throw QuadValidationError.selfIntersecting
        }

        let crosses = [
            Self.cross(topLeft, topRight, bottomRight),
            Self.cross(topRight, bottomRight, bottomLeft),
            Self.cross(bottomRight, bottomLeft, topLeft),
            Self.cross(bottomLeft, topLeft, topRight)
        ]
        guard crosses.allSatisfy({ $0 > 0 }) else {
            if crosses.allSatisfy({ $0 < 0 }) {
                throw QuadValidationError.wrongOrder
            }
            throw QuadValidationError.concave
        }
    }

    /// 顺时针旋转 90°：图像整体转向后，角点按同一变换重新落位。
    public func rotatedClockwise() -> CardQuad {
        func rotate(_ point: NormalizedPoint) -> NormalizedPoint {
            NormalizedPoint(x: 1 - point.y, y: point.x)
        }
        return CardQuad(
            topLeft: rotate(bottomLeft),
            topRight: rotate(topLeft),
            bottomRight: rotate(topRight),
            bottomLeft: rotate(bottomRight)
        )
    }

    /// 水平镜像（仅在适配器需要时使用；正常流程已在归正时处理）。
    public func mirroredHorizontally() -> CardQuad {
        func mirror(_ point: NormalizedPoint) -> NormalizedPoint {
            NormalizedPoint(x: 1 - point.x, y: point.y)
        }
        return CardQuad(
            topLeft: mirror(topRight),
            topRight: mirror(topLeft),
            bottomRight: mirror(bottomLeft),
            bottomLeft: mirror(bottomRight)
        )
    }

    // MARK: 几何工具

    private static func cross(_ a: NormalizedPoint, _ b: NormalizedPoint, _ c: NormalizedPoint) -> Double {
        (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
    }

    private static func segmentsIntersect(
        _ p1: NormalizedPoint,
        _ p2: NormalizedPoint,
        _ p3: NormalizedPoint,
        _ p4: NormalizedPoint
    ) -> Bool {
        func orientation(_ a: NormalizedPoint, _ b: NormalizedPoint, _ c: NormalizedPoint) -> Double {
            cross(a, b, c)
        }
        let d1 = orientation(p3, p4, p1)
        let d2 = orientation(p3, p4, p2)
        let d3 = orientation(p1, p2, p3)
        let d4 = orientation(p1, p2, p4)
        return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0))
            && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))
    }
}

// Only inspect a single inset band on otherwise edge-to-edge, axis-aligned scans.
// Preserve perspective crops and leave manual adjustments untouched.
extension CardQuad {
    var omittedBand: CGRect? {
        guard (try? validate(tolerance: 0)) != nil, area >= 0.58 else { return nil }
        let sides = [(topLeft.y, topRight.y), (1 - topRight.x, 1 - bottomRight.x),
                     (1 - bottomRight.y, 1 - bottomLeft.y), (bottomLeft.x, topLeft.x)]
        guard sides.allSatisfy({ abs($0.0 - $0.1) <= 0.035 }),
              sides.filter({ max($0.0, $0.1) <= 0.04 }).count == 3,
              let side = sides.firstIndex(where: { min($0.0, $0.1) >= 0.055 }) else { return nil }
        let depth = min(sides[side].0, sides[side].1)
        switch side {
        case 0: return CGRect(x: 0, y: 0, width: 1, height: depth)
        case 1: return CGRect(x: 1 - depth, y: 0, width: depth, height: 1)
        case 2: return CGRect(x: 0, y: 1 - depth, width: 1, height: depth)
        default: return CGRect(x: 0, y: 0, width: depth, height: 1)
        }
    }

    // A card can span the width of a portrait photo with padding above and below.
    // Only probe almost horizontal bodies touching both sides of the image.
    private var paddedBody: ClosedRange<CGFloat>? {
        let top = min(topLeft.y, topRight.y)
        let bottom = max(bottomLeft.y, bottomRight.y)
        guard top > 0.04, bottom < 0.96, bottom - top >= 0.25,
              abs(topLeft.y - topRight.y) <= 0.025, abs(bottomLeft.y - bottomRight.y) <= 0.025,
              max(topLeft.x, bottomLeft.x) <= 0.04, min(topRight.x, bottomRight.x) >= 0.96,
              (try? validate(tolerance: 0)) != nil else { return nil }
        return CGFloat(top)...CGFloat(bottom)
    }

    var needsTextProbe: Bool { omittedBand != nil || paddedBody != nil }

    func preservingText(in boxes: [CGRect]) -> CardQuad {
        let text = boxes.filter { !$0.isEmpty && $0.width * $0.height >= 0.00045 }
        if let band = omittedBand {
            let cut = text.contains { band.contains(CGPoint(x: $0.midX, y: $0.midY)) }
            return cut ? .fullFrame : self
        }
        guard let body = paddedBody else { return self }
        let interior = text.filter { body.contains($0.midY) }
        let reach = min(0.14, (body.upperBound - body.lowerBound) * 0.35)
        for line in text where !body.contains(line.midY) {
            let gap = max(body.lowerBound - line.maxY, line.minY - body.upperBound)
            guard gap <= reach else { continue }
            // An isolated background sign or duplicate line is not evidence of a header.
            let aligned = interior.filter { abs($0.minX - line.minX) <= 0.06 }
            if let first = aligned.min(by: { $0.midY < $1.midY }),
               aligned.contains(where: { $0.minY >= first.maxY }) {
                return .fullFrame
            }
        }
        return self
    }
}
