import Foundation
import AppKit
import ApplicationServices

/// 读取当前前台应用里获得键盘焦点的可编辑控件。
/// 用途：输入框/文本区里用户正在输入的内容不翻译，也不让译文盖住光标。
/// 需要“辅助功能”权限；没有权限时返回空数组，应用其他功能不受影响。
final class FocusProtector: @unchecked Sendable {
    struct Region: Sendable {
        let rect: CGRect        // 全局屏幕坐标，左上角原点（Quartz 坐标）
    }

    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    /// 请求辅助功能权限；系统会弹窗，或把应用加入对应设置页。
    @discardableResult
    static func requestAccess() -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    private let queue = DispatchQueue(label: "com.merryhong.screentranslator.focus-ax",
                                      qos: .userInitiated)
    private var cachedRegions: [Region] = []
    private var cachedAt: TimeInterval = 0
    private var cachedPID: Int32?
    private var cachedElementHash: CFHashCode?
    private var cachedFrame: CGRect?

    func clearCache() {
        // 不阻塞主线程；队列顺序保证先清缓存，再执行后续 AX 查询。
        queue.async {
            self.clearCacheLocked()
        }
    }

    private func clearCacheLocked() {
        cachedRegions = []
        cachedAt = 0
        cachedPID = nil
        cachedElementHash = nil
        cachedFrame = nil
    }

    /// AX 查询放在独立串行队列，避免目标应用卡死时拖住主线程和覆盖层。
    func focusedEditableRegions() async -> [Region] {
        let frontPID = await MainActor.run {
            NSWorkspace.shared.frontmostApplication?.processIdentifier
        }
        return await withCheckedContinuation { continuation in
            queue.async {
                continuation.resume(returning: self.computeFocusedRegions(frontPID: frontPID))
            }
        }
    }

    private func computeFocusedRegions(frontPID: Int32?) -> [Region] {
        guard Self.isTrusted else {
            clearCacheLocked()
            return []
        }
        guard let frontPID, frontPID != getpid() else {
            clearCacheLocked()
            return []
        }

        let now = ProcessInfo.processInfo.systemUptime
        let system = AXUIElementCreateSystemWide()
        // 目标应用卡死时 AX 调用可能阻塞；设置短超时，并且整个流程不在主线程。
        AXUIElementSetMessagingTimeout(system, 0.08)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString,
                                            &focusedRef) == .success,
              let focusedRef,
              CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
            // 查询失败时不复用旧区域：可能已经从输入框切走。
            clearCacheLocked()
            return []
        }
        let element = focusedRef as! AXUIElement
        let elementHash = CFHash(element)
        let frame = frameAttribute(element)

        // 同一应用内从输入框 A 切到 B 时 PID 不变；缓存键必须包含焦点元素身份和
        // 当前 frame，否则同一个输入框被拖动/滚动后，0.5 秒内仍会保护旧矩形。
        if now - cachedAt < 0.5,
           cachedPID == frontPID,
           cachedElementHash == elementHash,
           framesClose(cachedFrame, frame) {
            return cachedRegions
        }
        cachedAt = now
        cachedPID = frontPID
        cachedElementHash = elementHash
        cachedFrame = frame
        cachedRegions = []

        AXUIElementSetMessagingTimeout(element, 0.08)
        guard let role = stringAttribute(element, kAXRoleAttribute) else { return [] }
        let editableRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
        let isEditableRole = editableRoles.contains(role)
        let isEditableAttribute = boolAttribute(element, "AXEditable")
        guard isEditableRole || isEditableAttribute else { return [] }

        guard let frame,
              frame.width > 4, frame.height > 4,
              frame.width.isFinite, frame.height.isFinite else {
            return []
        }
        // 外扩一点，覆盖光标、选中高亮和文字抗锯齿边缘；否则 OCR 框与输入框
        // 只相交一条边时，译文仍可能压在输入内容上。
        cachedRegions = [Region(rect: frame.insetBy(dx: -8, dy: -8))]
        return cachedRegions
    }

    private func framesClose(_ a: CGRect?, _ b: CGRect?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        let tolerance: CGFloat = 0.5
        return abs(a.minX - b.minX) <= tolerance &&
            abs(a.minY - b.minY) <= tolerance &&
            abs(a.width - b.width) <= tolerance &&
            abs(a.height - b.height) <= tolerance
    }

    private func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value else { return nil }
        return value as? String
    }

    private func boolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value else { return false }
        return (value as? Bool) ?? false
    }

    private func frameAttribute(_ element: AXUIElement) -> CGRect? {
        var positionRef: CFTypeRef?
        var sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let positionRef, let sizeRef,
              CFGetTypeID(positionRef) == AXValueGetTypeID(),
              CFGetTypeID(sizeRef) == AXValueGetTypeID() else {
            return nil
        }
        var point = CGPoint.zero
        var size = CGSize.zero
        let positionValue = positionRef as! AXValue
        let sizeValue = sizeRef as! AXValue
        guard AXValueGetValue(positionValue, .cgPoint, &point),
              AXValueGetValue(sizeValue, .cgSize, &size) else {
            return nil
        }
        return CGRect(origin: point, size: size)
    }
}
