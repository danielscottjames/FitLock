import AppIntents
import Foundation

struct RelockSessionIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Relock apps"
    static var description = IntentDescription("End this FitLock session and return its unused time.")
    static var openAppWhenRun = false
    static var isDiscoverable = false

    @Parameter(title: "Session") var sessionID: String

    init() {}
    init(sessionID: String) { self.sessionID = sessionID }

    func perform() async throws -> some IntentResult {
        _ = try await Task.detached {
            try ScreenTimeController.stop(expectedSessionID: sessionID)
        }.value
        await SessionActivityCleanup.end(sessionID: sessionID)
        return .result()
    }
}
