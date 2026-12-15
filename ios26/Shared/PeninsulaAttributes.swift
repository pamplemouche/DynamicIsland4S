import ActivityKit
import Foundation

/// Shared between the app and the widget extension: the Live Activity
/// payload for the peninsula (timer, music or charging state).
struct PeninsulaAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var subtitle: String
        var symbolName: String
        var batteryPercent: Int
        var endDate: Date?
    }

    var activityName: String
}
