import Foundation
import AppKit
import Vision
import NaturalLanguage

struct AnalyzerOutput {
    let lines: [RecognizedLine]
    /// 本次 Vision 识别到的全部文字矩形（含被 CJK/公式/技术过滤掉的行），
    /// 供覆盖层限制长译文高度，避免只根据已翻译块计算边界。
    let allTextRects: [CGRect]
}

final class TextAnalyzer {
    /// 系统自带的英文词典（macOS 的 /usr/share/dict/words 是标准词典）。
    /// 用来拒绝“中文界面被英文 OCR 误识别成拉丁字母”的伪英文行。
    private static let englishWords: Set<String> = {
        for path in ["/usr/share/dict/words", "/usr/share/dict/web2"] {
            if let text = try? String(contentsOfFile: path, encoding: .utf8) {
                let words = text.split(whereSeparator: { $0 == "\n" || $0 == "\r" })
                return Set(words.map { $0.lowercased() })
            }
        }
        return []
    }()

    private static let commonEnglishWords: Set<String> = [
        "ok", "okay", "yes", "no", "on", "off", "up", "down", "back", "next", "done",
        "file", "edit", "view", "help", "open", "close", "save", "cancel", "delete", "quit",
        "copy", "paste", "cut", "undo", "redo", "search", "find", "replace", "select",
        "click", "type", "input", "output", "read", "write", "show", "hide", "add", "remove",
        "menu", "window", "button", "icon", "tab", "page", "panel", "list", "item", "option",
        "setting", "settings", "privacy", "security", "permission", "account", "login", "password",
        "system", "general", "display", "keyboard", "mouse", "network", "internet", "screen",
        "language", "font", "text", "color", "style", "format", "size", "image", "video", "audio",
        "welcome", "continue", "start", "stop", "play", "pause", "resume", "retry", "refresh",
        "download", "upload", "install", "update", "version", "release", "readme", "help",
        "apple", "safari", "finder", "chrome", "firefox", "github", "google", "doubao",
        "html", "http", "https", "url", "pdf", "api", "cpu", "gpu", "ram", "usb", "wifi", "macos",
        "ai", "app", "apps", "pro", "max", "mini", "plus", "beta", "alpha", "free", "premium",
        "screenshot", "workspace", "gemini", "sidebar", "untitled", "ctrl", "cmd", "ssd", "hdmi",
        "textedit", "sign", "in", "advanced", "changes", "before", "closing", "wi", "fi", "ghz",
        "game", "over", "wifi", "paste", "privacy", "security", "settings"
    ]

    private static let knownAcronyms: Set<String> = [
        "ai", "ui", "ux", "pdf", "html", "http", "https", "url", "api", "cpu", "gpu", "ram",
        "usb", "wifi", "ok", "id", "ip", "os", "pc", "tv", "app", "apps", "macos", "ios",
        "ssd", "hdmi", "ctrl", "cmd", "cpu", "gpu", "ram", "pdf", "api"
    ]

    /// 自动检测时 Vision 尝试的语种：从 AppLanguage 派生，避免新增语言后这里忘记同步。
    private var autoVisionLanguages: [String] {
        AppLanguage.allCases.filter { $0 != .auto }.map(\.visionCode)
    }

    /// 上下边缘 2pt 内的文字框视为“半行”。2pt 足以放过正常行距，又能挡住
    /// 屏幕底边只露出半截的段落首行。顶部菜单栏另有 menuBarInset 处理。
    private static func touchesScreenEdge(_ rect: CGRect, screenHeight: CGFloat) -> Bool {
        rect.minY <= 2 || rect.maxY >= screenHeight - 2
    }

    func analyze(shot: DisplayShot, source: AppLanguage, target: AppLanguage,
                 windowRegions: [WindowRegion] = [],
                 protectedRects: [CGRect] = []) -> [RecognizedLine] {
        analyzeFull(shot: shot, source: source, target: target,
                    windowRegions: windowRegions, protectedRects: protectedRects).lines
    }

    func analyzeFull(shot: DisplayShot, source: AppLanguage, target: AppLanguage,
                     windowRegions: [WindowRegion] = [],
                     protectedRects: [CGRect] = [],
                     mergeParagraphs: Bool = true) -> AnalyzerOutput {
        var lines: [RecognizedLine] = []

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.minimumTextHeight = 0.0035
        if source == .auto {
            request.recognitionLanguages = autoVisionLanguages
            request.automaticallyDetectsLanguage = true
        } else {
            request.recognitionLanguages = [source.visionCode]
            request.automaticallyDetectsLanguage = false
        }

        // 像素缓冲延迟到第一次需要采样文字颜色时再创建；没有可翻译行时不复制整屏 RGBA。
        var colorPixels = shot.pixels
        let handler = VNImageRequestHandler(cgImage: shot.image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return AnalyzerOutput(lines: [], allTextRects: [])
        }
        // Vision perform 本身不可中断；至少让旧 detached 任务在 OCR 结束后立即退出，
        // 不再继续颜色采样/过滤/翻译。文档里不要承诺“取消会中断 Vision”。
        if Task.isCancelled { return AnalyzerOutput(lines: [], allTextRects: []) }
        guard let observations = request.results else {
            return AnalyzerOutput(lines: [], allTextRects: [])
        }

        let imageWidth = CGFloat(shot.image.width)
        let imageHeight = CGFloat(shot.image.height)
        let scale = shot.scale
        let screenSize = shot.pointSize

        // 先收集所有可见文字行矩形，不在这里做内容过滤；这些矩形会作为覆盖层的
        // “邻行障碍”，包括不会翻译的中文、公式和路径行。
        let rawTextRects: [CGRect] = observations.compactMap { observation in
            let box = observation.boundingBox
            let pixelRect = CGRect(x: box.minX * imageWidth,
                                   y: (1 - box.maxY) * imageHeight,
                                   width: box.width * imageWidth,
                                   height: box.height * imageHeight)
            guard pixelRect.width > 2, pixelRect.height > 2 else { return nil }
            let pointRect = CGRect(x: pixelRect.minX / scale,
                                   y: pixelRect.minY / scale,
                                   width: pixelRect.width / scale,
                                   height: pixelRect.height / scale)
            guard pointRect.height >= 6.5, pointRect.height <= 900, pointRect.width >= 4 else { return nil }
            if shot.menuBarInset > 0, pointRect.minY < shot.menuBarInset - 1 { return nil }
            // 贴住屏幕上下边缘的半行不参与 OCR：这类行只有半个字高，Vision 会
            // 把残字拼成 “Screen ingo keens” 一类伪英文，翻译后再被持久缓存，
            // 滚动到底部时会看到中英混杂的碎片。等整行进入屏幕后再翻译。
            if Self.touchesScreenEdge(pointRect, screenHeight: screenSize.height) { return nil }
            let clamped = pointRect.intersection(CGRect(origin: .zero, size: screenSize))
            guard !clamped.isNull, clamped.width > 3, clamped.height > 3 else { return nil }
            return clamped
        }
        // 同一行常被 Vision 同时返回整行和短语；近乎相同的框去重，减少覆盖层边界噪声。
        // 段落框与内部单行框并不相同，保留下来，由 Overlay.verticalBounds 的包含判断处理。
        let allTextRects = Self.dedupeTextRects(rawTextRects)

        for observation in observations {
            if Task.isCancelled { return AnalyzerOutput(lines: [], allTextRects: []) }
            guard let candidate = observation.topCandidates(1).first else { continue }
            // 英文源下低置信度行多是中文界面/已翻译覆盖层被 OCR 拆出的伪英文碎片；
            // 真正清晰的英文行通常置信度接近 1.0。自动检测仍保留 0.2 的宽容门槛。
            let minConfidence: Float = (source == .english ? 0.55 : 0.2)
            guard candidate.confidence >= minConfidence else { continue }

            let raw = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            let lineCount = max(1, raw.components(separatedBy: .newlines).filter {
                !$0.trimmingCharacters(in: .whitespaces).isEmpty
            }.count)
            let text = raw.replacingOccurrences(of: "\n", with: " ")
                .replacingOccurrences(of: "  ", with: " ")
                .trimmingCharacters(in: .whitespaces)
            guard text.count >= 2 else { continue }
            guard text.rangeOfCharacter(from: .letters) != nil else { continue }
            // 邮箱、网址保持原样，避免把可复制信息改坏
            if isTechnicalToken(text) { continue }
            // 只翻译特征明显的英文；中文和数学公式跳过
            guard shouldTranslate(text, source: source, target: target) else { continue }

            let box = observation.boundingBox
            let pixelRect = CGRect(x: box.minX * imageWidth,
                                   y: (1 - box.maxY) * imageHeight,
                                   width: box.width * imageWidth,
                                   height: box.height * imageHeight)
            guard pixelRect.width > 2, pixelRect.height > 2 else { continue }

            let pointRect = CGRect(x: pixelRect.minX / scale,
                                   y: pixelRect.minY / scale,
                                   width: pixelRect.width / scale,
                                   height: pixelRect.height / scale)
            // Vision 有时把一整段多行文字放在同一个 observation 里，而 candidate.string
            // 不一定包含换行符。按“行数”判断高度上限会误杀 5 行以上段落，导致整段只剩
            // 第一行甚至完全不翻译。这里不再丢弃高框，改为在字号估算时按可见行高处理。
            guard pointRect.height >= 6.5, pointRect.height <= 900 else { continue }
            guard pointRect.width >= 4 else { continue }
            // 跳过菜单栏区域，避免覆盖系统菜单文字
            if shot.menuBarInset > 0, pointRect.minY < shot.menuBarInset - 1 { continue }
            // 贴边半行同样不翻译，避免把残字送进翻译与缓存。
            if Self.touchesScreenEdge(pointRect, screenHeight: screenSize.height) { continue }
            // 超出屏幕范围的框直接裁掉
            let clamped = pointRect.intersection(CGRect(origin: .zero, size: screenSize))
            guard !clamped.isNull, clamped.width > 3, clamped.height > 3 else { continue }
            // 找到这一点最上层的窗口；如果属于“不翻译的软件”就跳过
            let center = CGPoint(x: clamped.midX, y: clamped.midY)
            // 用户正在输入的输入框/文本区不翻译，保留原文和光标。
            // 用矩形相交而不是只判断中心点，避免长输入行/光标附近的半行仍被覆盖。
            if protectedRects.contains(where: { $0.intersects(clamped) }) { continue }
            if let topRegion = windowRegions.first(where: { $0.rect.contains(center) }),
               topRegion.isExcluded { continue }

            // 识别语种并决定使用哪种源语言翻译
            let detected: String?
            switch source {
            case .auto:
                detected = detectLanguage(text)
                guard let code = detected else { continue }
                if let language = AppLanguage.normalized(code), language == target { continue }
            default:
                detected = source.code
                if source == .english, text.rangeOfCharacter(from: CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")) == nil {
                    continue
                }
                if source.isCJK, !containsCJK(text) { continue }
            }
            guard let sourceCode = detected else { continue }

            if Task.isCancelled { return AnalyzerOutput(lines: [], allTextRects: []) }
            if colorPixels == nil {
                colorPixels = PixelBuffer(image: shot.image)
            }
            guard let pixels = colorPixels else { continue }
            let colors = sampleColors(pixels: pixels, pixelRect: pixelRect)
            let fontSize = estimateFontSize(text: text,
                                            boxWidth: pointRect.width,
                                            boxHeight: pointRect.height,
                                            lineCount: lineCount)

            lines.append(RecognizedLine(rect: clamped,
                                        text: text,
                                        sourceCode: sourceCode,
                                        backgroundColor: colors.background,
                                        textColor: colors.text,
                                        fontSize: fontSize,
                                        bold: colors.inkRatio > 0.27,
                                        confidence: candidate.confidence))
        }

        // 去掉几乎重叠的重复识别：Vision 常把同一行同时识别成整行和短语，
        // 两个框都画出来会叠两层译文。保留文字更长、置信度更高的一个。
        if Task.isCancelled { return AnalyzerOutput(lines: [], allTextRects: []) }
        var deduped: [RecognizedLine] = []
        for line in lines.sorted(by: { $0.rect.minY < $1.rect.minY }) {
            // Vision 常同时返回“整段多行 observation”和“段落内单行 observation”。
            // 如果只按 IoU 去重，段落内的小行 IoU 很低会全部保留，覆盖层就会同时
            // 画整段译文和单行译文，互相压住。这里优先保留包含关系中的大框。
            if deduped.contains(where: {
                $0.rect.contains(line.rect) && $0.text.count >= line.text.count
            }) { continue }
            if let contained = deduped.firstIndex(where: {
                line.rect.contains($0.rect) && line.text.count >= $0.text.count
            }) {
                deduped.remove(at: contained)
            }
            if let index = deduped.firstIndex(where: { Self.iou($0.rect, line.rect) > 0.60 }) {
                let old = deduped[index]
                let oldScore = Double(old.text.count) + Double(old.confidence) * 20
                let newScore = Double(line.text.count) + Double(line.confidence) * 20
                if newScore > oldScore { deduped[index] = line }
            } else {
                deduped.append(line)
            }
        }
        let merged = mergeParagraphs ? Self.mergeParagraphLines(deduped) : deduped
        return AnalyzerOutput(lines: merged.sorted { $0.rect.minY < $1.rect.minY },
                              allTextRects: allTextRects)
    }

    /// 保守的段落合并：只把同栏、同字号、垂直间距很小的单行拼成一个块。
    /// Vision 通常会把整段作为一个 observation；这里主要收拾它只返回单行的
    /// 情况，让翻译器看到完整句子，而不是逐行翻译造成断句。
    private static func mergeParagraphLines(_ lines: [RecognizedLine]) -> [RecognizedLine] {
        let sorted = lines.sorted { $0.rect.minY < $1.rect.minY }
        var groups: [[RecognizedLine]] = []
        for line in sorted {
            guard !line.text.contains("\n"), line.text.count >= 2, line.text.count <= 300 else {
                groups.append([line])
                continue
            }
            if var last = groups.last, let previous = last.last,
               canMerge(previous, line) {
                last.append(line)
                groups[groups.count - 1] = last
            } else {
                groups.append([line])
            }
        }
        return groups.map { group in
            guard group.count > 1 else { return group[0] }
            let first = group[0]
            let rect = group.reduce(first.rect) { $0.union($1.rect) }
            let text = group.map(\.text).joined(separator: "\n")
            let confidence = group.map(\.confidence).min() ?? first.confidence
            return RecognizedLine(rect: rect, text: text, sourceCode: first.sourceCode,
                                  backgroundColor: first.backgroundColor,
                                  textColor: first.textColor,
                                  fontSize: first.fontSize,
                                  bold: group.allSatisfy { $0.bold },
                                  confidence: confidence)
        }
    }

    private static func canMerge(_ previous: RecognizedLine, _ next: RecognizedLine) -> Bool {
        guard previous.sourceCode == next.sourceCode else { return false }
        guard previous.text.count + next.text.count <= 600 else { return false }
        guard abs(previous.fontSize - next.fontSize) <= 1.5 else { return false }
        // 列表项、编号项不合并；几何相邻不代表语义同段。
        guard !hasListMarker(previous.text), !hasListMarker(next.text) else { return false }
        // 左边缘必须基本对齐；不同栏/表格列的缩进差通常明显更大。
        let leftTolerance = max(2.5, min(previous.fontSize, next.fontSize) * 0.45)
        guard abs(previous.rect.minX - next.rect.minX) <= leftTolerance else { return false }
        // 上一行以句末标点结束、下一行以大写字母开头：更像新句子/新列表项。
        if endsWithTerminator(previous.text), startsWithUppercase(next.text) { return false }
        let overlap = horizontalOverlap(previous.rect, next.rect)
        let minWidth = min(previous.rect.width, next.rect.width)
        guard minWidth > 0, overlap / minWidth >= 0.55 else { return false }
        let gap = next.rect.minY - previous.rect.maxY
        let maxGap = max(4, min(previous.rect.height, next.rect.height) * 0.35)
        return gap >= -1.5 && gap <= maxGap
    }

    private static func hasListMarker(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return trimmed.range(of: #"^(?:[-*•·]|\d{1,3}[.)、]|[A-Za-z][.)])\s+"#,
                            options: .regularExpression) != nil
    }

    private static func endsWithTerminator(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespacesAndNewlines).last else { return false }
        return ".!?;:。！？；：".contains(last)
    }

    private static func startsWithUppercase(_ text: String) -> Bool {
        guard let first = text.trimmingCharacters(in: .whitespacesAndNewlines).first else { return false }
        return first.isUppercase
    }

    private static func horizontalOverlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        max(0, min(a.maxX, b.maxX) - max(a.minX, b.minX))
    }

    private static func dedupeTextRects(_ rects: [CGRect]) -> [CGRect] {
        var kept: [CGRect] = []
        for rect in rects {
            if let index = kept.firstIndex(where: { existing in
                let overlap = iou(existing, rect)
                let areaA = existing.width * existing.height
                let areaB = rect.width * rect.height
                return overlap > 0.90 && min(areaA, areaB) / max(1, max(areaA, areaB)) > 0.85
            }) {
                let old = kept[index]
                if rect.width * rect.height > old.width * old.height {
                    kept[index] = rect
                }
            } else {
                kept.append(rect)
            }
        }
        return kept
    }

    private static func iou(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let inter = a.intersection(b)
        guard !inter.isNull else { return 0 }
        let area = inter.width * inter.height
        let union = a.width * a.height + b.width * b.height - area
        return union > 0 ? area / union : 0
    }

    /// 用文字实际宽度反推字号：原文字号 ≈ 识别框宽度对应的系统字体字号
    private func estimateFontSize(text: String, boxWidth: CGFloat, boxHeight: CGFloat,
                                  lineCount: Int) -> CGFloat {
        // Vision 的段落 observation 可能没有换行符；高度明显超过单行时按约 18pt 行高
        // 反推视觉行数，避免把整段文字当成一行、算出巨大字号后被覆盖层缩到看不清。
        var effectiveLines = max(1, lineCount)
        if lineCount == 1, boxHeight > 48 {
            effectiveLines = max(1, Int((boxHeight / 18.0).rounded()))
        }
        let lines = CGFloat(effectiveLines)
        let heightPerLine = boxHeight / lines
        let referenceSize: CGFloat = 20
        let font = NSFont.systemFont(ofSize: referenceSize)
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        guard width > 0.5 else { return min(96, max(7, heightPerLine * 0.95)) }
        var size = referenceSize * boxWidth / width * 0.97
        // 多行 observation 的 boxHeight 是整段高度，不能当成一行字号；先按行高约束。
        if effectiveLines > 1 {
            size = min(size, heightPerLine * 1.05)
            size = max(size, heightPerLine * 0.62)
        } else {
            size = max(size, boxHeight * 0.70)
            size = min(size, boxHeight * 1.02)
        }
        return min(96, max(7, size))
    }

    private func shouldTranslate(_ text: String, source: AppLanguage, target: AppLanguage) -> Bool {
        // 公式/数学符号必须优先于 CJK 放行判断：自动检测模式下，中文界面里的
        // “面积=长×宽”“∠ABC”“∑”不能被当成普通 CJK 文本送翻译并覆盖。
        if containsMathSymbols(text) { return false }

        let hasCJK = containsCJK(text)
        if hasCJK {
            // 显式英语源：含中日韩文字的 OCR 行通常不是英文，跳过。
            if source == .english { return false }
            // 自动检测：CJK 行是合法源文（中/日/韩）。是否翻译由后续 detectLanguage
            // 与目标语是否相同决定，不能在这里按目标语言“一刀切”丢弃。
            if source == .auto || source.isCJK {
                // CJK 没有拉丁字母，不能走下面的“拉丁占比”检查；直接交给语种检测。
                return true
            }
            // 显式俄语/阿拉伯语等非 CJK 源遇到 CJK 行：不是该源语言，跳过。
            return false
        }

        let trimmedLower = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // OK/No/On 只有两个字母，必须赶在 latin >= 3 之前放行，否则和 Yes/Off 不一致。
        let tinyUI = ["yes", "no", "ok", "on", "off"].contains(trimmedLower)
        if tinyUI { return true }

        let latin = text.unicodeScalars.filter { scalar in
            (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
        }.count
        let visible = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
        let ratio = Double(latin) / Double(max(visible, 1))
        let letterCount = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
        let hasNonASCIILetter = text.unicodeScalars.contains { scalar in
            CharacterSet.letters.contains(scalar) &&
                !(65...90).contains(scalar.value) && !(97...122).contains(scalar.value)
        }

        if source == .english {
            // 英文源仍然只接受“像正常英文”的行。
            guard looksLikeClearEnglish(text) else { return false }
        } else if source == .auto {
            if hasNonASCIILetter {
                // 自动检测：西里尔/阿拉伯/泰文以及带变音的法德西葡越文本都要放行，
                // 交给 Vision 自动识别和后续语种检测；不能再套“拉丁占比/清晰英文”。
                return letterCount >= 2
            }
            guard looksLikeClearEnglish(text) else { return false }
        } else {
            // 显式非英语源：非拉丁脚本或带变音字母直接放行，不再要求 latin >= 3。
            if hasNonASCIILetter { return letterCount >= 2 }
        }

        guard latin >= 3 else { return false }
        guard ratio >= 0.5 else { return false }

        let words = text.split { !$0.isLetter }.map(String.init)
        let hasLongWord = words.contains { $0.count >= 4 }
        let hasTwoWords = words.filter { $0.count >= 2 }.count >= 2
        return hasLongWord || hasTwoWords
    }

    /// 含等号或明显数学符号的文本不翻译；放在 CJK 分支之前，保证中文公式也被拦截。
    private func containsMathSymbols(_ text: String) -> Bool {
        if text.contains("=") { return true }
        // 箭头在 README/工作流文案里很常见（capture → OCR → translate），不能当公式强信号。
        let strongMath = CharacterSet(charactersIn: "∠⊙△√∫∑∏∞πθαβγ≤≥≠±∪∩∈∉⊂⊃°×÷")
        if text.unicodeScalars.contains(where: { strongMath.contains($0) }) { return true }
        // 连字符、斜杠、星号在普通界面里很常见（Wi-Fi、Copy/Paste、A/B），
        // 不能单独据此判定为公式；但两个以上 +/×/÷/^ 等符号密度较高时仍按公式处理。
        let mathScalars = CharacterSet(charactersIn: "=+×÷^√∫∑∏∠△⊙≤≥≠∞′″±∓∂∇⇒∈∉⊂⊃∪∩")
        let mathCount = text.unicodeScalars.filter { mathScalars.contains($0) }.count
        let visibleCount = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
        if mathCount >= 2 && Double(mathCount) / Double(max(visibleCount, 1)) > 0.25 { return true }
        return false
    }

    /// 判断 OCR 文本是否像正常英文。
    /// 旧实现要求“每个词都在系统词典里”，会把 ProRes、HEIF、C15、FX/DX、Pixel-shift
    /// 这类正常技术文本整行拒掉，导致长段落里只有第一行被翻译。现在改为“英文句子特征”
    /// 打分：足够多的拉丁词 + 常见功能词/词典词，允许产品名、型号、缩写和数字混排；
    /// 仍然拒绝短小的伪英文碎片和中日韩/西里尔文字。
    private func looksLikeClearEnglish(_ text: String) -> Bool {
        // 任何非 ASCII 的字母（带音标的拉丁字母、希腊字母、西里尔字母等）都不算清晰英文。
        for scalar in text.unicodeScalars {
            if CharacterSet.letters.contains(scalar),
               !(65...90).contains(scalar.value), !(97...122).contains(scalar.value) {
                return false
            }
        }

        let rawWords = text.split { !$0.isLetter && !$0.isNumber }
        guard !rawWords.isEmpty else { return false }
        let words = rawWords.map { String($0).lowercased() }
        let letterWords = words.filter { word in word.contains { $0.isLetter } }
        guard !letterWords.isEmpty else { return false }

        let latin = text.unicodeScalars.filter { scalar in
            (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
        }.count
        let visible = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
        guard latin >= 3, Double(latin) / Double(max(visible, 1)) >= 0.45 else { return false }

        let functionWords: Set<String> = [
            "a", "an", "the", "and", "or", "to", "of", "in", "on", "at", "by", "for", "with",
            "from", "into", "over", "after", "before", "between", "through", "during",
            "is", "are", "was", "were", "be", "been", "being", "can", "could", "will", "would",
            "should", "may", "might", "must", "has", "have", "had", "do", "does", "did",
            "it", "its", "this", "that", "these", "those", "there", "their", "they", "them",
            "you", "your", "we", "our", "he", "she", "his", "her", "i", "my", "me",
            "as", "than", "then", "also", "not", "no", "all", "any", "each", "some", "other",
            "more", "most", "when", "where", "which", "who", "what", "how", "why",
            "use", "used", "using", "see", "available", "requires", "required", "keep", "keeps"
        ]
        let functionCount = words.filter { functionWords.contains($0) }.count
        let knownCount = words.filter { Self.commonEnglishWords.contains($0) || Self.englishWords.contains($0) }.count
        let plausibleCount = rawWords.filter { raw in
            let w = String(raw)
            guard w.count >= 4 else { return false }
            return w.unicodeScalars.contains { "aeiouyAEIOUY".unicodeScalars.contains($0) }
        }.count

        let count = letterWords.count
        // 两个以内的全大写 token（如 MINFI ES）且没有功能词/已知缩写，通常是 OCR 噪声。
        // 不能用完整英文词典判断 known，否则 "ES" 这类词条会让 MINFI ES 漏过。
        let knownAcronymCount = words.filter { Self.knownAcronyms.contains($0) }.count
        if count <= 2,
           rawWords.allSatisfy({ String($0) == String($0).uppercased() }),
           functionCount == 0, knownAcronymCount == 0 {
            return false
        }
        if count >= 3 {
            // 三个词以上的正常文本：有功能词/词典词即可放行；型号、产品名和缩写
            // 不再一票否决。四个词以上的长行即使全是专有名词也放行，避免整段漏翻。
            if functionCount >= 1 || knownCount >= 1 || plausibleCount >= 2 { return true }
        }
        if count == 2 {
            return functionCount >= 1 || knownCount >= 1 || plausibleCount == 2
        }
        if count == 1 {
            guard let word = words.first, let rawWord = rawWords.first.map(String.init) else { return false }
            if Self.commonEnglishWords.contains(word) || Self.knownAcronyms.contains(word) { return true }
            // 用原始 token 判断全大写，不能先 lowercased 再和 uppercased 比较；
            // 否则 MINFI 这种全大写伪英文会被当成普通词放行。
            if rawWord.count >= 5, rawWord != rawWord.uppercased(), plausibleCount == 1 { return true }
            return false
        }
        return false
    }

    private func isTechnicalToken(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.range(of: #"^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#,
                         options: .regularExpression) != nil { return true }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") {
            return true
        }
        // 句子内嵌的邮箱、URL、绝对路径也整行跳过，避免只改坏地址而保留半句译文。
        // 只匹配真正的路径/URL 形态，不把句末句号、普通括号当成技术标识。
        if trimmed.range(of: #"(?:^|\s)(?:/|~/|[A-Za-z]:\\|\\\\).*\S"#,
                         options: .regularExpression) != nil { return true }
        if trimmed.range(of: #"(?i)(?:https?://|www\.)\S+"#,
                         options: .regularExpression) != nil { return true }
        if trimmed.range(of: #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
                         options: .regularExpression) != nil { return true }
        if trimmed.contains("::") || trimmed.contains("->") { return true }
        // 单个斜杠也可能只是 UI 对（Copy/Paste、On/Off），但 foo/bar、src/main
        // 这类全小写双词路径片段应拦截；用两侧全小写且不是常见 UI 对来区分。
        if !trimmed.contains(where: { $0.isWhitespace }), trimmed.contains("/"),
           !trimmed.contains("//") {
            let parts = trimmed.split(separator: "/", omittingEmptySubsequences: false)
            if parts.count == 2 {
                let left = String(parts[0]), right = String(parts[1])
                let uiPairs: Set<String> = ["copy", "paste", "on", "off", "yes", "no", "ok",
                                            "up", "down", "a", "b", "w", "h", "and", "or"]
                if left.count >= 2, right.count >= 2,
                   left == left.lowercased(), right == right.lowercased(),
                   !uiPairs.contains(left), !uiPairs.contains(right) {
                    return true
                }
            }
        }
        // 无空格的单个 token：只把下划线/反斜杠/连续斜杠/函数调用当作代码；
        // 单个句号、普通斜杠（Copy/Paste、On/Off）和括号（(Optional)）不算。
        if !trimmed.contains(where: { $0.isWhitespace }),
           trimmed.count >= 4,
           (trimmed.contains("_") || trimmed.contains("\\") ||
            trimmed.contains("//") ||
            trimmed.range(of: #"\w+\([^)]*\)"#, options: .regularExpression) != nil) {
            return true
        }
        // PascalCase/camelCase 代码标识符（如 SCContentFilter、VNRecognizeTextRequest）。
        if isCodeIdentifier(trimmed) { return true }
        // 英文句子里夹着两个以上代码标识符（“SCContentFilter and VNRecognizeTextRequest”）
        // 也按技术行处理，避免整行被当成正常英文送翻译。
        let words = trimmed.split(whereSeparator: { $0.isWhitespace })
        if words.count >= 2 {
            let codeWords = words.filter { isCodeIdentifier(String($0)) }.count
            if codeWords >= 2 && Double(codeWords) / Double(words.count) >= 0.5 {
                return true
            }
        }
        return false
    }

    private func isCodeIdentifier(_ raw: String) -> Bool {
        var token = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 句末标点不改变词性：Continue. / Done. 是普通 UI 文案，不是路径。
        token = token.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?）)]}"))
        token = token.trimmingCharacters(in: CharacterSet(charactersIn: "（([{）)]}"))
        guard !token.isEmpty, !token.contains(where: { $0.isWhitespace }) else { return false }
        if token.hasPrefix("/") || token.hasPrefix("~/") ||
            token.hasPrefix("\\") || token.contains("::") || token.contains("->") ||
            token.contains("_") || token.contains("\\") { return true }
        // 只把中间带点的无空格 token 当代码；普通句号已在上一步剥掉。
        if token.contains("."), !token.hasSuffix(".") { return true }
        return token.count >= 8 &&
            token.range(of: #"^[A-Z][A-Za-z0-9]*[A-Z][A-Za-z0-9]*$"#,
                        options: .regularExpression) != nil
    }

    private func detectLanguage(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        if let language = recognizer.dominantLanguage {
            let confidence = recognizer.languageHypotheses(withMaximum: 3)[language] ?? 0
            if confidence >= 0.2, let normalized = AppLanguage.normalized(language.rawValue) {
                return normalized.code
            }
        }
        // 短俄语/阿拉伯语/泰语常被 NL 误判成相邻语种（例如 Привет мир → kk），
        // 但本应用只支持 ru/ar/th；按文字脚本兜底，避免自动模式整行丢失。
        if text.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) ||
            (0x0500...0x052F).contains($0.value) }) { return "ru" }
        if text.unicodeScalars.contains(where: { (0x0600...0x06FF).contains($0.value) ||
            (0x0750...0x077F).contains($0.value) ||
            (0x08A0...0x08FF).contains($0.value) }) { return "ar" }
        if text.unicodeScalars.contains(where: { (0x0E00...0x0E7F).contains($0.value) }) { return "th" }
        if text.unicodeScalars.contains(where: { (0x3040...0x30FF).contains($0.value) }) { return "ja" }
        if text.unicodeScalars.contains(where: { (0xAC00...0xD7AF).contains($0.value) }) { return "ko" }
        return nil
    }

    private func containsCJK(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) ||
            (0x3040...0x30FF).contains(scalar.value) ||
            (0xAC00...0xD7AF).contains(scalar.value)
        }
    }

    // MARK: - 颜色采样

    private struct Colors {
        let background: NSColor
        let text: NSColor
        let inkRatio: CGFloat
    }

    private func sampleColors(pixels: PixelBuffer, pixelRect: CGRect) -> Colors {
        let padding: CGFloat = 1.5
        var region = pixelRect.insetBy(dx: -padding, dy: -padding).integral
        region = region.intersection(CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height))

        let x0 = max(0, Int(region.minX)), x1 = min(pixels.width - 1, Int(region.maxX))
        let y0 = max(0, Int(region.minY)), y1 = min(pixels.height - 1, Int(region.maxY))
        guard x1 > x0, y1 > y0 else {
            return Colors(background: .white, text: .black, inkRatio: 0)
        }

        var luminanceHistogram = [Int](repeating: 0, count: 64)
        var total = 0
        for y in stride(from: y0, through: y1, by: 1) {
            for x in stride(from: x0, through: x1, by: 1) {
                let (r, g, b) = pixels.rgb(x: x, y: y)
                let luma = Int(0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b))
                luminanceHistogram[min(63, luma / 4)] += 1
                total += 1
            }
        }
        guard total > 4 else {
            return Colors(background: .white, text: .black, inkRatio: 0)
        }

        var backgroundBin = 0
        var bestCount = -1
        for (index, count) in luminanceHistogram.enumerated() where count > bestCount {
            bestCount = count
            backgroundBin = index
        }

        var bgR = 0, bgG = 0, bgB = 0, bgCount = 0
        for y in stride(from: y0, through: y1, by: 1) {
            for x in stride(from: x0, through: x1, by: 1) {
                let (r, g, b) = pixels.rgb(x: x, y: y)
                let luma = Int(0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b))
                if luma / 4 == backgroundBin {
                    bgR += r; bgG += g; bgB += b; bgCount += 1
                }
            }
        }
        if bgCount == 0 { bgCount = 1 }
        let background = NSColor(srgbRed: CGFloat(bgR / bgCount) / 255.0,
                                 green: CGFloat(bgG / bgCount) / 255.0,
                                 blue: CGFloat(bgB / bgCount) / 255.0,
                                 alpha: 1)

        // 以背景色为基准，找出离背景最远的“墨色”
        var maxDistance: CGFloat = 0
        var inkR = 0, inkG = 0, inkB = 0
        var inkCount = 0
        var strongInkCount = 0
        let bgColor = background.srgbComponentsSafe
        let thresholdBase: CGFloat = 42
        // 第一遍只统计阈值，不缓存逐像素 tuple；大块 Retina/4K 文本区域
        // 不再按像素数量分配临时数组。
        for y in stride(from: y0, through: y1, by: 1) {
            for x in stride(from: x0, through: x1, by: 1) {
                let (r, g, b) = pixels.rgb(x: x, y: y)
                let dr = CGFloat(r) / 255 - bgColor.0
                let dg = CGFloat(g) / 255 - bgColor.1
                let db = CGFloat(b) / 255 - bgColor.2
                let distance = sqrt(dr * dr + dg * dg + db * db) * 441.0
                if distance > thresholdBase { strongInkCount += 1 }
                if distance > maxDistance { maxDistance = distance }
            }
        }

        // 第二遍直接累计墨色像素的 RGB。
        let threshold = max(thresholdBase, maxDistance * 0.55)
        for y in stride(from: y0, through: y1, by: 1) {
            for x in stride(from: x0, through: x1, by: 1) {
                let (r, g, b) = pixels.rgb(x: x, y: y)
                let dr = CGFloat(r) / 255 - bgColor.0
                let dg = CGFloat(g) / 255 - bgColor.1
                let db = CGFloat(b) / 255 - bgColor.2
                let distance = sqrt(dr * dr + dg * dg + db * db) * 441.0
                if distance >= threshold {
                    inkR += r; inkG += g; inkB += b; inkCount += 1
                }
            }
        }

        let textColor: NSColor
        if inkCount > 0, maxDistance >= 28 {
            textColor = NSColor(srgbRed: CGFloat(inkR / inkCount) / 255.0,
                                green: CGFloat(inkG / inkCount) / 255.0,
                                blue: CGFloat(inkB / inkCount) / 255.0,
                                alpha: 1)
        } else {
            let bgLuma = 0.299 * bgColor.0 + 0.587 * bgColor.1 + 0.114 * bgColor.2
            textColor = bgLuma > 0.55 ? .black : .white
        }

        let inkRatio = CGFloat(strongInkCount) / CGFloat(total)
        return Colors(background: background, text: textColor, inkRatio: inkRatio)
    }
}
