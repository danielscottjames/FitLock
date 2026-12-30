import AVFoundation
import Foundation
import UIKit

/// Deliberately non-App-Store experiment. Silence provides background audio
/// runtime; the main app (which owns the Activity) then handles its deadline.
@MainActor
final class SessionBackgroundKeeper {
    static let shared = SessionBackgroundKeeper()
    static let preferenceKey = "FitLock.experimentalBackgroundAudio"
    static let enabledByDefault = true
    private var player: AVAudioPlayer?
    private var deadlineTask: Task<Void, Never>?
    private var sessionID: String?
    private var interruptionObserver: NSObjectProtocol?
    private var ownsAudioSession = false

    private init() {
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let began = (notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            if began, let keeper = self { Task { @MainActor in keeper.stop() } }
        }
    }

    func synchronize(session: UnlockSession?) -> String? {
        guard UserDefaults.standard.bool(forKey: Self.preferenceKey),
              let session, session.monitoringReady != false, session.endsAt > Date() else {
            stop(); return nil
        }
        if sessionID == session.id, player?.isPlaying == true { return nil }
        stop()
        guard UIApplication.shared.applicationState == .active else { return nil }
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try audio.setActive(true)
            ownsAudioSession = true
            let newPlayer = try AVAudioPlayer(data: Self.silentWAV())
            newPlayer.numberOfLoops = -1
            newPlayer.prepareToPlay()
            // Samples themselves are zero. Keep player volume normal so we don't
            // rely on any special behavior of a muted AVAudioPlayer.
            guard newPlayer.play() else { throw KeeperError.couldNotPlay }
            player = newPlayer
            sessionID = session.id
            NSLog("FitLock background keeper started for session %@", session.id)
            deadlineTask = Task { [weak self] in
                // Also notice an early relock from a Live Activity or extension.
                while !Task.isCancelled {
                    let remaining = session.endsAt.timeIntervalSinceNow
                    if remaining <= 0 { break }
                    do { try await Task.sleep(for: .seconds(min(5, remaining))) }
                    catch { return }
                    if let wallet = try? SharedStore.snapshot(), wallet.ledger.session?.id != session.id { break }
                }
                guard !Task.isCancelled, let self, self.sessionID == session.id else { return }
                NSLog("FitLock background keeper cleaning up session %@", session.id)
                // Never hold the wallet lock across Screen Time or ActivityKit IPC.
                _ = try? await Task.detached { try ScreenTimeController.reconcile() }.value
                await SessionActivityCleanup.endFinishedActivities()
                if self.sessionID == session.id { self.stop() }
            }
            return nil
        } catch {
            stop()
            return "Experimental dismissal couldn't start: \(error.localizedDescription). The expired countdown still offers Repeat."
        }
    }

    func stop() {
        deadlineTask?.cancel(); deadlineTask = nil
        sessionID = nil
        player?.stop(); player = nil
        if ownsAudioSession {
            ownsAudioSession = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private enum KeeperError: LocalizedError {
        case couldNotPlay
        var errorDescription: String? { "iOS did not start background audio." }
    }

    private static func silentWAV() -> Data {
        // One second of 8 kHz mono, 16-bit PCM. Generated in memory; no recording.
        var data = Data()
        func ascii(_ value: String) { data.append(contentsOf: value.utf8) }
        func u16(_ value: UInt16) { var le = value.littleEndian; withUnsafeBytes(of: &le) { data.append(contentsOf: $0) } }
        func u32(_ value: UInt32) { var le = value.littleEndian; withUnsafeBytes(of: &le) { data.append(contentsOf: $0) } }
        ascii("RIFF"); u32(36 + 16_000); ascii("WAVEfmt "); u32(16)
        u16(1); u16(1); u32(8_000); u32(16_000); u16(2); u16(16)
        ascii("data"); u32(16_000); data.append(Data(count: 16_000))
        return data
    }
}
