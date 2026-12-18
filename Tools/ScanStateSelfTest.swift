import Foundation

@main
struct ScanStateSelfTest {
    static func main() {
        func expect(_ condition: Bool, _ name: String) {
            guard condition else {
                fputs("FAIL: \(name)\n", stderr)
                exit(1)
            }
        }

        expect(ScanStatePolicy.shouldAnalyze(previousHash: nil, currentHash: 10,
                                             needsRecheck: false, thumbnailChanged: false,
                                             protectionChanged: false), "first frame must analyze")
        expect(ScanStatePolicy.shouldAnalyze(previousHash: 10, currentHash: 10,
                                             needsRecheck: true, thumbnailChanged: false,
                                             protectionChanged: false), "pending stability must force recheck on static image")
        expect(!ScanStatePolicy.shouldAnalyze(previousHash: 10, currentHash: 10,
                                              needsRecheck: false, thumbnailChanged: false,
                                              protectionChanged: false), "unchanged committed frame may skip")
        expect(ScanStatePolicy.shouldAnalyze(previousHash: 10, currentHash: 11,
                                             needsRecheck: false, thumbnailChanged: true,
                                             protectionChanged: false), "changed thumbnail must analyze")
        expect(ScanStatePolicy.shouldAnalyze(previousHash: 10, currentHash: 10,
                                             needsRecheck: false, thumbnailChanged: false,
                                             protectionChanged: true), "protection change must analyze")

        expect(ScanStatePolicy.commitDecision(isRunning: true, taskCancelled: true,
                                              generationMatches: false, isPaused: false,
                                              secureInput: false, blockingSystemUI: false,
                                              screenLocked: false) == .discard,
               "stale/cancelled callbacks must be discarded without cleanup")
        expect(ScanStatePolicy.commitDecision(isRunning: true, taskCancelled: false,
                                              generationMatches: true, isPaused: false,
                                              secureInput: true, blockingSystemUI: false,
                                              screenLocked: false) == .clearCurrent,
               "current secure-input result must clear state")
        expect(ScanStatePolicy.commitDecision(isRunning: true, taskCancelled: false,
                                              generationMatches: true, isPaused: false,
                                              secureInput: false, blockingSystemUI: false,
                                              screenLocked: false) == .apply,
               "valid current result must apply")
        print("PASS scan-state policy: stability recheck + stale callback isolation")
    }
}
