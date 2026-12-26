import Foundation

/// 两行之间的版面关系。只在两行都有可用几何时给出；否则为 `unavailable`。
public enum TextLayoutRelation: String, Codable, Equatable {

    /// 同一视觉行（中心接近且水平相邻或重叠）。
    case sameRow
    /// 同一栏且垂直连续。
    case adjacentRow
    /// 同一连通块，但行带相隔 2 行以内。
    case sameBlock
    /// 有几何但以上都不满足。
    case other
    /// 至少一行没有可用几何，或整卡几何不可用。
    case unavailable
}

/// 单行的版面落位；只描述行级几何，不冒充字符级坐标。
public struct TextLayoutLinePlacement: Equatable {

    public let lineIndex: Int
    public let box: OCRBoundingBox?
    public let isGeometryUsable: Bool
    public let rowBand: Int?
    public let blockID: Int?
    /// 行高 / 全卡可用行高中位数；不可用时为 nil。
    public let relativeHeight: Double?
    /// 本行是否是该行带里唯一的可用行。
    public let isAloneInRowBand: Bool
}

/// 纯 Swift 版面分析：行带、列、块与阅读顺序。输入只有行框，不接触文件名、样本编号或 GT。
public struct CardTextLayout: Equatable {

    public let placements: [Int: TextLayoutLinePlacement]
    public let isGeometryAvailable: Bool
    public let usableLineCount: Int
    public let rowBandCount: Int
    public let blockCount: Int
    public let readingOrder: [Int]
    public let degradedLineIndices: [Int]
    public let verticalLineIndices: [Int]

    private let geometries: [Int: TextLayoutGeometry]

    public init(lines: [OCRTextLine]) {
        var geometries: [Int: TextLayoutGeometry] = [:]
        var degraded: [Int] = []
        var vertical: [Int] = []

        for line in lines {
            guard let box = line.boundingBox else {
                continue
            }
            if let geometry = TextLayoutGeometry(box: box) {
                geometries[line.index] = geometry
            } else {
                degraded.append(line.index)
                if box.width > 0, box.height > 0, box.height >= box.width * 4 {
                    vertical.append(line.index)
                }
            }
        }

        let indices = geometries.keys.sorted()
        self.geometries = geometries
        usableLineCount = indices.count
        degradedLineIndices = degraded.sorted()
        verticalLineIndices = vertical.sorted()

        guard indices.count >= 2 else {
            isGeometryAvailable = false
            rowBandCount = 0
            blockCount = 0
            readingOrder = lines.map(\.index)
            placements = Dictionary(uniqueKeysWithValues: lines.map { line in
                (line.index, TextLayoutLinePlacement(
                    lineIndex: line.index,
                    box: line.boundingBox,
                    isGeometryUsable: false,
                    rowBand: nil,
                    blockID: nil,
                    relativeHeight: nil,
                    isAloneInRowBand: false
                ))
            })
            return
        }

        isGeometryAvailable = true
        let medianHeight = Self.median(indices.map { geometries[$0]!.height })

        // 行带：按中心纵坐标排序后顺序扫描；排序保证可传递，结果确定。
        let sorted = indices.sorted { lhs, rhs in
            let left = geometries[lhs]!
            let right = geometries[rhs]!
            if left.centerY != right.centerY { return left.centerY < right.centerY }
            if left.minX != right.minX { return left.minX < right.minX }
            return lhs < rhs
        }
        var bands: [[Int]] = []
        for index in sorted {
            let geometry = geometries[index]!
            if let last = bands.last, let previousIndex = last.last {
                let previous = geometries[previousIndex]!
                let threshold = 0.6 * max(previous.height, geometry.height)
                if abs(geometry.centerY - previous.centerY) <= threshold {
                    bands[bands.count - 1].append(index)
                    continue
                }
            }
            bands.append([index])
        }

        // 相邻行边：同栏且垂直间距不超过 1.8 倍行高。
        var parent = Array(0..<indices.count)
        func find(_ value: Int) -> Int {
            var current = value
            while parent[current] != current {
                parent[current] = parent[parent[current]]
                current = parent[current]
            }
            return current
        }
        func union(_ lhs: Int, _ rhs: Int) {
            let left = find(lhs)
            let right = find(rhs)
            if left != right {
                parent[max(left, right)] = min(left, right)
            }
        }
        var position: [Int: Int] = [:]
        for (offset, index) in indices.enumerated() {
            position[index] = offset
        }
        for first in 0..<indices.count {
            for second in (first + 1)..<indices.count {
                let left = geometries[indices[first]]!
                let right = geometries[indices[second]]!
                if Self.sharesColumnGeometry(left, right),
                   Self.verticalGap(left, right) <= 1.8 * max(left.height, right.height) {
                    union(first, second)
                }
            }
        }

        var blockIDs: [Int: Int] = [:]
        var blockTotal = 0
        for index in indices {
            let root = find(position[index]!)
            if blockIDs[root] == nil {
                blockTotal += 1
                blockIDs[root] = blockTotal
            }
            blockIDs[index] = blockIDs[root]
        }
        rowBandCount = bands.count
        blockCount = blockTotal

        var rowBandOf: [Int: Int] = [:]
        var bandSizes: [Int: Int] = [:]
        for (band, members) in bands.enumerated() {
            bandSizes[band] = members.count
            for member in members {
                rowBandOf[member] = band
            }
        }

        var result: [Int: TextLayoutLinePlacement] = [:]
        for line in lines {
            let geometry = geometries[line.index]
            result[line.index] = TextLayoutLinePlacement(
                lineIndex: line.index,
                box: line.boundingBox,
                isGeometryUsable: geometry != nil,
                rowBand: rowBandOf[line.index],
                blockID: blockIDs[line.index],
                relativeHeight: geometry.map { medianHeight > 0 ? $0.height / medianHeight : 1 },
                isAloneInRowBand: rowBandOf[line.index].map { bandSizes[$0] == 1 } ?? false
            )
        }
        placements = result

        // 阅读顺序：先行带、再横向、最后行号；几何不可用的行按行号排在最后，仅用于诊断。
        let orderedUsable = bands.enumerated().flatMap { band, members in
            members.sorted { lhs, rhs in
                let left = geometries[lhs]!
                let right = geometries[rhs]!
                if left.minX != right.minX { return left.minX < right.minX }
                return lhs < rhs
            }.map { (band, $0) }
        }.map(\.1)
        let remaining = lines.map(\.index).filter { geometries[$0] == nil }.sorted()
        readingOrder = orderedUsable + remaining
    }

    public func placement(of lineIndex: Int) -> TextLayoutLinePlacement? {
        placements[lineIndex]
    }

    public func isUsable(_ lineIndex: Int) -> Bool {
        placements[lineIndex]?.isGeometryUsable == true
    }

    public func relation(_ first: Int, _ second: Int) -> TextLayoutRelation {
        guard first != second,
              isGeometryAvailable,
              let left = geometries[first],
              let right = geometries[second] else {
            return .unavailable
        }
        if Self.isSameRow(left, right) {
            return .sameRow
        }
        let maxHeight = max(left.height, right.height)
        if Self.sharesColumnGeometry(left, right), Self.verticalGap(left, right) <= 1.8 * maxHeight {
            return .adjacentRow
        }
        if let leftBlock = placements[first]?.blockID,
           let rightBlock = placements[second]?.blockID,
           leftBlock == rightBlock,
           let leftBand = placements[first]?.rowBand,
           let rightBand = placements[second]?.rowBand,
           abs(leftBand - rightBand) <= 2 {
            return .sameBlock
        }
        return .other
    }

    public func isAdjacent(_ first: Int, _ second: Int) -> Bool {
        switch relation(first, second) {
        case .sameRow, .adjacentRow, .sameBlock:
            return true
        case .other, .unavailable:
            return false
        }
    }

    /// 直接相邻（同一行或同一栏连续的上下行），不含跨 1 个行带的同块。
    public func isDirectlyAdjacent(_ first: Int, _ second: Int) -> Bool {
        switch relation(first, second) {
        case .sameRow, .adjacentRow:
            return true
        case .sameBlock, .other, .unavailable:
            return false
        }
    }

    public func readingRank(_ lineIndex: Int) -> Int {
        readingOrder.firstIndex(of: lineIndex) ?? Int.max
    }

    /// 两行是否落在同一栏（只看水平位置，不要求垂直相邻）。
    public func sharesColumn(_ first: Int, _ second: Int) -> Bool {
        guard let left = geometries[first], let right = geometries[second] else {
            return false
        }
        return Self.sharesColumnGeometry(left, right)
    }

    // MARK: 几何判定

    private static func isSameRow(_ left: TextLayoutGeometry, _ right: TextLayoutGeometry) -> Bool {
        let maxHeight = max(left.height, right.height)
        guard abs(left.centerY - right.centerY) <= 0.5 * maxHeight else {
            return false
        }
        if horizontalOverlap(left, right) > 0 {
            return true
        }
        return horizontalGap(left, right) <= maxHeight
    }

    private static func sharesColumnGeometry(_ left: TextLayoutGeometry, _ right: TextLayoutGeometry) -> Bool {
        let minWidth = min(left.width, right.width)
        if minWidth > 0, horizontalOverlap(left, right) / minWidth >= 0.5 {
            return true
        }
        return abs(left.minX - right.minX) <= 0.6 * max(left.height, right.height)
    }

    private static func horizontalOverlap(_ left: TextLayoutGeometry, _ right: TextLayoutGeometry) -> Double {
        min(left.maxX, right.maxX) - max(left.minX, right.minX)
    }

    private static func horizontalGap(_ left: TextLayoutGeometry, _ right: TextLayoutGeometry) -> Double {
        max(0, max(left.minX, right.minX) - min(left.maxX, right.maxX))
    }

    private static func verticalGap(_ left: TextLayoutGeometry, _ right: TextLayoutGeometry) -> Double {
        max(0, max(left.minY, right.minY) - min(left.maxY, right.maxY))
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else {
            return 0
        }
        let middle = sorted.count / 2
        if sorted.count % 2 == 0 {
            return (sorted[middle - 1] + sorted[middle]) / 2
        }
        return sorted[middle]
    }
}

/// 行框的派生几何；只在数值有效时构造。
private struct TextLayoutGeometry: Equatable {

    let minX: Double
    let minY: Double
    let width: Double
    let height: Double

    var maxX: Double { minX + width }
    var maxY: Double { minY + height }
    var centerX: Double { minX + width / 2 }
    var centerY: Double { minY + height / 2 }

    init?(box: OCRBoundingBox) {
        let values = [box.x, box.y, box.width, box.height]
        guard values.allSatisfy({ $0.isFinite }) else {
            return nil
        }
        guard box.width > 0, box.height > 0 else {
            return nil
        }
        guard box.x >= -0.02, box.y >= -0.02,
              box.x + box.width <= 1.02, box.y + box.height <= 1.02 else {
            return nil
        }
        // 过窄的行框按竖排处理：几何不可靠，退回文本规则。
        guard box.width / box.height >= 0.25 else {
            return nil
        }
        minX = box.x
        minY = box.y
        width = box.width
        height = box.height
    }
}
