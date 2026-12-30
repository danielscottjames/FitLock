#if DEBUG && targetEnvironment(simulator)
import Foundation

enum LiveActivityPreview {
    static var prepared = false

    /// Explicit simulator-only fixture for checking ActivityKit without Screen Time authorization.
    static func prepareIfRequested() {
        let arguments = ProcessInfo.processInfo.arguments
        guard !prepared, arguments.contains("--preview-live-activity") || arguments.contains("--preview-shield-unlock") else { return }
        prepared = true
        do {
            try SharedStore.transaction { state in
                state.ledger.refresh(at: Date())
                if arguments.contains("--preview-shield-unlock") {
                    state.pendingShieldUnlockAt = Date()
                } else if state.ledger.session == nil {
                    _ = try state.ledger.begin(seconds: arguments.contains("--preview-short-session") ? 60 : 420, at: Date())
                    state.ledger.session?.monitoringReady = true
                }
            }
        } catch { NSLog("FitLock preview: %@", error.localizedDescription) }
    }
}
#endif
