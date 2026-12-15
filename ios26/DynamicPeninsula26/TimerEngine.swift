import Combine
import Foundation
import UIKit
import UserNotifications

/// Complete countdown timer for the peninsula: start / pause / resume /
/// cancel, presets, a local notification at the end (so it rings even
/// if the app is backgrounded or killed), haptics, Live Activity sync
/// through the existing `endDate`, and an `onEvent` callback so the
/// model can pop the pill out of the notch and retract it.
///
/// Time is always derived from an absolute `endDate`, never from
/// counting ticks, so backgrounding the app cannot drift the timer.
@MainActor
final class TimerEngine: ObservableObject {

    enum State: Equatable {
        case idle
        case running
        case paused
        case finished
    }

    struct Preset: Identifiable, Equatable {
        var minutes: Int
        var id: Int { minutes }
        var label: String {
            minutes >= 60 ? "\(minutes / 60) h" : "\(minutes) min"
        }
        var duration: TimeInterval { TimeInterval(minutes * 60) }
    }

    static let presets: [Preset] = [1, 5, 10, 15, 30, 60].map { Preset(minutes: $0) }

    @Published private(set) var state: State = .idle
    @Published private(set) var remaining: TimeInterval = 0
    @Published private(set) var totalDuration: TimeInterval = 0
    @Published private(set) var endDate: Date?

    /// Called when the pill should react: `.timer(endDate:)` on
    /// start/resume, `.custom(...)` on pause/finish, `.idle` on cancel
    /// (the model should retract on `.idle`).
    var onEvent: ((PeninsulaEvent) -> Void)?

    /// Battery percent fed to the Live Activity; the model can wire
    /// this to its SystemMonitor. Defaults to reading UIDevice.
    var batteryPercentProvider: () -> Int = {
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        return level < 0 ? -1 : Int((level * 100).rounded())
    }

    private var ticker: Timer?
    private var pausedRemaining: TimeInterval = 0
    private let notificationID = "dynamicpeninsula26.timer.finished"
    private let defaultsKey = "dynamicpeninsula26.timer.endDate"
    private let defaultsDurationKey = "dynamicpeninsula26.timer.duration"

    var isActive: Bool { state == .running || state == .paused }

    /// 0...1, for a progress ring.
    var progress: Double {
        guard totalDuration > 0 else { return 0 }
        return min(1, max(0, 1 - remaining / totalDuration))
    }

    var remainingText: String {
        let total = max(0, Int(remaining.rounded(.up)))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600,
                          (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    init() {
        // Restore a timer that was running when the app was killed.
        // The local notification still fires on its own; this only
        // restores the in-app / Live Activity display.
        let defaults = UserDefaults.standard
        if let saved = defaults.object(forKey: defaultsKey) as? Date,
           saved.timeIntervalSinceNow > 0 {
            totalDuration = defaults.double(forKey: defaultsDurationKey)
            endDate = saved
            state = .running
            remaining = saved.timeIntervalSinceNow
            startTicker()
        }
    }

    // MARK: - Controls

    func start(preset: Preset) {
        start(duration: preset.duration)
    }

    func start(duration: TimeInterval) {
        guard duration > 0 else { return }
        totalDuration = duration
        pausedRemaining = 0
        beginCountdown(remaining: duration)
        requestNotificationAuthorization()
    }

    func pause() {
        guard state == .running, let endDate else { return }
        pausedRemaining = max(0, endDate.timeIntervalSinceNow)
        remaining = pausedRemaining
        self.endDate = nil
        state = .paused
        stopTicker()
        cancelNotification()
        clearPersisted()
        let event = PeninsulaEvent.custom(title: "Minuteur en pause",
                                          subtitle: remainingText,
                                          symbol: "pause.circle.fill")
        onEvent?(event)
        LiveActivityManager.shared.update(event: event,
                                          batteryPercent: batteryPercentProvider())
    }

    func resume() {
        guard state == .paused, pausedRemaining > 0 else { return }
        beginCountdown(remaining: pausedRemaining)
        pausedRemaining = 0
    }

    func cancel() {
        guard isActive || state == .finished else { return }
        state = .idle
        remaining = 0
        totalDuration = 0
        endDate = nil
        pausedRemaining = 0
        stopTicker()
        cancelNotification()
        clearPersisted()
        onEvent?(.idle)
        LiveActivityManager.shared.update(
            event: .custom(title: "Peninsula", subtitle: "", symbol: "timer"),
            batteryPercent: batteryPercentProvider())
    }

    /// Add a minute to a running or paused timer (classic +1:00).
    func addMinute() {
        switch state {
        case .running:
            guard let endDate else { return }
            totalDuration += 60
            beginCountdown(remaining: endDate.timeIntervalSinceNow + 60)
        case .paused:
            pausedRemaining += 60
            totalDuration += 60
            remaining = pausedRemaining
        case .idle, .finished:
            break
        }
    }

    // MARK: - Countdown core

    private func beginCountdown(remaining seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        endDate = end
        remaining = seconds
        state = .running
        persist(endDate: end)
        scheduleNotification(in: seconds)
        startTicker()

        let event = PeninsulaEvent.timer(endDate: end)
        onEvent?(event)
        // LiveActivityManager.start drops endDate, so start first if
        // needed, then update with the timer event to set it.
        if !LiveActivityManager.shared.isRunning {
            LiveActivityManager.shared.start(event: event,
                                             batteryPercent: batteryPercentProvider())
        }
        LiveActivityManager.shared.update(event: event,
                                          batteryPercent: batteryPercentProvider())
    }

    private func startTicker() {
        stopTicker()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        ticker = timer
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func tick() {
        guard state == .running, let endDate else { return }
        remaining = endDate.timeIntervalSinceNow
        if remaining <= 0 {
            finish()
        }
    }

    private func finish() {
        remaining = 0
        endDate = nil
        state = .finished
        stopTicker()
        clearPersisted()
        // The scheduled notification fires by itself if the app is in
        // the background; in the foreground iOS suppresses the banner
        // by default, so the haptic + pill are the signal here.
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.success)

        let event = PeninsulaEvent.custom(title: "Minuteur terminé",
                                          subtitle: "Temps écoulé",
                                          symbol: "timer")
        onEvent?(event)
        LiveActivityManager.shared.update(event: event,
                                          batteryPercent: batteryPercentProvider())
    }

    // MARK: - Local notification

    private func requestNotificationAuthorization() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func scheduleNotification(in seconds: TimeInterval) {
        let content = UNMutableNotificationContent()
        content.title = "Minuteur terminé"
        content.body = "Le temps est écoulé."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: max(1, seconds), repeats: false)
        let request = UNNotificationRequest(identifier: notificationID,
                                            content: content,
                                            trigger: trigger)
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [notificationID])
        center.add(request) { _ in }
    }

    private func cancelNotification() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [notificationID])
    }

    // MARK: - Persistence

    private func persist(endDate: Date) {
        let defaults = UserDefaults.standard
        defaults.set(endDate, forKey: defaultsKey)
        defaults.set(totalDuration, forKey: defaultsDurationKey)
    }

    private func clearPersisted() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: defaultsKey)
        defaults.removeObject(forKey: defaultsDurationKey)
    }
}
