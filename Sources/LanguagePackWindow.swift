import AppKit
import SwiftUI
import Translation

struct LanguagePackView: View {
    let sourceLocale: Locale.Language
    let targetLocale: Locale.Language
    let sourceName: String
    let targetName: String
    let onReady: (() -> Void)?
    let onClose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("准备离线翻译语言包")
                .font(.headline)
            Text("首次使用一对语言时，macOS 会请求下载离线翻译语言包；如果系统没有弹出下载确认，请按下面的路径手动下载。")
                .fixedSize(horizontal: false, vertical: true)
            Text("\(sourceName) → \(targetName)")
                .font(.system(size: 13, weight: .medium))
            Text("系统设置 › 通用 › 语言与地区 › 翻译语言，点“下载”。")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("打开语言与地区设置") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Localization-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                Spacer()
                Button("关闭") {
                    onClose()
                }
            }
        }
        .padding(20)
        .frame(width: 500)
        .translationTask(source: sourceLocale, target: targetLocale) { session in
            do {
                try await session.prepareTranslation()
                DispatchQueue.main.async {
                    onReady?()
                    NSApp.windows.first(where: { $0.title == "准备翻译语言包" })?.close()
                    let alert = NSAlert()
                    alert.messageText = "语言包已就绪"
                    alert.informativeText = "现在可以开始屏幕翻译了。"
                    alert.addButton(withTitle: "好")
                    alert.runModal()
                }
            } catch {
                DispatchQueue.main.async {
                    let alert = NSAlert()
                    alert.messageText = "语言包还没有准备好"
                    alert.informativeText = "请在系统设置 › 通用 › 语言与地区 › 翻译语言 中下载 \(sourceName) 和 \(targetName)，然后再试一次。\n\n\(error.localizedDescription)"
                    alert.addButton(withTitle: "好")
                    alert.runModal()
                }
            }
        }
    }
}

@MainActor
final class LanguagePackWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var currentPair = ""
    private var onReady: (() -> Void)?

    func show(source: AppLanguage, target: AppLanguage, onReady: (() -> Void)? = nil) {
        let pair = "\(source.rawValue)|\(target.rawValue)"
        if source == .auto, target == .auto { return }
        self.onReady = onReady
        if let window, currentPair == pair {
            // 同一语言对再次打开时，不能只把旧窗口叫到前面：旧的 SwiftUI 视图
            // 捕获的是上一次的 onReady，translationTask 也可能已经结束。
            // 重建 contentView，确保回调和准备任务都重新建立。
            window.contentView = NSHostingView(rootView: makeView(source: source, target: target))
            window.level = .floating
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        // 语言对发生变化时不能复用旧的 SwiftUI 视图：.translationTask 捕获的是
        // 构建时的 source/target，复用会出现“准备旧语言包却提示已就绪”。
        if let oldWindow = window {
            // 先断开 delegate，避免 close() 同步触发 windowWillClose 把新 onReady 清空。
            oldWindow.delegate = nil
            oldWindow.close()
        }
        window = nil
        currentPair = pair
        self.onReady = onReady
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 300),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.title = "准备翻译语言包"
        window.contentView = NSHostingView(rootView: makeView(source: source, target: target))
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeView(source: AppLanguage, target: AppLanguage) -> LanguagePackView {
        let actualSource = source == .auto ? .english : source
        let displaySourceName = source == .auto
            ? "自动检测（先准备英语包；日/韩/法等其他语言需在系统设置下载）"
            : actualSource.name
        return LanguagePackView(sourceLocale: actualSource.locale,
                                targetLocale: target.locale,
                                sourceName: displaySourceName,
                                targetName: target.name,
                                onReady: onReady,
                                onClose: { [weak self] in self?.window?.close() })
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        window = nil
        currentPair = ""
        onReady = nil
    }
}
