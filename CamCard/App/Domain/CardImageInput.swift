import Foundation

/// 采集来源。相机与相册在后续批次（B07）落盘时的处理不同，这里只记录事实。
public enum CardImageSource: String, Codable, Equatable, CaseIterable {
    case camera
    case photoLibrary
}

/// 临时输入构造失败的原因。
public enum CardImageInputError: String, Error, Equatable {
    case emptyData
    case invalidPixelSize
}

/// 采集产生的临时输入：**只存在于内存**，交给 B07 做检测、裁剪与方向校正。
/// 本批不落库、不生成占位图与空识别记录，取消即丢弃。
public struct CardImageInput: Equatable {

    public let id: UUID
    public let source: CardImageSource
    /// 原始图像数据，未裁剪、未旋转、未重新编码。
    public let originalData: Data
    public let pixelWidth: Int
    public let pixelHeight: Int
    /// 原始方向值（图像属性中的 orientation 原始值），本批不改写。
    public let orientation: Int
    public let capturedAt: Date

    public init(
        id: UUID = UUID(),
        source: CardImageSource,
        originalData: Data,
        pixelWidth: Int,
        pixelHeight: Int,
        orientation: Int,
        capturedAt: Date = Date()
    ) throws {
        guard !originalData.isEmpty else {
            throw CardImageInputError.emptyData
        }
        guard pixelWidth > 0, pixelHeight > 0 else {
            throw CardImageInputError.invalidPixelSize
        }
        self.id = id
        self.source = source
        self.originalData = originalData
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.orientation = orientation
        self.capturedAt = capturedAt
    }

    public var byteCount: Int {
        originalData.count
    }

    /// 宽高比；用于交接页展示与 B07 的初步判断，不参与校验。
    public var aspectRatio: Double {
        Double(pixelWidth) / Double(pixelHeight)
    }
}

/// 相册选择结果的中间结构：由适配器从选中资源解析尺寸与方向后交给状态机。
public struct PhotoImportPayload: Equatable {

    public let data: Data
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let orientation: Int

    public init(data: Data, pixelWidth: Int, pixelHeight: Int, orientation: Int) {
        self.data = data
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.orientation = orientation
    }
}
