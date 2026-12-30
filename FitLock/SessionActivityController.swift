import ActivityKit
import Foundation
import UIKit

@MainActor
final class SessionActivityController {
    static let shared = SessionActivityController()
    private var synchronizing = false
    private let lastShownKey = "FitLock.lastLiveActivitySession"

    func synchronize() async -> String? {
        guard !synchronizing else { return nil }
        synchronizing = true
        defer { synchronizing = false }
        await SessionActivityCleanup.endFinishedActivities()

        guard UIApplication.shared.applicationState == .active,
              let wallet = try? SharedStore.snapshot(),
              let session = wallet.ledger.session,
              session.monitoringReady != false, session.endsAt > Date() else { return nil }

        let content = SessionActivityAttributes.ContentState(startedAt: session.startedAt, endsAt: session.endsAt)
        let existing = Activity<SessionActivityAttributes>.activities.filter {
            $0.attributes.sessionID == session.id && ($0.activityState == .active || $0.activityState == .stale)
        }
        if let activity = existing.first {
            if activity.content.state != content {
                await activity.update(ActivityContent(state: content, staleDate: session.endsAt))
            }
            for duplicate in existing.dropFirst() {
                await duplicate.end(nil, dismissalPolicy: .immediate)
            }
            return nil
        }

        // Respect a dismissal; refreshing the wallet must not recreate the same activity.
        guard UserDefaults.standard.string(forKey: lastShownKey) != session.id else { return nil }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            return "Live Activities are disabled. You can enable them in Settings → Apps → FitLock."
        }
        do {
            _ = try Activity.request(
                attributes: SessionActivityAttributes(sessionID: session.id),
                content: ActivityContent(state: content, staleDate: session.endsAt), pushType: nil
            )
            UserDefaults.standard.set(session.id, forKey: lastShownKey)
            // If the session ended concurrently with creation, remove its activity now.
            await SessionActivityCleanup.endFinishedActivities()
            return nil
        } catch {
            NSLog("FitLock Live Activity: %@", error.localizedDescription)
            return "Your unlock is active, but the Live Activity couldn't start. Open FitLock again to retry."
        }
    }
}
