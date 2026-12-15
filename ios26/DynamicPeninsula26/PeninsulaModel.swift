import Combine
import Foundation
import SwiftUI

enum PeninsulaEvent: Equatable {
    case idle
    case charging(percent: Int)
    case music(title: String, artist: String?, playing: Bool)
    case timer(endDate: Date)
    case call
    case screenRecording
    case custom(title: String, subtitle: String, symbol: String)

    var symbolName: String {
        switch self {
        case .idle: return "circle.fill"
        case .charging: return "bolt.fill"
        case .music(_, _, let playing): return playing ? "pause.fill" : "play.fill"
        case .timer: return "timer"
        case .call: return "phone.fill"
        case .screenRecording: return "record.circle"
        case .custom(_, _, let symbol): return symbol
        }
    }

    var title: String {
        switch self {
        case .idle: return ""
        case .charging(let percent): return percent >= 0 ? "\(percent)%" : "--%"
        case .music(let title, _, _): return title
        case .timer: return "Minuteur"
        case .call: return "Appel en cours"
        case .screenRecording: return "Enregistrement"
        case .custom(let title, _, _): return title
        }
    }

    var subtitle: String {
        switch self {
        case .charging: return "En charge"
        case .music(_, let artist, _): return artist ?? ""
        case .timer(let endDate):
            let remaining = max(0, Int(endDate.timeIntervalSinceNow))
            return String(format: "%d:%02d", remaining / 60, remaining % 60)
        case .call: return "Touchez pour revenir"
        case .screenRecording: return "Écran capturé"
        case .custom(_, let subtitle, _): return subtitle
        case .idle: return ""
        }
    }

    var accent: Color {
        switch self {
        case .charging: return .green
        case .music: return .pink
        case .timer: return .orange
        case .call: return .green
        case .screenRecording: return .red
        default: return .white
        }
    }
}

/// Central state: what the peninsula shows, and for how long. Events
/// pop the pill out of the notch, then it retracts behind the hardware.
final class PeninsulaModel: ObservableObject {
    @Published var event: PeninsulaEvent = .idle
    @Published var isExpanded = false

    let monitor = SystemMonitor()
    private var retractWork: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()
    private var lastCharging = false
    private var lastMusicTitle: String?
    private var lastRecording = false
    private var lastInCall = false

    @AppStorage("showCharging") var showCharging = true
    @AppStorage("showMusic") var showMusic = true
    @AppStorage("showCalls") var showCalls = true
    @AppStorage("showRecording") var showRecording = true
    @AppStorage("autoRetractSeconds") var autoRetractSeconds = 4.0

    init() {
        monitor.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                DispatchQueue.main.async { self?.reactToMonitor() }
            }
            .store(in: &cancellables)
        lastCharging = monitor.isCharging
        lastMusicTitle = monitor.musicTitle
        lastRecording = monitor.isScreenRecording
        lastInCall = monitor.isInCall
    }

    private func reactToMonitor() {
        if showCharging, monitor.isCharging, !lastCharging {
            present(.charging(percent: monitor.batteryPercent), duration: 3)
        }
        if showMusic, let title = monitor.musicTitle,
           title != lastMusicTitle, monitor.isMusicPlaying {
            present(.music(title: title, artist: monitor.musicArtist, playing: true),
                    duration: autoRetractSeconds)
        }
        if showCalls, monitor.isInCall, !lastInCall {
            present(.call, duration: autoRetractSeconds)
        }
        if showRecording, monitor.isScreenRecording, !lastRecording {
            present(.screenRecording, duration: 3)
        }
        lastCharging = monitor.isCharging
        lastMusicTitle = monitor.musicTitle
        lastRecording = monitor.isScreenRecording
        lastInCall = monitor.isInCall
    }

    func present(_ newEvent: PeninsulaEvent, duration: TimeInterval) {
        event = newEvent
        withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) {
            isExpanded = true
        }
        retractWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.retract()
        }
        retractWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
        PiPOverlay.shared.update(event: newEvent, expanded: true)
        LiveActivityManager.shared.update(event: newEvent,
                                          batteryPercent: monitor.batteryPercent)
    }

    func retract() {
        retractWork?.cancel()
        withAnimation(.spring(response: 0.5, dampingFraction: 0.85)) {
            isExpanded = false
        }
        PiPOverlay.shared.update(event: event, expanded: false)
    }

    func toggleManual() {
        if isExpanded {
            retract()
        } else {
            let manual: PeninsulaEvent
            if let title = monitor.musicTitle {
                manual = .music(title: title, artist: monitor.musicArtist,
                                playing: monitor.isMusicPlaying)
            } else {
                manual = .charging(percent: monitor.batteryPercent)
            }
            present(manual, duration: 6)
        }
    }

    func startTimer(minutes: Int) {
        present(.timer(endDate: Date().addingTimeInterval(TimeInterval(minutes * 60))),
                duration: 5)
    }
}
