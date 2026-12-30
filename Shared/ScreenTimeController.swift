import Foundation
import DeviceActivity
import FamilyControls
import ManagedSettings

enum ScreenTimeController {
    static let settings = ManagedSettingsStore(named: .init("FitLock"))
    static let dailyName = DeviceActivityName("FitLock.daily")
    static let sessionPrefix = "FitLock.session."

    static var authorized: Bool {
        let status = AuthorizationCenter.shared.authorizationStatus
        return status == .approved || status == .approvedWithDataAccess
    }

    // Never call system APIs inside SharedStore.transaction. They may synchronously
    // invoke an extension which needs the wallet, causing an interprocess deadlock.
    static func apply(_ state: FitLockState, at now: Date = Date()) {
        if let session = state.ledger.session, session.monitoringReady != false, session.endsAt > now {
            settings.clearAllSettings()
            return
        }
        let selection = state.selection
        settings.shield.applications = selection.applicationTokens.isEmpty ? nil : selection.applicationTokens
        settings.shield.applicationCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
        settings.shield.webDomains = selection.webDomainTokens.isEmpty ? nil : selection.webDomainTokens
        settings.shield.webDomainCategories = selection.categoryTokens.isEmpty ? nil : .specific(selection.categoryTokens)
    }

    static func reconcile() throws -> FitLockState {
        let state = try SharedStore.transaction { state in
            state.ledger.refresh(at: Date())
            return state
        }
        apply(state)
        return state
    }

    static func registerDailyMonitor() throws {
        // Let the system validate permission. AuthorizationCenter's publisher
        // belongs to the main queue, while registration runs off-main.
        let center = DeviceActivityCenter()
        if !center.activities.contains(dailyName) {
            try center.startMonitoring(dailyName, during: DeviceActivitySchedule(
                intervalStart: DateComponents(hour: 0, minute: 0),
                intervalEnd: DateComponents(hour: 23, minute: 59, second: 59), repeats: true
            ))
        }
    }

    static func start(minutes: Int, repeatingSessionID: String? = nil) throws {
        // AuthorizationCenter starts as notDetermined in a fresh extension and
        // its published status is main-queue-only. startMonitoring is the
        // authoritative permission check and its failure refunds the reservation.
        let session = try SharedStore.transaction { state in
            guard state.hasSelection else { throw FitLockError.noSelection }
            var session = try state.ledger.begin(seconds: Double(minutes) * 60, at: Date(), repeatingSessionID: repeatingSessionID)
            session.monitoringReady = false
            state.ledger.session = session
            state.lastMessage = nil
            return session
        }
        let name = DeviceActivityName(sessionPrefix + session.id)
        let center = DeviceActivityCenter()
        do {
            // The reservation is committed and the wallet lock released before any IPC.
            let stale = center.activities.filter { $0.rawValue.hasPrefix(sessionPrefix) && $0 != name }
            if !stale.isEmpty { center.stopMonitoring(stale) }
            let now = Date()
            let windowSeconds = max(16 * 60, session.duration)
            let calendar = Calendar.current
            let components: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second]
            let warning = Int(windowSeconds - session.duration)
            try center.startMonitoring(name, during: DeviceActivitySchedule(
                intervalStart: calendar.dateComponents(components, from: now),
                intervalEnd: calendar.dateComponents(components, from: now.addingTimeInterval(windowSeconds)),
                repeats: false,
                warningTime: warning > 0 ? DateComponents(second: warning) : nil
            ))
            try SharedStore.transaction { state in
                state.ledger.refresh(at: Date())
                guard var active = state.ledger.session, active.id == session.id else {
                    throw FitLockError.sessionCancelled
                }
                // Time spent waiting for registration is not purchased screen time.
                active.startedAt = Date()
                active.endsAt = active.startedAt.addingTimeInterval(session.duration)
                active.monitoringReady = true
                state.ledger.session = active
            }
            apply(try SharedStore.snapshot())
        } catch {
            // Refund before attempting any more potentially slow Screen Time calls.
            try? SharedStore.transaction { state in
                if let active = state.ledger.session, active.id == session.id {
                    _ = state.ledger.finish(at: active.startedAt)
                    if repeatingSessionID != nil {
                        // A failed registration isn't a completed repeat; retain
                        // the original receipt so the user can retry its button.
                        state.ledger.receipts.removeAll { $0.id == session.id }
                    }
                }
            }
            if let state = try? SharedStore.snapshot() { apply(state) }
            center.stopMonitoring([name])
            throw error
        }
    }

    @discardableResult
    static func stop(expectedSessionID: String? = nil) throws -> SessionReceipt? {
        let result = try SharedStore.transaction { state in
            state.ledger.refresh(at: Date())
            let active = state.ledger.session
            let stoppedAt = active.flatMap { $0.monitoringReady == false ? $0.startedAt : nil } ?? Date()
            let receipt = state.ledger.finish(at: stoppedAt, expectedSessionID: expectedSessionID)
            state.ledger.refresh(at: Date())
            return (receipt, receipt?.id)
        }
        apply(try SharedStore.snapshot())
        // Stop only this session. Never stop a newer session created by another process.
        if let id = result.1 { DeviceActivityCenter().stopMonitoring([DeviceActivityName(sessionPrefix + id)]) }
        return result.0
    }

    static func callback(for name: DeviceActivityName, ending: Bool) {
        do {
            try SharedStore.transaction { state in
                let now = Date()
                state.lastMonitorCallback = now
                state.ledger.refresh(at: now)
                if let session = state.ledger.session,
                   session.monitoringReady != false,
                   name.rawValue == sessionPrefix + session.id, ending {
                    // An end callback is the scheduled deadline, even when registration
                    // was slow. Charge only the elapsed unlocked time.
                    _ = state.ledger.finish(at: min(now, session.endsAt))
                }
                state.ledger.refresh(at: now)
            }
            apply(try SharedStore.snapshot())
            SessionActivityCleanup.finishMonitorCallback()
        } catch {
            NSLog("FitLock monitor: %@", error.localizedDescription)
        }
    }
}
