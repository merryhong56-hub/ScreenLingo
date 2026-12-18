import Foundation

/// Pure state policy shared by the screen scan pipeline and its regression tests.
enum ScanStatePolicy {
    enum CommitDecision: Equatable {
        /// A stopped, cancelled or superseded task must have no UI side effects.
        case discard
        /// The current task encountered a transient privacy/system blocker.
        case clearCurrent
        /// The result still belongs to the current, active scan.
        case apply
    }

    static func shouldAnalyze(previousHash: UInt64?, currentHash: UInt64,
                              needsRecheck: Bool,
                              thumbnailChanged: Bool,
                              protectionChanged: Bool) -> Bool {
        guard let previousHash else { return true }
        if needsRecheck || protectionChanged { return true }
        if previousHash == currentHash { return false }
        return thumbnailChanged
    }

    static func commitDecision(isRunning: Bool, taskCancelled: Bool,
                               generationMatches: Bool, isPaused: Bool,
                               secureInput: Bool, blockingSystemUI: Bool,
                               screenLocked: Bool) -> CommitDecision {
        guard isRunning, !taskCancelled, generationMatches else { return .discard }
        // Lifecycle pause handlers already clear the overlay/state. Do not let an
        // old result callback perform a second cleanup after resume has begun.
        if isPaused { return .discard }
        if secureInput || blockingSystemUI || screenLocked { return .clearCurrent }
        return .apply
    }
}
