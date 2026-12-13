import AppKit

/// 本地 AI（OpenAI 兼容）配置窗口。与主控制窗分开，避免主窗过长。
final class LocalAISettingsWindowController: NSObject, NSWindowDelegate {
    private let settings: Settings
    private var window: NSPanel?
    private var endpointField: NSTextField!
    private var modelField: NSTextField!
    private var keyField: NSSecureTextField!
    private var temperatureField: NSTextField!
    private var maxTokensField: NSTextField!
    private var statusLabel: NSTextField!
    private var testButton: NSButton!
    var onSave: ((LocalAIConfig) -> Void)?

    init(settings: Settings) {
        self.settings = settings
        super.init()
    }

    func show() {
        if window == nil { build() }
        endpointField.stringValue = settings.localAIEndpoint
        modelField.stringValue = settings.localAIModel
        keyField.stringValue = settings.localAIAPIKey
        temperatureField.stringValue = String(format: "%.2f", settings.localAITemperature)
        maxTokensField.stringValue = String(settings.localAIMaxTokens)
        statusLabel.stringValue = "Bionic 默认端口 1235；LM Studio 默认 1234。留空 API Key 表示不鉴权。"
        statusLabel.textColor = .secondaryLabelColor
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 390),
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

        let subtitle = NSTextField(wrappingLabelWithString: "兼容 OpenAI /v1/chat/completions 的服务：Bionic（LM Studio）、Ollama、LocalAI 等。翻译文字只发送到你填写的地址。")
        subtitle.font = .systemFont(ofSize: 11)
        subtitle.textColor = .secondaryLabelColor
        subtitle.preferredMaxLayoutWidth = 500
        stack.addArrangedSubview(subtitle)

        endpointField = NSTextField(string: settings.localAIEndpoint)
        endpointField.placeholderString = "http://127.0.0.1:1235/v1"
        stack.addArrangedSubview(row("服务地址", endpointField, width: 390))

        modelField = NSTextField(string: settings.localAIModel)
        modelField.placeholderString = "qwen2.5-1.5b-instruct"
        stack.addArrangedSubview(row("模型名称", modelField, width: 390))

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
        let caption = NSTextField(labelWithString: label)
        caption.font = .systemFont(ofSize: 12)
        caption.textColor = .secondaryLabelColor
        caption.widthAnchor.constraint(equalToConstant: 74).isActive = true
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        let row = NSStackView(views: [caption, field])
        row.orientation = .horizontal
        row.spacing = 8
        return row
    }

    private func currentConfig() -> LocalAIConfig? {
        let endpoint = endpointField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !endpoint.isEmpty else { return nil }
        let model = modelField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let temperature = min(1.0, max(0.0, Double(temperatureField.stringValue) ?? 0.1))
        let maxTokens = min(4096, max(64, Int(maxTokensField.stringValue) ?? 800))
        return LocalAIConfig(endpoint: endpoint, model: model,
                             apiKey: keyField.stringValue,
                             temperature: temperature, maxTokens: maxTokens)
    }

    @objc private func fillDefaults() {
        endpointField.stringValue = LocalAIConfig.defaultEndpoint
        modelField.stringValue = LocalAIConfig.defaultModel
        keyField.stringValue = ""
        temperatureField.stringValue = "0.10"
        maxTokensField.stringValue = "800"
    }

    @objc private func testConnection() {
        guard let config = currentConfig() else {
            statusLabel.stringValue = "请填写服务地址"
            statusLabel.textColor = .systemOrange
            return
        }
        testButton.isEnabled = false
        statusLabel.stringValue = "正在测试本地 AI…"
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
            statusLabel.stringValue = "请填写服务地址"
            statusLabel.textColor = .systemOrange
            return
        }
        settings.localAIEndpoint = config.endpoint
        settings.localAIModel = config.model
        settings.localAIAPIKey = config.apiKey
        settings.localAITemperature = config.temperature
        settings.localAIMaxTokens = config.maxTokens
        onSave?(config)
        statusLabel.stringValue = "已保存。回到主窗选择“本地 AI”即可使用。"
        statusLabel.textColor = .systemGreen
    }

    @objc private func close() {
        window?.orderOut(nil)
    }
}
