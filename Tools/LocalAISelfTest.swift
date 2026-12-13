import Foundation

@main
struct LocalAITest {
    static func main() async {
        let args = CommandLine.arguments
        let model = args.count > 1 ? args[1] : "qwen/qwen3.5-9b"
        let texts = ["Hello, world. This is a screen translator test.",
                     "Settings", "The quick brown fox jumps over the lazy dog."]
        var config = LocalAIConfig.defaultValue
        config.model = model
        config.maxTokens = 600
        let start = Date()
        do {
            let result = try await LocalAIClient.translate(texts: texts, from: "en", to: "zh-Hans",
                                                            config: config, context: [])
            let elapsed = Date().timeIntervalSince(start)
            print(String(format: "model=%@ elapsed=%.2fs", model, elapsed))
            for text in texts { print("\(text) => \(result[text] ?? "<missing>")") }
        } catch {
            print("ERROR: \(error.localizedDescription)")
            exit(1)
        }
    }
}
