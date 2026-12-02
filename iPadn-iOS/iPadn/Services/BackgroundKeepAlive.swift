import AVFoundation
import Foundation
import UIKit

/// Keeps iPadn running in the background by playing silence mixed with other
/// audio: while the user pairs in Settings, and from a download to its
/// automatic installation. Runs only during those.
@MainActor
final class BackgroundKeepAlive {
    /// audiomxd holds background MediaPlayback assertions for ~5.0s after pause/stop
    /// via CMSMSleep_ExtendPlaybackProcessAssertion; ActivityKit permits background
    /// updates once that assertion invalidates (or within ActivityKit's ~30s launch grant).
    private static let mediaAssertionGraceSeconds: TimeInterval = 5.4
    private static let deliveryWindowSeconds: TimeInterval = 24.0

    private let name: String
    private var player: AVAudioPlayer?
    private var background = UIBackgroundTaskIdentifier.invalid
    private var releasedAt: Date?
    private var resumedInBackground = false
    private var activeSession = false
    private var safetyResumeTask: Task<Void, Never>?

    init(name: String) { self.name = name }

    func start() {
        safetyResumeTask?.cancel(); safetyResumeTask = nil
        releasedAt = nil
        resumedInBackground = false
        activeSession = true
        beginBackgroundTask()
        do {
            let session = AVAudioSession.sharedInstance()
            // Mixing leaves the user's music alone and adds no Now Playing entry.
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(data: Self.silence)
            player.numberOfLoops = -1
            player.volume = 0
            player.play()
            self.player = player
        } catch {
            InstallLog.shared.add("pairing keep-alive unavailable: \(error.localizedDescription)")
        }
    }

    /// Pauses silent audio during active device-connected -> PIN handoff while keeping
    /// a finite UIBackgroundTask alive, so Live Activity updates deliver immediately
    /// without blocking on audiomxd's 5s MediaPlayback cooldown at every step.
    func pauseForHandoff(resumeAfter seconds: TimeInterval = 22) {
        guard activeSession else { return }
        safetyResumeTask?.cancel()
        beginBackgroundTask()
        if let player, player.isPlaying {
            let session = AVAudioSession.sharedInstance()
            player.pause()
            try? session.setCategory(.ambient)
            try? session.setActive(false, options: [])
            if releasedAt == nil { releasedAt = Date() }
        }
        safetyResumeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            self.resumeIfPaused()
        }
    }

    func stop() {
        activeSession = false
        resumedInBackground = false
        safetyResumeTask?.cancel(); safetyResumeTask = nil
        let wasPlaying = player?.isPlaying == true
        player?.stop(); player = nil
        if wasPlaying {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.ambient)
            try? session.setActive(false, options: [.notifyOthersOnDeactivation])
            releasedAt = Date()
        }
        endBackgroundTask()
    }

    nonisolated static func mediaAssertionWaitSeconds(
        releasedAt: Date?,
        activityStartedAt: Date,
        allowLaunchGrantBypass: Bool,
        resumedInBackground: Bool,
        now: Date = Date()
    ) -> TimeInterval {
        guard let releasedAt else { return 0 }
        if allowLaunchGrantBypass, !resumedInBackground,
           now.timeIntervalSince(activityStartedAt) < deliveryWindowSeconds {
            return 0
        }
        return max(0, mediaAssertionGraceSeconds - now.timeIntervalSince(releasedAt))
    }

    func waitUntilActivityUpdatePermitted(
        activityStartedAt: Date,
        allowLaunchGrantBypass: Bool = false,
        shouldContinue: () -> Bool = { true }
    ) async {
        guard UIApplication.shared.applicationState != .active else { return }
        if player?.isPlaying == true {
            pauseForHandoff()
        }
        guard let releasedAt else { return }
        while shouldContinue() {
            let remaining = Self.mediaAssertionWaitSeconds(
                releasedAt: releasedAt,
                activityStartedAt: activityStartedAt,
                allowLaunchGrantBypass: allowLaunchGrantBypass,
                resumedInBackground: resumedInBackground
            )
            if remaining <= 0 { break }
            let slice = min(0.1, remaining)
            try? await Task.sleep(nanoseconds: UInt64((slice * 1_000_000_000).rounded(.up)))
        }
    }

    private func resumeIfPaused() {
        guard activeSession, let player, !player.isPlaying else { return }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, options: [.mixWithOthers])
            try session.setActive(true)
            player.play()
            releasedAt = nil
            if UIApplication.shared.applicationState != .active {
                resumedInBackground = true
            }
        } catch {
            InstallLog.shared.add("pairing keep-alive resume failed: \(error.localizedDescription)")
        }
        endBackgroundTask()
    }

    private func beginBackgroundTask() {
        endBackgroundTask()
        background = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated {
                self?.resumeIfPaused()
                self?.endBackgroundTask()
            }
        }
    }

    private func endBackgroundTask() {
        if background != .invalid { UIApplication.shared.endBackgroundTask(background); background = .invalid }
    }

    /// One second of 8 kHz, 16-bit mono silence as a WAV file.
    private static let silence: Data = {
        let rate: UInt32 = 8000, samples: UInt32 = 8000
        let bytes = samples * 2
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + bytes))
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(rate); append(rate * 2); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(bytes)
        data.append(Data(count: Int(bytes)))
        return data
    }()
}
