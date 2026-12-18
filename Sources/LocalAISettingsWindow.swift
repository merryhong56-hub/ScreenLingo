import AppKit

/// 本地 AI（OpenAI 兼容）配置窗口。与主控制窗分开，避免主窗过长。
final class LocalAISettingsWindowController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let settings: Settings
    private var window: NSPanel?
    private var endpointField: NSTextField!
    private var modelField: NSTextField!
    private var keyField: NSSecureTextField!
    private var temperatureField: NSTextField!
    private var maxTokensField: NSTextField!
    private var contextCheckbox: NSButton!
    private var statusLabel: NSTextField!
    private var scopeLabel: NSTextField!
    private var modelListPopup: NSPopUpButton!
    private var fetchModelsButton: NSButton!
    private var testButton: NSButton!
    var onSave: ((LocalAIConfig) -> Void)?

    init(settings: Settings) {
        self.settings = settings
        super.init()
    }

    func show() {
        let needsCenter = window == nil
        if needsCenter { build() }
        endpointField.stringValue = settings.localAIEndpoint
        modelField.stringValue = settings.localAIModel
        keyField.stringValue = settings.localAIAPIKey
        keyField.placeholderString = settings.localAIAPIKeyReadFailed
            ? "Keychain 读取失败：留空将保留原 Key"
            : "没有鉴权就留空"
        temperatureField.stringValue = String(format: "%.2f", settings.localAITemperature)
        maxTokensField.stringValue = String(settings.localAIMaxTokens)
        contextCheckbox.state = settings.localAIContextEnabled ? .on : .off
        updateScopeLabel()
        let keyStorage = settings.localAIAPIKeyStorageDescription
        if settings.localAIAPIKeyReadFailed {
            statusLabel.stringValue = "Keychain 读取失败：当前使用内存缓存/备用值，保存时留空不会删除原 Key。存储：\(keyStorage)。"
            statusLabel.textColor = .systemOrange
        } else {
            statusLabel.stringValue = settings.localAIConfig.isLoopback
                ? "Bionic 默认端口 1235；LM Studio 默认 1234。API Key 存储：\(keyStorage)。"
                : "当前不是本机回环地址：OCR 文字和 API Key 会发送到该服务器；HTTP 为明文传输。API Key 存储：\(keyStorage)。"
            statusLabel.textColor = settings.localAIConfig.isLoopback ? .secondaryLabelColor : .systemOrange
        }
        window?.title = settings.localAIConfig.isLoopback ? "本地 AI 设置" : "远程 AI 设置"
        resetModelList()
        NSApp.activate(ignoringOtherApps: true)
        if needsCenter { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 630, height: 600),
                            styleMask: [.titled, .closable],
                            backing: .buffered, defer: false)
        panel.title = "本地 AI 设置"
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        let content = NSView()
        panel.contentView = content

        let stack = NSStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 16, right: 20)
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor)
        ])

        let title = NSTextField(labelWithString: "本地 AI 翻译")
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        stack.addArrangedSubview(title)

        let subtitle = NSTextField(wrappingLabelWithString: "兼容 OpenAI /v1/chat/completions 的服务：Bionic（LM Studio）、Ollama、LocalAI 等。默认只连接 127.0.0.1；改成局域网或公网地址后，OCR 文字会离开本机。")
        subtitle.font = .systemFont(ofSize: 11)
        subtitle.textColor = .secondaryLabelColor
        subtitle.preferredMaxLayoutWidth = 500
        stack.addArrangedSubview(subtitle)

        endpointField = NSTextField(string: settings.localAIEndpoint)
        endpointField.placeholderString = "http://127.0.0.1:1235/v1"
        endpointField.delegate = self
        endpointField.widthAnchor.constraint(equalToConstant: 280).isActive = true
        let presetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        presetPopup.addItems(withTitles: ["常用预设…", "Bionic（127.0.0.1:1235）",
                                          "LM Studio（127.0.0.1:1234）", "Ollama（127.0.0.1:11434）"])
        presetPopup.target = self
        presetPopup.action = #selector(applyPreset(_:))
        presetPopup.bezelStyle = .rounded
        presetPopup.widthAnchor.constraint(equalToConstant: 170).isActive = true
        presetPopup.setAccessibilityLabel("常用服务预设")
        let endpointRow = NSStackView(views: [captionLabel("服务地址", width: 74), endpointField, presetPopup])
        endpointRow.orientation = .horizontal
        endpointRow.spacing = 8
        stack.addArrangedSubview(endpointRow)

        scopeLabel = NSTextField(labelWithString: "")
        scopeLabel.font = .systemFont(ofSize: 11)
        scopeLabel.textColor = .secondaryLabelColor
        stack.addArrangedSubview(scopeLabel)

        modelField = NSTextField(string: settings.localAIModel)
        modelField.placeholderString = "qwen2.5-1.5b-instruct"
        modelField.widthAnchor.constraint(equalToConstant: 300).isActive = true
        fetchModelsButton = NSButton(title: "获取模型列表", target: self, action: #selector(fetchModels))
        fetchModelsButton.bezelStyle = .rounded
        let modelRow = NSStackView(views: [captionLabel("模型名称", width: 74), modelField, fetchModelsButton])
        modelRow.orientation = .horizontal
        modelRow.spacing = 8
        stack.addArrangedSubview(modelRow)

        modelListPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        modelListPopup.addItem(withTitle: "点击“获取模型列表”选择服务端可用模型")
        modelListPopup.isEnabled = false
        modelListPopup.target = self
        modelListPopup.action = #selector(modelListSelected(_:))
        modelListPopup.widthAnchor.constraint(equalToConstant: 390).isActive = true
        modelListPopup.setAccessibilityLabel("服务端可用模型列表")
        let modelListRow = NSStackView(views: [captionLabel("可用模型", width: 74), modelListPopup])
        modelListRow.orientation = .horizontal
        modelListRow.spacing = 8
        stack.addArrangedSubview(modelListRow)

        keyField = NSSecureTextField(string: settings.localAIAPIKey)
        keyField.placeholderString = "没有鉴权就留空"
        stack.addArrangedSubview(row("API Key", keyField, width: 390))

        temperatureField = NSTextField(string: String(format: "%.2f", settings.localAITemperature))
        temperatureField.widthAnchor.constraint(equalToConstant: 70).isActive = true
        maxTokensField = NSTextField(string: String(settings.localAIMaxTokens))
        maxTokensField.widthAnchor.constraint(equalToConstant: 90).isActive = true
        let params = NSStackView(views: [
            NSTextField(labelWithString: "温度"),
            temperatureField,
            NSTextField(labelWithString: "最大输出 tokens"),
            maxTokensField
        ])
        params.orientation = .horizontal
        params.spacing = 8
        stack.addArrangedSubview(params)

        contextCheckbox = NSButton(checkboxWithTitle: "发送近期屏幕文字作为术语上下文",
                                   target: nil, action: nil)
        contextCheckbox.state = settings.localAIContextEnabled ? .on : .off
        stack.addArrangedSubview(contextCheckbox)

        let contextHint = NSTextField(wrappingLabelWithString: "开启后，最多 6 行近期识别文字和译文会随请求发送到服务地址，用于统一专有名词；切换应用、窗口、语言或引擎时自动清空。使用远程地址时请谨慎开启。")
        contextHint.font = .systemFont(ofSize: 11)
        contextHint.textColor = .secondaryLabelColor
        contextHint.preferredMaxLayoutWidth = 500
        stack.addArrangedSubview(contextHint)

        let hint = NSTextField(wrappingLabelWithString: "建议 1.5B–3B 的非推理模型，温度 0.05–0.2；推理模型会先输出思考过程，实时翻译会明显变慢。")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        hint.preferredMaxLayoutWidth = 500
        stack.addArrangedSubview(hint)

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        testButton = NSButton(title: "测试连接", target: self, action: #selector(testConnection))
        testButton.bezelStyle = .rounded
        buttons.addArrangedSubview(testButton)

        let defaults = NSButton(title: "填入 Bionic 默认", target: self, action: #selector(fillDefaults))
        defaults.bezelStyle = .rounded
        buttons.addArrangedSubview(defaults)

        let save = NSButton(title: "保存", target: self, action: #selector(save))
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        buttons.addArrangedSubview(save)

        let cancel = NSButton(title: "关闭", target: self, action: #selector(close))
        cancel.bezelStyle = .rounded
        buttons.addArrangedSubview(cancel)
        stack.addArrangedSubview(buttons)

        statusLabel = NSTextField(wrappingLabelWithString: "Bionic 默认端口 1235；LM Studio 默认 1234。")
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.preferredMaxLayoutWidth = 500
        stack.addArrangedSubview(statusLabel)

        window = panel
    }

    private func row(_ label: String, _ field: NSTextField, width: CGFloat) -> NSStackView {
        let row = NSStackView(views: [captionLabel(label, width: 74), field])
        row.orientation = .horizontal
        row.spacing = 8
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        return row
    }

    private func captionLabel(_ label: String, width: CGFloat) -> NSTextField {
        let caption = NSTextField(labelWithString: label)
        caption.font = .systemFont(ofSize: 12)
        caption.textColor = .secondaryLabelColor
        caption.widthAnchor.constraint(equalToConstant: width).isActive = true
        return caption
    }

    private func updateScopeLabel() {
        guard let scopeLabel, let endpointField else { return }
        let trimmed = endpointField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        var probe = settings.localAIConfig
        probe.endpoint = trimmed
        if probe.chatCompletionsURL == nil {
            scopeLabel.stringValue = "服务地址无效：请填写 http://127.0.0.1:1235/v1 这类地址"
            scopeLabel.textColor = .systemOrange
        } else if probe.isLoopback {
            scopeLabel.stringValue = "当前是本机回环地址：OCR 文字不会离开本机"
            scopeLabel.textColor = .systemGreen
        } else {
            scopeLabel.stringValue = "当前是远程地址：OCR 文字、上下文和 API Key 会发送到该服务器\(probe.isPlainHTTP ? "（HTTP 明文）" : "")"
            scopeLabel.textColor = .systemOrange
        }
    }

    private func resetModelList() {
        modelListPopup?.removeAllItems()
        modelListPopup?.addItem(withTitle: "点击“获取模型列表”选择服务端可用模型")
        modelListPopup?.isEnabled = false
    }

    func controlTextDidChange(_ obj: Notification) {
        if let field = obj.object as? NSTextField, field === endpointField {
            updateScopeLabel()
        }
    }

    @objc private func applyPreset(_ sender: NSPopUpButton) {
        switch sender.indexOfSelectedItem {
        case 1:
            endpointField.stringValue = "http://127.0.0.1:1235/v1"
            resetModelList()
        case 2:
            endpointField.stringValue = "http://127.0.0.1:1234/v1"
            resetModelList()
        case 3:
            endpointField.stringValue = "http://127.0.0.1:11434/v1"
            resetModelList()
        default:
            break
        }
        sender.selectItem(at: 0)
        updateScopeLabel()
    }

    @objc private func fetchModels() {
        guard let config = currentConfig() else {
            showInvalidConfigMessage()
            return
        }
        guard confirmRemoteIfNeeded(config, persist: false) else { return }
        fetchModelsButton.isEnabled = false
        statusLabel.stringValue = config.isLoopback ? "正在读取本机模型列表…" : "正在读取远程模型列表（会发送 API Key）…"
        statusLabel.textColor = .secondaryLabelColor
        Task {
            do {
                let models = try await LocalAIClient.fetchModels(config: config)
                await MainActor.run {
                    self.fetchModelsButton.isEnabled = true
                    if models.isEmpty {
                        self.resetModelList()
                        self.statusLabel.stringValue = "服务返回了空的模型列表"
                        self.statusLabel.textColor = .systemOrange
                        return
                    }
                    self.modelListPopup.removeAllItems()
                    let current = self.modelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !current.isEmpty, !models.contains(current) {
                        // 不自动覆盖用户已填的模型；额外插入一条提示项，选择真实模型时才改写输入框。
                        self.modelListPopup.addItem(withTitle: "当前模型：\(current)（不在列表）")
                        for model in models { self.modelListPopup.addItem(withTitle: model) }
                        let placeholder = self.modelListPopup.item(at: 0)
                        placeholder?.isEnabled = false
                        self.modelListPopup.selectItem(at: 0)
                    } else {
                        self.modelListPopup.addItems(withTitles: models)
                        let index = models.firstIndex(of: current) ?? 0
                        self.modelListPopup.selectItem(at: index)
                        if current.isEmpty { self.modelField.stringValue = models[0] }
                    }
                    self.modelListPopup.isEnabled = true
                    self.statusLabel.stringValue = "发现 \(models.count) 个模型：\(models.joined(separator: "、"))"
                    self.statusLabel.textColor = .systemGreen
                }
            } catch {
                await MainActor.run {
                    self.fetchModelsButton.isEnabled = true
                    self.resetModelList()
                    self.statusLabel.stringValue = "获取模型列表失败：\(error.localizedDescription)"
                    self.statusLabel.textColor = .systemOrange
                }
            }
        }
    }

    @objc private func modelListSelected(_ sender: NSPopUpButton) {
        let title = sender.titleOfSelectedItem ?? ""
        guard !title.isEmpty, !title.hasPrefix("点击"), !title.hasPrefix("当前模型：") else { return }
        modelField.stringValue = title
        statusLabel.stringValue = "已选择模型 \(title)，点击“保存”生效。"
        statusLabel.textColor = .secondaryLabelColor
    }

    private func showInvalidConfigMessage() {
        let endpoint = endpointField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = modelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if endpoint.isEmpty {
            statusLabel.stringValue = "请填写服务地址"
        } else if model.isEmpty {
            statusLabel.stringValue = "请填写模型名称"
        } else {
            statusLabel.stringValue = "服务地址无效：请填写 http://127.0.0.1:1235/v1 这类地址"
        }
        statusLabel.textColor = .systemOrange
    }

    private func currentConfig() -> LocalAIConfig? {
        let endpoint = endpointField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = modelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !endpoint.isEmpty, !model.isEmpty else { return nil }
        let temperature = min(1.0, max(0.0, Double(temperatureField.stringValue) ?? 0.1))
        let maxTokens = min(4096, max(64, Int(maxTokensField.stringValue) ?? 800))
        let config = LocalAIConfig(endpoint: endpoint, model: model,
                                   apiKey: keyField.stringValue,
                                   temperature: temperature, maxTokens: maxTokens,
                                   contextEnabled: contextCheckbox.state == .on)
        guard config.chatCompletionsURL != nil else { return nil }
        return config
    }

    @objc private func fillDefaults() {
        endpointField.stringValue = LocalAIConfig.defaultEndpoint
        modelField.stringValue = LocalAIConfig.defaultModel
        keyField.stringValue = ""
        temperatureField.stringValue = "0.10"
        maxTokensField.stringValue = "800"
        resetModelList()
        updateScopeLabel()
    }

    @objc private func testConnection() {
        guard let config = currentConfig() else {
            showInvalidConfigMessage()
            return
        }
        guard confirmRemoteIfNeeded(config, persist: false) else { return }
        testButton.isEnabled = false
        statusLabel.stringValue = config.isLoopback ? "正在测试本机 AI…" : "正在测试远程 AI（将发送测试文本和 API Key）…"
        statusLabel.textColor = .secondaryLabelColor
        Task {
            do {
                let message = try await LocalAIClient.probe(config: config)
                await MainActor.run {
                    self.statusLabel.stringValue = message
                    self.statusLabel.textColor = .systemGreen
                    self.testButton.isEnabled = true
                }
            } catch {
                await MainActor.run {
                    self.statusLabel.stringValue = "测试失败：\(error.localizedDescription)"
                    self.statusLabel.textColor = .systemOrange
                    self.testButton.isEnabled = true
                }
            }
        }
    }

    @objc private func save() {
        guard let config = currentConfig() else {
            showInvalidConfigMessage()
            return
        }
        guard confirmRemoteIfNeeded(config, persist: true) else { return }
        let keyOutcome = settings.saveLocalAIAPIKey(config.apiKey)
        settings.localAIEndpoint = config.endpoint
        settings.localAIModel = config.model
        settings.localAITemperature = config.temperature
        settings.localAIMaxTokens = config.maxTokens
        settings.localAIContextEnabled = config.contextEnabled
        // 只在真正保存后发出一次信号，避免测试/获取列表阶段改变运行中的配置。
        onSave?(config)
        switch keyOutcome {
        case .preservedAfterReadFailure:
            statusLabel.stringValue = "配置已保存，但 API Key 未被覆盖或删除：Keychain 读取/删除失败，原 Key 保留。当前存储状态：\(settings.localAIAPIKeyStorageDescription)。"
            statusLabel.textColor = .systemOrange
        case .plaintextFallback where !config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty:
            statusLabel.stringValue = "配置已保存，但 Keychain 写入失败：API Key 明文保存在本机偏好设置中。建议检查钥匙串访问权限。"
            statusLabel.textColor = .systemOrange
        default:
            statusLabel.stringValue = "已保存。API Key 存储：\(settings.localAIAPIKeyStorageDescription)。回到主窗选择“本地 AI”即可使用。"
            statusLabel.textColor = .systemGreen
        }
        window?.title = config.isLoopback ? "本地 AI 设置" : "远程 AI 设置"
        updateScopeLabel()
    }

    /// persist=false 用于测试连接/获取模型列表：只允许本次请求，不写入设置；
    /// 只有点击“保存”时才持久化远程地址同意。
    private func confirmRemoteIfNeeded(_ config: LocalAIConfig, persist: Bool) -> Bool {
        guard let host = config.host, let identity = config.remoteConsentIdentity else {
            statusLabel.stringValue = "服务地址无效，请填写有效的 http(s) 地址"
            statusLabel.textColor = .systemOrange
            return false
        }
        if config.isLoopback { return true }
        if settings.localAIRemoteConsentIdentity == identity { return true }

        let alert = NSAlert()
        alert.messageText = "文字将发送到非本机地址"
        alert.informativeText = """
        \(host) 不是本机回环地址。测试连接或启用翻译后，OCR 识别出的文字、近期上下文（若开启）和 API Key 会发送到这个服务器；如果地址是 HTTP，内容为明文传输。

        请确认该服务器由你控制或你信任它。是否允许向此 endpoint 发送请求？
        """
        alert.addButton(withTitle: persist ? "确认并保存" : "允许本次请求")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else {
            statusLabel.stringValue = "已取消：远程地址未使用"
            statusLabel.textColor = .systemOrange
            return false
        }
        if persist {
            settings.localAIRemoteConsentIdentity = identity
        }
        return true
    }

    @objc private func close() {
        window?.orderOut(nil)
    }
}
