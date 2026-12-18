import AppKit

final class OverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class OverlayView: NSView {
    var blocks: [OverlayBlock] = [] {
        didSet { ingest(blocks) }
    }
    var coverBackground = true {
        didSet { needsDisplay = true }
    }
    /// 当前焦点输入框区域；这些区域不画译文，并立即移除已有译文
    var protectedRects: [CGRect] = []
    /// 本次 OCR 的全部文字行矩形；即使这一行不翻译，也作为长译文的上下障碍
    var sourceRects: [CGRect] = []
    /// 本次画面是滚动/切页/切标签等大幅变化；未匹配的旧译文立即移除，不让残影盖住新界面
    var fastRemoveOnNextIngest = false
    /// 连续漏识别后多久开始淡出。按时间而不是扫描次数，避免 3 秒档残留 6 秒。
    var removalDelay: TimeInterval = 0.5

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    private final class AnimatedBlock {
        let key: String
        let text: String
        var bold: Bool

        var startRect: CGRect
        var targetRect: CGRect
        var currentRect: CGRect
        var startFont: CGFloat
        var targetFont: CGFloat
        var currentFont: CGFloat
        var startBackground: NSColor
        var targetBackground: NSColor
        var currentBackground: NSColor
        var startColor: NSColor
        var targetColor: NSColor
        var currentColor: NSColor

        var startAlpha: CGFloat
        var targetAlpha: CGFloat
        var currentAlpha: CGFloat
        var startTime: TimeInterval
        var duration: TimeInterval

        var missingSince: TimeInterval?
        var removalStart: TimeInterval?
        var missedScans = 0
        var removing = false

        init(block: OverlayBlock, now: TimeInterval, fadeDuration: TimeInterval = 0.18) {
            key = Self.normalizedKey(block.text)
            text = block.text
            bold = block.bold
            startRect = block.rect
            targetRect = block.rect
            currentRect = block.rect
            startFont = block.fontSize
            targetFont = block.fontSize
            currentFont = block.fontSize
            startBackground = block.backgroundColor
            targetBackground = block.backgroundColor
            currentBackground = block.backgroundColor
            startColor = block.textColor
            targetColor = block.textColor
            currentColor = block.textColor
            startAlpha = 0
            targetAlpha = 1
            currentAlpha = 0
            startTime = now
            duration = fadeDuration
        }

        static func normalizedKey(_ text: String) -> String {
            text.lowercased().filter { $0.isLetter || $0.isNumber }
        }

        func retarget(_ block: OverlayBlock, now: TimeInterval, epsilon: CGFloat,
                      transitionDuration: TimeInterval? = nil) {
            let dx = abs(currentRect.midX - block.rect.midX)
            let dy = abs(currentRect.midY - block.rect.midY)
            let dw = abs(currentRect.width - block.rect.width)
            let dh = abs(currentRect.height - block.rect.height)
            let df = abs(currentFont - block.fontSize)
            let colorsChanged = !currentBackground.isEqual(block.backgroundColor) ||
                !currentColor.isEqual(block.textColor)
            if dx < epsilon && dy < epsilon && dw < epsilon && dh < epsilon && df < 0.8 && !colorsChanged {
                targetRect = currentRect
                targetFont = currentFont
                targetBackground = currentBackground
                targetColor = currentColor
            } else {
                startRect = currentRect
                targetRect = block.rect
                startFont = currentFont
                targetFont = block.fontSize
                startBackground = currentBackground
                targetBackground = block.backgroundColor
                startColor = currentColor
                targetColor = block.textColor
                startTime = now
                duration = max(0.10, transitionDuration ?? 0.45)
            }
            bold = block.bold
            startAlpha = currentAlpha
            targetAlpha = 1
            missingSince = nil
            removalStart = nil
            missedScans = 0
            removing = false
        }

        func markMissing(now: TimeInterval) {
            missedScans += 1
            if missingSince == nil { missingSince = now }
            targetRect = currentRect
            targetFont = currentFont
            targetAlpha = 1
            // 漏识别只记录起始时间；真正淡出由 step() 按经过时间判断，
            // 这样刷新间隔从 0.1 秒改到 3 秒时不会把残留时间放大。
        }

        func beginRemoval(now: TimeInterval, fadeDuration: TimeInterval = 0.2) {
            guard !removing else { return }
            removing = true
            removalStart = now
            startAlpha = currentAlpha
            targetAlpha = 0
            startTime = now
            duration = max(0.05, fadeDuration)
        }

        func advance(now: TimeInterval) {
            let t = max(0, min(1, (now - startTime) / max(duration, 0.001)))
            let eased = 1 - pow(1 - t, 3)
            currentRect = Self.lerp(startRect, targetRect, eased)
            currentFont = startFont + (targetFont - startFont) * eased
            currentBackground = Self.blend(startBackground, targetBackground, eased)
            currentColor = Self.blend(startColor, targetColor, eased)
            currentAlpha = startAlpha + (targetAlpha - startAlpha) * eased
        }

        private static func lerp(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
            CGRect(x: a.minX + (b.minX - a.minX) * t,
                   y: a.minY + (b.minY - a.minY) * t,
                   width: a.width + (b.width - a.width) * t,
                   height: a.height + (b.height - a.height) * t)
        }

        private static func blend(_ a: NSColor, _ b: NSColor, _ t: CGFloat) -> NSColor {
            let ca = a.usingColorSpace(.sRGB) ?? a
            let cb = b.usingColorSpace(.sRGB) ?? b
            return NSColor(srgbRed: ca.redComponent + (cb.redComponent - ca.redComponent) * t,
                           green: ca.greenComponent + (cb.greenComponent - ca.greenComponent) * t,
                           blue: ca.blueComponent + (cb.blueComponent - ca.blueComponent) * t,
                           alpha: 1)
        }
    }

    private var animatedBlocks: [AnimatedBlock] = []
    private var timer: Timer?
    private let positionEpsilon: CGFloat = 0.6

    deinit { timer?.invalidate() }

    /// 测试/诊断用：当前仍可见的译文文本和位置
    var visibleTexts: [String] {
        animatedBlocks.filter { $0.currentAlpha > 0.01 }.map { $0.text }
    }
    var visibleRects: [CGRect] {
        animatedBlocks.filter { $0.currentAlpha > 0.01 }.map { $0.currentRect }
    }

    /// 立即清空所有译文（切换前台应用/窗口时调用）
    func clear() {
        animatedBlocks.removeAll()
        timer?.invalidate()
        timer = nil
        needsDisplay = true
    }

    /// 焦点输入框出现或移动时，立刻移除压在它上面的旧译文；其他区域译文保留。
    func applyProtection(_ rects: [CGRect]) {
        guard rects != protectedRects else { return }
        protectedRects = rects
        guard !rects.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        var removed = false
        for block in animatedBlocks where !block.removing && isProtected(block.currentRect) {
            block.beginRemoval(now: now, fadeDuration: 0.10)
            removed = true
        }
        if removed {
            startTimer()
            needsDisplay = true
        }
    }

    private func isProtected(_ rect: CGRect) -> Bool {
        protectedRects.contains { $0.intersects(rect) }
    }

    private func ingest(_ newBlocks: [OverlayBlock]) {
        let now = ProcessInfo.processInfo.systemUptime
        let fast = fastRemoveOnNextIngest
        fastRemoveOnNextIngest = false
        advance(now)
        var used = Set<ObjectIdentifier>()
        var next: [AnimatedBlock] = []

        for block in newBlocks {
            // 正在输入的控件内部一律保持原样
            if isProtected(block.rect) { continue }
            let key = AnimatedBlock.normalizedKey(block.text)
            var best: AnimatedBlock?
            var bestDistance = CGFloat.greatestFiniteMagnitude
            for candidate in animatedBlocks where !used.contains(ObjectIdentifier(candidate)) && !candidate.removing {
                guard candidate.key == key else { continue }
                let distance = hypot(candidate.currentRect.midX - block.rect.midX,
                                     candidate.currentRect.midY - block.rect.midY)
                if distance < bestDistance {
                    bestDistance = distance
                    best = candidate
                }
            }
            if let existing = best {
                used.insert(ObjectIdentifier(existing))
                // 旧译文如果正压在输入框上，先撤掉，不能让文字动画继续挡住输入内容
                if isProtected(existing.currentRect) {
                    existing.beginRemoval(now: now, fadeDuration: 0.10)
                    next.append(existing)
                    continue
                }
                // 滚动/切页时快速归位，避免译文落后原文一大截；普通移动仍保持平滑跟随
                let transition: TimeInterval? = fast || bestDistance > 100 ? 0.14 : nil
                existing.retarget(block, now: now, epsilon: positionEpsilon,
                                  transitionDuration: transition)
                next.append(existing)
            } else {
                next.append(AnimatedBlock(block: block, now: now,
                                          fadeDuration: fast ? 0.12 : 0.18))
            }
        }

        for leftover in animatedBlocks where !used.contains(ObjectIdentifier(leftover)) {
            if leftover.removing {
                // 正在淡出的块也要保留到下一轮，否则下一次 ingest 会把它直接丢掉，
                // 0.1–0.5 秒档的淡出会被截断成“闪一下”。
                next.append(leftover)
                continue
            }
            if fast || isProtected(leftover.currentRect) {
                // 画面已经切走，或旧译文正好压在输入框上：立即淡出，不再等连续两次漏识别
                leftover.beginRemoval(now: now, fadeDuration: 0.10)
            } else {
                leftover.markMissing(now: now)
            }
            next.append(leftover)
        }
        animatedBlocks = next
        startTimer()
        needsDisplay = true
    }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            self?.step()
        }
        timer.tolerance = 1.0 / 120.0
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func step() {
        let now = ProcessInfo.processInfo.systemUptime
        advance(now)
        var stillActive = false
        for block in animatedBlocks {
            if block.removing {
                if block.currentAlpha > 0.01 { stillActive = true }
            } else if let missing = block.missingSince {
                if now - missing > max(0.22, min(0.9, removalDelay)) {
                    block.beginRemoval(now: now)
                }
                stillActive = true
            } else if now - block.startTime < block.duration {
                stillActive = true
            }
        }
        animatedBlocks.removeAll { $0.removing && $0.currentAlpha <= 0.01 }
        if stillActive {
            needsDisplay = true
        }
        if !stillActive {
            timer?.invalidate()
            timer = nil
        }
    }

    private func advance(_ now: TimeInterval) {
        for block in animatedBlocks { block.advance(now: now) }
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.clear.setFill()
        dirtyRect.fill()
        for block in animatedBlocks where block.currentAlpha > 0.01 {
            draw(block)
        }
    }

    private func draw(_ block: AnimatedBlock) {
        let vertical = verticalBounds(for: block)
        // 以“单行高度”而不是整个多行段落高度作为几何基准。Vision 对多行段落返回的
        // boundingBox 可能包含多行；拿整块高度当 2.5 倍上限会放大译文、压住邻行。
        let lineHeight = estimatedLineHeight(for: block)
        // 多行段落的源框本身就是布局高度；硬上限不能沿用单行的 2.5 倍，
        // 否则三行英文只能拿到两行半高度，中文稍长就会溢出并露出原文。
        let hardCap = max(lineHeight * 2.5, block.currentRect.height)
        let gap = max(0, vertical.bottom - vertical.top)
        let maxHeight = min(gap, hardCap)
        guard maxHeight >= 6 else { return }
        var fontSize = block.currentFont
        var attributes = makeAttributes(block: block, fontSize: fontSize, color: block.currentColor)
        var measured = measure(text: block.text, attributes: attributes, width: block.currentRect.width + 1).size

        // 先缩字号（最多到原字号的 55%），宽度或高度放不下都继续缩；
        // 不允许译文无边界地向上下邻行溢出。
        let minSize = block.currentFont * 0.55
        while (measured.width > block.currentRect.width + 3 || measured.height > maxHeight + 0.5)
                && fontSize > minSize {
            fontSize = max(minSize, fontSize - 0.5)
            attributes = makeAttributes(block: block, fontSize: fontSize, color: block.currentColor)
            measured = measure(text: block.text, attributes: attributes, width: block.currentRect.width + 1).size
        }

        let truncated = measured.height > maxHeight + 0.5 || measured.width > block.currentRect.width + 3
        let textHeight = min(max(min(lineHeight, maxHeight), ceil(measured.height)), maxHeight)
        let desiredY = block.currentRect.midY - textHeight / 2
        let y = min(max(desiredY, vertical.top), max(vertical.top, vertical.bottom - textHeight))
        let textRect = CGRect(x: block.currentRect.minX,
                              y: y,
                              width: block.currentRect.width + 1,
                              height: textHeight)

        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setAlpha(block.currentAlpha)

        if coverBackground {
            // 背景必须覆盖“源文字矩形 ∪ 译文矩形”。只按译文高度画白块时，
            // 中文比英文短或行数不一致，源英文会从右侧、上下边缘露出来。
            let covered = block.currentRect.union(textRect)
            let patch = CGRect(x: covered.minX - 1.5,
                               y: covered.minY - 1.0,
                               width: covered.width + 3.0,
                               height: covered.height + 2.0)
            let path = NSBezierPath(roundedRect: patch,
                                    xRadius: min(3.0, patch.height / 4),
                                    yRadius: min(3.0, patch.height / 4))
            block.currentBackground.setFill()
            path.fill()
        }

        let drawAttributes = makeAttributes(block: block, fontSize: fontSize,
                                            color: block.currentColor, truncating: truncated)
        (block.text as NSString).draw(with: textRect,
                                      options: [.usesLineFragmentOrigin, .usesFontLeading],
                                      attributes: drawAttributes)
        context.restoreGState()
    }

    /// 估算单行文字高度：多行段落的 Vision 框高度不能直接当行高。
    private func estimatedLineHeight(for block: AnimatedBlock) -> CGFloat {
        let fontLine = max(8, ceil(block.currentFont * 1.25))
        // 单行框高度通常略大于字号；多行段落则取字号行高，避免把整段高度当作下限。
        return min(max(8, block.currentRect.height), fontLine)
    }

    /// 当前块上下最近的障碍边界：已显示译文、本次 OCR 的所有源行、输入保护区。
    /// 不能只看已翻译块，否则屏幕上只有一条英文时会退化为整屏高度。
    private func verticalBounds(for block: AnimatedBlock) -> (top: CGFloat, bottom: CGFloat) {
        let midY = block.currentRect.midY
        let xRange = block.currentRect
        var top: CGFloat = 0
        var bottom = bounds.height

        func consider(_ rect: CGRect) {
            guard !rect.isNull, rect.width > 1, rect.height > 1,
                  rect.maxX > xRange.minX, rect.minX < xRange.maxX else { return }
            // 当前行本身、段落框与内部单行框之间的包含关系，都不应被当作“邻行障碍”。
            // 旧版只排除垂直相交 ≥45% 的框，段落内的小单行会漏进来，压缩长译文可用空间。
            let intersect = rect.intersection(block.currentRect)
            if !intersect.isNull {
                if block.currentRect.contains(rect) || rect.contains(block.currentRect) {
                    return
                }
                if intersect.height >= block.currentRect.height * 0.45 {
                    return
                }
            }
            if rect.maxY <= midY {
                top = max(top, rect.maxY + 1)
            } else if rect.minY >= midY {
                bottom = min(bottom, rect.minY - 1)
            }
        }

        for other in animatedBlocks
        where other !== block && other.currentAlpha > 0.01 && !other.removing {
            consider(other.currentRect)
        }
        for rect in sourceRects {
            consider(rect)
        }
        for rect in protectedRects {
            consider(rect)
        }
        return (top, bottom)
    }

    private func makeAttributes(block: AnimatedBlock, fontSize: CGFloat, color: NSColor,
                                truncating: Bool = false) -> [NSAttributedString.Key: Any] {
        let font = NSFont.systemFont(ofSize: fontSize, weight: block.bold ? .medium : .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .left
        if truncating {
            paragraph.lineBreakMode = .byTruncatingTail
        } else {
            paragraph.lineBreakMode = block.text.contains(" ") ? .byWordWrapping : .byCharWrapping
        }
        paragraph.lineSpacing = 0
        return [.font: font, .foregroundColor: color, .paragraphStyle: paragraph]
    }

    private func measure(text: String, attributes: [NSAttributedString.Key: Any], width: CGFloat) -> CGRect {
        let string = NSAttributedString(string: text, attributes: attributes)
        return string.boundingRect(with: CGSize(width: width, height: .greatestFiniteMagnitude),
                                   options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
}

@MainActor
final class OverlayManager {
    private var panels: [CGDirectDisplayID: OverlayPanel] = [:]
    private var views: [CGDirectDisplayID: OverlayView] = [:]
    private var panelsHidden = false
    var coverBackground = true {
        didSet { views.values.forEach { $0.coverBackground = coverBackground; $0.needsDisplay = true } }
    }
    var removalDelay: TimeInterval = 0.5 {
        didSet { views.values.forEach { $0.removalDelay = removalDelay } }
    }
    var onWindowsChanged: (() -> Void)?

    func apply(_ results: [ScreenResult]) {
        for result in results {
            let panel: OverlayPanel
            var needsOrder = false
            if let existing = panels[result.displayID] {
                panel = existing
                if panel.frame != result.screenFrame {
                    panel.setFrame(result.screenFrame, display: false)
                    needsOrder = true
                }
            } else {
                panel = OverlayPanel(contentRect: result.screenFrame,
                                     styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
                panel.level = NSWindow.Level(rawValue: 1)
                panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.hasShadow = false
                panel.ignoresMouseEvents = true
                panel.hidesOnDeactivate = false
                panel.isReleasedWhenClosed = false
                panel.isMovable = false
                let view = OverlayView(frame: CGRect(origin: .zero, size: result.screenFrame.size))
                view.autoresizingMask = [.width, .height]
                view.coverBackground = coverBackground
                view.removalDelay = removalDelay
                panel.contentView = view
                panels[result.displayID] = panel
                views[result.displayID] = view
                needsOrder = true
                onWindowsChanged?()
            }
            let view = views[result.displayID]
            view?.protectedRects = result.protectedRects
            view?.sourceRects = result.sourceRects
            view?.fastRemoveOnNextIngest = result.fastRemove
            view?.blocks = result.blocks
            if needsOrder || panelsHidden {
                panel.orderFrontRegardless()
            }
        }
        if panelsHidden, !panels.isEmpty {
            panelsHidden = false
        }
    }

    func clear() {
        for view in views.values { view.clear() }
        views.values.forEach { $0.needsDisplay = true }
    }

    /// 每轮扫描都同步焦点输入框区域；即使画面变化很小，也会撤掉输入框上的旧译文。
    func applyProtection(_ rectsByDisplay: [CGDirectDisplayID: [CGRect]]) {
        for (displayID, rects) in rectsByDisplay {
            views[displayID]?.applyProtection(rects)
        }
    }

    func hideAll() {
        panelsHidden = true
        for panel in panels.values { panel.orderOut(nil) }
    }

    func showAll() {
        panelsHidden = false
        for panel in panels.values { panel.orderFrontRegardless() }
    }

    func removeAll() {
        for panel in panels.values { panel.orderOut(nil); panel.close() }
        panels.removeAll()
        views.removeAll()
        panelsHidden = false
        onWindowsChanged?()
    }

    func remove(displayID: CGDirectDisplayID) {
        panels[displayID]?.close()
        panels[displayID] = nil
        views[displayID] = nil
        onWindowsChanged?()
    }

    var activeDisplayIDs: Set<CGDirectDisplayID> { Set(panels.keys) }
}
