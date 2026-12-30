import Foundation
import FamilyControls
import ManagedSettings
import Darwin

struct AppReturnMapping: Codable {
    var token: ApplicationToken
    var destination: ReturnDestination
}

struct FitLockState: Codable {
    var ledger = CreditLedger()
    var selection = FamilyActivitySelection()
    var healthRequested = false
    var lastHealthSync: Date?
    var lastMessage: String?
    var lastCustomMinutes: Int?
    var lastMonitorCallback: Date?
    var pendingShieldUnlockAt: Date?
    var pendingShieldApplicationToken: ApplicationToken?
    var appReturnMappings: [AppReturnMapping]?
    var personalReturnAssociationsVersion: Int?
    var hasSelection: Bool {
        !selection.applicationTokens.isEmpty || !selection.categoryTokens.isEmpty || !selection.webDomainTokens.isEmpty
    }
}

enum SharedStore {
    private static var directory: URL? {
        guard let groupID = Bundle.main.object(forInfoDictionaryKey: "FitLockAppGroup") as? String,
              !groupID.isEmpty else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: groupID)
    }

    /// Separate lock file survives atomic replacement of the JSON file. Writers share this lock.
    static func transaction<T>(_ body: (inout FitLockState) throws -> T) throws -> T {
        guard let directory else {
            throw FitLockError.storageUnavailable
        }
        let lockURL = directory.appendingPathComponent("wallet.lock")
        let fd = open(lockURL.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else { throw FitLockError.storageUnavailable }
        defer { close(fd) }
        // A wedged extension must not leave another process waiting indefinitely.
        let deadline = ProcessInfo.processInfo.systemUptime + 0.25
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EAGAIN,
                  ProcessInfo.processInfo.systemUptime < deadline else { throw FitLockError.storageBusy }
            usleep(5_000)
        }
        defer { flock(fd, LOCK_UN) }
        let url = directory.appendingPathComponent("wallet.json")
        var state: FitLockState
        if FileManager.default.fileExists(atPath: url.path) {
            state = try JSONDecoder().decode(FitLockState.self, from: Data(contentsOf: url))
        } else {
            state = FitLockState()
        }
        try PersonalReturnAssociations.seed(&state)
        let result = try body(&state)
        try JSONEncoder().encode(state).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        return result
    }

    static func snapshot() throws -> FitLockState {
        guard let directory else {
            throw FitLockError.storageUnavailable
        }
        // Writers atomically replace this file. Readers see either complete version and
        // need neither write permission nor the writer lock (especially in shield UI).
        let url = directory.appendingPathComponent("wallet.json")
        var state: FitLockState
        do { state = try JSONDecoder().decode(FitLockState.self, from: Data(contentsOf: url)) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { state = FitLockState() }
        try PersonalReturnAssociations.seed(&state)
        state.ledger.refresh(at: Date())
        return state
    }
}
