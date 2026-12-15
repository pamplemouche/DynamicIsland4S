import AVFoundation
import Combine
import Foundation
import Intents
import Network
import UIKit

/// Ambient system state a jailed app may observe with public APIs:
/// output volume, screen brightness, network path and Focus status.
/// Significant changes are debounced and forwarded as peninsula events
/// through `onEvent`; the published properties always stay current.
///
/// Focus note: reading the Focus status needs user authorization
/// (and the NSFocusStatusUsageDescription Info.plist key). This class
/// never forces the prompt — it exposes the state and only asks when
/// `requestFocusAuthorization()` is called explicitly.
final class EnvironmentMonitor: ObservableObject {

    enum NetworkKind: Equatable {
        case wifi
        case cellular
        case wired
        case offline
        case unknown
    }

    enum FocusState: Equatable {
        case unknown          // not authorized, or status unavailable
        case focused
        case notFocused
    }

    @Published private(set) var volume: Float = AVAudioSession.sharedInstance().outputVolume
    @Published private(set) var brightness: CGFloat = UIScreen.main.brightness
    @Published private(set) var networkKind: NetworkKind = .unknown
    @Published private(set) var focusState: FocusState = .unknown
    @Published private(set) var focusAuthorization: INFocusStatusAuthorizationStatus =
        INFocusStatusCenter.default.authorizationStatus

    /// Called on the main queue for every significant, debounced change.
    var onEvent: ((PeninsulaEvent) -> Void)?

    private var volumeObservation: NSKeyValueObservation?
    private let pathMonitor = NWPathMonitor()
    private let pathQueue = DispatchQueue(label: "com.pamplemouche.dynamicpeninsula26.path")
    private var hasInitialPath = false

    private var volumeWork: DispatchWorkItem?
    private var brightnessWork: DispatchWorkItem?
    private var lastReportedVolume: Float = AVAudioSession.sharedInstance().outputVolume
    private var lastReportedBrightness: CGFloat = UIScreen.main.brightness

    init() {
        // Volume: KVO on the shared audio session. Note the session
        // category is left untouched here (PiPOverlay owns it).
        volumeObservation = AVAudioSession.sharedInstance()
            .observe(\.outputVolume, options: [.new]) { [weak self] session, _ in
                let value = session.outputVolume
                DispatchQueue.main.async { self?.volumeChanged(value) }
            }

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(brightnessChanged),
                           name: UIScreen.brightnessDidChangeNotification, object: nil)
        center.addObserver(self, selector: #selector(refreshFocus),
                           name: UIApplication.didBecomeActiveNotification, object: nil)

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let kind = Self.kind(for: path)
            DispatchQueue.main.async { self?.networkChanged(kind) }
        }
        pathMonitor.start(queue: pathQueue)

        refreshFocus()
    }

    deinit {
        volumeObservation?.invalidate()
        pathMonitor.cancel()
        volumeWork?.cancel()
        brightnessWork?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Volume / brightness (debounced, thresholded)

    private func volumeChanged(_ value: Float) {
        volume = value
        volumeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, abs(self.volume - self.lastReportedVolume) >= 0.02 else { return }
            self.lastReportedVolume = self.volume
            let percent = Int((self.volume * 100).rounded())
            let symbol = self.volume <= 0.01 ? "speaker.slash.fill"
                : (self.volume < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.2.fill")
            self.onEvent?(.custom(title: "Volume \(percent)%",
                                  subtitle: Self.bar(fraction: CGFloat(self.volume)),
                                  symbol: symbol))
        }
        volumeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    @objc private func brightnessChanged() {
        brightness = UIScreen.main.brightness
        brightnessWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, abs(self.brightness - self.lastReportedBrightness) >= 0.02 else { return }
            self.lastReportedBrightness = self.brightness
            let percent = Int((self.brightness * 100).rounded())
            self.onEvent?(.custom(title: "Luminosité \(percent)%",
                                  subtitle: Self.bar(fraction: self.brightness),
                                  symbol: self.brightness < 0.35 ? "sun.min.fill" : "sun.max.fill"))
        }
        brightnessWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    /// Ten-block level bar, readable at pill size.
    private static func bar(fraction: CGFloat) -> String {
        let filled = max(0, min(10, Int((fraction * 10).rounded())))
        return String(repeating: "▰", count: filled)
            + String(repeating: "▱", count: 10 - filled)
    }

    // MARK: - Network

    private static func kind(for path: NWPath) -> NetworkKind {
        guard path.status == .satisfied else { return .offline }
        if path.usesInterfaceType(.wifi) { return .wifi }
        if path.usesInterfaceType(.cellular) { return .cellular }
        if path.usesInterfaceType(.wiredEthernet) { return .wired }
        return .unknown
    }

    private func networkChanged(_ kind: NetworkKind) {
        let previous = networkKind
        networkKind = kind
        // The first callback is the initial state, not a change.
        guard hasInitialPath, kind != previous else {
            hasInitialPath = true
            return
        }
        switch kind {
        case .wifi:
            onEvent?(.custom(title: "Wi-Fi", subtitle: "Connecté", symbol: "wifi"))
        case .cellular:
            onEvent?(.custom(title: "Cellulaire", subtitle: "Connecté",
                             symbol: "antenna.radiowaves.left.and.right"))
        case .wired:
            onEvent?(.custom(title: "Ethernet", subtitle: "Connecté", symbol: "cable.connector"))
        case .offline:
            onEvent?(.custom(title: "Hors ligne", subtitle: "Aucune connexion",
                             symbol: "wifi.slash"))
        case .unknown:
            break
        }
    }

    // MARK: - Focus (authorization-gated, never forced)

    @objc func refreshFocus() {
        focusAuthorization = INFocusStatusCenter.default.authorizationStatus
        guard focusAuthorization == .authorized,
              let isFocused = INFocusStatusCenter.default.focusStatus.isFocused else {
            focusState = .unknown
            return
        }
        let newState: FocusState = isFocused ? .focused : .notFocused
        let changed = newState != focusState && focusState != .unknown
        focusState = newState
        if changed {
            onEvent?(.custom(title: isFocused ? "Concentration" : "Concentration désactivée",
                             subtitle: isFocused ? "Notifications silencieuses" : "",
                             symbol: "moon.fill"))
        }
    }

    /// Explicit, user-initiated authorization request. Requires the
    /// NSFocusStatusUsageDescription key in Info.plist.
    func requestFocusAuthorization() {
        INFocusStatusCenter.default.requestAuthorization { [weak self] _ in
            DispatchQueue.main.async { self?.refreshFocus() }
        }
    }
}
