import ActivityKit
import SwiftUI
import WidgetKit

/// Live Activity for the next timed item during a trip: Lock Screen banner and Dynamic Island.
struct NextStepLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NextStepAttributes.self) { context in
            NextStepLockScreenView(tripTitle: context.attributes.tripTitle, state: context.state)
                .activityBackgroundTint(WidgetPalette.night.opacity(0.88))
                .activitySystemActionForegroundColor(.white)
                .widgetURL(WidgetLinks.today)
        } dynamicIsland: { context in
            let state = context.state
            let tint = WidgetPalette.color(hex: state.colorHex)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    NextStepIcon(symbol: state.symbol, tint: tint, size: 44)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing, spacing: 0) {
                        NextStepTimer(target: state.start)
                            .font(.system(.title3, design: .rounded).weight(.bold))
                            .foregroundStyle(tint)
                        Text(state.start, style: .time).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(state.title).font(.system(.headline, design: .rounded)).lineLimit(1)
                        if let place = state.place {
                            Label(place, systemImage: "mappin.and.ellipse").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    if let leaveBy = state.leaveBy {
                        NextStepLeaveBy(leaveBy: leaveBy, tint: tint)
                            .padding(.top, 4)
                    } else {
                        Text(context.attributes.tripTitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            } compactLeading: {
                Image(systemName: state.symbol).foregroundStyle(tint).accessibilityLabel(Text(state.title))
            } compactTrailing: {
                NextStepTimer(target: state.leaveBy ?? state.start)
                    .font(.system(.caption, design: .rounded).weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(maxWidth: 56)
            } minimal: {
                Image(systemName: state.symbol).foregroundStyle(tint).accessibilityLabel(Text(state.title))
            }
            .widgetURL(WidgetLinks.today)
            .keylineTint(tint)
        }
    }
}

struct NextStepIcon: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 40
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(tint.gradient, in: .rect(cornerRadius: size * 0.3, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Counts down to `target`; shows "Now" once it has passed (a timer range can't go backwards).
struct NextStepTimer: View {
    let target: Date
    var body: some View {
        if target > .now {
            Text(timerInterval: Date.now...target, countsDown: true)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        } else {
            Text("Now")
        }
    }
}

struct NextStepLeaveBy: View {
    let leaveBy: Date
    let tint: Color
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "figure.walk.departure")
            if leaveBy > .now {
                Text("Leave by \(leaveBy.formatted(date: .omitted, time: .shortened))")
                Spacer(minLength: 4)
                Text(timerInterval: Date.now...leaveBy, countsDown: true).monospacedDigit().fontWeight(.bold)
                    .multilineTextAlignment(.trailing).frame(maxWidth: 70, alignment: .trailing)
            } else {
                Text("Time to leave").fontWeight(.bold)
                Spacer(minLength: 0)
            }
        }
        .font(.system(.subheadline, design: .rounded))
        .foregroundStyle(tint)
        .accessibilityElement(children: .combine)
    }
}

struct NextStepLockScreenView: View {
    let tripTitle: String
    let state: NextStepAttributes.ContentState

    var body: some View {
        let tint = WidgetPalette.color(hex: state.colorHex)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                NextStepIcon(symbol: state.symbol, tint: tint, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title).font(.system(.headline, design: .rounded)).foregroundStyle(.white).lineLimit(1)
                    HStack(spacing: 4) {
                        Text(state.start, style: .time)
                        if let place = state.place { Text(verbatim: "·"); Text(place).lineLimit(1) }
                    }
                    .font(.caption).foregroundStyle(.white.opacity(0.75))
                }
                Spacer(minLength: 6)
                NextStepTimer(target: state.start)
                    .font(.system(.title2, design: .rounded).weight(.bold))
                    .foregroundStyle(tint)
                    .frame(maxWidth: 110, alignment: .trailing)
            }
            if let leaveBy = state.leaveBy {
                NextStepLeaveBy(leaveBy: leaveBy, tint: tint)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(tint.opacity(0.18), in: .rect(cornerRadius: 12, style: .continuous))
            }
            HStack {
                Label(tripTitle, systemImage: "moon.stars.fill").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                Spacer()
            }
        }
        .padding(16)
        .accessibilityElement(children: .combine)
    }
}
