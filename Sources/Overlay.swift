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

        init(block: OverlayBlock, now: TimeInterval) {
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
            duration = 0.18
        }

        static func normalizedKey(_ text: String) -> String {
            text.lowercased().filter { $0.isLetter || $0.isNumber }
        }

        func retarget(_ block: OverlayBlock, now: TimeInterval, epsilon: CGFloat) {
            let dx = abs(currentRect.midX - block.rect.midX)
            let dy = abs(currentRect.midY - block.rect.midY)
            let dw = abs(currentRect.width - block.rect.width)
            let dh = abs(currentRect.height - block.rect.height)
            let df = abs(currentFont - block.fontSize)
            if dx < epsilon && dy < epsilon && dw < epsilon && dh < epsilon && df < 0.8 {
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
                duration = 0.45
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
            // 连续两次都没识别到才淡出，避免 OCR 偶发漏行造成闪烁
            if missedScans >= 2 { beginRemoval(now: now) }
        }

        func beginRemoval(now: TimeInterval) {
            guard !removing else { return }
            removing = true
            removalStart = now
            startAlpha = currentAlpha
            targetAlpha = 0
            startTime = now
            duration = 0.2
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
    private let positionEpsilon: CGFloat = 1.4

    deinit { timer?.invalidate() }

    private func ingest(_ newBlocks: [OverlayBlock]) {
        let now = ProcessInfo.processInfo.systemUptime
        advance(now)
        var used = Set<ObjectIdentifier>()
        var next: [AnimatedBlock] = []

        for block in newBlocks {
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
                existing.retarget(block, now: now, epsilon: positionEpsilon)
                next.append(existing)
            } else {
                next.append(AnimatedBlock(block: block, now: now))
            }
        }

        for leftover in animatedBlocks where !used.contains(ObjectIdentifier(leftover)) {
            if leftover.removing { continue }
            leftover.markMissing(now: now)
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
                if block.missedScans >= 2 || now - missing > 2.0 {
                    block.beginRemoval(now: now)
                }
                stillActive = true
            } else if now - block.startTime < block.duration {
                stillActive = true
            }
        }
        animatedBlocks.removeAll { $0.removing && $0.currentAlpha <= 0.01 }
        needsDisplay = true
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
        var fontSize = block.currentFont
        var attributes = makeAttributes(block: block, fontSize: fontSize, color: block.currentColor)
        var measured = measure(text: block.text, attributes: attributes, width: block.currentRect.width + 1).size

        let minSize = block.currentFont * 0.8
        while measured.width > block.currentRect.width + 3 && fontSize > minSize {
            fontSize -= 0.5
            attributes = makeAttributes(block: block, fontSize: fontSize, color: block.currentColor)
            measured = measure(text: block.text, attributes: attributes, width: block.currentRect.width + 1).size
        }
        if measured.height > block.currentRect.height * 2.3 && fontSize > minSize {
            fontSize = max(minSize, block.currentFont * 0.86)
            attributes = makeAttributes(block: block, fontSize: fontSize, color: block.currentColor)
            measured = measure(text: block.text, attributes: attributes, width: block.currentRect.width + 1).size
        }

        let textHeight = max(block.currentRect.height, ceil(measured.height))
        let textRect = CGRect(x: block.currentRect.minX,
                              y: block.currentRect.midY - textHeight / 2,
                              width: block.currentRect.width + 1,
                              height: textHeight)

        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.setAlpha(block.currentAlpha)

        if coverBackground {
            let patch = CGRect(x: textRect.minX - 1.5,
                               y: textRect.minY - 1.0,
                               width: textRect.width + 3.0,
                               height: textRect.height + 2.0)
            let path = NSBezierPath(roundedRect: patch,
                                    xRadius: min(3.0, textRect.height / 4),
                                    yRadius: min(3.0, textRect.height / 4))
            block.currentBackground.setFill()
            path.fill()
        }

        let clip = CGRect(x: textRect.minX - 1,
                          y: textRect.minY - 1,
                          width: textRect.width + 2,
                          height: textRect.height + 2)
        NSBezierPath(rect: clip).addClip()
        (block.text as NSString).draw(with: textRect,
                                      options: [.usesLineFragmentOrigin, .usesFontLeading],
                                      attributes: attributes)
        context.restoreGState()
    }

    private func makeAttributes(block: AnimatedBlock, fontSize: CGFloat, color: NSColor) -> [NSAttributedString.Key: Any] {
        let font = NSFont.systemFont(ofSize: fontSize, weight: block.bold ? .medium : .regular)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .left
        paragraph.lineBreakMode = block.text.contains(" ") ? .byWordWrapping : .byCharWrapping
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
    var coverBackground = true {
        didSet { views.values.forEach { $0.coverBackground = coverBackground; $0.needsDisplay = true } }
    }
    var onWindowsChanged: (() -> Void)?

    func apply(_ results: [ScreenResult]) {
        for result in results {
            let panel: OverlayPanel
            if let existing = panels[result.displayID] {
                panel = existing
                if panel.frame != result.screenFrame { panel.setFrame(result.screenFrame, display: false) }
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
                panel.contentView = view
                panels[result.displayID] = panel
                views[result.displayID] = view
                onWindowsChanged?()
            }
            views[result.displayID]?.blocks = result.blocks
            panel.orderFrontRegardless()
        }
    }

    func hideAll() {
        for panel in panels.values { panel.orderOut(nil) }
    }

    func showAll() {
        for panel in panels.values { panel.orderFrontRegardless() }
    }

    func removeAll() {
        for panel in panels.values { panel.orderOut(nil); panel.close() }
        panels.removeAll()
        views.removeAll()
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
