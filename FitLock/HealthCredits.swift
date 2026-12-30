import Foundation
import HealthKit

final class HealthCredits {
    static let shared = HealthCredits()
    private let store = HKHealthStore()
    private let energy = HKQuantityType(.activeEnergyBurned)
    private let standing = HKCategoryType(.appleStandHour)
    private var observers: [HKObserverQuery] = []

    static func isProtectedDataError(_ error: Error) -> Bool {
        let error = error as NSError
        return error.domain == HKErrorDomain && error.code == HKError.Code.errorDatabaseInaccessible.rawValue
    }

    func authorize() async throws {
        try await store.requestAuthorization(toShare: [], read: [energy, standing])
        try SharedStore.transaction { $0.healthRequested = true }
    }

    func observe() {
        guard observers.isEmpty else { return }
        for type: HKSampleType in [energy, standing] {
            let query = HKObserverQuery(sampleType: type, predicate: nil) { [weak self] _, completion, error in
                guard error == nil, let self else { completion(); return }
                Task {
                    do { try await self.sync() }
                    catch { NSLog("FitLock Health sync: %@", error.localizedDescription) }
                    completion()
                }
            }
            observers.append(query)
            store.execute(query)
            store.enableBackgroundDelivery(for: type, frequency: .hourly) { _, error in
                if let error { NSLog("FitLock Health background delivery: %@", error.localizedDescription) }
            }
        }
    }

    func sync() async throws {
        let now = Date()
        // Stable buckets use HealthKit source merging instead of summing overlapping device samples.
        let since = Date(timeIntervalSince1970: floor(now.addingTimeInterval(-CreditLedger.creditLifetime - 3600).timeIntervalSince1970 / 300) * 300)
        async let energyLots = loadEnergy(since: since, until: now)
        async let standingLots = loadStanding(since: since, until: now)
        let lots = try await energyLots + standingLots
        let needsRelock = try SharedStore.transaction { state in
            guard state.lastHealthSync.map({ $0 <= now }) ?? true else { return false }
            let hadSession = state.ledger.session != nil
            state.ledger.mergeHealth(lots, since: since, at: Date())
            state.lastHealthSync = now
            return hadSession && state.ledger.session == nil
        }
        if needsRelock {
            ScreenTimeController.apply(try SharedStore.snapshot())
            await SessionActivityCleanup.endFinishedActivities()
        }
    }

    private func loadEnergy(since: Date, until now: Date) async throws -> [CreditLot] {
        try await withCheckedThrowingContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: since, end: now)
            let query = HKStatisticsCollectionQuery(quantityType: energy, quantitySamplePredicate: predicate,
                options: .cumulativeSum, anchorDate: Date(timeIntervalSince1970: 0), intervalComponents: DateComponents(minute: 5))
            query.initialResultsHandler = { _, collection, error in
                if let error { continuation.resume(throwing: error); return }
                var lots: [CreditLot] = []
                collection?.enumerateStatistics(from: since, to: now) { statistic, _ in
                    let calories = statistic.sumQuantity()?.doubleValue(for: .kilocalorie()) ?? 0
                    guard calories > 0, statistic.startDate <= now else { return }
                    lots.append(CreditLot(id: "energy-\(Int(statistic.startDate.timeIntervalSince1970))", kind: .energy,
                        earnedAt: statistic.startDate, expiresAt: statistic.endDate.addingTimeInterval(CreditLedger.creditLifetime), seconds: calories * 6,
                        activeCalories: calories))
                }
                continuation.resume(returning: lots)
            }
            store.execute(query)
        }
    }

    private func loadStanding(since: Date, until now: Date) async throws -> [CreditLot] {
        try await withCheckedThrowingContinuation { continuation in
            let predicate = HKQuery.predicateForSamples(withStart: since, end: now, options: .strictStartDate)
            let query = HKSampleQuery(sampleType: standing, predicate: predicate, limit: HKObjectQueryNoLimit, sortDescriptors: nil) { _, samples, error in
                if let error { continuation.resume(throwing: error); return }
                var hours: [Int: CreditLot] = [:]
                for sample in (samples as? [HKCategorySample] ?? []) where sample.value == HKCategoryValueAppleStandHour.stood.rawValue {
                    let hour = Int(floor(sample.startDate.timeIntervalSince1970 / 3600))
                    let start = Date(timeIntervalSince1970: Double(hour) * 3600)
                    hours[hour] = CreditLot(id: "stand-\(hour)", kind: .standing, earnedAt: start,
                        expiresAt: start.addingTimeInterval(CreditLedger.creditLifetime), seconds: 180)
                }
                continuation.resume(returning: Array(hours.values))
            }
            store.execute(query)
        }
    }
}
