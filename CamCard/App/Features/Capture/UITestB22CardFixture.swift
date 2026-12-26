#if DEBUG
import UIKit

/// B22 全新虚构输入；只在 Debug 图片注入组使用，系统 PhotosPicker 组不读取。
enum UITestB22CardFixture {

    static func contactCardPNGData() -> Data? {
        contactCardImage().pngData()
    }

    static func tiltedCardPNGData() -> Data? {
        let size = CGSize(width: 2000, height: 1600)
        let renderer = UIGraphicsImageRenderer(size: size, format: rendererFormat())
        return renderer.image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor(red: 22 / 255, green: 116 / 255, blue: 123 / 255, alpha: 1).cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
            cg.translateBy(x: size.width / 2, y: size.height / 2)
            cg.rotate(by: -14 * .pi / 180)
            contactCardImage().draw(at: CGPoint(x: -750, y: -500))
        }.pngData()
    }

    static func blankPortraitPNGData() -> Data? {
        let size = CGSize(width: 900, height: 1400)
        return UIGraphicsImageRenderer(size: size, format: rendererFormat()).image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor(red: 217 / 255, green: 222 / 255, blue: 228 / 255, alpha: 1).cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
            cg.setStrokeColor(UIColor.darkGray.cgColor)
            cg.setLineWidth(8)
            cg.stroke(CGRect(x: 50, y: 50, width: 800, height: 1300))
        }.pngData()
    }

    private static func contactCardImage() -> UIImage {
        let size = CGSize(width: 1500, height: 1000)
        return UIGraphicsImageRenderer(size: size, format: rendererFormat()).image { context in
            let cg = context.cgContext
            cg.setFillColor(UIColor(red: 250 / 255, green: 250 / 255, blue: 247 / 255, alpha: 1).cgColor)
            cg.fill(CGRect(origin: .zero, size: size))
            cg.setFillColor(UIColor(red: 22 / 255, green: 50 / 255, blue: 79 / 255, alpha: 1).cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: size.width, height: 170))

            draw("沈青禾", at: CGPoint(x: 70, y: 32), font: .boldSystemFont(ofSize: 62), color: .white)
            draw("服务质量分析师", at: CGPoint(x: 72, y: 112), font: .systemFont(ofSize: 30), color: .white)
            draw("霁川航线科技有限公司", at: CGPoint(x: 70, y: 212), font: .systemFont(ofSize: 43), color: .black)
            let lines = [
                "手机：13712345678",
                "手机：13987654321",
                "办公电话：0571-87654321",
                "传真：0571-87654322",
                "邮箱：shen.qinghe@example.net",
                "邮箱：qinghe.work@example.org",
                "地址：浙江省杭州市西湖区云栖路 28 号"
            ]
            for (index, line) in lines.enumerated() {
                draw(line, at: CGPoint(x: 70, y: 305 + index * 86), font: .systemFont(ofSize: 35), color: .black)
            }
            cg.setStrokeColor(UIColor.black.cgColor)
            cg.setLineWidth(6)
            cg.stroke(CGRect(x: 3, y: 3, width: size.width - 6, height: size.height - 6))
        }
    }

    private static func rendererFormat() -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return format
    }

    private static func draw(_ text: String, at point: CGPoint, font: UIFont, color: UIColor) {
        text.draw(at: point, withAttributes: [.font: font, .foregroundColor: color])
    }
}
#endif
