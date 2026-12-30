import UIKit

@MainActor
enum DirectAppReturn {
    static func open(_ destination: ReturnDestination) async -> Bool {
        guard UIApplication.shared.applicationState == .active else { return false }
        if await UIApplication.shared.open(destination.launchURL, options: [:]) { return true }
        guard UIApplication.shared.applicationState == .active else { return false }
        // Never silently fall through to Safari. The user requested the app.
        return await UIApplication.shared.open(destination.universalURL, options: [.universalLinksOnly: true])
    }
}
