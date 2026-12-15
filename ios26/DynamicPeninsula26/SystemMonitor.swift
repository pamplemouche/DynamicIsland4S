import CallKit
import Combine
import Foundation
import MediaPlayer
import UIKit

/// Everything a jailed app is allowed to observe, gathered in one place:
/// battery, now-playing music, calls and screen recording. Silent switch,
/// Do Not Disturb and Face ID have no public API and are intentionally
/// absent rather than faked.
@MainActor
final class SystemMonitor: NSObject, ObservableObject, CXCallObserverDelegate {
    @Published var batteryPercent: Int = -1
    @Published var isCharging = false
    @Published var musicTitle: String?
    @Published var musicArtist: String?
    @Published var isMusicPlaying = false
    @Published var isInCall = false
    @Published var isScreenRecording = false

    private let musicPlayer = MPMusicPlayerController.systemMusicPlayer
    private let callObserver = CXCallObserver()
    private var timer: Timer?

    override init() {
        super.init()
        UIDevice.current.isBatteryMonitoringEnabled = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(refresh),
                           name: UIDevice.batteryLevelDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(refresh),
                           name: UIDevice.batteryStateDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(refresh),
                           name: .MPMusicPlayerControllerNowPlayingItemDidChange,
                           object: musicPlayer)
        center.addObserver(self, selector: #selector(refresh),
                           name: .MPMusicPlayerControllerPlaybackStateDidChange,
                           object: musicPlayer)
        center.addObserver(self, selector: #selector(refresh),
                           name: UIScreen.capturedDidChangeNotification, object: nil)
        musicPlayer.beginGeneratingPlaybackNotifications()
        callObserver.setDelegate(self, queue: .main)
        // Cheap safety net for values that change without a notification.
        timer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refresh() }
        }
        Task { @MainActor [weak self] in self?.refresh() }
    }

    deinit {
        timer?.invalidate()
        musicPlayer.endGeneratingPlaybackNotifications()
        NotificationCenter.default.removeObserver(self)
    }

    @MainActor @objc func refresh() {
            let level = UIDevice.current.batteryLevel
            self.batteryPercent = level < 0 ? -1 : Int((level * 100).rounded())
            let state = UIDevice.current.batteryState
            self.isCharging = state == .charging || state == .full

            let item = self.musicPlayer.nowPlayingItem
            self.musicTitle = item?.title
            self.musicArtist = item?.artist
            self.isMusicPlaying = self.musicPlayer.playbackState == .playing

            self.isScreenRecording = UIScreen.main.isCaptured
    }

    nonisolated func callObserver(_ callObserver: CXCallObserver, callChanged call: CXCall) {
        let ended = call.hasEnded
        Task { @MainActor [weak self] in
            self?.isInCall = !ended
        }
    }

    func toggleMusic() {
        if musicPlayer.playbackState == .playing {
            musicPlayer.pause()
        } else {
            musicPlayer.play()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            Task { @MainActor [weak self] in self?.refresh() }
        }
    }
}
