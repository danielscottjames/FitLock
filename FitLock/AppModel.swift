import Combine
import Foundation
import FamilyControls
import ManagedSettings
import UIKit

@MainActor
final class AppModel: ObservableObject {
    @Published var state = FitLockState()
    @Published var screenTimeAllowed = false
    @Published var errorMessage: String?
    @Published var isSyncing = false
    @Published var ready = false
    @Published var notice: String?
    @Published var liveActivityNotice: String?
    @Published var shieldUnlockPresented = false
    @Published var shieldReturnDestination: ReturnDestination?
    @Published private(set) var shieldSourceApplication: ApplicationToken?
    @Published private(set) var orderedApplications: [ApplicationToken] = []
    @Published private(set) var isChangingSession = false
    @Published private(set) var isChangingRate = false
    private var isRefreshing = false
    private var healthRetryNeeded = false
    private var healthRetryTask: Task<Void, Never>?
    let health = HealthCredits.shared

    func refresh() {
        Task { await reload() }
    }

    private func reload() async {
        // A successful unlock must await a fresh state/Live Activity before the
        // shield handoff returns to another app, even if a refresh was in flight.
        while isRefreshing {
            do { try await Task.sleep(for: .milliseconds(50)) }
            catch { return }
        }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            state = try await Task.detached { try ScreenTimeController.reconcile() }.value
            screenTimeAllowed = ScreenTimeController.authorized
            if Set(orderedApplications) != state.selection.applicationTokens {
                orderedApplications = try StableOrder.sorted(state.selection.applicationTokens)
            }
            ready = true
            if let message = state.lastMessage { notice = message }
            liveActivityNotice = await SessionActivityController.shared.synchronize()
            if let message = SessionBackgroundKeeper.shared.synchronize(session: state.ledger.session) {
                liveActivityNotice = message
            }
        } catch { errorMessage = error.localizedDescription; ready = false }
    }

    func activate() async {
        #if DEBUG && targetEnvironment(simulator)
        LiveActivityPreview.prepareIfRequested()
        #endif
        await reload()
        guard ready else { return }
        do {
            let handoff = try await Task.detached {
                try SharedStore.transaction { state in
                    let requested = (state.pendingShieldUnlockAt, state.pendingShieldApplicationToken)
                    state.pendingShieldUnlockAt = nil
                    state.pendingShieldApplicationToken = nil
                    return requested
                }
            }.value
            if let requestedAt = handoff.0, (0...120).contains(Date().timeIntervalSince(requestedAt)) {
                shieldSourceApplication = handoff.1
                shieldReturnDestination = state.appReturnMappings?.first { $0.token == handoff.1 }?.destination
                shieldUnlockPresented = true
            }
        } catch { errorMessage = error.localizedDescription }
        if screenTimeAllowed {
            do { try await Task.detached { try ScreenTimeController.registerDailyMonitor() }.value }
            catch { errorMessage = "Could not schedule the daily check: \(error.localizedDescription)" }
        }
        if state.healthRequested { health.observe(); await syncHealth() }
    }

    func allowScreenTime() async {
        do {
            try await AuthorizationCenter.shared.requestAuthorization(for: .individual)
            try await Task.detached { try ScreenTimeController.registerDailyMonitor() }.value
            await reload()
        } catch { errorMessage = error.localizedDescription }
    }

    func allowHealth() async {
        do { try await health.authorize(); health.observe(); await syncHealth() }
        catch { errorMessage = error.localizedDescription }
        await reload()
    }

    func syncHealth() async {
        guard !isSyncing else { return }
        guard UIApplication.shared.isProtectedDataAvailable else {
            healthRetryNeeded = true
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        do {
            try await health.sync()
            healthRetryNeeded = false
            await reload()
        } catch {
            if HealthCredits.isProtectedDataError(error) {
                // Locking can race a query that began while the phone was open.
                // Preserve the wallet and quietly retry; this is not lost access.
                healthRetryNeeded = true
                scheduleHealthRetry()
            } else {
                healthRetryNeeded = false
                errorMessage = error.localizedDescription
            }
        }
    }

    func protectedHealthDataBecameAvailable() {
        guard state.healthRequested else { return }
        healthRetryNeeded = true
        scheduleHealthRetry()
    }

    private func scheduleHealthRetry() {
        guard healthRetryTask == nil else { return }
        healthRetryTask = Task {
            defer { healthRetryTask = nil }
            // Health's database may lag the protected-data notification slightly.
            // Bound retries; future activation/manual refresh can try again.
            for delay in [0.5, 1.0, 2.0] {
                do { try await Task.sleep(for: .seconds(delay)) }
                catch { return }
                guard healthRetryNeeded, UIApplication.shared.isProtectedDataAvailable,
                      UIApplication.shared.applicationState == .active else { return }
                await syncHealth()
            }
        }
    }

    func saveSelection(_ selection: FamilyActivitySelection) {
        Task {
            do {
                try await Task.detached {
                    try SharedStore.transaction { state in
                        state.selection = selection
                        state.ledger.refresh(at: Date())
                    }
                    _ = try ScreenTimeController.reconcile()
                }.value
                await reload()
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func saveCustomTime(minutes: Int) async {
        guard minutes > 0 else { return }
        do {
            try await Task.detached {
                try SharedStore.transaction { $0.lastCustomMinutes = minutes }
            }.value
            state.lastCustomMinutes = minutes
        } catch { errorMessage = error.localizedDescription }
    }

    func tightenRate(for kind: CreditKind) async {
        guard !isChangingRate else { return }
        isChangingRate = true
        defer { isChangingRate = false }
        do {
            try await Task.detached {
                try SharedStore.transaction { state in
                    if kind == .energy {
                        state.ledger.increaseCalorieRequirement(at: Date())
                    } else {
                        state.ledger.decreaseMinutes(for: kind, at: Date())
                    }
                }
            }.value
            await reload()
        } catch { errorMessage = error.localizedDescription }
    }

    func copyReturnAssociations() {
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let mappings = (state.appReturnMappings ?? []).sorted { $0.destination.rawValue < $1.destination.rawValue }
            let data = try encoder.encode(mappings)
            UIPasteboard.general.setItems(
                [["public.utf8-plain-text": String(decoding: data, as: UTF8.self)]],
                options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)]
            )
            notice = "Copied \(mappings.count) associations on this device for two minutes. Keep these Screen Time tokens private."
        } catch { errorMessage = error.localizedDescription }
    }

    func start(minutes: Int, returnToPreviousApp: Bool = false) {
        guard !isChangingSession else { return }
        isChangingSession = true
        let returnDestination = returnToPreviousApp ? shieldReturnDestination : nil
        let sourceApplication = returnToPreviousApp ? shieldSourceApplication : nil
        Task {
            defer { isChangingSession = false }
            do {
                if returnToPreviousApp, let token = sourceApplication {
                    try await Task.detached {
                        try SharedStore.transaction { state in
                            var mappings = state.appReturnMappings ?? []
                            mappings.removeAll { $0.token == token }
                            if let destination = returnDestination {
                                mappings.append(AppReturnMapping(token: token, destination: destination))
                            }
                            state.appReturnMappings = mappings
                        }
                    }.value
                }
                try await Task.detached { try ScreenTimeController.start(minutes: minutes) }.value
                notice = nil
                await reload()
                if returnToPreviousApp {
                    shieldUnlockPresented = false
                    shieldSourceApplication = nil
                    shieldReturnDestination = nil
                    if let destination = returnDestination {
                        if !(await DirectAppReturn.open(destination)) {
                            notice = "Unlocked, but iOS couldn't open \(destination.title). Switch back manually; no extra credits were spent."
                        }
                    } else {
                        notice = "Unlocked. Switch back to your app when you're ready."
                    }
                }
            } catch { errorMessage = error.localizedDescription; await reload() }
        }
    }

    func stop() {
        guard !isChangingSession else { return }
        isChangingSession = true
        Task {
            defer { isChangingSession = false }
            do {
                let receipt = try await Task.detached { try ScreenTimeController.stop() }.value
                if let receipt {
                    notice = "Apps relocked. \(Self.duration(receipt.returnedSeconds)) returned to your balance."
                }
                await reload()
            } catch { errorMessage = error.localizedDescription }
        }
    }

    static func duration(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded(.down))
        return "\(total / 60)m \(total % 60)s"
    }
}
