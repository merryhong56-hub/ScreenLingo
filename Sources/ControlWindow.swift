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
    private var coverCheckbox: NSButton!
    private var excludedLabel: NSTextField!

    var onToggle: (() -> Void)?
    var onSource: ((AppLanguage) -> Void)?
    var onTarget: ((AppLanguage) -> Void)?
    var onEngine: ((EngineKind) -> Void)?
    var onCover: ((Bool) -> Void)?
    var onPermission: (() -> Void)?
    var onLanguagePack: (() -> Void)?
    var onExcludeApps: (() -> Void)?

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
        refresh(running: startButton?.title.hasPrefix("停止") == true)
    }

    func refresh(running: Bool) {
        guard startButton != nil else { return }
        startButton.title = running ? "停止屏幕翻译" : "开始屏幕翻译"
        statusLabel.stringValue = running ? "正在实时翻译屏幕" : "已停止"
        statusLabel.textColor = running ? .systemGreen : .secondaryLabelColor
        sourcePopup?.selectItem(withTitle: settings.source.name)
        targetPopup?.selectItem(withTitle: settings.target.name)
        enginePopup?.selectItem(withTitle: settings.engine.name)
        coverCheckbox?.state = settings.coverBackground ? .on : .off
        let excluded = settings.excludedBundleIDs.count
        excludedLabel?.stringValue = excluded == 0 ? "所有窗口都会翻译" : "已排除 \(excluded) 个应用"
        excludedLabel?.textColor = excluded == 0 ? .secondaryLabelColor : .systemOrange
    }

    private func build() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 480),
                            styleMask: [.titled, .closable],
                            backing: .buffered, defer: false)
        panel.title = "屏幕翻译"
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

        let title = NSTextField(labelWithString: "屏幕翻译")
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        stack.addArrangedSubview(title)

        let subtitle = NSTextField(labelWithString: "实时截屏 · 译文原位覆盖 · 不挡鼠标键盘")
        subtitle.font = .systemFont(ofSize: 12)
        subtitle.textColor = .secondaryLabelColor
        stack.addArrangedSubview(subtitle)

        statusLabel = NSTextField(labelWithString: "已停止")
        statusLabel.font = .systemFont(ofSize: 13, weight: .medium)
        statusLabel.textColor = .secondaryLabelColor
        stack.addArrangedSubview(statusLabel)

        sourcePopup = makePopup(AppLanguage.sources.map { $0.name }, action: #selector(sourceChanged))
        targetPopup = makePopup(AppLanguage.targets.map { $0.name }, action: #selector(targetChanged))
        enginePopup = makePopup([EngineKind.local, EngineKind.online].map { $0.name }, action: #selector(engineChanged))

        stack.addArrangedSubview(row("源语言", sourcePopup))
        stack.addArrangedSubview(row("目标语言", targetPopup))
        stack.addArrangedSubview(row("翻译引擎", enginePopup))

        coverCheckbox = NSButton(checkboxWithTitle: "用背景色盖住原文", target: self, action: #selector(coverChanged))
        coverCheckbox.font = .systemFont(ofSize: 13)
        stack.addArrangedSubview(coverCheckbox)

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

        let excludeButton = NSButton(title: "选择不翻译的软件…", target: self, action: #selector(openExcludeApps))
        excludeButton.bezelStyle = .rounded
        stack.addArrangedSubview(excludeButton)

        excludedLabel = NSTextField(labelWithString: "所有窗口都会翻译")
        excludedLabel.font = .systemFont(ofSize: 11)
        excludedLabel.textColor = .secondaryLabelColor
        stack.addArrangedSubview(excludedLabel)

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
        popup.widthAnchor.constraint(equalToConstant: 250).isActive = true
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

    @objc private func toggle() { onToggle?() }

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
        onEngine?(enginePopup.indexOfSelectedItem == 1 ? .online : .local)
    }

    @objc private func coverChanged() { onCover?(coverCheckbox.state == .on) }

    @objc private func openPermission() { onPermission?() }

    @objc private func openLanguagePack() { onLanguagePack?() }

    @objc private func openExcludeApps() { onExcludeApps?() }
}
