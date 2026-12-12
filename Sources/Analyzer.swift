import Foundation
import AppKit
import Vision
import NaturalLanguage

final class TextAnalyzer {
    /// 自动检测时 Vision 尝试的语种
    private let autoVisionLanguages = [
        "en-US", "zh-Hans", "zh-Hant", "ja-JP", "ko-KR",
        "fr-FR", "de-DE", "es-ES", "ru-RU", "pt-BR", "it-IT"
    ]

    func analyze(shot: DisplayShot, source: AppLanguage, target: AppLanguage,
                 windowRegions: [WindowRegion] = []) -> [RecognizedLine] {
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

        let handler = VNImageRequestHandler(cgImage: shot.image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        guard let observations = request.results else { return [] }

        let imageWidth = CGFloat(shot.image.width)
        let imageHeight = CGFloat(shot.image.height)
        let scale = shot.scale
        let screenSize = shot.pointSize

        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            guard candidate.confidence >= 0.2 else { continue }

            let raw = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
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
            guard pointRect.height >= 6.5, pointRect.height <= 140 else { continue }
            guard pointRect.width >= 4 else { continue }
            // 跳过菜单栏区域，避免覆盖系统菜单文字
            if shot.menuBarInset > 0, pointRect.minY < shot.menuBarInset - 1 { continue }
            // 超出屏幕范围的框直接裁掉
            let clamped = pointRect.intersection(CGRect(origin: .zero, size: screenSize))
            guard !clamped.isNull, clamped.width > 3, clamped.height > 3 else { continue }
            // 找到这一点最上层的窗口；如果属于“不翻译的软件”就跳过
            let center = CGPoint(x: clamped.midX, y: clamped.midY)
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

            let colors = sampleColors(pixels: shot.pixels, pixelRect: pixelRect)
            let fontSize = estimateFontSize(text: text,
                                            boxWidth: pointRect.width,
                                            boxHeight: pointRect.height)

            lines.append(RecognizedLine(rect: clamped,
                                        text: text,
                                        sourceCode: sourceCode,
                                        backgroundColor: colors.background,
                                        textColor: colors.text,
                                        fontSize: fontSize,
                                        bold: colors.inkRatio > 0.27,
                                        confidence: candidate.confidence))
        }

        // 去掉几乎重叠的重复识别（同一行被拆成多个框时保留较长的）
        lines.sort { $0.rect.minY < $1.rect.minY }
        return lines
    }

    /// 用文字实际宽度反推字号：原文字号 ≈ 识别框宽度对应的系统字体字号
    private func estimateFontSize(text: String, boxWidth: CGFloat, boxHeight: CGFloat) -> CGFloat {
        let referenceSize: CGFloat = 20
        let font = NSFont.systemFont(ofSize: referenceSize)
        let width = (text as NSString).size(withAttributes: [.font: font]).width
        guard width > 0.5 else { return min(96, max(7, boxHeight * 0.95)) }
        var size = referenceSize * boxWidth / width * 0.97
        // 用高度做约束，避免异常框导致字号离谱
        size = max(size, boxHeight * 0.70)
        size = min(size, boxHeight * 1.02)
        return min(96, max(7, size))
    }

    private func shouldTranslate(_ text: String, source: AppLanguage, target: AppLanguage) -> Bool {
        let hasCJK = containsCJK(text)
        if hasCJK && (source == .english || source == .auto) { return false }

        // 含等号基本就是公式
        if text.contains("=") { return false }

        let strongMath = CharacterSet(charactersIn: "∠⊙△√∫∑∏∞πθαβγ≤≥≠±→←↔∪∩∈∉⊂⊃°×÷")
        if text.unicodeScalars.contains(where: { strongMath.contains($0) }) { return false }

        let mathScalars = CharacterSet(charactersIn: "=+−-×÷*/^√∫∑∏∠△⊙≤≥≠∞′″±∓∂∇⇒→←↔∈∉⊂⊃∪∩")
        let mathCount = text.unicodeScalars.filter { mathScalars.contains($0) }.count
        if mathCount >= 2 { return false }

        let latin = text.unicodeScalars.filter { scalar in
            (65...90).contains(scalar.value) || (97...122).contains(scalar.value)
        }.count
        guard latin >= 3 else { return false }

        let visible = text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
        let ratio = Double(latin) / Double(max(visible, 1))
        guard ratio >= 0.5 else { return false }

        let words = text.split { !$0.isLetter }.map(String.init)
        let hasLongWord = words.contains { $0.count >= 4 }
        let hasTwoWords = words.filter { $0.count >= 2 }.count >= 2
        let tinyUI = ["yes", "no", "ok", "on", "off"].contains(text.trimmingCharacters(in: .whitespaces).lowercased())
        return hasLongWord || hasTwoWords || tinyUI
    }

    private func isTechnicalToken(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.range(of: #"^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$"#,
                         options: .regularExpression) != nil { return true }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("www.") {
            return true
        }
        return false
    }

    private func detectLanguage(_ text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let language = recognizer.dominantLanguage else { return nil }
        let confidence = recognizer.languageHypotheses(withMaximum: 3)[language] ?? 0
        guard confidence >= 0.2 else { return nil }
        guard let normalized = AppLanguage.normalized(language.rawValue) else { return nil }
        return normalized.code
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
        var samples: [(Int, Int, Int, CGFloat)] = []
        samples.reserveCapacity(total)

        for y in stride(from: y0, through: y1, by: 1) {
            for x in stride(from: x0, through: x1, by: 1) {
                let (r, g, b) = pixels.rgb(x: x, y: y)
                let dr = CGFloat(r) / 255 - bgColor.0
                let dg = CGFloat(g) / 255 - bgColor.1
                let db = CGFloat(b) / 255 - bgColor.2
                let distance = sqrt(dr * dr + dg * dg + db * db) * 441.0
                if distance > thresholdBase { strongInkCount += 1 }
                if distance > maxDistance { maxDistance = distance }
                samples.append((r, g, b, distance))
            }
        }

        let threshold = max(thresholdBase, maxDistance * 0.55)
        for (r, g, b, distance) in samples where distance >= threshold {
            inkR += r; inkG += g; inkB += b; inkCount += 1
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
