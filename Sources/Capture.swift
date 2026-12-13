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
    private var cachedContent: SCShareableContent?
    private var cachedAt = Date.distantPast
    private var filters: [CGDirectDisplayID: SCContentFilter] = [:]

    func invalidate() {
        cachedContent = nil
        filters.removeAll()
        cachedAt = .distantPast
    }

    private func shareableContent() async throws -> SCShareableContent {
        if let content = cachedContent, Date().timeIntervalSince(cachedAt) < 3 {
            return content
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        cachedContent = content
        cachedAt = Date()
        filters.removeAll()
        return content
    }

    private func filter(for display: SCDisplay, content: SCShareableContent) -> SCContentFilter {
        if let existing = filters[display.displayID] { return existing }
        let ownPID = getpid()
        let ownWindows = content.windows.filter { window in
            window.owningApplication?.processID == ownPID
        }
        let filter = SCContentFilter(display: display, excludingWindows: ownWindows)
        filters[display.displayID] = filter
        return filter
    }

    func captureAll() async throws -> [DisplayShot] {
        STLog.log("captureAll start, preflight=\(CGPreflightScreenCaptureAccess())")
        guard CGPreflightScreenCaptureAccess() else {
            STLog.log("permission denied by preflight")
            throw CaptureError.permissionDenied
        }
        let content = try await shareableContent()
        try Task.checkCancellation()

        var shots: [DisplayShot] = []
        var seenDisplayIDs = Set<CGDirectDisplayID>()
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID else { continue }
            guard seenDisplayIDs.insert(displayID).inserted else { continue }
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
            STLog.log("display \(displayID) screen=\(screen.frame) display=\(display.width)x\(display.height) image=\(image.width)x\(image.height) hash=\(hash)")
            if STDump.enabled {
                let url = URL(fileURLWithPath: "/tmp/st_capture_\(displayID).png")
                if let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(dest, image, nil)
                    CGImageDestinationFinalize(dest)
                    STLog.log("dumped to \(url.path)")
                }
            }
            let menuInset = max(0, min(60, screen.frame.maxY - screen.visibleFrame.maxY))
            shots.append(DisplayShot(displayID: displayID, screenFrame: screen.frame,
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
