import Foundation

/// Run without a simulator; see README for the swiftc command and supporting files.
@main
struct CreditLedgerTests {
    static var count = 0
    static let now = Date(timeIntervalSince1970: 1_789_000_000)

    static func check(_ condition: @autoclosure () -> Bool, _ name: String) {
        precondition(condition(), "FAIL: \(name)")
        count += 1
        print("PASS: \(name)")
    }

    static func close(_ lhs: Double, _ rhs: Double) -> Bool { abs(lhs - rhs) < 0.001 }

    static func main() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        var daily = CreditLedger()
        daily.refresh(at: now, calendar: calendar)
        check(close(daily.balance(at: now), 780), "Thirteen free minutes")
        daily.refresh(at: now, calendar: calendar)
        check(close(daily.balance(at: now), 780), "Refreshing cannot mint more free time")
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        daily.refresh(at: midnight, calendar: calendar)
        check(close(daily.balance(at: midnight), 1560), "Midnight adds a grant alongside yesterday’s minutes")
        let expiry = midnight.addingTimeInterval(86400)
        check(daily.balance(at: expiry.addingTimeInterval(-1)) == 1560 &&
              daily.balance(at: expiry) == 780, "Only the oldest grant expires at 48 hours")
        var prior = CreditLedger()
        prior.refresh(at: now, calendar: calendar)
        prior.lots[0].expiresAt = midnight
        prior.lots[0].spent = 120
        prior.refresh(at: now, calendar: calendar)
        check(prior.balance(at: midnight) == 660, "Existing grant carries over only unused minutes")

        do {
        let calendar = Calendar.current
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        var wallet = CreditLedger()
        wallet.refresh(at: now)
        wallet.lots.append(CreditLot(id: "carry", kind: .energy, earnedAt: now,
                                     expiresAt: midnight.addingTimeInterval(3600), seconds: 900))
        wallet.refresh(at: midnight)
        check(wallet.balance(at: midnight) == 2460, "Full house grant even above the daily amount")
        _ = try wallet.begin(seconds: 2460, at: midnight)
        wallet.refresh(at: midnight.addingTimeInterval(2500))
        check(wallet.balance(at: midnight.addingTimeInterval(2500)) == 0, "No second grant after spending")

        var reduced = CreditLedger()
        check(reduced.standMinutes == 3 && reduced.houseMinutes == 13, "Default rates")
        for _ in 0..<15 {
            reduced.decreaseMinutes(for: .standing, at: now)
            reduced.decreaseMinutes(for: .daily, at: now)
        }
        let saved = try JSONEncoder().encode(reduced)
        reduced = try JSONDecoder().decode(CreditLedger.self, from: saved)
        check(reduced.standMinutes == 1 && reduced.houseMinutes == 1, "Persisted one-minute floors")
        check(reduced.balance(at: now) == 780, "Today’s grant survives reductions")
        reduced.refresh(at: midnight)
        check(reduced.balance(at: midnight) == 840, "Reduced grant stacks with the original grant")
        let stands = [-3600.0, 3600.0].map { offset in
            CreditLot(id: String(offset), kind: .standing, earnedAt: now.addingTimeInterval(offset),
                      expiresAt: now.addingTimeInterval(CreditLedger.creditLifetime + offset), seconds: 180)
        }
        reduced.mergeHealth(stands, since: stands[0].earnedAt, at: midnight.addingTimeInterval(3600))
        check(reduced.lots.filter { $0.kind == .standing }.map(\.seconds) == [180, 60], "Delayed stands use original rates")

        var old = CreditLedger()
        var free = reduced.lots.first { $0.kind == .daily && $0.earnedAt == midnight }!
        free.seconds = 240
        free.spent = 120
        old.lots = [free, CreditLot(id: "old", kind: .standing, earnedAt: midnight.addingTimeInterval(-90000),
                                   expiresAt: midnight.addingTimeInterval(-3600), seconds: 60, spent: 60)]
        old.refresh(at: midnight)
        check(old.balance(at: midnight) == 780, "Upgrade grants the difference and retains spending on both lots")
        old.refresh(at: midnight)
        check(old.balance(at: midnight) == 780, "Upgrade is idempotent")

        var capped = CreditLedger()
        let big = CreditLot(id: "big", kind: .energy, earnedAt: now,
                            expiresAt: now.addingTimeInterval(CreditLedger.creditLifetime), seconds: 9000)
        capped.mergeHealth([big], since: now, at: now)
        check(capped.balance(at: now) == 7200, "Cap wallet at two hours")
        _ = try capped.begin(seconds: 240, at: now)
        capped.mergeHealth([big], since: now, at: now)
        check(capped.balance(at: now) == 6960, "Resync cannot restore overflow")
        _ = capped.finish(at: now.addingTimeInterval(60))
        check(capped.balance(at: now.addingTimeInterval(60)) == 7140, "Refund respects cap")
        check(capped.balance(at: now.addingTimeInterval(172799)) > 0 &&
              capped.balance(at: now.addingTimeInterval(172800)) == 0, "Health expiry at 48 hours")
        }

        var rates = CreditLedger()
        check(rates.caloriesPerMinute == 10, "Legacy calorie rate defaults to ten")
        rates.increaseCalorieRequirement(at: now)
        let effective = rates.energyRateChanges!.last!.effectiveAt
        check(rates.caloriesPerMinute == 11, "Plus one raises calorie requirement")
        check(close(rates.energySeconds(calories: 110, earnedAt: effective), 600), "New window uses eleven calories per minute")
        check(close(rates.energySeconds(calories: 110, earnedAt: effective.addingTimeInterval(-300)), 660), "Past window keeps its original earning rate")
        rates.increaseCalorieRequirement(at: now)
        check(rates.caloriesPerMinute == 12 && close(rates.energySeconds(calories: 120, earnedAt: effective), 600), "Multiple confirmed increases only move upward")
        let savedRates = try JSONDecoder().decode(CreditLedger.self, from: JSONEncoder().encode(rates))
        check(savedRates.caloriesPerMinute == 12, "Increased requirement survives restart")
        let rawEnergy = CreditLot(id: "raw", kind: .energy, earnedAt: effective,
                                 expiresAt: effective.addingTimeInterval(CreditLedger.creditLifetime), seconds: 720, activeCalories: 120)
        rates.mergeHealth([rawEnergy], since: effective, at: effective)
        check(rates.lots.first { $0.id == "raw" }?.seconds == 600, "Health merge prices raw calories under the stored schedule")
        _ = try rates.begin(seconds: 480, at: effective)
        _ = rates.finish(at: effective.addingTimeInterval(480))
        let rateBalance = rates.balance(at: effective.addingTimeInterval(480))
        rates.increaseCalorieRequirement(at: effective.addingTimeInterval(480))
        rates.mergeHealth([rawEnergy], since: effective, at: effective.addingTimeInterval(481))
        check(close(rates.balance(at: effective.addingTimeInterval(481)), rateBalance), "Increasing then re-syncing neither reprices old earnings nor erases spending")

        var ledger = CreditLedger()
        ledger.refresh(at: now)
        let initial = ledger.balance(at: now)
        _ = try ledger.begin(seconds: 420, at: now)
        check(close(ledger.balance(at: now), initial - 420), "Reservation debits the full session")
        do {
            _ = try ledger.begin(seconds: 60, at: now)
            preconditionFailure("Accepted overlapping session")
        } catch FitLockError.sessionActive { check(true, "Reject overlapping sessions") }
        let receipt = ledger.finish(at: now.addingTimeInterval(91.5))!
        check(close(receipt.usedSeconds, 91.5), "Early stop charges fractional elapsed seconds")
        check(close(receipt.returnedSeconds, 328.5), "Early stop returns the unused reservation")
        check(close(ledger.balance(at: now.addingTimeInterval(91.5)), initial - 91.5), "Credit conservation after refund")
        check(ledger.finish(at: now) == nil, "Repeated stop cannot double-refund")

        var expired = CreditLedger()
        expired.refresh(at: now)
        expired.lots.append(CreditLot(id: "soon", kind: .energy, earnedAt: now, expiresAt: now.addingTimeInterval(30), seconds: 600))
        let active = try expired.begin(seconds: 300, at: now)
        check(active.allocations.first?.lotID == "soon", "Spend earliest-expiring credits first")
        let result = expired.finish(at: now.addingTimeInterval(90))!
        check(close(result.returnedSeconds, 0), "A refund never revives expired credits")
        check(close(expired.balance(at: now.addingTimeInterval(90)), 780), "Expired balance is excluded")

        var delayed = CreditLedger()
        delayed.refresh(at: now)
        _ = try delayed.begin(seconds: 420, at: now)
        delayed.refresh(at: now.addingTimeInterval(600))
        check(delayed.session == nil, "Late callbacks reconcile expired sessions")
        check(close(delayed.receipts.first!.usedSeconds, 420), "Late callback cannot overcharge")

        var synced = CreditLedger()
        let energy = CreditLot(id: "health", kind: .energy, earnedAt: now, expiresAt: now.addingTimeInterval(CreditLedger.creditLifetime), seconds: 600)
        synced.mergeHealth([energy], since: now, at: now)
        let firstBalance = synced.balance(at: now)
        synced.mergeHealth([energy], since: now, at: now)
        check(close(synced.balance(at: now), firstBalance), "Repeated Health queries cannot duplicate earnings")
        // Spend the daily grant and part of the Health grant, then resync the same data.
        _ = try synced.begin(seconds: 840, at: now)
        _ = synced.finish(at: now.addingTimeInterval(840))
        let spentBalance = synced.balance(at: now.addingTimeInterval(840))
        synced.mergeHealth([energy], since: now, at: now.addingTimeInterval(840))
        check(close(synced.balance(at: now.addingTimeInterval(840)), spentBalance), "Health refresh preserves spent amounts")
        synced.mergeHealth([], since: now, at: now.addingTimeInterval(841))
        check(close(synced.balance(at: now.addingTimeInterval(841)), 0), "Deleted Health data removes unspent credits")
        synced.mergeHealth([energy], since: now, at: now.addingTimeInterval(842))
        check(close(synced.balance(at: now.addingTimeInterval(842)), spentBalance), "Restored Health data does not erase spending")

        let encoded = try JSONEncoder().encode(expired)
        let decoded = try JSONDecoder().decode(CreditLedger.self, from: encoded)
        check(close(decoded.balance(at: now), expired.balance(at: now)), "Wallet survives persistence round trip")
        var insufficient = CreditLedger()
        do {
            _ = try insufficient.begin(seconds: 781, at: now)
            preconditionFailure("Accepted overdraft")
        } catch FitLockError.insufficientCredit { check(true, "Reject overdrafts") }
        do {
            _ = try insufficient.begin(seconds: -.infinity, at: now)
            preconditionFailure("Accepted invalid duration")
        } catch FitLockError.insufficientCredit { check(true, "Reject invalid durations") }

        var dstCalendar = Calendar(identifier: .gregorian)
        dstCalendar.timeZone = TimeZone(identifier: "America/Denver")!
        let dstStart = dstCalendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 0))!
        var dst = CreditLedger()
        dst.refresh(at: dstStart, calendar: dstCalendar)
        check(close(dst.lots[0].expiresAt.timeIntervalSince(dstStart), 48 * 3600), "House credit lasts exactly 48 hours across daylight saving")
        var pending = CreditLedger()
        pending.refresh(at: now)
        _ = try pending.begin(seconds: 420, at: now)
        pending.session?.monitoringReady = false
        pending.refresh(at: now.addingTimeInterval(10))
        check(pending.session != nil, "Scheduling reservation survives an early callback")
        pending.refresh(at: now.addingTimeInterval(31))
        check(pending.session == nil && close(pending.balance(at: now.addingTimeInterval(31)), 780), "Interrupted scheduling refunds its reservation")
        check(close(pending.receipts.first!.usedSeconds, 0), "Pending scheduling never charges elapsed waiting time")

        var legacy = CreditLedger()
        _ = try legacy.begin(seconds: 420, at: now)
        var legacyJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(legacy)) as! [String: Any]
        var sessionJSON = legacyJSON["session"] as! [String: Any]
        sessionJSON.removeValue(forKey: "monitoringReady")
        legacyJSON["session"] = sessionJSON
        let restored = try JSONDecoder().decode(CreditLedger.self, from: JSONSerialization.data(withJSONObject: legacyJSON))
        check(restored.session?.monitoringReady == nil, "Wallets saved by the initial app remain readable")
        legacyJSON.removeValue(forKey: "energyRateChanges")
        let oldRates = try JSONDecoder().decode(CreditLedger.self, from: JSONSerialization.data(withJSONObject: legacyJSON))
        check(oldRates.caloriesPerMinute == 10, "Existing wallets migrate without a calorie rate history")

        let values: Set<String> = ["opaque-c", "opaque-a", "opaque-b"]
        let ordered = try StableOrder.sorted(values)
        let shuffled = Set(try JSONDecoder().decode([String].self, from: JSONEncoder().encode(Array(values.reversed()))))
        let rebuiltOrder = try StableOrder.sorted(shuffled)
        check(rebuiltOrder == ordered, "Token order survives collection rebuild and JSON round trip")

        // Regression guard for the cross-process deadlock: callbacks must be able
        // to open the wallet while a system scheduling call is in progress.
        for file in ["Shared/ScreenTimeController.swift", "FitLock/AppModel.swift", "FitLock/HealthCredits.swift"] {
            let source = try String(contentsOfFile: file, encoding: .utf8)
            var remainder = source[...]
            while let call = remainder.range(of: "SharedStore.transaction {") {
                let start = remainder.index(before: call.upperBound)
                var depth = 0
                var end = start
                for index in remainder.indices where index >= start {
                    if remainder[index] == "{" { depth += 1 }
                    if remainder[index] == "}" { depth -= 1 }
                    if depth == 0 { end = index; break }
                }
                let body = remainder[start...end]
                check(!body.contains("DeviceActivityCenter") && !body.contains("center.") && !body.contains("apply("), "No Screen Time IPC under wallet lock in \(file)")
                remainder = remainder[remainder.index(after: end)...]
            }
        }
        var interactive = CreditLedger()
        let current = try interactive.begin(seconds: 420, at: now)
        let wrong = interactive.finish(at: now.addingTimeInterval(60), expectedSessionID: "old-activity")
        check(wrong == nil && interactive.session?.id == current.id, "An old Live Activity cannot relock the current session")
        let stopped = interactive.finish(at: now.addingTimeInterval(60), expectedSessionID: current.id)
        check(stopped?.usedSeconds == 60 && stopped?.returnedSeconds == 360, "Live Activity Relock uses elapsed time and refunds unused seconds")
        check(interactive.finish(at: now.addingTimeInterval(61), expectedSessionID: current.id) == nil, "Repeated Live Activity taps cannot double-refund")
        let next = try interactive.begin(seconds: 60, at: now.addingTimeInterval(62))
        _ = interactive.finish(at: now.addingTimeInterval(63), expectedSessionID: current.id)
        check(interactive.session?.id == next.id, "A delayed Relock intent leaves a newer session running")
        let screenTimeSource = try String(contentsOfFile: "Shared/ScreenTimeController.swift", encoding: .utf8)
        let startSource = screenTimeSource.components(separatedBy: "static func start(minutes:")[1]
            .components(separatedBy: "@discardableResult")[0]
        check(!startSource.contains("guard authorized"), "Shield unlock does not reject an uninitialized authorization publisher")
        let shieldSource = try String(contentsOfFile: "FitLockAction/ActionExtension.swift", encoding: .utf8)
        check(shieldSource.contains("pendingShieldUnlockAt = Date()") && !shieldSource.contains("ScreenTimeController.start"), "Shield only hands off to the chooser without spending")
        check(screenTimeSource.contains("SessionActivityCleanup.finishMonitorCallback()"), "Monitor does not abandon fire-and-forget activity cleanup")
        var repeatWallet = CreditLedger()
        let original = try repeatWallet.begin(seconds: 60, at: now)
        let repeatAt = now.addingTimeInterval(61)
        let repeated = try repeatWallet.begin(seconds: 60, at: repeatAt, repeatingSessionID: original.id)
        check(close(repeatWallet.balance(at: repeatAt), 660), "Repeat settles expired time and reserves the new duration")
        do {
            _ = try repeatWallet.begin(seconds: 60, at: repeatAt, repeatingSessionID: original.id)
            preconditionFailure("Duplicate repeat was accepted")
        } catch FitLockError.sessionActive { check(true, "Repeated button taps cannot reserve twice") }
        _ = repeatWallet.finish(at: repeatAt.addingTimeInterval(60))
        let balanceBeforeStaleTap = repeatWallet.balance(at: repeatAt.addingTimeInterval(61))
        do {
            _ = try repeatWallet.begin(seconds: 60, at: repeatAt.addingTimeInterval(61), repeatingSessionID: original.id)
            preconditionFailure("Stale repeat was accepted")
        } catch FitLockError.repeatUnavailable { check(true, "An old Repeat cannot start after a newer session") }
        check(close(repeatWallet.balance(at: repeatAt.addingTimeInterval(61)), balanceBeforeStaleTap), "Rejected repeat preserves credits")
        do {
            _ = try repeatWallet.begin(seconds: 1800, at: repeatAt.addingTimeInterval(61), repeatingSessionID: repeated.id)
            preconditionFailure("Unaffordable repeat was accepted")
        } catch FitLockError.insufficientCredit { check(true, "Repeat cannot overdraw the wallet") }
        let mainView = try String(contentsOfFile: "FitLock/ContentView.swift", encoding: .utf8)
        let modelSource = try String(contentsOfFile: "FitLock/AppModel.swift", encoding: .utf8)
        let healthSource = try String(contentsOfFile: "FitLock/HealthCredits.swift", encoding: .utf8)
        check(CreditLedger.presets == [3, 7, 15], "Quick unlock choices")
        check(mainView.contains(".confirmationDialog(\"Increase calories per minute?\""), "Calorie increases require explicit confirmation")
        check(mainView.contains("chosenMinutes = model.state.lastCustomMinutes ?? 7"), "Initial duration restores the saved custom choice")
        check(mainView.contains("protectedDataDidBecomeAvailableNotification") && modelSource.contains("scheduleHealthRetry()"), "Unlocking protected data triggers a bounded Health retry")
        check(healthSource.contains("error.domain == HKErrorDomain && error.code == HKError.Code.errorDatabaseInaccessible.rawValue"), "Only the specific protected Health database error is deferred")
        check(ReturnDestination.allCases.map(\.title) == ["Reddit", "Instagram", "X", "Facebook", "YouTube"], "Direct return supports exactly the five selected apps")
        for destination in ReturnDestination.allCases {
            let restored = try JSONDecoder().decode(ReturnDestination.self, from: JSONEncoder().encode(destination))
            check(restored == destination && destination.universalURL.scheme == "https", "Return destination persists with an HTTPS fallback: \(destination.title)")
        }
        let returnSource = try String(contentsOfFile: "FitLock/DirectAppReturn.swift", encoding: .utf8)
        check(returnSource.contains(".universalLinksOnly: true"), "Direct return never falls through to the browser")
        check(shieldSource.contains("pendingShieldApplicationToken = application"), "Shield hands off the exact application token, clearing nil targets")
        print("\(count) regression checks passed")
    }
}
