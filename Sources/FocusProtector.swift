import Foundation
import AppKit
import ApplicationServices

/// 读取当前前台应用里获得键盘焦点的可编辑控件。
/// 用途：输入框/文本区里用户正在输入的内容不翻译，也不让译文盖住光标。
/// 需要“辅助功能”权限；没有权限时返回空数组，应用其他功能不受影响。
final class FocusProtector {
    struct Region {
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

    private var cachedRegions: [Region] = []
    private var cachedAt: TimeInterval = 0
    private var cachedPID: Int32?

    func clearCache() {
        cachedRegions = []
        cachedAt = 0
        cachedPID = nil
    }

    func focusedEditableRegions() -> [Region] {
        guard Self.isTrusted else { return [] }
        let now = ProcessInfo.processInfo.systemUptime
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        // 只按时间缓存会在切换应用后的 0.5 秒内返回上一个应用的区域；
        // PID 变化时立即失效，activeAppChanged 也会主动 clearCache。
        if now - cachedAt < 0.5, cachedPID == frontPID {
            return cachedRegions
        }
        cachedAt = now
        cachedPID = frontPID
        cachedRegions = []

        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.processIdentifier != getpid() else {
            return []
        }

        let system = AXUIElementCreateSystemWide()
        // 目标应用卡死时 AX 调用可能阻塞数秒，进而卡住整个覆盖层；设置短超时。
        AXUIElementSetMessagingTimeout(system, 0.08)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString,
                                            &focusedRef) == .success,
              let focusedRef,
              CFGetTypeID(focusedRef) == AXUIElementGetTypeID() else {
            return []
        }
        let element = focusedRef as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.08)

        guard let role = stringAttribute(element, kAXRoleAttribute) else { return [] }
        let editableRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
        let isEditableRole = editableRoles.contains(role)
        let isEditableAttribute = boolAttribute(element, "AXEditable")
        guard isEditableRole || isEditableAttribute else { return [] }

        guard let frame = frameAttribute(element),
              frame.width > 4, frame.height > 4,
              frame.width.isFinite, frame.height.isFinite else {
            return []
        }
        // 外扩一点，覆盖光标、选中高亮和文字抗锯齿边缘；否则 OCR 框与输入框
        // 只相交一条边时，译文仍可能压在输入内容上。
        cachedRegions = [Region(rect: frame.insetBy(dx: -8, dy: -8))]
        return cachedRegions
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
