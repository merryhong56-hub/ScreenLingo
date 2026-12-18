import Foundation

@main
struct CacheSelfTest {
    static func main() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("screenlingo-cache-test-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let first = TranslationMemoryStore(baseDirectory: root)
        for i in 0..<3005 {
            first.set("译文-\(i)", forKey: "local|zh-Hans|en|line-\(i)")
        }
        guard first.entries.count <= 3000 && first.entries.count >= 2200 else {
            print("FAIL trim: \(first.entries.count)"); exit(1)
        }
        // Queue an older snapshot and then synchronously flush a newer one. The final
        // file must contain the newer value even if the async write had not started yet.
        let raceKey = "local|zh-Hans|en|flush-order"
        first.set("旧快照", forKey: raceKey)
        first.flushAsync()
        first.set("最新快照", forKey: raceKey)
        guard first.flush() else { print("FAIL flush"); exit(1) }
        let file = root.appendingPathComponent("translation-memory.json")
        let attrs = try? FileManager.default.attributesOfItem(atPath: file.path)
        guard let posix = attrs?[.posixPermissions] as? NSNumber, posix.intValue == 0o600 else {
            print("FAIL permissions: \(attrs?[.posixPermissions] ?? "nil")"); exit(1)
        }
        let second = TranslationMemoryStore(baseDirectory: root)
        guard second.entries[raceKey] == "最新快照" else {
            print("FAIL async write overwrote synchronous latest snapshot"); exit(1)
        }
        guard second.entries.count == first.entries.count else {
            print("FAIL reload: \(second.entries.count)"); exit(1)
        }
        guard second.entries["local|zh-Hans|en|line-3004"] == "译文-3004" else {
            print("FAIL newest key missing"); exit(1)
        }
        guard second.entries["local|zh-Hans|en|line-0"] == nil else {
            print("FAIL oldest key should be trimmed"); exit(1)
        }
        let reloaded = second.entries.count
        second.clear()
        guard second.flush() else { print("FAIL clear flush"); exit(1) }
        let third = TranslationMemoryStore(baseDirectory: root)
        guard third.entries.isEmpty else { print("FAIL clear reload: \(third.entries.count)"); exit(1) }
        print("PASS entries=\(reloaded) reload=\(reloaded) permissions=0600 clear=empty flush-order=latest")
    }
}
