import Foundation

@main
struct PipelineSelfTest {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            print("FAIL \(message)")
            exit(1)
        }
    }

    static func main() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("screenlingo-pipeline-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        // 1. 引擎回退链：在线回退必须显式同意。
        check(EngineFallbackPolicy.fallbackChain(primary: .localAI, allowLocal: true,
                                                 allowOnline: false, onlineConsent: false) == [.local],
              "localAI fallback local")
        check(EngineFallbackPolicy.fallbackChain(primary: .localAI, allowLocal: true,
                                                 allowOnline: true, onlineConsent: false) == [.local],
              "online fallback must require consent")
        check(EngineFallbackPolicy.fallbackChain(primary: .localAI, allowLocal: true,
                                                 allowOnline: true, onlineConsent: true) == [.local, .online],
              "localAI fallback local+online")
        check(EngineFallbackPolicy.fallbackChain(primary: .online, allowLocal: true,
                                                 allowOnline: true, onlineConsent: true) == [.local],
              "online fallback local only")
        check(EngineFallbackPolicy.fallbackChain(primary: .local, allowLocal: true,
                                                 allowOnline: false, onlineConsent: false).isEmpty,
              "local primary no fallback")

        // 2. 最新帧优先：同 hash 不抢占，小变化不抢占，大幅变化抢占。
        let base = [UInt8](repeating: 100, count: 1000)
        check(!ScanQueuePolicy.shouldPreempt(activeHash: 1, activeThumbnail: base, latestHash: 1, latestThumbnail: base),
              "same hash should not preempt")
        check(!ScanQueuePolicy.shouldPreempt(activeHash: nil, activeThumbnail: nil, latestHash: 2, latestThumbnail: base),
              "no active frame should not preempt")
        var small = base
        for i in 0..<5 { small[i] = 150 }
        check(!ScanQueuePolicy.shouldPreempt(activeHash: 1, activeThumbnail: base, latestHash: 2, latestThumbnail: small),
              "small change should not preempt")
        var large = base
        for i in 0..<200 { large[i] = 250 }
        check(ScanQueuePolicy.shouldPreempt(activeHash: 1, activeThumbnail: base, latestHash: 3, latestThumbnail: large),
              "large change should preempt")
        check(ScanQueuePolicy.shouldPreempt(activeHash: 1, activeThumbnail: base, latestHash: 1,
                                            latestThumbnail: base, protectionChanged: true),
              "protection change should preempt")

        // 3. 用户术语库：匹配、目标语言隔离、导入导出、权限与持久化。
        let glossary = CustomGlossaryStore(baseDirectory: root)
        check(glossary.addOrUpdate(source: "Sign in", translation: "登录", targetLanguage: "zh-Hans"),
              "glossary add")
        check(glossary.addOrUpdate(source: "Sign in", translation: "登入", targetLanguage: "zh-Hans"),
              "glossary update")
        check(glossary.count == 1, "glossary dedupe")
        check(glossary.translation(for: "  sign in… ", targetCode: "zh-Hans") == "登入",
              "glossary normalized match")
        check(glossary.translation(for: "Sign in", targetCode: "ja") == nil,
              "glossary target isolation")
        check(glossary.addOrUpdate(source: "Workspace", translation: "工作区", targetLanguage: ""),
              "glossary wildcard add")
        check(glossary.translation(for: "Workspace", targetCode: "ja") == "工作区",
              "glossary wildcard match")
        check(glossary.addOrUpdate(source: "Sign in", translation: "登录通配", targetLanguage: "*"),
              "glossary specific+wildcard add")
        check(glossary.translation(for: "Sign in", targetCode: "zh-Hans") == "登入",
              "glossary specific overrides wildcard")
        check(glossary.translation(for: "Sign in", targetCode: "ja") == "登录通配",
              "glossary wildcard applies other targets")
        check(glossary.hints(for: ["Open your Sign in page now"], targetCode: "zh-Hans")
                .contains(GlossaryHint(source: "Sign in", translation: "登入")),
              "glossary hint substring")
        glossary.setEnabled(at: 0, enabled: false)
        check(glossary.translation(for: "Sign in", targetCode: "zh-Hans") == "登录通配",
              "glossary disabled specific falls back to wildcard")
        glossary.setEnabled(at: 2, enabled: false)
        check(glossary.translation(for: "Sign in", targetCode: "zh-Hans") == nil,
              "glossary disabled all matching entries")
        let glossaryFile = root.appendingPathComponent("glossary.json")
        let glossaryAttrs = try? FileManager.default.attributesOfItem(atPath: glossaryFile.path)
        check((glossaryAttrs?[.posixPermissions] as? NSNumber)?.intValue == 0o600,
              "glossary file permissions 0600")
        let exportedGlossary = try glossary.exportData()
        let glossary2 = CustomGlossaryStore(baseDirectory: root)
        check(glossary2.count == 3, "glossary reload")
        try glossary2.importData(exportedGlossary, merge: true)
        check(glossary2.count == 3, "glossary merge dedupe")
        // 停用状态在更新译文时应保留。
        glossary2.setEnabled(at: 1, enabled: false)
        check(glossary2.addOrUpdate(source: "Workspace", translation: "工作空间", targetLanguage: "*"),
              "glossary update wildcard star")
        check(glossary2.count == 3, "glossary star normalized to empty on update")
        check(glossary2.translation(for: "Workspace", targetCode: "ja") == nil,
              "glossary updated wildcard stays disabled")
        check(glossary2.entries[1].enabled == false, "glossary update preserves disabled state")
        glossary2.setEnabled(at: 1, enabled: true)
        check(glossary2.translation(for: "Workspace", targetCode: "ja") == "工作空间",
              "glossary wildcard updated translation applies after enable")
        // 全角字母应折叠匹配。
        check(glossary2.entries.contains { $0.source == "Sign in" }, "glossary entries intact")
        check(glossary.addOrUpdate(source: "Ｓｉｇｎ ｉｎ", translation: "全角", targetLanguage: "fr"),
              "glossary fullwidth add")
        check(glossary.translation(for: "sign in", targetCode: "fr") == "全角",
              "glossary fullwidth folding")
        // 短术语只做整行匹配，不污染 hints。
        check(glossary.addOrUpdate(source: "AI", translation: "人工智能", targetLanguage: "zh-Hans"),
              "glossary short term add")
        check(glossary.hints(for: ["maintain the login"], targetCode: "zh-Hans")
                .contains { $0.source == "AI" } == false, "glossary short term no substring hint")
        check(glossary.hints(for: ["AI"], targetCode: "zh-Hans")
                .contains { $0.source == "AI" }, "glossary short term exact hint")
        glossary2.removeAll()
        let replacedGlossary = try glossary2.importData(exportedGlossary, merge: false)
        check(replacedGlossary.added == 3 && replacedGlossary.effective == 3 && glossary2.count == 3,
              "glossary import replace counts")
        // 通配 "*" 与 "" 导入后应去重，版本号不支持的字典格式应拒绝。
        let dupGlossaryJSON = """
        {"version":1,"entries":[
          {"source":"Home","translation":"主页","targetLanguage":"*","enabled":true},
          {"source":" home ","translation":"首页","targetLanguage":"","enabled":true}
        ]}
        """
        let dupResult = try glossary2.importData(Data(dupGlossaryJSON.utf8), merge: true)
        check(dupResult.added == 1 && dupResult.updated == 1 && glossary2.count == 4,
              "glossary import star/empty dedupe")
        check(glossary2.entries.filter { GlossaryText.normalizedKey($0.source) == "home" }.count == 1,
              "glossary wildcard entries merged")
        let badVersion = #"{"version":2,"entries":[]}"#
        do {
            _ = try glossary2.importData(Data(badVersion.utf8), merge: true)
            check(false, "glossary unsupported version must throw")
        } catch { /* expected */ }

        // 4. 翻译记忆管理：解析、导出、合并导入、替换导入。
        let memory = TranslationMemoryStore(baseDirectory: root)
        memory.set("译文A", forKey: "local|zh-Hans|en|Hello world")
        memory.set("译文B", forKey: "localAI|v2|http://127.0.0.1:1235/v1|qwen2.5|t=0.100|m=800|ctx=0|auth=none|zh-Hans|en|A | B")
        memory.set("译文C", forKey: "online|zh-Hans|en|Settings")
        let records = memory.recentRecords(limit: 10)
        check(records.count == 3, "memory records count")
        check(records.contains { $0.original == "A | B" && $0.translation == "译文B" && $0.engine.hasPrefix("localAI") },
              "memory parse pipe-containing original")
        let exportedMemory = try memory.exportData()
        let memory2 = TranslationMemoryStore(baseDirectory: root)
        memory2.clear()
        let mergedMemory = try memory2.importData(exportedMemory, merge: true)
        check(mergedMemory.added == 3 && mergedMemory.updated == 0 && mergedMemory.effective == 3,
              "memory import merge counts")
        memory2.set("译文D", forKey: "local|zh-Hans|en|Extra")
        let mergedAgain = try memory2.importData(exportedMemory, merge: true)
        check(mergedAgain.updated == 3 && mergedAgain.added == 0 && memory2.count == 4,
              "memory merge keeps extra")
        // merge 同 key 覆盖时刷新顺序：被覆盖的条目应排到最近。
        let latestFirst = memory2.recentRecords(limit: 1).first?.original
        check(latestFirst == "Settings", "memory merge refreshes order")
        let replacedMemory = try memory2.importData(exportedMemory, merge: false)
        check(replacedMemory.added == 3 && replacedMemory.skipped == 0 && memory2.count == 3,
              "memory import replace counts")

        // 5. 诊断脱敏。
        let raw = "Authorization: Bearer abc.def-123 sk-secretkey123456 api_key=topsecret /Users/merryhong/Library"
        let redacted = DiagnosticRedactor.redact(raw)
        check(!redacted.contains("abc.def-123"), "redact bearer")
        check(!redacted.contains("sk-secretkey123456"), "redact sk token")
        check(!redacted.contains("topsecret"), "redact api key")
        check(!redacted.contains("/Users/merryhong"), "redact home directory")
        let jsonRaw = #"{"api_key": "jsonsecret-123", "password":"pw-secret-456", "token": 'tok-789'}"#
        let jsonRedacted = DiagnosticRedactor.redact(jsonRaw)
        check(!jsonRedacted.contains("jsonsecret-123") && !jsonRedacted.contains("pw-secret-456")
                && !jsonRedacted.contains("tok-789"), "redact quoted JSON credentials")
        let urlRaw = "https://alice:hunter2@example.com/v1?api_key=querysecret&x=1"
        let urlRedacted = DiagnosticRedactor.redact(urlRaw)
        check(!urlRedacted.contains("alice") && !urlRedacted.contains("hunter2")
                && !urlRedacted.contains("querysecret"), "redact URL userinfo and query token")
        check(urlRedacted.contains("example.com/v1"), "redact keeps URL host and path")

        print("PASS fallback=consent-guarded preempt=latest-frame glossary=0600-ok memory-io=ok redact=ok")
    }
}