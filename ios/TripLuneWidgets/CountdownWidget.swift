import SwiftUI
import WidgetKit

/// Days to go (or "Day 2 of 5") for the next or current trip, tinted with the trip's colour.
struct CountdownWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Countdown", provider: SnapshotProvider()) { entry in
            CountdownWidgetView(entry: entry)
        }
        .configurationDisplayName("Trip countdown")
        .description("Counts down to your next trip, then shows which day of it you're on.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryInline])
    }
}

struct CountdownWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var s: WidgetSnapshot { entry.snapshot }

    var body: some View {
        content
            .widgetURL(WidgetLinks.trip(s))
            .containerBackground(for: .widget) {
                switch family {
                case .systemSmall, .systemMedium:
                    if s.tripID == nil {
                        LinearGradient(colors: [WidgetPalette.night, WidgetPalette.violet], startPoint: .top, endPoint: .bottom)
                    } else {
                        ZStack {
                            WidgetPalette.gradient(s.hue)
                            Circle().fill(.white.opacity(0.10)).frame(width: 180).offset(x: 70, y: -70)
                        }
                    }
                default:
                    Color.clear
                }
            }
            .redacted(reason: entry.isPlaceholder ? .placeholder : [])
    }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryInline: inline
        case .systemMedium: medium
        default: small
        }
    }

    // MARK: Home Screen

    private var small: some View {
        Group {
            if s.tripID == nil {
                WidgetEmptyView(compact: true)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Image(systemName: "mappin.circle.fill")
                        Text(s.cityName ?? s.tripTitle ?? "").lineLimit(1)
                    }
                    .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
                    Spacer(minLength: 0)
                    bigCount(size: 46)
                    Text(s.tripTitle ?? "").font(.system(.footnote, design: .rounded).weight(.semibold))
                        .foregroundStyle(.white.opacity(0.9)).lineLimit(2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var medium: some View {
        Group {
            if s.tripID == nil {
                WidgetEmptyView()
            } else {
                HStack(alignment: .top, spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Spacer(minLength: 0)
                        bigCount(size: 54)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(s.tripTitle ?? "").font(.system(.headline, design: .rounded).weight(.bold)).foregroundStyle(.white).lineLimit(2)
                        if let city = s.cityName {
                            Label(city, systemImage: "mappin.and.ellipse").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
                        }
                        if let dates = WidgetCountdown.dates(s) {
                            Label(dates, systemImage: "calendar").font(.caption).foregroundStyle(.white.opacity(0.85))
                        }
                        Spacer(minLength: 0)
                        if let next = s.next.first(where: { ($0.start ?? .distantFuture) > entry.date }) ?? s.next.first {
                            HStack(spacing: 6) {
                                Image(systemName: next.symbol).font(.caption2.weight(.bold))
                                    .frame(width: 20, height: 20).background(.white.opacity(0.22), in: .circle)
                                Text(next.title).font(.caption.weight(.semibold)).lineLimit(1)
                            }
                            .foregroundStyle(.white)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func bigCount(size: CGFloat) -> some View {
        switch WidgetCountdown.state(s, at: entry.date) {
        case .upcoming(let days):
            VStack(alignment: .leading, spacing: -4) {
                Text("\(days)").font(.system(size: size, weight: .heavy, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText()).minimumScaleFactor(0.5).lineLimit(1).widgetAccentable()
                Text(days == 1 ? "day to go" : "days to go").font(.system(.caption, design: .rounded).weight(.bold))
            }
            .foregroundStyle(.white)
        case .today:
            Text("Today!").font(.system(size: size * 0.6, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                .minimumScaleFactor(0.5).widgetAccentable()
        case .during(let day, let total):
            VStack(alignment: .leading, spacing: -4) {
                Text("Day \(day)").font(.system(size: size * 0.62, weight: .heavy, design: .rounded)).minimumScaleFactor(0.5).lineLimit(1)
                    .widgetAccentable()
                Text("of \(total)").font(.system(.caption, design: .rounded).weight(.bold))
            }
            .foregroundStyle(.white)
        case .none:
            EmptyView()
        }
    }

    // MARK: Lock Screen

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            switch WidgetCountdown.state(s, at: entry.date) {
            case .upcoming(let days):
                VStack(spacing: -2) {
                    Text("\(days)").font(.system(.title2, design: .rounded).weight(.bold)).minimumScaleFactor(0.5).widgetAccentable()
                    Text(days == 1 ? "day" : "days").font(.system(size: 10, weight: .semibold, design: .rounded))
                }
                .accessibilityLabel(Text("\(days) days until \(s.tripTitle ?? "your trip")"))
            case .today:
                VStack(spacing: 0) {
                    Image(systemName: "airplane.departure").font(.title3).widgetAccentable()
                    Text("Today").font(.system(size: 10, weight: .semibold, design: .rounded))
                }
            case .during(let day, let total):
                Gauge(value: Double(day), in: 0...Double(max(total, 1))) {
                    Text("Day")
                } currentValueLabel: {
                    Text("\(day)").font(.system(.title3, design: .rounded).weight(.bold))
                }
                .gaugeStyle(.accessoryCircularCapacity)
                .widgetAccentable()
                .accessibilityLabel(Text("Day \(day) of \(total)"))
            case .none:
                Image(systemName: "moon.stars.fill").font(.title2).accessibilityLabel(Text("TripLune"))
            }
        }
    }

    private var inline: some View {
        Group {
            switch WidgetCountdown.state(s, at: entry.date) {
            case .upcoming(let days):
                Label("\(s.cityName ?? s.tripTitle ?? "Trip") in \(days)d", systemImage: "airplane")
            case .today:
                Label("\(s.cityName ?? s.tripTitle ?? "Trip") today", systemImage: "airplane.departure")
            case .during(let day, let total):
                Label("Day \(day)/\(total) · \(s.cityName ?? s.tripTitle ?? "")", systemImage: "suitcase.fill")
            case .none:
                Label("TripLune", systemImage: "moon.stars.fill")
            }
        }
    }
}
