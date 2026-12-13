import AppKit

/// 一个小控制窗：开始/停止、语言、引擎和权限入口。
/// 即使菜单栏图标被刘海挡住，也能从 Dock 图标重新打开它。
final class ControlWindowController: NSObject, NSWindowDelegate {
    private let settings: Settings
    private var window: NSWindow?
    private var statusLabel: NSTextField!
    private var startButton: NSButton!
    private var sourcePopup: NSPopUpButton!
    private var targetPopup: NSPopUpButton!
    private var enginePopup: NSPopUpButton!
    private var intervalPopup: NSPopUpButton!
    private var coverCheckbox: NSButton!
    private var stabilityCheckbox: NSButton!
    private var paragraphCheckbox: NSButton!
    private var localAIButton: NSButton!
    private var filterModePopup: NSPopUpButton!
    private var excludeButton: NSButton!
    private var excludedLabel: NSTextField!
    private var keyboardLabel: NSTextField!
    private var retryButton: NSButton!
    private var statusMessage = "已停止"
    private var statusColor: NSColor = .secondaryLabelColor
    private var currentRunning = false
    private var starting = false

    var onToggle: (() -> Void)?
    var onSource: ((AppLanguage) -> Void)?
    var onTarget: ((AppLanguage) -> Void)?
    var onEngine: ((EngineKind) -> Void)?
    var onInterval: ((Double) -> Void)?
    var onCover: ((Bool) -> Void)?
    var onStability: ((Bool) -> Void)?
    var onParagraph: ((Bool) -> Void)?
    var onLocalAISettings: (() -> Void)?
    var onPermission: (() -> Void)?
    var onLanguagePack: (() -> Void)?
    var onExcludeApps: (() -> Void)?
    var onFilterMode: ((AppFilterMode) -> Void)?
    var onKeyboardProtection: (() -> Void)?
    var onRetry: (() -> Void)?

    init(settings: Settings) {
        self.settings = settings
        super.init()
    }

    func show(running: Bool) {
        if window == nil { build() }
        refresh(running: running)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func update(running: Bool) {
        guard window?.isVisible == true else { return }
        refresh(running: running)
    }

    func refreshSettings() {
        guard window?.isVisible == true else { return }
        refresh(running: currentRunning)
    }

    /// 启动权限检查/语言包检查期间，把开始按钮变成“取消启动”。
    func setStarting(_ value: Bool, running: Bool) {
        starting = value
        refresh(running: running)
    }

    func showStatus(_ text: String, color: NSColor) {
        statusMessage = text
        statusColor = color
        guard startButton != nil else { return }
        statusLabel.stringValue = text
        statusLabel.textColor = color
    }

    func refresh(running: Bool) {
        guard startButton != nil else { return }
        currentRunning = running
        startButton.title = starting ? "取消启动" : (running ? "停止屏幕翻译" : "开始屏幕翻译")
        if !running && !starting {
            // 不要无条件覆盖失败原因：缺语言包/权限失败时用户从 Dock 打开控制窗，
            // 仍应看到橙色原因；只有正常“正在翻译”状态停掉时才显示已停止。
            if statusMessage == "正在实时翻译屏幕" || statusMessage == "正在启动屏幕翻译…" || statusMessage.isEmpty {
                statusMessage = "已停止"
                statusColor = .secondaryLabelColor
            }
        } else if running && !starting {
            if statusMessage == "已停止" || statusMessage.isEmpty {
                statusMessage = "正在实时翻译屏幕"
                statusColor = .systemGreen
            }
        }
        statusLabel.stringValue = statusMessage
        statusLabel.textColor = statusColor
        retryButton?.isHidden = !running || starting
        sourcePopup?.selectItem(withTitle: settings.source.name)
        targetPopup?.selectItem(withTitle: settings.target.name)
        enginePopup?.selectItem(withTitle: settings.engine.name)
        if let intervalPopup {
            let index = Settings.intervalOptions.firstIndex(of: settings.interval) ?? 0
            intervalPopup.selectItem(at: index)
        }
        coverCheckbox?.state = settings.coverBackground ? .on : .off
        stabilityCheckbox?.state = settings.stabilityGateEnabled ? .on : .off
        paragraphCheckbox?.state = settings.paragraphMergeEnabled ? .on : .off
        localAIButton?.isEnabled = settings.engine == .localAI
        let selected = settings.selectedBundleIDs.count
        switch settings.appFilterMode {
        case .exclude:
            excludedLabel?.stringValue = selected == 0 ? "所有窗口都会翻译" : "已排除 \(selected) 个应用"
            excludedLabel?.textColor = selected == 0 ? .secondaryLabelColor : .systemOrange
            excludeButton?.title = "选择不翻译的软件…"
        case .include:
            excludedLabel?.stringValue = selected == 0 ? "不会翻译任何窗口（除非勾选 Finder/应用）" : "只翻译勾选的 \(selected) 个应用"
            excludedLabel?.textColor = selected == 0 ? .systemOrange : .systemGreen
            excludeButton?.title = "选择只翻译的软件…"
        }
        filterModePopup?.selectItem(withTitle: settings.appFilterMode.name)
        let trusted = FocusProtector.isTrusted
        keyboardLabel?.stringValue = trusted ? "键盘输入保护：已启用" : "键盘输入保护（可选）：需辅助功能权限"
        keyboardLabel?.textColor = trusted ? .systemGreen : .systemOrange
    }

    private func build() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 460, height: 748),
                            styleMask: [.titled, .closable],
                            backing: .buffered, defer: false)
        panel.title = "ScreenLingo · 屏幕翻译"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.center()

        let content = NSView()
        panel.contentView = content

        let stack = NSStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 11
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 16, right: 20)
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor)
        ])

        let title = NSTextField(labelWithString: "ScreenLingo")
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        stack.addArrangedSubview(title)

        let subtitle = NSTextField(labelWithString: "屏幕翻译 · 实时截屏 · 译文原位覆盖")
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        stack.addArrangedSubview(subtitle)

        statusLabel = NSTextField(labelWithString: "已停止")
        statusLabel.font = .systemFont(ofSize: 13, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        stack.addArrangedSubview(statusLabel)

        retryButton = NSButton(title: "重试翻译", target: self, action: #selector(retry))
        retryButton.bezelStyle = .rounded
        retryButton.isHidden = true
        stack.addArrangedSubview(retryButton)

        sourcePopup = makePopup(AppLanguage.sources.map { $0.name }, action: #selector(sourceChanged))
        targetPopup = makePopup(AppLanguage.targets.map { $0.name }, action: #selector(targetChanged))
        enginePopup = makePopup(EngineKind.allCases.map { $0.name }, action: #selector(engineChanged))

        stack.addArrangedSubview(row("源语言", sourcePopup))
        stack.addArrangedSubview(row("目标语言", targetPopup))
        stack.addArrangedSubview(row("翻译引擎", enginePopup))

        localAIButton = NSButton(title: "本地 AI 设置…", target: self, action: #selector(openLocalAISettings))
        localAIButton.bezelStyle = .rounded
        stack.addArrangedSubview(localAIButton)

        intervalPopup = makePopup(Settings.intervalOptions.map(Self.intervalTitle), action: #selector(intervalChanged))
        intervalPopup.selectItem(at: 0)
        stack.addArrangedSubview(row("刷新间隔", intervalPopup))

        coverCheckbox = NSButton(checkboxWithTitle: "用背景色盖住原文", target: self, action: #selector(coverChanged))
        coverCheckbox.font = .systemFont(ofSize: 13)
        stack.addArrangedSubview(coverCheckbox)

        stabilityCheckbox = NSButton(checkboxWithTitle: "两帧稳定后再翻译（减少滚动闪烁）", target: self, action: #selector(stabilityChanged))
        stabilityCheckbox.font = .systemFont(ofSize: 13)
        stack.addArrangedSubview(stabilityCheckbox)

        paragraphCheckbox = NSButton(checkboxWithTitle: "合并同一段落的短行（更连贯）", target: self, action: #selector(paragraphChanged))
        paragraphCheckbox.font = .systemFont(ofSize: 13)
        stack.addArrangedSubview(paragraphCheckbox)

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 10
        startButton = NSButton(title: "开始屏幕翻译", target: self, action: #selector(toggle))
        startButton.bezelStyle = .rounded
        startButton.keyEquivalent = "\r"
        startButton.font = .systemFont(ofSize: 14, weight: .semibold)
        startButton.widthAnchor.constraint(equalToConstant: 140).isActive = true
        buttons.addArrangedSubview(startButton)

        let permission = NSButton(title: "屏幕录制权限…", target: self, action: #selector(openPermission))
        permission.bezelStyle = .rounded
        buttons.addArrangedSubview(permission)
        stack.addArrangedSubview(buttons)

        let packButton = NSButton(title: "准备翻译语言包…", target: self, action: #selector(openLanguagePack))
        packButton.bezelStyle = .rounded
        stack.addArrangedSubview(packButton)

        filterModePopup = makePopup(AppFilterMode.allCases.map { $0.name }, action: #selector(filterModeChanged))
        stack.addArrangedSubview(row("软件范围", filterModePopup))

        excludeButton = NSButton(title: "选择不翻译的软件…", target: self, action: #selector(openExcludeApps))
        excludeButton.bezelStyle = .rounded
        stack.addArrangedSubview(excludeButton)

        excludedLabel = NSTextField(labelWithString: "所有窗口都会翻译")
        excludedLabel.font = .systemFont(ofSize: 11)
        excludedLabel.textColor = .secondaryLabelColor
        stack.addArrangedSubview(excludedLabel)

        let keyboardButton = NSButton(title: "键盘输入保护…", target: self, action: #selector(openKeyboardProtection))
        keyboardButton.bezelStyle = .rounded
        stack.addArrangedSubview(keyboardButton)

        keyboardLabel = NSTextField(labelWithString: "键盘输入保护（可选）：需辅助功能权限")
        keyboardLabel.font = .systemFont(ofSize: 11)
        keyboardLabel.textColor = .systemOrange
        stack.addArrangedSubview(keyboardLabel)

        let footer = NSTextField(wrappingLabelWithString: "首次使用需在系统弹窗中允许“屏幕录制”。\n语言和引擎也可能出现在菜单栏图标里；若图标被刘海挡住，点 Dock 图标即可回到这个窗口。")
        footer.font = .systemFont(ofSize: 11)
        footer.textColor = .secondaryLabelColor
        footer.preferredMaxLayoutWidth = 390
        stack.addArrangedSubview(footer)

        window = panel
    }

    private func makePopup(_ titles: [String], action: Selector) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: titles)
        popup.target = self
        popup.action = action
        popup.bezelStyle = .rounded
        popup.isBordered = true
        popup.widthAnchor.constraint(equalToConstant: 250).isActive = true
        popup.heightAnchor.constraint(equalToConstant: 26).isActive = true
        return popup
    }

    private func row(_ label: String, _ control: NSView) -> NSStackView {
        let caption = NSTextField(labelWithString: label)
        caption.font = .systemFont(ofSize: 13)
        caption.textColor = .secondaryLabelColor
        caption.widthAnchor.constraint(equalToConstant: 64).isActive = true
        let row = NSStackView(views: [caption, control])
        row.orientation = .horizontal
        row.spacing = 8
        row.alignment = .centerY
        return row
    }

    private static func intervalTitle(_ value: Double) -> String {
        String(format: "%.1f 秒", value)
    }

    @objc private func toggle() { onToggle?() }

    @objc private func retry() { onRetry?() }

    @objc private func intervalChanged() {
        let index = intervalPopup.indexOfSelectedItem
        guard Settings.intervalOptions.indices.contains(index) else { return }
        onInterval?(Settings.intervalOptions[index])
    }

    @objc private func sourceChanged() {
        let index = sourcePopup.indexOfSelectedItem
        guard AppLanguage.sources.indices.contains(index) else { return }
        onSource?(AppLanguage.sources[index])
    }

    @objc private func targetChanged() {
        let index = targetPopup.indexOfSelectedItem
        guard AppLanguage.targets.indices.contains(index) else { return }
        onTarget?(AppLanguage.targets[index])
    }

    @objc private func engineChanged() {
        let index = enginePopup.indexOfSelectedItem
        guard EngineKind.allCases.indices.contains(index) else { return }
        onEngine?(EngineKind.allCases[index])
    }

    @objc private func coverChanged() { onCover?(coverCheckbox.state == .on) }

    @objc private func stabilityChanged() { onStability?(stabilityCheckbox.state == .on) }

    @objc private func paragraphChanged() { onParagraph?(paragraphCheckbox.state == .on) }

    @objc private func openLocalAISettings() { onLocalAISettings?() }

    @objc private func openPermission() { onPermission?() }

    @objc private func openLanguagePack() { onLanguagePack?() }

    @objc private func openExcludeApps() { onExcludeApps?() }

    @objc private func filterModeChanged() {
        let index = filterModePopup.indexOfSelectedItem
        guard AppFilterMode.allCases.indices.contains(index) else { return }
        onFilterMode?(AppFilterMode.allCases[index])
    }

    @objc private func openKeyboardProtection() { onKeyboardProtection?() }
}
