import CoreGraphics
import Foundation

/// 两帧文字稳定闸门。第一次出现的行只记入候选，不在这一帧翻译/绘制；
/// 下一帧文本与位置仍一致时才放行。这样可以避开滚动中的半行、动画对白
/// 和 OCR 抖动，减少无效翻译请求与覆盖层闪烁。
final class TextStabilityGate {
    private var previous: [CGDirectDisplayID: [RecognizedLine]] = [:]

    func reset(displayID: CGDirectDisplayID) {
        previous[displayID] = nil
    }

    func resetAll() {
        previous.removeAll()
    }

    func filter(_ lines: [RecognizedLine], displayID: CGDirectDisplayID) -> (lines: [RecognizedLine], pending: Bool) {
        let old = previous[displayID] ?? []
        var stable: [RecognizedLine] = []
        for line in lines {
            if old.contains(where: { matches($0, line) }) {
                stable.append(line)
            }
        }
        previous[displayID] = lines
        return (stable, stable.count < lines.count)
    }

    private func matches(_ old: RecognizedLine, _ new: RecognizedLine) -> Bool {
        guard normalize(old.text) == normalize(new.text) else { return false }
        guard old.sourceCode == new.sourceCode else { return false }
        let iou = intersectionOverUnion(old.rect, new.rect)
        if iou >= 0.62 { return true }
        let dx = abs(old.rect.midX - new.rect.midX)
        let dy = abs(old.rect.midY - new.rect.midY)
        let tolerance = max(3, min(old.rect.height, new.rect.height) * 0.18)
        return dx <= tolerance && dy <= tolerance &&
            abs(old.rect.width - new.rect.width) <= max(4, old.rect.width * 0.08)
    }

    private func normalize(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func intersectionOverUnion(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let intersection = a.intersection(b)
        guard !intersection.isNull else { return 0 }
        let area = intersection.width * intersection.height
        let union = a.width * a.height + b.width * b.height - area
        guard union > 0 else { return 0 }
        return area / union
    }
}
