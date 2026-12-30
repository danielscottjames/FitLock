import Foundation
import ManagedSettings

final class ActionExtension: ShieldActionDelegate {
    private func handle(_ action: ShieldAction, application: ApplicationToken? = nil, completion: @escaping (ShieldActionResponse) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            // Also route taps from cached shields through the new chooser.
            do {
                try SharedStore.transaction {
                    $0.pendingShieldUnlockAt = Date()
                    $0.pendingShieldApplicationToken = application
                }
            }
            catch { NSLog("FitLock shield handoff: %@", error.localizedDescription) }
            completion(.openParentalControlsApp)
        }
    }

    override func handle(action: ShieldAction, for application: ApplicationToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        handle(action, application: application, completion: completionHandler)
    }
    override func handle(action: ShieldAction, for category: ActivityCategoryToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        handle(action, completion: completionHandler)
    }
    override func handle(action: ShieldAction, for webDomain: WebDomainToken, completionHandler: @escaping (ShieldActionResponse) -> Void) {
        handle(action, completion: completionHandler)
    }
}
