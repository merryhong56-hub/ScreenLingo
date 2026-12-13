import Cocoa
import Carbon
import Translation
import CoreGraphics
import ScreenCaptureKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = Settings.shared
    private let scanner = ScreenScanner()
    private let analyzer = TextAnalyzer()
    private let translator = TranslationService()
    private let overlay = OverlayManager()
    private let languageWindow = LanguagePackWindowController()
    private let focusProtector = FocusProtector()
    private let stabilityGate = TextStabilityGate()
    private lazy var control = ControlWindowController(settings: settings)
    private lazy var localAISettingsWindow = LocalAISettingsWindowController(settings: settings)
    private var lastFrontWindowID: CGWindowID?
    private var lastActiveBundleID: String?

    private var statusItem: NSStatusItem!
    private var running = false
    private var starting = false
    private var busy = false
    private var generation = 0
    private var timer: Timer?
    private var scanTask: Task<Void, Never>?
    private var analysisTask: Task<[(DisplayShot, AnalyzerOutput)], Never>?
    private var startTask: Task<Void, Never>?
    private var startGeneration = 0
    private var sessionInactive = false
    private var screenLocked = false
    private var autoLanguagePromptShown = false
    private var pendingMissingLanguageCodes: [String] = []

    private var isPaused: Bool { sessionInactive || screenLocked }
    private typealias ScreenState = (hash: UInt64, blocks: [OverlayBlock], thumbnail: [UInt8], protection: UInt64)
    private var screenStates: [CGDirectDisplayID: ScreenState] = [:]
    private var permissionAlertShown = false
    private var translationCache: [String: String] = [:]
    private let translationMemory = TranslationMemoryStore()
    private var recentContext: [String: [TranslationContextItem]] = [:]
    private var stabilityFollowups: [CGDirectDisplayID: Int] = [:]
    private var captureFailures = 0
    private var captureBackoffUntil: TimeInterval = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        STLog.log("app launched, args=\(CommandLine.arguments)")
        translationCache = translationMemory.entries
        setupStatusItem()
        setupMainMenu()
        control.onToggle = { [weak self] in self?.toggleScanning() }
        control.onSource = { [weak self] language in self?.applySource(language) }
        control.onTarget = { [weak self] language in self?.applyTarget(language) }
        control.onEngine = { [weak self] engine in self?.applyEngine(engine) }
        control.onInterval = { [weak self] interval in self?.applyInterval(interval) }
        control.onCover = { [weak self] cover in self?.applyCover(cover) }
        control.onPermission = { [weak self] in self?.openPrivacySettings() }
        control.onLanguagePack = { [weak self] in self?.openLanguageWindow() }
        control.onExcludeApps = { [weak self] in self?.presentExcludedAppsPicker() }
        control.onFilterMode = { [weak self] mode in self?.applyFilterMode(mode) }
        control.onKeyboardProtection = { [weak self] in self?.openAccessibilitySettings() }
        control.onRetry = { [weak self] in self?.retryTranslation() }
        control.onStability = { [weak self] enabled in
            self?.settings.stabilityGateEnabled = enabled
            self?.stabilityGate.resetAll()
            self?.stabilityFollowups.removeAll()
        }
        control.onParagraph = { [weak self] enabled in
            self?.settings.paragraphMergeEnabled = enabled
            self?.restartIfRunning()
        }
        control.onLocalAISettings = { [weak self] in self?.localAISettingsWindow.show() }
        localAISettingsWindow.onSave = { [weak self] _ in
            self?.restartIfRunning()
            self?.control.refreshSettings()
        }
        overlay.coverBackground = settings.coverBackground
        overlay.onWindowsChanged = { [weak self] in
            self?.invalidateScanner()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
                                               name: NSApplication.didChangeScreenParametersNotification,
                                               object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeAppChanged),
                                                          name: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(systemDidWake),
                                                          name: NSWorkspace.didWakeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sessionDidResign),
                                                          name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sessionDidBecomeActive),
                                                          name: NSWorkspace.sessionDidBecomeActiveNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(screenDidLock),
            name: Notification.Name("com.apple.screenIsLocked"), object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(screenDidUnlock),
            name: Notification.Name("com.apple.screenIsUnlocked"), object: nil)
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(activateFromSecondInstance),
            name: Notification.Name("com.merryhong.screentranslator.activate"), object: nil)
        refreshScreenLocked()
        if CommandLine.arguments.contains("--autostart") {
            requestStartScanning()
        } else {
            control.show(running: running)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopScanning(clearOverlay: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        control.show(running: running)
        return false
    }

    private func setupMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        let showItem = NSMenuItem(title: "显示控制窗口", action: #selector(showControlWindow), keyEquivalent: "")
        showItem.target = self
        appMenu.addItem(showItem)
        let pack = NSMenuItem(title: "准备翻译语言包…", action: #selector(openLanguageWindow), keyEquivalent: "")
        pack.target = self
        appMenu.addItem(pack)
        appMenu.addItem(.separator())
        let quit = NSMenuItem(title: "退出屏幕翻译", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        appMenu.addItem(quit)
        appItem.submenu = appMenu
        NSApp.mainMenu = main
    }

    @objc private func showControlWindow() {
        control.show(running: running)
    }

    @objc private func activateFromSecondInstance() {
        NSApp.activate(ignoringOtherApps: true)
        control.show(running: running)
    }

    // MARK: - 控制窗口回调

    private func applySource(_ language: AppLanguage) {
        guard language != settings.source else { return }
        settings.source = language
        autoLanguagePromptShown = false
        pendingMissingLanguageCodes = []
        restartIfRunning()
        control.refreshSettings()
    }

    private func applyTarget(_ language: AppLanguage) {
        guard language != settings.target else { return }
        settings.target = language
        // 目标语言变了，自动检测缺包提示和候选集合都要重新检查。
        autoLanguagePromptShown = false
        pendingMissingLanguageCodes = []
        restartIfRunning()
        control.refreshSettings()
    }

    private func applyEngine(_ engine: EngineKind) {
        guard engine != settings.engine else { return }
        if engine == .online && !settings.onlineConsentGiven {
            let alert = NSAlert()
            alert.messageText = "在线翻译会发送识别出的文字"
            alert.informativeText = "在线引擎使用 MyMemory 服务：屏幕 OCR 识别出的待翻译文字（可能包含非英文内容）会发送到 MyMemory；截图、窗口标题和应用信息不会上传。是否继续？"
            alert.addButton(withTitle: "同意并继续")
            alert.addButton(withTitle: "取消")
            if alert.runModal() != .alertFirstButtonReturn {
                control.refreshSettings()
                return
            }
            settings.onlineConsentGiven = true
        }
        settings.engine = engine
        restartIfRunning()
        control.refreshSettings()
    }

    private func applyInterval(_ interval: Double) {
        guard interval != settings.interval else { return }
        settings.interval = interval
        updateRemovalDelay()
        if running, !isPaused { startTimer() }
        control.refreshSettings()
    }

    private func updateRemovalDelay() {
        overlay.removalDelay = max(0.22, min(0.9, settings.interval * 1.5))
    }

    private func applyCover(_ cover: Bool) {
        guard cover != settings.coverBackground else { return }
        settings.coverBackground = cover
        overlay.coverBackground = cover
        control.refreshSettings()
    }

    // MARK: - 菜单

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.image = NSImage(systemSymbolName: "character.bubble",
                                   accessibilityDescription: "屏幕翻译")
            button.image?.isTemplate = true
            button.toolTip = "屏幕翻译"
        }

        let menu = NSMenu()
        menu.delegate = self

        let startItem = NSMenuItem(title: "开始屏幕翻译", action: #selector(toggleScanning), keyEquivalent: "t")
        startItem.target = self
        startItem.tag = 100
        menu.addItem(startItem)

        menu.addItem(.separator())

        let sourceItem = NSMenuItem(title: "源语言", action: nil, keyEquivalent: "")
        let sourceMenu = NSMenu()
        for language in AppLanguage.sources {
            let item = NSMenuItem(title: language.name, action: #selector(selectSource(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = language.rawValue
            sourceMenu.addItem(item)
        }
        sourceItem.submenu = sourceMenu
        menu.addItem(sourceItem)

        let targetItem = NSMenuItem(title: "目标语言", action: nil, keyEquivalent: "")
        let targetMenu = NSMenu()
        for language in AppLanguage.targets {
            let item = NSMenuItem(title: language.name, action: #selector(selectTarget(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = language.rawValue
            targetMenu.addItem(item)
        }
        targetItem.submenu = targetMenu
        menu.addItem(targetItem)

        let engineItem = NSMenuItem(title: "翻译引擎", action: nil, keyEquivalent: "")
        let engineMenu = NSMenu()
        for engine in EngineKind.allCases {
            let item = NSMenuItem(title: engine.name, action: #selector(selectEngine(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = engine.rawValue
            engineMenu.addItem(item)
        }
        engineItem.submenu = engineMenu
        menu.addItem(engineItem)

        let coverItem = NSMenuItem(title: "用背景色覆盖原文", action: #selector(toggleCover), keyEquivalent: "")
        coverItem.target = self
        coverItem.tag = 200
        menu.addItem(coverItem)

        let intervalItem = NSMenuItem(title: "刷新间隔", action: nil, keyEquivalent: "")
        let intervalMenu = NSMenu()
        for (index, value) in Settings.intervalOptions.enumerated() {
            let item = NSMenuItem(title: String(format: "%.1f 秒", value),
                                  action: #selector(selectInterval(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            intervalMenu.addItem(item)
        }
        intervalItem.submenu = intervalMenu
        menu.addItem(intervalItem)

        let retryItem = NSMenuItem(title: "重试翻译", action: #selector(retryTranslation), keyEquivalent: "r")
        retryItem.target = self
        retryItem.tag = 400
        menu.addItem(retryItem)

        menu.addItem(.separator())

        let prepareItem = NSMenuItem(title: "准备翻译语言包…", action: #selector(openLanguageWindow), keyEquivalent: "")
        prepareItem.target = self
        menu.addItem(prepareItem)

        let excludeItem = NSMenuItem(title: "软件翻译范围…", action: #selector(presentExcludedAppsPicker), keyEquivalent: "")
        excludeItem.target = self
        excludeItem.tag = 302
        menu.addItem(excludeItem)

        let permissionItem = NSMenuItem(title: "屏幕录制权限", action: #selector(openPrivacySettings), keyEquivalent: "")
        permissionItem.target = self
        permissionItem.tag = 300
        menu.addItem(permissionItem)

        let keyboardItem = NSMenuItem(title: "键盘输入保护…", action: #selector(openAccessibilitySettings), keyEquivalent: "")
        keyboardItem.target = self
        keyboardItem.tag = 301
        menu.addItem(keyboardItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "退出屏幕翻译", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let startItem = menu.item(withTag: 100) else { return }
        startItem.title = running ? "停止屏幕翻译" : "开始屏幕翻译"
        if running {
            startItem.image = NSImage(systemSymbolName: "stop.circle", accessibilityDescription: nil)
        } else {
            startItem.image = NSImage(systemSymbolName: "play.circle", accessibilityDescription: nil)
        }

        if let sourceMenu = menu.item(withTitle: "源语言")?.submenu {
            for item in sourceMenu.items {
                let value = (item.representedObject as? String).flatMap(AppLanguage.init(rawValue:))
                item.state = (value == settings.source) ? .on : .off
            }
        }
        if let targetMenu = menu.item(withTitle: "目标语言")?.submenu {
            for item in targetMenu.items {
                let value = (item.representedObject as? String).flatMap(AppLanguage.init(rawValue:))
                item.state = (value == settings.target) ? .on : .off
            }
        }
        if let engineMenu = menu.item(withTitle: "翻译引擎")?.submenu {
            for item in engineMenu.items {
                let value = (item.representedObject as? String).flatMap(EngineKind.init(rawValue:))
                item.state = (value == settings.engine) ? .on : .off
            }
        }
        if let coverItem = menu.item(withTag: 200) {
            coverItem.state = settings.coverBackground ? .on : .off
        }
        if let intervalMenu = menu.item(withTitle: "刷新间隔")?.submenu {
            for item in intervalMenu.items {
                item.state = (Settings.intervalOptions[safe: item.tag] == settings.interval) ? .on : .off
            }
        }
        if let permissionItem = menu.item(withTag: 300) {
            permissionItem.title = CGPreflightScreenCaptureAccess() ? "屏幕录制权限：已授权" : "屏幕录制权限：未授权（点此设置）"
        }
        if let keyboardItem = menu.item(withTag: 301) {
            keyboardItem.title = FocusProtector.isTrusted ? "键盘输入保护：已启用" : "键盘输入保护：需辅助功能权限"
        }
        if let scopeItem = menu.item(withTag: 302) {
            scopeItem.title = "软件翻译范围：\(settings.appFilterMode.shortName)…"
        }
        if let prepareItem = menu.item(withTitle: "准备翻译语言包…") {
            prepareItem.isEnabled = settings.engine == .local
        }
    }

    // MARK: - 动作

    @objc private func toggleScanning() {
        if running {
            stopScanning(clearOverlay: true)
            updateStatusIcon()
        } else if starting {
            cancelStartup()
        } else {
            requestStartScanning()
        }
    }

    @objc private func selectSource(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let language = AppLanguage(rawValue: raw) else { return }
        applySource(language)
    }

    @objc private func selectTarget(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let language = AppLanguage(rawValue: raw), language != .auto else { return }
        applyTarget(language)
    }

    @objc private func selectEngine(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let engine = EngineKind(rawValue: raw) else { return }
        guard engine != settings.engine else { return }
        if engine == .online && !settings.onlineConsentGiven {
            guard confirmOnlineConsent() else { return }
        }
        settings.engine = engine
        restartIfRunning()
        control.refreshSettings()
    }

    @objc private func toggleCover() {
        settings.coverBackground.toggle()
        overlay.coverBackground = settings.coverBackground
        control.refreshSettings()
    }

    @objc private func selectInterval(_ sender: NSMenuItem) {
        guard let value = Settings.intervalOptions[safe: sender.tag] else { return }
        guard value != settings.interval else { return }
        settings.interval = value
        updateRemovalDelay()
        if running, !isPaused { startTimer() }
        control.refreshSettings()
    }

    @objc private func retryTranslation() {
        clearTranslationCache()
        Task { @MainActor in
            await translator.resetFailures()
            if self.running {
                self.restartIfRunning()
            } else if !self.starting {
                self.requestStartScanning()
            }
        }
    }

    private func preferredLanguagePackSource() -> AppLanguage {
        if settings.source != .auto { return settings.source }
        if let first = pendingMissingLanguageCodes.first,
           let language = AppLanguage.normalized(first), language != settings.target {
            return language
        }
        return AppLanguage.allCases.first { $0 != .auto && $0 != settings.target } ?? .english
    }

    private func showLanguageWindow(source: AppLanguage) {
        // 不静默修改引擎；准备语言包只是辅助操作，用户取消不应改变当前翻译引擎。
        languageWindow.show(source: source, target: settings.target) { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                await self.translator.resetFailures()
                self.translationCache.removeAll()
                // 语言包状态已变化，自动检测的缺包提示与候选集合必须重新计算。
                self.autoLanguagePromptShown = false
                self.pendingMissingLanguageCodes = []
                // 语言包 ready 后旧失败状态/缓存已清，但静止画面不会产生 changed；
                // 运行中重启扫描，确保缺失语言包的行立即重新出现。
                if self.running {
                    self.restartIfRunning()
                }
            }
        }
    }

    @objc private func openLanguageWindow() {
        showLanguageWindow(source: preferredLanguagePackSource())
    }

    @objc private func openPrivacySettings() {
        if !CGPreflightScreenCaptureAccess() {
            _ = CGRequestScreenCaptureAccess()
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openAccessibilitySettings() {
        if !FocusProtector.isTrusted {
            _ = FocusProtector.requestAccess()
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private func presentAccessibilityPrompt() {
        let alert = NSAlert()
        alert.messageText = "开启键盘输入保护？"
        alert.informativeText = "为了避免译文盖住你正在输入的内容，屏幕翻译需要“辅助功能”权限来识别当前输入框。\n\n不开启也可以正常翻译屏幕，只是输入框内的英文仍可能被译文覆盖。授权后如未立即生效，请重新启动本应用。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "暂不启用")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            _ = FocusProtector.requestAccess()
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    @objc private func activeAppChanged(_ notification: Notification) {
        guard running else { return }
        // 任何应用被激活都先撤掉旧译文；包括切回本应用控制窗时，
        // 否则上一界面的译文会继续压在控制窗口/新界面上。
        focusProtector.clearCache()
        generation += 1
        cancelCurrentScan()
        overlay.clear()
        screenStates.removeAll()
        lastFrontWindowID = nil
        scanOnce()
    }

    /// 屏幕锁定状态。NSWorkspace.sessionDidResign 只覆盖会话切换，
    /// 普通锁屏必须读 CGSession 字典或监听 com.apple.screenIsLocked。
    private func screenLockedNow() -> Bool? {
        // 不需要每 0.1 秒打日志：正常未锁屏的会话字典里可能根本没有这个键。
        guard let dict = CGSessionCopyCurrentDictionary() as? [String: Any] else { return nil }
        if let number = dict["CGSSessionScreenIsLocked"] as? NSNumber {
            return number.boolValue
        }
        if let locked = dict["CGSSessionScreenIsLocked"] as? Bool {
            return locked
        }
        return nil
    }

    /// 查询锁屏状态。查询不可用时只保留当前已知状态，绝不用 false 覆盖 true；
    /// 也不能反过来把“会话字典没有锁屏键”当成 locked，否则正常桌面会永远暂停。
    private func refreshScreenLocked() {
        guard let locked = screenLockedNow() else { return }
        let previous = screenLocked
        screenLocked = locked
        if previous != locked { STLog.log("screenLock changed \(previous) -> \(locked)") }
    }

    private func noteScreenLockedForScan() {
        guard !screenLocked else { return }
        screenLocked = true
        STLog.log("scanOnce blocked: screen is locked")
    }

    private func pauseScanning(reason: String) {
        guard running else { return }
        STLog.log("pause scanning: \(reason)")
        generation += 1
        cancelCurrentScan()
        timer?.invalidate()
        timer = nil
        overlay.clear()
        screenStates.removeAll()
        control.showStatus(reason, color: .systemOrange)
        updateStatusIcon()
    }

    /// 只有既没有锁屏、也没有会话暂停时才恢复；didWake 与解锁/会话恢复都走这里。
    private func resumeScanningIfPossible() {
        guard running, !isPaused else {
            if running {
                let reason = sessionInactive ? "会话非活动，翻译已暂停" : "屏幕已锁定，翻译暂停"
                control.showStatus(reason, color: .systemOrange)
            }
            return
        }
        captureBackoffUntil = 0
        captureFailures = 0
        generation += 1
        cancelCurrentScan()
        overlay.showAll()
        invalidateScanner()
        screenStates.removeAll()
        startTimer()
        scanOnce()
    }

    @objc private func screenDidLock() {
        screenLocked = true
        STLog.log("screenDidLock: screenLocked=true")
        guard running else { return }
        pauseScanning(reason: "屏幕已锁定，翻译暂停")
    }

    @objc private func screenDidUnlock() {
        // 收到解锁通知就说明屏幕已经解锁；这里不要再用可能滞后的 CGSession 查询
        // 覆盖成 true，否则会卡在“已解锁但仍暂停”。
        screenLocked = false
        guard running else { return }
        resumeScanningIfPossible()
    }

    @objc private func systemDidWake() {
        guard running else { return }
        captureBackoffUntil = 0
        captureFailures = 0
        // 唤醒时可能还停在锁屏画面；锁屏就不要先扫一帧。
        refreshScreenLocked()
        generation += 1
        cancelCurrentScan()
        if isPaused {
            control.showStatus("屏幕已锁定/会话未激活，翻译暂停", color: .systemOrange)
            updateStatusIcon()
            return
        }
        invalidateScanner()
        screenStates.removeAll()
        startTimer()
        scanOnce()
    }

    @objc private func sessionDidResign() {
        sessionInactive = true
        guard running else { return }
        pauseScanning(reason: "会话非活动，翻译已暂停")
    }

    @objc private func sessionDidBecomeActive() {
        sessionInactive = false
        refreshScreenLocked()
        guard running, !isPaused else { return }
        resumeScanningIfPossible()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }

    @objc private func screensChanged() {
        guard running else { return }
        overlay.removeAll()
        generation += 1
        cancelCurrentScan()
        screenStates.removeAll()
        invalidateScanner()
        scanOnce()
    }

    // MARK: - 启动与权限

    /// 启动是一个独立、可取消的任务。权限等待/语言包检查期间用户可以点“取消启动”，
    /// 不会出现 5 秒后原来的启动流程又自己开始的情况。
    private func requestStartScanning() {
        guard !running, !starting else { return }
        startGeneration += 1
        let startGen = startGeneration
        starting = true
        control.setStarting(true, running: false)
        control.showStatus("正在启动屏幕翻译…", color: .systemOrange)
        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.beginScanning(generation: startGen)
        }
    }

    private func beginScanning(generation startGen: Int) async {
        guard !running, startGeneration == startGen, !Task.isCancelled else { return }
        defer {
            // 只有仍属于这次启动时才清状态；stopScanning/再次启动会把 generation 递增。
            if startGeneration == startGen {
                starting = false
                startTask = nil
                control.setStarting(false, running: running)
            }
        }
        STLog.log("beginScanning, source=\(settings.source.code) target=\(settings.target.code) engine=\(settings.engine.rawValue)")
        if settings.source != .auto, settings.source.code == settings.target.code {
            control.showStatus("源语言和目标语言相同，无法翻译", color: .systemOrange)
            let alert = NSAlert()
            alert.messageText = "源语言和目标语言相同"
            alert.informativeText = "请把源语言或目标语言改成不同语言；相同语言之间没有可执行的翻译。"
            alert.addButton(withTitle: "知道了")
            alert.runModal()
            return
        }
        captureFailures = 0
        captureBackoffUntil = 0
        control.showStatus("正在检查屏幕录制权限…", color: .systemOrange)
        if !CGPreflightScreenCaptureAccess() {
            permissionAlertShown = false
            STLog.log("preflight false, requesting…")
            control.showStatus("正在等待屏幕录制授权…请在系统设置中允许（5 秒）", color: .systemOrange)
            _ = CGRequestScreenCaptureAccess()
            var granted = false
            // 每轮都检查取消：用户点“取消启动”后不能继续轮询，更不能在 5 秒后自动开始。
            for _ in 0..<10 {
                do {
                    try await Task.sleep(nanoseconds: 500_000_000)
                } catch {
                    return
                }
                guard startGeneration == startGen, !Task.isCancelled else { return }
                if CGPreflightScreenCaptureAccess() {
                    granted = true
                    break
                }
            }
            if !granted {
                STLog.log("permission still denied after waiting")
                control.showStatus("未获得屏幕录制权限，无法读取屏幕", color: .systemOrange)
                presentPermissionAlert()
                return
            }
            STLog.log("permission granted while waiting")
        }
        guard startGeneration == startGen, !Task.isCancelled else { return }

        if settings.engine == .local, settings.source != .auto {
            let installed = await translator.installedStatus(from: settings.source.code, to: settings.target.code)
            guard startGeneration == startGen, !Task.isCancelled else { return }
            if !installed {
                control.showStatus("缺少离线语言包", color: .systemOrange)
                // 返回 true 表示用户选择“使用在线翻译”，当前启动流程继续；
                // 返回 false 表示准备语言包/取消，本次启动结束，不再递归启动。
                if !presentLanguageAlert() {
                    return
                }
            }
        }
        if settings.engine == .local, settings.source == .auto {
            let shouldContinue = await checkAutoLanguagePacks(generation: startGen)
            guard startGeneration == startGen, !Task.isCancelled else { return }
            if !shouldContinue { return }
        }

        guard startGeneration == startGen, !Task.isCancelled else { return }
        startScanning()
    }

    /// 自动检测会按画面识别出 en/ja/ko/fr 等语言，但系统语言包是逐对安装的。
    /// 启动时检查一遍候选语言，缺失时明确提示，而不是等到运行时变成“部分失败”。
    private func checkAutoLanguagePacks(generation startGen: Int) async -> Bool {
        guard startGeneration == startGen, !Task.isCancelled else { return false }
        guard !autoLanguagePromptShown else { return true }
        autoLanguagePromptShown = true
        // 候选从 AppLanguage 派生，补齐 zh/ar/th/vi；排除目标语言本身，避免 en→en 这类无效语言对。
        let candidates = AppLanguage.allCases
            .filter { $0 != .auto && $0 != settings.target }
            .map(\.code)
        var missing: [String] = []
        for code in candidates {
            let installed = await translator.installedStatus(from: code, to: settings.target.code)
            guard startGeneration == startGen, !Task.isCancelled else { return false }
            if !installed { missing.append(code) }
        }
        pendingMissingLanguageCodes = missing
        guard !missing.isEmpty else { return true }
        control.showStatus("自动检测缺少语言包：\(missing.joined(separator: "/"))", color: .systemOrange)
        let alert = NSAlert()
        alert.messageText = "自动检测需要多套离线语言包"
        alert.informativeText = "当前目标语言缺少 \(missing.joined(separator: "、")) 的语言包。可以继续使用自动检测，识别到这些语言的行会显示“部分翻译失败”；也可以先固定源语言，或到系统设置下载对应语言包。"
        alert.addButton(withTitle: "继续自动检测")
        alert.addButton(withTitle: "准备缺失语言包…")
        if alert.runModal() == .alertSecondButtonReturn,
           let first = missing.first,
           let language = AppLanguage.normalized(first) {
            showLanguageWindow(source: language)
            return false
        }
        return true
    }

    private func startScanning() {
        STLog.log("startScanning, interval=\(settings.interval)")
        generation += 1
        running = true
        starting = false
        startTask = nil
        sessionInactive = false
        refreshScreenLocked()
        scanTask?.cancel()
        scanTask = nil
        busy = false
        updateRemovalDelay()
        screenStates.removeAll()
        control.setStarting(false, running: true)
        if isPaused {
            control.showStatus("屏幕已锁定/会话未激活，翻译暂停", color: .systemOrange)
            updateStatusIcon()
            return
        }
        control.showStatus("正在启动屏幕翻译…", color: .systemGreen)
        overlay.removeAll()
        invalidateScanner()
        // 键盘输入保护是可选增强，不能因为辅助功能未授权就阻塞屏幕翻译。
        // 权限只在用户主动点菜单“键盘输入保护…”时请求。
        if !FocusProtector.isTrusted {
            settings.keyboardProtectionPrompted = true
        }
        startTimer()
        updateStatusIcon()
        scanOnce()
    }

    private func stopScanning(clearOverlay: Bool) {
        STLog.log("stopScanning gen=\(generation)")
        // 先取消可能仍在权限等待/语言包检查中的启动任务，避免 stop 之后它又 startScanning。
        startGeneration += 1
        startTask?.cancel()
        startTask = nil
        starting = false
        control.setStarting(false, running: false)
        generation += 1
        running = false
        sessionInactive = false
        // 保留已知锁屏状态：stop 时不一定能立即查到；下一次 startScanning 会重新刷新。
        scanTask?.cancel()
        scanTask = nil
        analysisTask?.cancel()
        analysisTask = nil
        timer?.invalidate()
        timer = nil
        busy = false
        screenStates.removeAll()
        stabilityGate.resetAll()
        stabilityFollowups.removeAll()
        if clearOverlay {
            overlay.hideAll()
            overlay.removeAll()
        }
        updateStatusIcon()
    }

    private func cancelStartup() {
        guard starting else { return }
        STLog.log("cancelStartup")
        startGeneration += 1
        startTask?.cancel()
        startTask = nil
        starting = false
        control.setStarting(false, running: false)
        control.showStatus("已停止", color: .secondaryLabelColor)
        updateStatusIcon()
    }

    private func restartIfRunning() {
        guard running else { return }
        stopScanning(clearOverlay: true)
        requestStartScanning()
    }

    private func invalidateScanner() {
        Task { await scanner.invalidate() }
    }

    /// 让正在进行的扫描作废，但保留 running 状态；下一次 scanOnce 可以立即开始。
    private func cancelCurrentScan() {
        scanTask?.cancel()
        scanTask = nil
        analysisTask?.cancel()
        analysisTask = nil
        busy = false
    }

    private func startTimer() {
        timer?.invalidate()
        let interval = max(0.1, settings.interval)
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.scanOnce()
            }
        }
        timer.tolerance = min(0.2, interval * 0.5)
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        button.image = NSImage(systemSymbolName: running ? "character.bubble.fill" : "character.bubble",
                               accessibilityDescription: "屏幕翻译")
        button.image?.isTemplate = true
        button.appearsDisabled = false
        control.update(running: running)
    }

    // MARK: - 扫描流程

    /// 自己应用的所有可见窗口区域（控制窗、软件选择面板等），用于强制跳过 OCR 和覆盖层。
    /// 不能只依赖 windowRegions 的“最上层”判断：覆盖层/悬浮窗可能让顺序判断失效。
    private func ownWindowRects(for shot: DisplayShot) -> [CGRect] {
        let primaryScreen = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
        let primaryHeight = primaryScreen?.frame.height ?? shot.screenFrame.height
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        var rects: [CGRect] = []
        for window in list {
            guard let layer = window[kCGWindowLayer as String] as? Int, layer >= 0, layer <= 8,
                  let ownerPID = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  ownerPID == getpid(),
                  let b = window[kCGWindowBounds as String] as? [String: Any] else { continue }
            let alpha = (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            guard alpha > 0.05, layer != 1 else { continue }
            let x = (b["X"] as? NSNumber)?.doubleValue ?? 0
            let y = (b["Y"] as? NSNumber)?.doubleValue ?? 0
            let width = (b["Width"] as? NSNumber)?.doubleValue ?? 0
            let height = (b["Height"] as? NSNumber)?.doubleValue ?? 0
            guard width > 30, height > 30 else { continue }
            let cocoaRect = CGRect(x: x, y: primaryHeight - y - height, width: width, height: height)
            let local = CGRect(x: cocoaRect.minX - shot.screenFrame.minX,
                               y: shot.screenFrame.maxY - cocoaRect.maxY,
                               width: cocoaRect.width,
                               height: cocoaRect.height)
            let clipped = local.intersection(CGRect(origin: .zero, size: shot.pointSize))
            if !clipped.isNull, clipped.width > 2, clipped.height > 2 { rects.append(clipped) }
        }
        return rects
    }

    /// 按前后顺序把屏幕上的窗口换算成本地坐标，供 OCR 判断文字属于哪个应用
    private func windowRegions(for shot: DisplayShot) -> [WindowRegion] {
        let primaryScreen = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
        let primaryHeight = primaryScreen?.frame.height ?? shot.screenFrame.height
        let screenBounds = CGRect(origin: .zero, size: shot.pointSize)
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        var regions: [WindowRegion] = []
        for window in list {
            guard let layer = window[kCGWindowLayer as String] as? Int, layer >= 0, layer <= 8,
                  let b = window[kCGWindowBounds as String] as? [String: Any] else { continue }
            let alpha = (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            guard alpha > 0.05 else { continue }
            let ownerPID = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
            let x = (b["X"] as? NSNumber)?.doubleValue ?? 0
            let y = (b["Y"] as? NSNumber)?.doubleValue ?? 0
            let width = (b["Width"] as? NSNumber)?.doubleValue ?? 0
            let height = (b["Height"] as? NSNumber)?.doubleValue ?? 0
            guard width > 4, height > 4 else { continue }
            let cocoaRect = CGRect(x: x, y: primaryHeight - y - height, width: width, height: height)
            let local = CGRect(x: cocoaRect.minX - shot.screenFrame.minX,
                               y: shot.screenFrame.maxY - cocoaRect.maxY,
                               width: cocoaRect.width,
                               height: cocoaRect.height)
            let clipped = local.intersection(screenBounds)
            guard !clipped.isNull, clipped.width > 1, clipped.height > 1 else { continue }

            if ownerPID == getpid() {
                // 自己应用的窗口（控制窗、软件选择面板等）都挡住，避免把自己的设置界面也翻译。
                // 覆盖层 NSPanel 是 layer 1，直接跳过，否则整屏都会被当成“不翻译”。
                if layer != 1, clipped.width > 30, clipped.height > 30 {
                    regions.append(WindowRegion(rect: clipped, isExcluded: true))
                }
                continue
            }

            let bundle = ownerPID.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier }
            regions.append(WindowRegion(rect: clipped,
                                        isExcluded: !settings.shouldTranslate(bundleID: bundle)))
        }
        // 没有任何普通窗口覆盖的地方就是桌面背景；Finder 是否被勾选决定桌面能否翻译。
        let desktopEnabled = settings.shouldTranslate(bundleID: "com.apple.finder")
        regions.append(WindowRegion(rect: screenBounds, isExcluded: !desktopEnabled))
        return regions
    }

    /// 系统授权/密码等模态窗口出现时，先隐藏译文层，避免盖住系统提示
    private static func protectionSignature(_ rects: [CGRect]) -> UInt64 {
        var hasher = Hasher()
        for rect in rects.sorted(by: { ($0.minY, $0.minX) < ($1.minY, $1.minX) }) {
            hasher.combine(Int(rect.minX.rounded()))
            hasher.combine(Int(rect.minY.rounded()))
            hasher.combine(Int(rect.width.rounded()))
            hasher.combine(Int(rect.height.rounded()))
        }
        return UInt64(bitPattern: Int64(hasher.finalize()))
    }

    static func hasBlockingSystemUI() -> Bool {
        let blockedOwners: Set<String> = [
            "universalAccessAuthWarn", "SecurityAgent", "CoreServicesUIAgent",
            "loginwindow", "ScreenSaverEngine"
        ]
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list {
            let owner = w[kCGWindowOwnerName as String] as? String ?? ""
            guard blockedOwners.contains(owner) else { continue }
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            guard layer <= 8 else { continue }
            let alpha = (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            guard alpha > 0.05 else { continue }
            // 不要用 [String: CGFloat] 桥接；CGWindow 字典里的数字是 NSNumber，
            // 桥接失败会让系统密码框保护形同虚设。
            if let b = w[kCGWindowBounds as String] as? [String: Any],
               let width = (b["Width"] as? NSNumber)?.doubleValue,
               let height = (b["Height"] as? NSNumber)?.doubleValue,
               width > 60, height > 20 {
                STLog.log("blocking system UI owner=\(owner) layer=\(layer) alpha=\(alpha)")
                return true
            }
        }
        return false
    }

    /// 当前前台普通窗口的 CGWindowID；包含自己的控制窗，跳过自己的透明覆盖层
    private func frontmostWindowID() -> CGWindowID? {
        // 控制窗口/选择面板可能悬在别的应用上方，但应用本身不一定是 active；
        // 把它算作前台窗口，这样扫描时会先清掉旧译文，避免旧译文继续压在控制窗上。
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for window in list {
            guard let layer = window[kCGWindowLayer as String] as? Int, layer >= 0, layer <= 8,
                  let number = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let owner = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { continue }
            // 自己的控制窗/软件选择面板也要算作前台窗口：它们可能悬在别的应用上方，
            // 但应用本身不一定被激活（例如程序化切换）。跳过自己的透明覆盖层即可。
            if owner == getpid(), layer == 1 { continue }
            let alpha = (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            guard alpha > 0.05,
                  let b = window[kCGWindowBounds as String] as? [String: Any],
                  (b["Width"] as? NSNumber)?.doubleValue ?? 0 > 20,
                  (b["Height"] as? NSNumber)?.doubleValue ?? 0 > 20 else { continue }
            return number
        }
        return nil
    }

    /// 把辅助功能返回的全局坐标（左上角原点）换算成某块屏幕的局部坐标
    private func localRects(fromQuartz rect: CGRect, for shot: DisplayShot) -> CGRect? {
        let primaryScreen = NSScreen.screens.first { $0.frame.origin == .zero } ?? NSScreen.screens.first
        let primaryHeight = primaryScreen?.frame.height ?? shot.screenFrame.height
        let cocoa = CGRect(x: rect.minX,
                           y: primaryHeight - rect.maxY,
                           width: rect.width,
                           height: rect.height)
        let local = CGRect(x: cocoa.minX - shot.screenFrame.minX,
                           y: shot.screenFrame.maxY - cocoa.maxY,
                           width: cocoa.width,
                           height: cocoa.height)
        let clipped = local.intersection(CGRect(origin: .zero, size: shot.pointSize))
        guard !clipped.isNull, clipped.width > 2, clipped.height > 2 else { return nil }
        return clipped
    }

    func scanOnce() {
        guard running, !busy, !isPaused else { return }
        // 锁屏通知可能延迟/丢失；每轮扫描入口再查一次，查询不可用时不阻断。
        if screenLockedNow() == true {
            noteScreenLockedForScan()
            pauseScanning(reason: "屏幕已锁定，翻译暂停")
            return
        }
        // 系统密码框/钥匙串等安全输入状态下，不读取、不覆盖屏幕，避免泄露或遮挡。
        if IsSecureEventInputEnabled() {
            overlay.clear()
            screenStates.removeAll()
            control.showStatus("检测到安全输入（密码框），翻译已暂停", color: .systemOrange)
            return
        }
        if ProcessInfo.processInfo.systemUptime < captureBackoffUntil { return }
        // 兜底：不依赖 NSWorkspace 通知。即使用 AppleScript/程序化激活切回本应用，
        // 也在第一帧扫描时清掉上一界面的旧译文，避免它们继续盖在新界面上。
        let activeBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if let last = lastActiveBundleID, last != activeBundle {
            STLog.log("active app changed \(last) -> \(activeBundle ?? "nil"), clearing overlay")
            overlay.clear()
            screenStates.removeAll()
            stabilityGate.resetAll()
            stabilityFollowups.removeAll()
            lastFrontWindowID = nil
        }
        lastActiveBundleID = activeBundle
        if Self.hasBlockingSystemUI() {
            overlay.clear()
            screenStates.removeAll()
            return
        }
        // 前台窗口变了（同一应用内切窗口，或从别的应用切回来）就立刻清空旧界面译文。
        // 通知会在应用切换时先清一次；这里再按窗口 ID 兜底，覆盖同一应用内切窗口的情况。
        let frontID = frontmostWindowID()
        if let frontID, let previous = lastFrontWindowID, previous != frontID {
            STLog.log("front window changed \(previous) -> \(frontID), clearing overlay")
            overlay.clear()
            screenStates.removeAll()
            stabilityGate.resetAll()
            stabilityFollowups.removeAll()
        }
        lastFrontWindowID = frontID

        busy = true
        let currentGeneration = generation
        let task = Task { @MainActor in
            defer {
                // 只有仍属于本次扫描时才复位 busy。stop/切屏/切应用会把 generation
                // 递增并 cancel 旧任务；旧任务不能把新任务的 busy 清掉，否则会出现
                // 两次 captureAll 并发。
                if self.generation == currentGeneration {
                    self.busy = false
                    self.scanTask = nil
                }
            }
        let source = settings.source
        let target = settings.target
        let engine = settings.engine
        let cover = settings.coverBackground
        let mergeParagraphs = settings.paragraphMergeEnabled
        let stabilityEnabled = settings.stabilityGateEnabled
        let localAIConfig = engine == .localAI ? settings.localAIConfig : nil
        let statesSnapshot = screenStates

            let shots: [DisplayShot]
            var recoveredFromCaptureFailure = false
            do {
                shots = try await scanner.captureAll()
                // 取消标记只设置标志位；截屏返回后必须自己检查，否则旧任务仍会 OCR、
                // 翻译甚至把上一个界面的文字发到在线引擎。
                guard !Task.isCancelled,
                      self.generation == currentGeneration,
                      !self.isPaused else { return }
                recoveredFromCaptureFailure = self.captureFailures > 0
                self.captureFailures = 0
                self.captureBackoffUntil = 0
            } catch {
                // 截屏失败不终止会话：退避后由定时器继续重试。权限被撤销时也保持
                // “正在重试”状态，用户重新授权后无需重新开始。
                guard !Task.isCancelled, !self.isPaused else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.running, self.generation == currentGeneration else { return }
                    self.captureFailures += 1
                    let delay = min(8.0, 0.4 * pow(2, Double(min(self.captureFailures - 1, 5))))
                    self.captureBackoffUntil = ProcessInfo.processInfo.systemUptime + delay
                    self.overlay.clear()
                    // 只清覆盖层不够：画面 hash 还留在 screenStates 里，恢复后
                    // 同一画面会被判成“未变化”，静态页面的译文永远不会回来。
                    self.screenStates.removeAll()
                    self.lastFrontWindowID = nil
                    if self.captureFailures == 1 {
                        self.control.showStatus("读取屏幕失败，正在重试：\(error.localizedDescription)", color: .systemOrange)
                    }
                    STLog.log("capture failed #\(self.captureFailures), retry in \(delay)s")
                }
                return
            }

            // 去掉已离开的显示器
            let activeIDs = Set(shots.map { $0.displayID })
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == currentGeneration else { return }
                for id in self.screenStates.keys where !activeIDs.contains(id) {
                    self.overlay.remove(displayID: id)
                    self.screenStates[id] = nil
                    self.invalidateScanner()
                }
            }

            guard !Task.isCancelled, self.generation == currentGeneration, !self.isPaused else { return }
            let focusRegions = await focusProtector.focusedEditableRegions()
            let protectedByDisplay = Dictionary(shots.map { shot in
                var rects = focusRegions.compactMap { localRects(fromQuartz: $0.rect, for: shot) }
                rects.append(contentsOf: ownWindowRects(for: shot))
                return (shot.displayID, rects)
            }, uniquingKeysWith: { first, _ in first })
            overlay.applyProtection(protectedByDisplay)
            if !focusRegions.isEmpty {
                STLog.log("focus protected regions=\(protectedByDisplay.mapValues { $0.count })")
            }

            let protectionSignatureByDisplay = Dictionary(shots.map { shot in
                (shot.displayID, Self.protectionSignature(protectedByDisplay[shot.displayID] ?? []))
            }, uniquingKeysWith: { first, _ in first })
            let changed = shots.filter { shot in
                guard let state = statesSnapshot[shot.displayID] else { return true }
                // 保护集合（输入框/自己窗口）变化时即使像素 hash 不变也要重扫，
                // 否则被保护移除的译文不会恢复。
                if state.protection != (protectionSignatureByDisplay[shot.displayID] ?? 0) { return true }
                if state.hash == shot.hash { return false }
                return Self.thumbnailDiffers(old: state.thumbnail, new: shot.thumbnail)
            }
            STLog.log("scan: shots=\(shots.count) changed=\(changed.count)")
            if changed.isEmpty {
                if recoveredFromCaptureFailure {
                    self.control.showStatus("正在实时翻译屏幕", color: .systemGreen)
                }
                return
            }

            let sceneFastByDisplay = Dictionary(shots.map { shot in
                let fast = statesSnapshot[shot.displayID].map {
                    Self.sceneChanged(old: $0.thumbnail, new: shot.thumbnail)
                } ?? false
                return (shot.displayID, fast)
            }, uniquingKeysWith: { first, _ in first })
            STLog.log("scene fast=\(sceneFastByDisplay)")
            let windowRegionsByDisplay = Dictionary(shots.map { shot in
                (shot.displayID, windowRegions(for: shot))
            }, uniquingKeysWith: { first, _ in first })
            guard !Task.isCancelled, self.generation == currentGeneration, !self.isPaused else { return }
            let analysis = Task.detached(priority: .userInitiated) { [analyzer] in
                changed.map { shot in
                    if Task.isCancelled { return (shot, AnalyzerOutput(lines: [], allTextRects: [])) }
                    return autoreleasepool {
                        let output = analyzer.analyzeFull(
                            shot: shot, source: source, target: target,
                            windowRegions: windowRegionsByDisplay[shot.displayID] ?? [],
                            protectedRects: protectedByDisplay[shot.displayID] ?? [],
                            mergeParagraphs: mergeParagraphs)
                        return (shot, output)
                    }
                }
            }
            self.analysisTask = analysis
            let analyzedRaw = await analysis.value
            if self.generation == currentGeneration { self.analysisTask = nil }
            guard !Task.isCancelled, self.generation == currentGeneration, !self.isPaused else { return }

            // 两帧稳定闸门：第一帧只记候选，第二帧文本/位置一致才放行。
            // 这样滚动中的半行和动画对白不会被立即送去翻译。
            var analyzed = analyzedRaw
            var pendingStability: [CGDirectDisplayID: Bool] = [:]
            if stabilityEnabled {
                analyzed = analyzedRaw.map { item in
                    let shot = item.0
                    let output = item.1
                    let gated = stabilityGate.filter(output.lines, displayID: shot.displayID)
                    if gated.pending { pendingStability[shot.displayID] = true }
                    return (shot, AnalyzerOutput(lines: gated.lines, allTextRects: output.allTextRects))
                }
                STLog.log("stability gate pending=\(pendingStability.keys)")
            } else {
                stabilityGate.resetAll()
            }

            let engineTag = engine == .localAI
                ? "localAI|\(localAIConfig?.cacheSignature ?? "")"
                : engine.rawValue

            // 汇总需要翻译的文本；常见界面用语直接用固定译法
            var translations: [String: String] = [:]
            var textGroups: [String: [String]] = [:]
            for (_, output) in analyzed {
                for line in output.lines {
                    let cacheKey = "\(line.sourceCode)|\(line.text)"
                    if let term = UITermGlossary.translation(for: line.text, target: target) {
                        translations[cacheKey] = term
                        continue
                    }
                    // 保留大小写和句末标点：Hello. / Hello! / HELLO 不应共享同一条译文。
                    let stableText = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let persistentKey = "\(engineTag)|\(target.code)|\(line.sourceCode)|\(stableText)"
                    if let cached = translationCache[persistentKey] {
                        translations[cacheKey] = cached
                        continue
                    }
                    let key = line.sourceCode
                    if textGroups[key] == nil { textGroups[key] = [] }
                    if !(textGroups[key]?.contains(line.text) ?? false) {
                        textGroups[key]?.append(line.text)
                    }
                }
            }

            STLog.log("lines per shot: \(analyzed.map { $0.1.lines.count }) groups=\(textGroups.mapValues { $0.count })")
            var partialFailures: [String] = []
            var firstTranslationError: String?

            @MainActor func store(_ result: [String: String], sourceCode: String) {
                for (key, value) in result {
                    translations["\(sourceCode)|\(key)"] = value
                    let stable = key.trimmingCharacters(in: .whitespacesAndNewlines)
                    let memoryKey = "\(engineTag)|\(target.code)|\(sourceCode)|\(stable)"
                    translationCache[memoryKey] = value
                    translationMemory.set(value, forKey: memoryKey)
                }
                if settings.engine == .localAI, settings.localAIContextEnabled {
                    var items = recentContext[sourceCode] ?? []
                    for (source, translated) in result {
                        if let index = items.firstIndex(where: { $0.source == source }) {
                            items[index] = TranslationContextItem(source: source, translation: translated)
                        } else {
                            items.append(TranslationContextItem(source: source, translation: translated))
                        }
                    }
                    recentContext[sourceCode] = Array(items.suffix(8))
                }
                translationMemory.flushAsync()
            }

            for (sourceCode, texts) in textGroups {
                guard !Task.isCancelled, self.generation == currentGeneration, !self.isPaused else { return }
                do {
                    let context = (engine == .localAI && settings.localAIContextEnabled)
                        ? (recentContext[sourceCode] ?? [])
                        : []
                    let result = try await translator.translate(texts: texts, from: sourceCode,
                                                                 to: target.code, mode: engine,
                                                                 localAIConfig: localAIConfig,
                                                                 context: context)
                    guard !Task.isCancelled, self.generation == currentGeneration, !self.isPaused else { return }
                    store(result, sourceCode: sourceCode)
                } catch {
                    // 一个语言组失败不应该让整个实时会话停掉。先尝试逐条降级，
                    // 成功的行仍然显示；失败的行保留原文，并在控制窗提示“部分失败”。
                    // 注意：组错误本身不能无条件记成部分失败，否则逐条重试全部成功
                    // 仍会显示橙色误报；等最终 missingCount 出来再决定。
                    STLog.log("translation group failed \(sourceCode): \(error.localizedDescription)")
                    if firstTranslationError == nil {
                        firstTranslationError = "\(sourceCode): \(error.localizedDescription)"
                    }
                    for text in texts {
                        guard !Task.isCancelled, self.generation == currentGeneration, !self.isPaused else { return }
                        do {
                            let result = try await translator.translate(texts: [text], from: sourceCode,
                                                                         to: target.code, mode: engine,
                                                                         localAIConfig: localAIConfig,
                                                                         context: recentContext[sourceCode] ?? [])
                            guard !Task.isCancelled, self.generation == currentGeneration, !self.isPaused else { return }
                            store(result, sourceCode: sourceCode)
                        } catch {
                            STLog.log("line translation failed: \(error.localizedDescription)")
                        }
                    }
                }
            }

            let expectedCount = textGroups.values.reduce(0) { $0 + $1.count }
            let missingCount = textGroups.reduce(0) { partial, group in
                partial + group.value.filter { translations["\(group.key)|\($0)"] == nil }.count
            }
            if missingCount > 0 {
                let detail = firstTranslationError ?? "语言包未安装或在线服务不可用"
                partialFailures.append("缺少 \(missingCount)/\(expectedCount) 条译文（\(detail)）")
            }
            STLog.log("translated entries=\(translations.count) expected=\(expectedCount) missing=\(missingCount) failures=\(partialFailures.count)")
            let changedThumbnails: [CGDirectDisplayID: [UInt8]] = Dictionary(changed.map { ($0.displayID, $0.thumbnail) },
                                                                             uniquingKeysWith: { first, _ in first })
            var results: [ScreenResult] = []
            for (shot, output) in analyzed {
                var blocks: [OverlayBlock] = []
                for line in output.lines {
                    guard let translation = translations["\(line.sourceCode)|\(line.text)"] else { continue }
                    let cleaned = translation.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !cleaned.isEmpty else { continue }
                    if cleaned.compare(line.text, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
                        continue
                    }
                    blocks.append(OverlayBlock(rect: line.rect,
                                               text: cleaned,
                                               backgroundColor: line.backgroundColor,
                                               textColor: line.textColor,
                                               fontSize: line.fontSize,
                                               bold: line.bold))
                }
                STLog.log("screen \(shot.displayID) blocks=\(blocks.count) of lines=\(output.lines.count)")
                results.append(ScreenResult(displayID: shot.displayID,
                                            screenFrame: shot.screenFrame,
                                            blocks: blocks,
                                            hash: shot.hash,
                                            fastRemove: sceneFastByDisplay[shot.displayID] ?? false,
                                            protectedRects: protectedByDisplay[shot.displayID] ?? [],
                                            sourceRects: output.allTextRects))
            }

            let uiTaskCancelled = Task.isCancelled
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      self.running,
                      !uiTaskCancelled,
                      self.generation == currentGeneration,
                      !self.isPaused,
                      !IsSecureEventInputEnabled(),
                      !Self.hasBlockingSystemUI(),
                      self.screenLockedNow() != true else {
                    self?.overlay.clear()
                    return
                }
                self.overlay.coverBackground = cover
                self.overlay.apply(results)
                for result in results {
                    let thumbnail = changedThumbnails[result.displayID] ?? []
                    let protection = protectionSignatureByDisplay[result.displayID] ?? 0
                    if pendingStability[result.displayID] == true {
                        // 第一帧只记候选：把 hash 置 0，确保下一轮仍会 OCR 并确认稳定。
                        // 最多补一次，避免动画文字让 0.1 秒档无限重复识别。
                        let attempts = (self.stabilityFollowups[result.displayID] ?? 0) + 1
                        self.stabilityFollowups[result.displayID] = attempts
                        let hash: UInt64 = attempts <= 1 ? 0 : result.hash
                        self.screenStates[result.displayID] = (hash, result.blocks, thumbnail, protection)
                    } else {
                        self.stabilityFollowups[result.displayID] = 0
                        self.screenStates[result.displayID] = (result.hash, result.blocks, thumbnail, protection)
                    }
                }
                if partialFailures.isEmpty {
                    self.control.showStatus("正在实时翻译屏幕", color: .systemGreen)
                } else {
                    self.control.showStatus("部分翻译失败，继续运行：\(partialFailures[0])", color: .systemOrange)
                }
            }
        }
        scanTask = task
    }

    /// 大幅画面变化：滚动、翻页、切标签、拖动窗口等。用于立即撤掉旧译文，避免残影。
    private static func sceneChanged(old: [UInt8], new: [UInt8]) -> Bool {
        guard old.count == new.count, old.count > 0 else { return true }
        var changedPixels = 0
        for index in old.indices where abs(Int(old[index]) - Int(new[index])) >= 20 {
            changedPixels += 1
        }
        // 320x200 缩略图中 16% 以上的像素明显变化，视为场景切换；普通光标/文字输入远低于此值
        return Double(changedPixels) / Double(old.count) > 0.16
    }

    private static func thumbnailDiffers(old: [UInt8], new: [UInt8]) -> Bool {
        guard old.count == new.count, old.count > 0 else { return true }
        var changedPixels = 0
        var totalDelta = 0
        for index in old.indices {
            let delta = abs(Int(old[index]) - Int(new[index]))
            totalDelta += delta
            if delta >= 14 { changedPixels += 1 }
        }
        if changedPixels > 90 { return true }
        return Double(totalDelta) / Double(old.count) > 1.6
    }

    private func shouldRescan(_ shot: DisplayShot) -> Bool {
        if let state = screenStates[shot.displayID], state.hash == shot.hash {
            return false
        }
        return true
    }

    // MARK: - 提示

    private func confirmOnlineConsent() -> Bool {
        let alert = NSAlert()
        alert.messageText = "使用在线翻译？"
        alert.informativeText = "在线翻译会把屏幕 OCR 识别出的待翻译文字（可能包含非英文内容）发送到第三方服务 MyMemory（mymemory.translated.net）。截图、窗口标题和应用信息不会上传。\n\n本地离线翻译不会上传任何内容。"
        alert.addButton(withTitle: "使用在线翻译")
        alert.addButton(withTitle: "取消")
        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return false }
        settings.onlineConsentGiven = true
        return true
    }

    private func installedApplicationNames() -> [(String, String)] {
        var result: [(String, String)] = []
        let roots = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
        let fm = FileManager.default
        for root in roots {
            guard let urls = try? fm.contentsOfDirectory(at: URL(fileURLWithPath: root),
                                                         includingPropertiesForKeys: nil) else { continue }
            for url in urls where url.pathExtension == "app" {
                guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                      id != Bundle.main.bundleIdentifier else { continue }
                var name = fm.displayName(atPath: url.path)
                if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
                result.append((id, name))
            }
        }
        return result
    }

    @objc private func presentExcludedAppsPicker() {
        var seen = Set<String>()
        var apps: [(String, String)] = []
        // 运行中的应用不再只筛 .regular：菜单栏/辅助类应用也应能被排除。
        for app in NSWorkspace.shared.runningApplications {
            guard let id = app.bundleIdentifier,
                  id != Bundle.main.bundleIdentifier, !seen.contains(id) else { continue }
            seen.insert(id)
            apps.append((id, app.localizedName ?? id))
        }
        // 未运行但已安装的应用也加入列表，白名单模式可以提前添加。
        for (id, name) in installedApplicationNames() where !seen.contains(id) {
            seen.insert(id)
            apps.append((id, name))
        }
        // 桌面背景属于 Finder；单独列出，方便控制桌面是否翻译。
        if !seen.contains("com.apple.finder") {
            seen.insert("com.apple.finder")
            apps.append(("com.apple.finder", "桌面（Finder）"))
        } else if let index = apps.firstIndex(where: { $0.0 == "com.apple.finder" }) {
            apps[index].1 = "桌面（Finder）"
        }
        // 已勾选但当前没运行的软件也列出来，方便取消勾选
        for id in settings.selectedBundleIDs where !seen.contains(id) {
            seen.insert(id)
            var name = id
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                name = FileManager.default.displayName(atPath: url.path)
                if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            }
            apps.append((id, name))
        }
        apps.sort { $0.1.localizedStandardCompare($1.1) == .orderedAscending }

        let mode = settings.appFilterMode
        let alert = NSAlert()
        alert.messageText = mode == .exclude ? "选择不翻译的软件" : "选择只翻译的软件"
        alert.informativeText = mode == .exclude
            ? "勾选的软件不会被翻译；未勾选的软件正常翻译。勾选“桌面（Finder）”可关闭桌面背景翻译。"
            : "只有勾选的软件会被翻译；其他软件和桌面都会被忽略。勾选“桌面（Finder）”可翻译桌面背景。"
        let pickerWidth: CGFloat = 400
        let pickerHeight: CGFloat = 300
        let container = NSView(frame: NSRect(x: 0, y: 0, width: pickerWidth, height: pickerHeight))
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: pickerWidth, height: pickerHeight - 38))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.drawsBackground = false
        let docHeight = max(scroll.frame.height, CGFloat(apps.count) * 26 + 8)
        let doc = FlippedView(frame: NSRect(x: 0, y: 0, width: pickerWidth - 16, height: docHeight))
        let selected = Set(settings.selectedBundleIDs)
        var boxes: [NSButton] = []
        for (index, item) in apps.enumerated() {
            let box = NSButton(checkboxWithTitle: item.1, target: nil, action: nil)
            box.frame = NSRect(x: 8, y: CGFloat(index) * 26 + 3, width: pickerWidth - 30, height: 22)
            box.state = selected.contains(item.0) ? .on : .off
            box.tag = index
            doc.addSubview(box)
            boxes.append(box)
        }
        scroll.documentView = doc
        container.addSubview(scroll)

        let invert = NSButton(title: "反转勾选", target: nil, action: nil)
        invert.bezelStyle = .rounded
        invert.frame = NSRect(x: pickerWidth - 112, y: pickerHeight - 32, width: 96, height: 26)
        let checker = ChecklistInverter(boxes: boxes)
        invert.target = checker
        invert.action = #selector(ChecklistInverter.invert(_:))
        container.addSubview(invert)
        let hint = NSTextField(labelWithString: "勾选后，下面的保存按钮生效")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.frame = NSRect(x: 0, y: pickerHeight - 30, width: pickerWidth - 120, height: 20)
        container.addSubview(hint)
        alert.accessoryView = container
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        settings.selectedBundleIDs = boxes.compactMap { box -> String? in
            box.state == .on ? apps[safe: box.tag]?.0 : nil
        }
        invalidateScanner()
        clearTranslationCache()
        if running { restartIfRunning() }
        control.refreshSettings()
    }

    private func applyFilterMode(_ mode: AppFilterMode) {
        guard mode != settings.appFilterMode else { return }
        settings.appFilterMode = mode
        invalidateScanner()
        clearTranslationCache()
        if running { restartIfRunning() }
        control.refreshSettings()
    }

    private func presentPermissionAlert() {
        guard !permissionAlertShown else { return }
        permissionAlertShown = true
        let alert = NSAlert()
        alert.messageText = "需要屏幕录制权限"
        alert.informativeText = "请到 系统设置 › 隐私与安全性 › 屏幕录制 中勾选“屏幕翻译”，然后退出并重新打开本应用。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "稍后")
        if alert.runModal() == .alertFirstButtonReturn {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    /// 返回 true 表示用户选择切换到在线翻译，调用方可以继续启动；
    /// 返回 false 表示准备语言包或取消，调用方不能再递归启动。
    private func presentLanguageAlert() -> Bool {
        let alert = NSAlert()
        alert.messageText = "\(settings.source.name) → \(settings.target.name) 的离线语言包尚未安装"
        alert.informativeText = "可以先下载 Apple 离线语言包，或改用在线翻译立即使用。\n\n下载路径：系统设置 › 通用 › 语言与地区 › 翻译语言。"
        alert.addButton(withTitle: "准备语言包…")
        alert.addButton(withTitle: "使用在线翻译")
        alert.addButton(withTitle: "取消")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            showLanguageWindow(source: preferredLanguagePackSource())
            return false
        case .alertSecondButtonReturn:
            guard confirmOnlineConsent() else { return false }
            settings.engine = .online
            control.refreshSettings()
            return true
        default:
            return false
        }
    }

    private func presentTranslationFailure(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = "翻译失败"
        alert.informativeText = "\(error.localizedDescription)\n\n可在“准备翻译语言包…”中下载 Apple 离线语言包，或在菜单里切换到在线翻译。"
        alert.addButton(withTitle: "准备语言包…")
        alert.addButton(withTitle: "好")
        if alert.runModal() == .alertFirstButtonReturn {
            showLanguageWindow(source: preferredLanguagePackSource())
        }
    }

    private func clearTranslationCache() {
        translationCache.removeAll(keepingCapacity: true)
        translationMemory.clear()
        translationMemory.flushAsync()
    }

    private func presentCaptureError(_ error: Error) {
        STLog.log("capture error: \(error)")
        let alert = NSAlert()
        alert.messageText = "无法读取屏幕"
        alert.informativeText = "\(error.localizedDescription)\n\n请确认已允许“屏幕翻译”录制屏幕。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "好")
        if alert.runModal() == .alertFirstButtonReturn {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

/// 软件选择面板的“反转勾选”按钮；勾选状态反转后，点保存才会真正生效。
final class ChecklistInverter: NSObject {
    private let boxes: [NSButton]

    init(boxes: [NSButton]) {
        self.boxes = boxes
        super.init()
    }

    @objc func invert(_ sender: Any?) {
        for box in boxes {
            box.state = box.state == .on ? .off : .on
        }
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
