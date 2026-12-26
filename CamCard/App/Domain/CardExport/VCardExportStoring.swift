import Foundation

/// 导出临时文件的写入与清理抽象：便于测试注入失败，不依赖修改目录权限。
public protocol VCardExportStoring {

    /// 写入一张名片的 vCard 字节，返回本次唯一的临时文件 URL。
    func writeTemporaryVCard(_ data: Data, contactName: String) throws -> URL
    /// 删除指定临时文件；重复调用应为无操作，不抛「文件不存在」。
    func removeTemporaryVCard(at url: URL) throws
}
