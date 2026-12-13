import AppKit
import SwiftUI
import Translation

struct LanguagePackView: View {
    let sourceLocale: Locale.Language
    let targetLocale: Locale.Language
    let sourceName: String
    let targetName: String
    let onReady: (() -> Void)?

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
                    NSApp.keyWindow?.close()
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
final class LanguagePackWindowController {
    private var window: NSWindow?
    private var currentPair = ""

    func show(source: AppLanguage, target: AppLanguage, onReady: (() -> Void)? = nil) {
        let pair = "\(source.rawValue)|\(target.rawValue)"
        if let window, currentPair == pair {
            window.level = .floating
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        // 语言对发生变化时不能复用旧的 SwiftUI 视图：.translationTask 捕获的是
        // 构建时的 source/target，复用会出现“准备旧语言包却提示已就绪”。
        window?.close()
        window = nil
        currentPair = pair
        let actualSource = source == .auto ? .english : source
        let displaySourceName = source == .auto
            ? "自动检测（先准备英语包；日/韩/法等其他语言需在系统设置下载）"
            : actualSource.name
        let view = LanguagePackView(sourceLocale: actualSource.locale,
                                    targetLocale: target.locale,
                                    sourceName: displaySourceName,
                                    targetName: target.name,
                                    onReady: onReady)
        let hosting = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 540, height: 300),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.title = "准备翻译语言包"
        window.contentView = hosting
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
