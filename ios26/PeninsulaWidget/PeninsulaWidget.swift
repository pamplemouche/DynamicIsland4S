import ActivityKit
import SwiftUI
import WidgetKit

@main
struct PeninsulaWidgetBundle: WidgetBundle {
    var body: some Widget {
        PeninsulaLiveActivity()
    }
}

struct PeninsulaLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PeninsulaAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: context.state.symbolName)
                    .font(.title3)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.state.title)
                        .font(.headline)
                        .lineLimit(1)
                    if let endDate = context.state.endDate {
                        Text(timerInterval: Date()...endDate, countsDown: true)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if !context.state.subtitle.isEmpty {
                        Text(context.state.subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer()
                if context.state.batteryPercent >= 0 {
                    Text("\(context.state.batteryPercent)%")
                        .font(.headline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding()
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: context.state.symbolName)
                        .foregroundStyle(.green)
                        .padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 1) {
                        Text(context.state.title)
                            .font(.headline)
                            .lineLimit(1)
                        if let endDate = context.state.endDate {
                            Text(timerInterval: Date()...endDate, countsDown: true)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        } else if !context.state.subtitle.isEmpty {
                            Text(context.state.subtitle)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.batteryPercent >= 0 {
                        Text("\(context.state.batteryPercent)%")
                            .foregroundStyle(.secondary)
                            .padding(.trailing, 6)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.symbolName)
                    .foregroundStyle(.green)
            } compactTrailing: {
                if context.state.batteryPercent >= 0 {
                    Text("\(context.state.batteryPercent)%")
                        .foregroundStyle(.secondary)
                }
            } minimal: {
                Image(systemName: context.state.symbolName)
                    .foregroundStyle(.green)
            }
        }
    }
}
