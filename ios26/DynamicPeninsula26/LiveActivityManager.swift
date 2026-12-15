import ActivityKit
import Foundation

/// The official route: on Dynamic Island hardware the peninsula also
/// lives in the real island and on the Lock Screen, via Live Activity.
final class LiveActivityManager {
    static let shared = LiveActivityManager()
    private var activity: Activity<PeninsulaAttributes>?

    var isRunning: Bool { activity != nil }

    func start(event: PeninsulaEvent, batteryPercent: Int) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attributes = PeninsulaAttributes(activityName: "DynamicPeninsula26")
        let state = PeninsulaAttributes.ContentState(
            title: event.title.isEmpty ? "Peninsula" : event.title,
            subtitle: event.subtitle,
            symbolName: event.symbolName,
            batteryPercent: batteryPercent,
            endDate: nil)
        activity = try? Activity.request(
            attributes: attributes,
            content: ActivityContent(state: state, staleDate: nil),
            pushType: nil)
    }

    func update(event: PeninsulaEvent, batteryPercent: Int) {
        guard let activity else { return }
        let endDate: Date?
        if case .timer(let date) = event { endDate = date } else { endDate = nil }
        let state = PeninsulaAttributes.ContentState(
            title: event.title.isEmpty ? "Peninsula" : event.title,
            subtitle: event.subtitle,
            symbolName: event.symbolName,
            batteryPercent: batteryPercent,
            endDate: endDate)
        Task {
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
    }

    func stop() {
        guard let activity else { return }
        self.activity = nil
        Task {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }
}
