import AppIntents
import Foundation

struct RepeatSessionIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Repeat session"
    static var description = IntentDescription("Spend credits for another session of the same duration.")
    // Foregrounding also attaches the new countdown and starts the optional keeper.
    static var openAppWhenRun = true
    static var isDiscoverable = false

    @Parameter(title: "Session") var sessionID: String
    @Parameter(title: "Minutes") var minutes: Int
    @Parameter(title: "Deadline") var deadline: Date

    init() {}
    init(sessionID: String, minutes: Int, deadline: Date) {
        self.sessionID = sessionID
        self.minutes = minutes
        self.deadline = deadline
    }

    func perform() async throws -> some IntentResult {
        guard Date() >= deadline, minutes > 0 else { throw FitLockError.repeatUnavailable }
        try await Task.detached {
            try ScreenTimeController.start(minutes: minutes, repeatingSessionID: sessionID)
        }.value
        await SessionActivityCleanup.end(sessionID: sessionID)
        await MainActor.run {
            NotificationCenter.default.post(name: Notification.Name("FitLock.sessionChanged"), object: nil)
        }
        return .result()
    }
}
