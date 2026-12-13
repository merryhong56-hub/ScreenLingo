import Foundation
import Vision
import AppKit

let path = CommandLine.arguments[1]
guard let image = NSImage(contentsOfFile: path),
      let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    print("no image"); exit(1)
}
let w = CGFloat(cg.width), h = CGFloat(cg.height)
let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.recognitionLanguages = ["en-US", "zh-Hans"]
request.usesLanguageCorrection = true
let handler = VNImageRequestHandler(cgImage: cg)
try handler.perform([request])
for observation in (request.results ?? []) {
    guard let candidate = observation.topCandidates(1).first else { continue }
    let b = observation.boundingBox
    let rect = CGRect(x: b.minX * w, y: (1 - b.maxY) * h, width: b.width * w, height: b.height * h)
    if candidate.string.count > 8 {
        print(String(format: "x=%.0f y=%.0f w=%.0f h=%.0f | %@", rect.minX, rect.minY, rect.width, rect.height, String(candidate.string.prefix(80))))
    }
}
