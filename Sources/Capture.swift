import Foundation
import AppKit
import CoreGraphics
import ScreenCaptureKit
import ImageIO

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

enum CaptureError: LocalizedError {
    case screenNotFound
    case permissionDenied
    case emptyImage

    var errorDescription: String? {
        switch self {
        case .screenNotFound: return "没有找到可截取的显示器"
        case .permissionDenied: return "没有屏幕录制权限"
        case .emptyImage: return "截屏结果为空"
        }
    }
}

actor ScreenScanner {
    private struct DisplayGeometry: Sendable {
        let displayID: CGDirectDisplayID
        let frame: CGRect
        let visibleFrame: CGRect
    }

    private var filters: [CGDirectDisplayID: SCContentFilter] = [:]

    func invalidate() {
        filters.removeAll()
    }

    /// 每轮都重新枚举窗口，确保刚创建的覆盖层面板也被排除。
    /// 之前缓存 3 秒会让新面板在下一次截图里被当成原文 OCR，
    /// 变形译文再被翻译一次，表现为滚动时底部出现中英混杂的碎片。
    private func shareableContent() async throws -> SCShareableContent {
        try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
    }

    private func filter(for display: SCDisplay, content: SCShareableContent) -> SCContentFilter {
        let ownPID = getpid()
        let ownWindows = content.windows.filter { window in
            window.owningApplication?.processID == ownPID
        }
        return SCContentFilter(display: display, excludingWindows: ownWindows)
    }

    func captureAll() async throws -> [DisplayShot] {
        STLog.log("captureAll start, preflight=\(CGPreflightScreenCaptureAccess())")
        guard CGPreflightScreenCaptureAccess() else {
            STLog.log("permission denied by preflight")
            throw CaptureError.permissionDenied
        }
        let content = try await shareableContent()
        try Task.checkCancellation()

        // NSScreen 属于 AppKit，必须在主线程读取；actor 只接收纯几何数据。
        let geometries: [DisplayGeometry] = await MainActor.run {
            var seen = Set<CGDirectDisplayID>()
            return NSScreen.screens.compactMap { screen in
                guard let displayID = screen.displayID,
                      seen.insert(displayID).inserted else { return nil }
                return DisplayGeometry(displayID: displayID,
                                       frame: screen.frame,
                                       visibleFrame: screen.visibleFrame)
            }
        }

        var shots: [DisplayShot] = []
        for geometry in geometries {
            let displayID = geometry.displayID
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                continue
            }
            let filter = filter(for: display, content: content)
            let configuration = SCStreamConfiguration()
            configuration.width = display.width
            configuration.height = display.height
            configuration.showsCursor = false
            configuration.capturesAudio = false

            try Task.checkCancellation()
            let image: CGImage
            do {
                image = try await SCScreenshotManager.captureImage(contentFilter: filter,
                                                                  configuration: configuration)
            } catch {
                throw error
            }
            try Task.checkCancellation()
            guard image.width > 0, image.height > 0 else { throw CaptureError.emptyImage }
            let (hash, thumbnail) = Self.fingerprint(of: image)
            STLog.log("display \(displayID) screen=\(geometry.frame) display=\(display.width)x\(display.height) image=\(image.width)x\(image.height) hash=\(hash)")
            if STDump.enabled {
                STDump.dump(image, displayID: displayID)
            }
            let menuInset = max(0, min(60, geometry.frame.maxY - geometry.visibleFrame.maxY))
            shots.append(DisplayShot(displayID: displayID, screenFrame: geometry.frame,
                                     image: image, hash: hash, thumbnail: thumbnail,
                                     menuBarInset: menuInset))
        }
        if shots.isEmpty { throw CaptureError.screenNotFound }
        STLog.log("captureAll done, shots=\(shots.count)")
        return shots
    }

    /// 以 320x200 灰度缩略图的 FNV-1a 值和像素数组来判断屏幕内容是否变化
    static func fingerprint(of image: CGImage) -> (UInt64, [UInt8]) {
        let width = 320, height = 200
        var buffer = [UInt8](repeating: 0, count: width * height)
        // CGContext 只在 withUnsafeMutableBytes 闭包内持有数组指针，
        // 避免将 Swift Array 的临时指针保存到闭包之外继续使用。
        let hash: UInt64? = buffer.withUnsafeMutableBytes { rawBuffer in
            guard let baseAddress = rawBuffer.baseAddress,
                  let context = CGContext(data: baseAddress, width: width, height: height,
                                          bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
                return nil
            }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))

            var value: UInt64 = 0xcbf29ce484222325
            for byte in rawBuffer.bindMemory(to: UInt8.self) {
                value = (value ^ UInt64(byte)) &* 0x100000001b3
            }
            return value
        }
        return (hash ?? 0, buffer)
    }
}
