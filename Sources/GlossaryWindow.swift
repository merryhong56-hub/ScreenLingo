import AppKit
import UniformTypeIdentifiers

/// 用户自定义术语库管理窗口：增删改、启用/停用、JSON 导入导出。
final class GlossaryWindowController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let settings: Settings
    private let store: CustomGlossaryStore
    private var window: NSPanel?
    private var table: NSTableView!
    private var sourceField: NSTextField!
    private var translationField: NSTextField!
    private var targetPopup: NSPopUpButton!
    private var countLabel: NSTextField!
    private var statusLabel: NSTextField!
    private var deleteButton: NSButton!
    private var toggleButton: NSButton!
    var onChange: (() -> Void)?

    init(settings: Settings, store: CustomGlossaryStore) {
        self.settings = settings
        self.store = store
        super.init()
    }

    func show() {
        let needsCenter = window == nil
        if needsCenter { build() }
        reloadTable()
        NSApp.activate(ignoringOtherApps: true)
        if needsCenter { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 740, height: 540),
                            styleMask: [.titled, .closable, .resizable],
                            backing: .buffered, defer: false)
        panel.title = "自定义术语库"
        panel.minSize = NSSize(width: 620, height: 420)
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        let content = NSView()
        panel.contentView = content

        let root = NSStackView()
        root.translatesAutoresizingMaskIntoConstraints = false
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 10
        root.edgeInsets = NSEdgeInsets(top: 16, left: 18, bottom: 14, right: 18)
        content.addSubview(root)
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])

        let intro = NSTextField(wrappingLabelWithString: "这里添加的术语会优先于内置词表和模型输出；原文按整行匹配（忽略大小写、首尾空白和末尾省略号/冒号）。本地 AI 还会把命中的术语作为必须遵循的提示词。")
        intro.font = .systemFont(ofSize: 11)
        intro.textColor = .secondaryLabelColor
        intro.preferredMaxLayoutWidth = 690
        root.addArrangedSubview(intro)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let table = NSTableView()
        table.rowHeight = 22
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = false
        let columns: [(String, String, CGFloat)] = [
            ("source", "原文", 230), ("translation", "译文", 250),
            ("target", "目标语言", 100), ("enabled", "状态", 56)
        ]
        for (id, title, width) in columns {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.headerView = NSTableHeaderView()
        table.dataSource = self
        table.delegate = self
        scroll.documentView = table
        self.table = table
        root.addArrangedSubview(scroll)
        scroll.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -36).isActive = true
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 210).isActive = true
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        countLabel = NSTextField(labelWithString: "")
        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        root.addArrangedSubview(countLabel)

        sourceField = NSTextField(string: "")
        sourceField.placeholderString = "原文，例如 Sign in"
        translationField = NSTextField(string: "")
        translationField.placeholderString = "译文，例如 登录"
        targetPopup = NSPopUpButton(frame: .zero, pullsDown: false)
        targetPopup.addItem(withTitle: "所有目标语言")
        targetPopup.lastItem?.representedObject = ""
        for language in AppLanguage.targets {
            targetPopup.addItem(withTitle: language.name)
            targetPopup.lastItem?.representedObject = language.code
        }
        for field in [sourceField!, translationField!] {
            field.widthAnchor.constraint(equalToConstant: 230).isActive = true
        }
        let editorRow = NSStackView(views: [
            NSTextField(labelWithString: "原文"), sourceField!,
            NSTextField(labelWithString: "译文"), translationField!
        ])
        editorRow.orientation = .horizontal
        editorRow.spacing = 8
        root.addArrangedSubview(editorRow)

        let targetRow = NSStackView(views: [NSTextField(labelWithString: "目标语言"), targetPopup!])
        targetRow.orientation = .horizontal
        targetRow.spacing = 8
        root.addArrangedSubview(targetRow)

        let actions = NSStackView()
        actions.orientation = .horizontal
        actions.spacing = 8
        let addButton = NSButton(title: "添加 / 更新", target: self, action: #selector(addOrUpdate))
        addButton.bezelStyle = .rounded
        addButton.keyEquivalent = "\r"
        actions.addArrangedSubview(addButton)
        deleteButton = NSButton(title: "删除所选", target: self, action: #selector(deleteSelected))
        deleteButton.bezelStyle = .rounded
        actions.addArrangedSubview(deleteButton)
        toggleButton = NSButton(title: "启用 / 停用所选", target: self, action: #selector(toggleSelected))
        toggleButton.bezelStyle = .rounded
        actions.addArrangedSubview(toggleButton)
        let importButton = NSButton(title: "导入…", target: self, action: #selector(importFile))
        importButton.bezelStyle = .rounded
        actions.addArrangedSubview(importButton)
        let exportButton = NSButton(title: "导出…", target: self, action: #selector(exportFile))
        exportButton.bezelStyle = .rounded
        actions.addArrangedSubview(exportButton)
        let closeButton = NSButton(title: "关闭", target: self, action: #selector(close))
        closeButton.bezelStyle = .rounded
        actions.addArrangedSubview(closeButton)
        root.addArrangedSubview(actions)

        statusLabel = NSTextField(wrappingLabelWithString: "术语库文件：\(store.pathDescription)")
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.preferredMaxLayoutWidth = 690
        root.addArrangedSubview(statusLabel)

        sourceField.setAccessibilityLabel("术语原文")
        translationField.setAccessibilityLabel("术语译文")
        targetPopup.setAccessibilityLabel("术语目标语言")
        table.setAccessibilityLabel("自定义术语列表")
        deleteButton.isEnabled = false
        toggleButton.isEnabled = false
        window = panel
    }

    private func reloadTable(select index: Int? = nil) {
        table?.reloadData()
        countLabel?.stringValue = "共 \(store.count) 条术语，其中启用 \(store.enabledCount) 条"
        if let index, store.entries.indices.contains(index) {
            table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            table.scrollRowToVisible(index)
        } else {
            table.deselectAll(nil)
        }
        updateSelectionButtons()
    }

    private func updateSelectionButtons() {
        let selected = table?.selectedRow ?? -1
        let valid = selected >= 0 && selected < store.count
        deleteButton?.isEnabled = valid
        toggleButton?.isEnabled = valid
        if valid, store.entries.indices.contains(selected) {
            toggleButton?.title = store.entries[selected].enabled ? "停用所选" : "启用所选"
        } else {
            toggleButton?.title = "启用 / 停用所选"
        }
    }

    private func setStatus(_ text: String, color: NSColor) {
        statusLabel.stringValue = text
        statusLabel.textColor = color
    }

    // MARK: - NSTableView

    func numberOfRows(in tableView: NSTableView) -> Int { store.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < store.count, let column = tableColumn else { return nil }
        let entry = store.entries[row]
        let text: String
        switch column.identifier.rawValue {
        case "source": text = entry.source
        case "translation": text = entry.translation
        case "target":
            if entry.targetLanguage.isEmpty || entry.targetLanguage == "*" {
                text = "全部"
            } else {
                text = AppLanguage.normalized(entry.targetLanguage)?.name ?? entry.targetLanguage
            }
        case "enabled": text = entry.enabled ? "启用" : "停用"
        default: text = ""
        }
        let identifier = NSUserInterfaceItemIdentifier("cell-\(column.identifier.rawValue)")
        let field: NSTextField
        if let reused = tableView.makeView(withIdentifier: identifier, owner: self) as? NSTextField {
            field = reused
        } else {
            field = NSTextField(labelWithString: "")
            field.identifier = identifier
            field.lineBreakMode = .byTruncatingTail
            field.font = .systemFont(ofSize: 12)
        }
        field.stringValue = text
        field.textColor = column.identifier.rawValue == "enabled"
            ? (entry.enabled ? .systemGreen : .secondaryLabelColor)
            : .labelColor
        return field
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        guard row >= 0, row < store.count else {
            updateSelectionButtons()
            return
        }
        let entry = store.entries[row]
        sourceField.stringValue = entry.source
        translationField.stringValue = entry.translation
        if entry.targetLanguage.isEmpty || entry.targetLanguage == "*" {
            targetPopup.selectItem(at: 0)
        } else {
            let index = targetPopup.itemArray.firstIndex { ($0.representedObject as? String) == entry.targetLanguage }
            targetPopup.selectItem(at: index ?? 0)
        }
        updateSelectionButtons()
    }

    // MARK: - 动作

    private func selectedTargetCode() -> String {
        (targetPopup.selectedItem?.representedObject as? String) ?? ""
    }

    @objc private func addOrUpdate() {
        let target = selectedTargetCode()
        let saved = store.addOrUpdate(source: sourceField.stringValue,
                                      translation: translationField.stringValue,
                                      targetLanguage: target)
        guard saved else {
            setStatus("请填写原文和译文（最多 \(CustomGlossaryStore.maxEntries) 条）", color: .systemOrange)
            return
        }
        let key = GlossaryText.normalizedKey(sourceField.stringValue)
        let index = store.entries.firstIndex {
            GlossaryText.normalizedKey($0.source) == key && $0.targetLanguage == target
        }
        reloadTable(select: index)
        if store.lastSaveFailed {
            setStatus("已更新内存，但写入术语库文件失败（重启后会丢失）：\(store.pathDescription)", color: .systemOrange)
        } else {
            setStatus("已保存。术语：\(sourceField.stringValue) → \(translationField.stringValue)", color: .systemGreen)
        }
        onChange?()
    }

    @objc private func deleteSelected() {
        let row = table.selectedRow
        guard row >= 0, row < store.count else { return }
        store.remove(at: row)
        reloadTable()
        setStatus(store.lastSaveFailed ? "已从内存删除，但写入术语库文件失败" : "已删除所选术语",
                  color: store.lastSaveFailed ? .systemOrange : .secondaryLabelColor)
        onChange?()
    }

    @objc private func toggleSelected() {
        let row = table.selectedRow
        guard row >= 0, row < store.count else { return }
        let entry = store.entries[row]
        store.setEnabled(at: row, enabled: !entry.enabled)
        reloadTable(select: row)
        let message = store.lastSaveFailed
            ? "状态已改到内存，但写入术语库文件失败"
            : (entry.enabled ? "已停用所选术语" : "已启用所选术语")
        setStatus(message, color: store.lastSaveFailed ? .systemOrange : .secondaryLabelColor)
        onChange?()
    }

    @objc private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = "选择 ScreenLingo 术语库 JSON 文件（合并到当前列表）"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            if let size = values.fileSize, size > 5 * 1024 * 1024 {
                setStatus("导入失败：文件过大（上限 5 MB）", color: .systemOrange)
                return
            }
            let data = try Data(contentsOf: url)
            guard data.count <= 5 * 1024 * 1024 else {
                setStatus("导入失败：文件超过 5 MB 上限", color: .systemOrange)
                return
            }
            let result = try store.importData(data, merge: true)
            reloadTable()
            let skippedNote = result.skipped > 0 ? "，丢弃 \(result.skipped) 条（超上限）" : ""
            let message = "已导入：新增 \(result.added) 条，更新 \(result.updated) 条\(skippedNote)"
            if store.lastSaveFailed {
                setStatus("\(message)；但写入术语库文件失败，重启后会丢失", color: .systemOrange)
            } else {
                setStatus(message, color: .systemGreen)
            }
            onChange?()
        } catch {
            setStatus("导入失败：\(error.localizedDescription)", color: .systemOrange)
        }
    }

    @objc private func exportFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "ScreenLingo-术语库.json"
        panel.message = "导出自定义术语库"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportData().write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            setStatus("已导出到 \(url.path)", color: .systemGreen)
        } catch {
            setStatus("导出失败：\(error.localizedDescription)", color: .systemOrange)
        }
    }

    @objc private func close() {
        window?.orderOut(nil)
    }
}