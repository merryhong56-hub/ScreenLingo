import Foundation
import AppKit
import CoreGraphics

/// 一张屏幕截图及其像素数据
final class DisplayShot {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect      // 全局坐标（点）
    let pointSize: CGSize
    let scale: CGFloat
    let image: CGImage
    /// 只有需要做 OCR 的帧才按需创建像素缓冲；静止屏幕不复制整屏 RGBA。
    let pixels: PixelBuffer?
    let hash: UInt64
    let thumbnail: [UInt8]
    let menuBarInset: CGFloat

    init(displayID: CGDirectDisplayID, screenFrame: CGRect, image: CGImage,
         pixels: PixelBuffer? = nil, hash: UInt64, thumbnail: [UInt8], menuBarInset: CGFloat) {
        self.displayID = displayID
        self.screenFrame = screenFrame
        self.pointSize = screenFrame.size
        self.scale = CGFloat(image.width) / screenFrame.width
        self.image = image
        self.pixels = pixels
        self.hash = hash
        self.thumbnail = thumbnail
        self.menuBarInset = menuBarInset
    }
}

/// OCR 识别出的一行文字，附带样式信息
struct RecognizedLine {
    let rect: CGRect            // 屏幕局部坐标，左上角原点（点）
    let text: String
    let sourceCode: String      // 翻译时使用的源语言代码（"en" 等）
    let backgroundColor: NSColor
    let textColor: NSColor
    let fontSize: CGFloat
    let bold: Bool
    let confidence: Float
}

/// 屏幕上的一块窗口区域（按前后顺序），用于判断文字属于哪个应用
struct WindowRegion {
    let rect: CGRect
    let isExcluded: Bool
}

/// 最终绘制到覆盖层的一块译文
struct OverlayBlock {
    let rect: CGRect
    let text: String
    let backgroundColor: NSColor
    let textColor: NSColor
    let fontSize: CGFloat
    let bold: Bool
}

/// 单块屏幕的一次处理结果
struct ScreenResult {
    let displayID: CGDirectDisplayID
    let screenFrame: CGRect
    let blocks: [OverlayBlock]
    let hash: UInt64
    /// 画面发生大幅变化（滚动、切页、切标签）时，未匹配的旧译文立即移除，避免残影
    let fastRemove: Bool
    /// 当前焦点输入框的区域（屏幕局部坐标）；这些区域不画译文
    let protectedRects: [CGRect]
    /// 本次 OCR 的全部文字行矩形，含未翻译的 CJK/公式/技术行；用于限制译文高度
    let sourceRects: [CGRect]
}

/// RGBA8（sRGB）像素缓冲，第一行对应图像顶部
final class PixelBuffer {
    let width: Int
    let height: Int
    private let data: UnsafeMutablePointer<UInt8>

    init?(image: CGImage) {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        let bytesPerRow = width * 4
        let data = UnsafeMutablePointer<UInt8>.allocate(capacity: bytesPerRow * height)
        data.initialize(repeating: 0, count: bytesPerRow * height)
        guard let context = CGContext(data: data, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            data.deallocate()
            return nil
        }
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        self.width = width
        self.height = height
        self.data = data
    }

    deinit {
        data.deallocate()
    }

    @inline(__always) func rgb(x: Int, y: Int) -> (Int, Int, Int) {
        let offset = (y * width + x) * 4
        return (Int(data[offset]), Int(data[offset + 1]), Int(data[offset + 2]))
    }
}
