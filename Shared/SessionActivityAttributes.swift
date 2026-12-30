import ActivityKit
import Foundation

struct SessionActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var startedAt: Date
        var endsAt: Date
        var finished = false
    }

    var sessionID: String
}

enum SessionActivityCleanup {
    /// DeviceActivity has synchronous callbacks, not an async completion handler.
    /// Give cleanup a bounded opportunity to finish before returning to the host;
    /// a fire-and-forget Task can lose its runtime when the callback returns.
    static func finishMonitorCallback() {
        let completed = DispatchSemaphore(value: 0)
        let task = Task.detached(priority: .userInitiated) {
            NSLog("FitLock monitor sees %ld Live Activities", Activity<SessionActivityAttributes>.activities.count)
            await endFinishedActivities()
            completed.signal()
        }
        if completed.wait(timeout: .now() + 2) == .timedOut {
            task.cancel()
            NSLog("FitLock Live Activity cleanup timed out in monitor")
        }
    }

    static func end(sessionID: String) async {
        for activity in Activity<SessionActivityAttributes>.activities where activity.attributes.sessionID == sessionID {
            var state = activity.content.state
            state.finished = true
            await activity.end(ActivityContent(state: state, staleDate: nil), dismissalPolicy: .immediate)
            NSLog("FitLock ended Live Activity for session %@", sessionID)
        }
    }

    static func endFinishedActivities() async {
        // Re-read for each activity: a newer session may start while end() is suspended.
        for activity in Activity<SessionActivityAttributes>.activities {
            guard !Task.isCancelled else { return }
            guard let wallet = try? SharedStore.snapshot() else { continue }
            if let session = wallet.ledger.session,
               session.id == activity.attributes.sessionID,
               session.monitoringReady != false, session.endsAt > Date() { continue }
            await end(sessionID: activity.attributes.sessionID)
        }
    }
}
