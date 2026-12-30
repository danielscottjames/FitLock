import SwiftUI
import UIKit

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Register immediately, including launches made by HealthKit in the background.
        if (try? SharedStore.snapshot().healthRequested) == true { HealthCredits.shared.observe() }
        return true
    }
}

@main
struct FitLockApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()

    init() {
        UserDefaults.standard.register(defaults: [
            SessionBackgroundKeeper.preferenceKey: SessionBackgroundKeeper.enabledByDefault
        ])
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
        }
    }
}
