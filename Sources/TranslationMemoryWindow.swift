import AppKit
import UniformTypeIdentifiers

/// 翻译记忆管理窗口：查看最近条目、导出、导入合并/替换、清空。
final class TranslationMemoryWindowController: NSObject, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let store: TranslationMemoryStore
    private var window: NSPanel?
    private var table: NSTableView!
    private var countLabel: NSTextField!
    private var statusLabel: NSTextField!
    private var records: [TranslationMemoryRecord] = []
    var onChanged: (() -> Void)?

    init(store: TranslationMemoryStore) {
        self.store = store
        super.init()
    }

    func show() {
        let needsCenter = window == nil
        if needsCenter { build() }
        reload()
        NSApp.activate(ignoringOtherApps: true)
        if needsCenter { window?.center() }
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 780, height: 540),
                            styleMask: [.titled, .closable, .resizable],
                            backing: .buffered, defer: false)
        panel.title = "翻译记忆管理"
        panel.minSize = NSSize(width: 640, height: 420)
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

        let intro = NSTextField(wrappingLabelWithString: "翻译记忆只保存在本机（0600 权限），包含原文和译文；清除后无法恢复，建议先导出。上下文开启时的本地 AI 译文不会写入持久记忆。")
        intro.font = .systemFont(ofSize: 11)
        intro.textColor = .secondaryLabelColor
        intro.preferredMaxLayoutWidth = 730
        root.addArrangedSubview(intro)

        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let table = NSTableView()
        table.rowHeight = 22
        table.usesAlternatingRowBackgroundColors = true
        let columns: [(String, String, CGFloat)] = [
            ("engine", "引擎", 84), ("pair", "语言", 104),
            ("original", "原文", 270), ("translation", "译文", 270)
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
        scroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 250).isActive = true
        scroll.setContentHuggingPriority(.defaultLow, for: .vertical)

        countLabel = NSTextField(labelWithString: "")
        countLabel.font = .systemFont(ofSize: 11)
        countLabel.textColor = .secondaryLabelColor
        root.addArrangedSubview(countLabel)

        let buttons = NSStackView()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        let refresh = NSButton(title: "刷新", target: self, action: #selector(refreshAction))
        refresh.bezelStyle = .rounded
        buttons.addArrangedSubview(refresh)
        let export = NSButton(title: "导出…", target: self, action: #selector(exportFile))
        export.bezelStyle = .rounded
        buttons.addArrangedSubview(export)
        let merge = NSButton(title: "导入并合并…", target: self, action: #selector(importMerge))
        merge.bezelStyle = .rounded
        buttons.addArrangedSubview(merge)
        let replace = NSButton(title: "导入并替换…", target: self, action: #selector(importReplace))
        replace.bezelStyle = .rounded
        buttons.addArrangedSubview(replace)
        let clear = NSButton(title: "清空全部…", target: self, action: #selector(clearAll))
        clear.bezelStyle = .rounded
        buttons.addArrangedSubview(clear)
        let close = NSButton(title: "关闭", target: self, action: #selector(close))
        close.bezelStyle = .rounded
        buttons.addArrangedSubview(close)
        root.addArrangedSubview(buttons)

        statusLabel = NSTextField(wrappingLabelWithString: "记忆文件：\(store.pathDescription)")
        statusLabel.font = .systemFont(ofSize: 11)
        statusLabel.textColor = .secondaryLabelColor
        statusLabel.preferredMaxLayoutWidth = 730
        root.addArrangedSubview(statusLabel)

        table.setAccessibilityLabel("翻译记忆条目列表")
        window = panel
    }

    private func reload() {
        records = store.recentRecords(limit: 300)
        table?.reloadData()
        let suffix = store.count > records.count ? "（显示最近 \(records.count) 条）" : ""
        countLabel?.stringValue = "共 \(store.count) 条翻译记忆\(suffix)"
    }

    private func setStatus(_ text: String, color: NSColor) {
        statusLabel.stringValue = text
        statusLabel.textColor = color
    }

    private static func displayEngine(_ raw: String) -> String {
        if raw.hasPrefix("localAI") { return "本地 AI" }
        if raw == "local" { return "本地" }
        if raw == "online" { return "在线" }
        return raw
    }

    // MARK: - NSTableView

    func numberOfRows(in tableView: NSTableView) -> Int { records.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard row < records.count, let column = tableColumn else { return nil }
        let record = records[row]
        let text: String
        switch column.identifier.rawValue {
        case "engine": text = Self.displayEngine(record.engine)
        case "pair":
            let source = AppLanguage.normalized(record.source)?.name ?? record.source
            let target = AppLanguage.normalized(record.target)?.name ?? record.target
            text = "\(source) → \(target)"
        case "original": text = record.original
        case "translation": text = record.translation
        default: text = ""
        }
        let identifier = NSUserInterfaceItemIdentifier("tm-cell-\(column.identifier.rawValue)")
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
        return field
    }

    // MARK: - 动作

    @objc private func refreshAction() {
        reload()
        setStatus("已刷新。记忆文件：\(store.pathDescription)", color: .secondaryLabelColor)
    }

    @objc private func exportFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmm"
        panel.nameFieldStringValue = "ScreenLingo-翻译记忆-\(formatter.string(from: Date())).json"
        panel.message = "导出翻译记忆（含原文与译文，请妥善保存）"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try store.exportData()
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            setStatus("已导出 \(store.count) 条到 \(url.path)", color: .systemGreen)
        } catch {
            setStatus("导出失败：\(error.localizedDescription)", color: .systemOrange)
        }
    }

    @objc private func importMerge() { importFile(merge: true) }
    @objc private func importReplace() { importFile(merge: false) }

    private static let maxImportBytes = 20 * 1024 * 1024

    private func importFile(merge: Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.message = merge ? "选择翻译记忆 JSON（合并到当前记忆）" : "选择翻译记忆 JSON（替换当前全部记忆）"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let values = try url.resourceValues(forKeys: [.fileSizeKey])
            if let size = values.fileSize, size > Self.maxImportBytes {
                setStatus("导入失败：文件过大（\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))），上限为 20 MB", color: .systemOrange)
                return
            }
            if !merge {
                let alert = NSAlert()
                alert.messageText = "替换全部翻译记忆？"
                alert.informativeText = "将用所选文件「\(url.lastPathComponent)」替换当前的 \(store.count) 条翻译记忆，原记忆无法恢复（最多保留 \(TranslationMemoryStore.maxEntries) 条）。建议先导出备份。"
                alert.addButton(withTitle: "替换")
                alert.addButton(withTitle: "取消")
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }
            let data = try Data(contentsOf: url)
            guard data.count <= Self.maxImportBytes else {
                setStatus("导入失败：文件超过 20 MB 上限", color: .systemOrange)
                return
            }
            let result = try store.importData(data, merge: merge)
            store.flush()
            reload()
            let skippedNote = result.skipped > 0 ? "，丢弃 \(result.skipped) 条（超出上限）" : ""
            let text = merge
                ? "已合并导入：新增 \(result.added) 条，更新 \(result.updated) 条\(skippedNote)；当前共 \(store.count) 条"
                : "已替换导入：共 \(store.count) 条（丢弃 \(result.skipped) 条）"
            let color: NSColor = (result.skipped > 0 && result.effective == 0) ? .systemOrange : .systemGreen
            setStatus(text, color: color)
            onChanged?()
        } catch {
            setStatus("导入失败：\(error.localizedDescription)", color: .systemOrange)
        }
    }

    @objc private func clearAll() {
        guard store.count > 0 else {
            setStatus("当前没有翻译记忆", color: .secondaryLabelColor)
            return
        }
        let alert = NSAlert()
        alert.messageText = "清空全部翻译记忆？"
        alert.informativeText = "共 \(store.count) 条翻译记忆将被删除，且无法恢复。建议先导出备份。"
        alert.addButton(withTitle: "清空")
        alert.addButton(withTitle: "取消")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.clear()
        store.flush()
        reload()
        setStatus("已清空全部翻译记忆", color: .secondaryLabelColor)
        onChanged?()
    }

    @objc private func close() {
        window?.orderOut(nil)
    }
}