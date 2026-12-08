import ActivityKit
import SwiftUI
import WidgetKit

/// The widget extension: shows the trip countdown on the Lock Screen and in the Dynamic Island.
@main
struct TrainAlarmWidgetBundle: WidgetBundle {
    var body: some Widget {
        TrainTripLiveActivity()
    }
}

private let thsrOrange = Color(red: 0.93, green: 0.40, blue: 0.05)

/// A valid countdown range even if the arrival time has already passed.
private func countdownRange(to end: Date) -> ClosedRange<Date> {
    let now = Date()
    return now...max(now, end)
}

struct TrainTripLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TrainTripAttributes.self) { context in
            LockScreenTripView(attributes: context.attributes, state: context.state)
                .activityBackgroundTint(thsrOrange)
                .activitySystemActionForegroundColor(Color.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.destinationName, systemImage: "train.side.front.car")
                        .font(.headline)
                        .foregroundStyle(thsrOrange)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    if context.state.isRinging {
                        Text(tr("Wake up!", "起床！"))
                            .font(.headline)
                            .foregroundStyle(thsrOrange)
                    } else {
                        Text(timerInterval: countdownRange(to: context.state.arrival), countsDown: true)
                            .font(.headline)
                            .monospacedDigit()
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 80)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ProgressView(value: min(max(context.state.progress, 0), 1))
                            .tint(thsrOrange)
                        HStack {
                            Text(context.attributes.originName)
                            Spacer()
                            Text(tr("Alarm by", "最晚響鈴"))
                            Text(context.state.alarmBy, style: .time)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                Image(systemName: context.state.isRinging ? "alarm.fill" : "train.side.front.car")
                    .foregroundStyle(thsrOrange)
            } compactTrailing: {
                if context.state.isRinging {
                    Image(systemName: "bell.and.waves.left.and.right.fill")
                        .foregroundStyle(thsrOrange)
                } else {
                    Text(timerInterval: countdownRange(to: context.state.arrival), countsDown: true)
                        .monospacedDigit()
                        .frame(maxWidth: 48)
                }
            } minimal: {
                Image(systemName: "alarm.fill")
                    .foregroundStyle(thsrOrange)
            }
            .keylineTint(thsrOrange)
        }
    }
}

/// The Lock Screen banner.
struct LockScreenTripView: View {
    let attributes: TrainTripAttributes
    let state: TrainTripAttributes.ContentState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "train.side.front.car")
                Text(tr("Next stop", "下車站"))
                    .font(.caption.weight(.bold))
                    .opacity(0.85)
                Spacer()
                Text("THSR \(attributes.trainNo)")
                    .font(.caption.weight(.semibold))
                    .opacity(0.85)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(attributes.destinationName)
                    .font(.title.weight(.bold))
                Spacer()
                if state.isRinging {
                    Text(tr("Wake up!", "起床！"))
                        .font(.title2.weight(.heavy))
                } else {
                    Text(timerInterval: countdownRange(to: state.arrival), countsDown: true)
                        .font(.title.weight(.bold))
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 140, alignment: .trailing)
                }
            }
            ProgressView(value: min(max(state.progress, 0), 1))
                .tint(Color.white)
            HStack {
                Text(attributes.originName)
                if let km = state.distanceKm {
                    Text("· \(String(format: "%.1f", km)) km")
                }
                Spacer()
                Text(tr("Alarm by", "最晚響鈴"))
                Text(state.alarmBy, style: .time)
            }
            .font(.caption)
            .opacity(0.9)
        }
        .padding()
        .foregroundStyle(Color.white)
    }
}
