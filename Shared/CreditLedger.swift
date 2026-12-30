import Foundation

enum CreditKind: String, Codable { case energy, standing, daily }

struct CreditLot: Codable, Identifiable {
    var id: String
    var kind: CreditKind
    var earnedAt: Date
    var expiresAt: Date
    var seconds: Double
    var spent: Double = 0
    var activeCalories: Double?
    var remaining: Double { max(0, seconds - spent) }
}

struct CreditAllocation: Codable {
    var lotID: String
    var seconds: Double
}

struct UnlockSession: Codable, Identifiable {
    // nil is a session saved by the original app, which was already scheduled.
    var monitoringReady: Bool?
    var id: String = UUID().uuidString
    var startedAt: Date
    var endsAt: Date
    var allocations: [CreditAllocation]
    var duration: Double { endsAt.timeIntervalSince(startedAt) }
}

struct SessionReceipt: Codable, Identifiable {
    var id: String
    var endedAt: Date
    var usedSeconds: Double
    var returnedSeconds: Double
}

enum FitLockError: LocalizedError {
    case insufficientCredit, sessionActive, noSelection, notAuthorized, storageUnavailable, storageBusy, sessionCancelled, repeatUnavailable
    var errorDescription: String? {
        switch self {
        case .insufficientCredit: "There aren't enough minutes for that session."
        case .sessionActive: "End your current session before starting another."
        case .noSelection: "Choose the apps you want FitLock to block first."
        case .notAuthorized: "Allow Screen Time access first."
        case .storageUnavailable: "FitLock couldn't open its shared storage. Check App Group signing for the app and all extensions."
        case .storageBusy: "The wallet is busy. Please try again in a moment."
        case .sessionCancelled: "The unlock was cancelled before it could start. No credits were spent."
        case .repeatUnavailable: "This session can no longer be repeated. Choose a new duration in FitLock."
        }
    }
}

struct EnergyRateChange: Codable {
    var effectiveAt: Date
    var caloriesPerMinute: Int
}

struct CreditLedger: Codable {
    var lots: [CreditLot] = []
    var session: UnlockSession?
    var receipts: [SessionReceipt] = []
    var energyRateChanges: [EnergyRateChange]?

    static let presets = [3, 7, 15]
    static let creditLifetime: TimeInterval = 48 * 3600
    static let capacity: Double = 120 * 60
    private(set) var standReductions: [Date]?
    private(set) var houseRate: Int?
    private var upgradedEarnings: Bool?

    var standMinutes: Int { 3 - (standReductions?.count ?? 0) }
    var houseMinutes: Int { houseRate ?? 13 }

    mutating func decreaseMinutes(for kind: CreditKind, at now: Date) {
        refresh(at: now)
        switch kind {
        case .standing where standMinutes > 1:
            standReductions = (standReductions ?? []) + [now]
        case .daily where houseMinutes > 1:
            houseRate = houseMinutes - 1
        default: break
        }
    }

    var caloriesPerMinute: Int { energyRateChanges?.last?.caloriesPerMinute ?? 10 }

    func energySeconds(calories: Double, earnedAt: Date) -> Double {
        let rate = energyRateChanges?.last { $0.effectiveAt <= earnedAt }?.caloriesPerMinute ?? 10
        return calories * 60 / Double(rate)
    }

    mutating func increaseCalorieRequirement(at now: Date) {
        // Start at the next complete Health bucket, so no existing earnings change.
        let effectiveAt = Date(timeIntervalSince1970: (floor(now.timeIntervalSince1970 / 300) + 1) * 300)
        let change = EnergyRateChange(effectiveAt: effectiveAt, caloriesPerMinute: caloriesPerMinute + 1)
        if energyRateChanges == nil { energyRateChanges = [] }
        energyRateChanges?.append(change)
    }

    func balance(at now: Date) -> Double {
        min(Self.capacity, availableSeconds(at: now))
    }

    private func availableSeconds(at now: Date) -> Double {
        lots.filter { $0.earnedAt <= now && $0.expiresAt > now }.reduce(0) { $0 + $1.remaining }
    }

    mutating func refresh(at now: Date, calendar: Calendar = .current) {
        let start = calendar.startOfDay(for: now)
        let end = start.addingTimeInterval(Self.creditLifetime)
        // Extend existing unexpired grants without changing spending or restoring expired time.
        for i in lots.indices where lots[i].kind == .daily && lots[i].expiresAt > now {
            lots[i].expiresAt = lots[i].earnedAt.addingTimeInterval(Self.creditLifetime)
        }
        let components = calendar.dateComponents([.year, .month, .day], from: now)
        let id = "daily-\(components.year!)-\(components.month!)-\(components.day!)"
        // Upgrade the stored amounts in place, retaining spending and reservations.
        // Do this before pruning so a sync cannot reimport a fully spent 24h lot.
        if upgradedEarnings != true {
            for i in lots.indices {
                switch lots[i].kind {
                case .daily:
                    if lots[i].id == id { lots[i].seconds = Double(houseMinutes * 60) }
                case .energy, .standing:
                    let window: TimeInterval = lots[i].kind == .energy ? 300 : 0
                    if lots[i].expiresAt.timeIntervalSince(lots[i].earnedAt) == 86400 + window {
                        lots[i].expiresAt = lots[i].earnedAt.addingTimeInterval(Self.creditLifetime + window)
                        if lots[i].kind == .standing { lots[i].seconds = 180 }
                    }
                }
            }
            upgradedEarnings = true
        }
        if !lots.contains(where: { $0.id == id }) {
            lots.append(CreditLot(id: id, kind: .daily, earnedAt: start, expiresAt: end,
                                  seconds: Double(houseMinutes * 60)))
        }
        if let session {
            if session.monitoringReady == false {
                // Recover an interrupted/hung registration without spending its reservation.
                if now.timeIntervalSince(session.startedAt) >= 30 { _ = finish(at: session.startedAt) }
            } else if session.endsAt <= now { _ = finish(at: session.endsAt) }
        }
        let reserved = Set(session?.allocations.map(\.lotID) ?? [])
        lots.removeAll { $0.expiresAt <= now && !reserved.contains($0.id) }
        enforceCapacity(at: now)
    }

    private mutating func enforceCapacity(at now: Date) {
        // Leave room for early relock. Record overflow like spending so a repeat
        // Health query cannot restore discarded minutes after an unlock.
        let reserved = session.map { min($0.duration, max(0, $0.endsAt.timeIntervalSince(now))) } ?? 0
        var excess = availableSeconds(at: now) + reserved - Self.capacity
        guard excess > 0 else { return }
        for i in lots.indices.sorted(by: { lots[$0].earnedAt > lots[$1].earnedAt }) {
            guard lots[i].earnedAt <= now, lots[i].expiresAt > now else { continue }
            let discard = min(excess, lots[i].remaining)
            lots[i].spent += discard
            excess -= discard
            if excess <= 0 { break }
        }
    }

    /// Replace the queried health window, preserving spending even if Health revises its totals.
    mutating func mergeHealth(_ incoming: [CreditLot], since: Date, at now: Date) {
        refresh(at: now)
        let ids = Set(incoming.map(\.id))
        for index in lots.indices where lots[index].kind != .daily && lots[index].earnedAt >= since && !ids.contains(lots[index].id) {
            lots[index].seconds = 0
        }
        for var lot in incoming where lot.expiresAt > now {
            if lot.kind == .standing {
                let reductions = standReductions?.filter { $0 <= lot.earnedAt }.count ?? 0
                lot.seconds = Double((3 - reductions) * 60)
            }
            if lot.kind == .energy, let calories = lot.activeCalories {
                lot.seconds = energySeconds(calories: calories, earnedAt: lot.earnedAt)
            }
            if let index = lots.firstIndex(where: { $0.id == lot.id }) {
                lot.spent = lots[index].spent
                lots[index] = lot
            } else {
                lots.append(lot)
            }
        }
        refresh(at: now)
    }

    mutating func begin(seconds: Double, at now: Date, repeatingSessionID: String? = nil) throws -> UnlockSession {
        refresh(at: now)
        guard session == nil else { throw FitLockError.sessionActive }
        // A repeat can refer only to the latest completed session. An active
        // reservation rejects duplicate taps; later receipts reject stale buttons.
        if let id = repeatingSessionID {
            guard receipts.first?.id == id else { throw FitLockError.repeatUnavailable }
        }
        guard seconds.isFinite, seconds >= 60, seconds <= balance(at: now) + 0.001 else {
            throw FitLockError.insufficientCredit
        }
        var needed = seconds
        var allocations: [CreditAllocation] = []
        // Spend the earliest-expiring credits first. A reservation stays valid through the session.
        for index in lots.indices.sorted(by: { lots[$0].expiresAt < lots[$1].expiresAt }) {
            guard lots[index].earnedAt <= now, lots[index].expiresAt > now else { continue }
            let amount = min(needed, lots[index].remaining)
            guard amount > 0 else { continue }
            lots[index].spent += amount
            allocations.append(CreditAllocation(lotID: lots[index].id, seconds: amount))
            needed -= amount
            if needed <= 0.001 { break }
        }
        let created = UnlockSession(startedAt: now, endsAt: now.addingTimeInterval(seconds), allocations: allocations)
        session = created
        return created
    }

    @discardableResult
    mutating func finish(at now: Date, expectedSessionID: String? = nil) -> SessionReceipt? {
        guard let active = session else { return nil }
        guard expectedSessionID == nil || expectedSessionID == active.id else { return nil }
        let used = min(active.duration, max(0, now.timeIntervalSince(active.startedAt)))
        var toConsume = used
        var returned = 0.0
        for allocation in active.allocations {
            let consumed = min(toConsume, allocation.seconds)
            toConsume -= consumed
            let refund = allocation.seconds - consumed
            if let index = lots.firstIndex(where: { $0.id == allocation.lotID }) {
                lots[index].spent = max(0, lots[index].spent - refund)
                if lots[index].expiresAt > now {
                    returned += min(refund, lots[index].remaining)
                }
            }
        }
        let receipt = SessionReceipt(id: active.id, endedAt: min(now, active.endsAt), usedSeconds: used, returnedSeconds: returned)
        receipts.insert(receipt, at: 0)
        receipts = Array(receipts.prefix(20))
        session = nil
        return receipt
    }
}
