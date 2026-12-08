import SwiftUI
import WidgetKit

/// The next items on the itinerary with times and symbols.
struct NextUpWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NextUp", provider: SnapshotProvider()) { entry in
            NextUpWidgetView(entry: entry)
        }
        .configurationDisplayName("Next up")
        .description("What's coming next on your trip.")
        .supportedFamilies([.systemMedium, .systemLarge, .accessoryRectangular])
    }
}

struct NextUpWidgetView: View {
    let entry: SnapshotEntry
    @Environment(\.widgetFamily) private var family

    private var s: WidgetSnapshot { entry.snapshot }

    /// Items not started more than an hour ago (the app also drops items that have ended).
    private var items: [WidgetSnapshot.Item] {
        s.next.filter { ($0.start ?? .distantFuture) > entry.date.addingTimeInterval(-3600) }
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryRectangular: rectangular
            case .systemLarge: list(limit: 4, large: true)
            default: list(limit: 3, large: false)
            }
        }
        .widgetURL(WidgetLinks.today)
        .containerBackground(for: .widget) {
            if family == .accessoryRectangular {
                Color.clear
            } else {
                ZStack(alignment: .topTrailing) {
                    LinearGradient(colors: [WidgetPalette.night, WidgetPalette.deep(s.hue)], startPoint: .top, endPoint: .bottom)
                    Circle().fill(WidgetPalette.trip(s.hue).opacity(0.35)).frame(width: 200).blur(radius: 40).offset(x: 60, y: -60)
                }
            }
        }
        .redacted(reason: entry.isPlaceholder ? .placeholder : [])
    }

    // MARK: Home Screen

    private func list(limit: Int, large: Bool) -> some View {
        VStack(alignment: .leading, spacing: large ? 12 : 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Next up").font(.system(.caption, design: .rounded).weight(.heavy)).textCase(.uppercase)
                    .foregroundStyle(WidgetPalette.trip(s.hue)).widgetAccentable()
                Spacer()
                if let title = s.tripTitle {
                    Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
            }
            if s.tripID == nil {
                WidgetEmptyView()
            } else if items.isEmpty {
                Spacer(minLength: 0)
                Text("Nothing else planned").font(.system(.headline, design: .rounded)).foregroundStyle(.white)
                Text("Enjoy the free time — or add a plan in TripLune.").font(.caption).foregroundStyle(.white.opacity(0.75))
                Spacer(minLength: 0)
            } else {
                ForEach(Array(items.prefix(limit).enumerated()), id: \.offset) { i, item in
                    row(item, large: large, first: i == 0)
                }
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ item: WidgetSnapshot.Item, large: Bool, first: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: item.symbol)
                .font(.system(size: large ? 15 : 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: large ? 34 : 28, height: large ? 34 : 28)
                .background(WidgetPalette.color(hex: item.colorHex).gradient, in: .rect(cornerRadius: large ? 10 : 8, style: .continuous))
                .widgetAccentable()
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(large ? .subheadline : .footnote, design: .rounded).weight(.semibold))
                    .foregroundStyle(.white).lineLimit(1)
                if let place = item.place, !place.isEmpty, place != item.title {
                    Text(place).font(.caption2).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if let start = item.start {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(timeLabel(start)).font(.system(.footnote, design: .rounded).weight(.bold)).monospacedDigit()
                        .foregroundStyle(.white)
                    if first, start > entry.date, start.timeIntervalSince(entry.date) < 6 * 3600 {
                        Text(start, style: .relative).font(.caption2).foregroundStyle(WidgetPalette.trip(s.hue))
                            .multilineTextAlignment(.trailing).lineLimit(1)
                    } else if !Calendar.current.isDate(start, inSameDayAs: entry.date) {
                        Text(start, format: .dateTime.weekday(.abbreviated)).font(.caption2).foregroundStyle(.white.opacity(0.7))
                    }
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func timeLabel(_ date: Date) -> String {
        if date <= entry.date { return String(localized: "Now") }
        return date.formatted(date: .omitted, time: .shortened)
    }

    // MARK: Lock Screen

    @ViewBuilder
    private var rectangular: some View {
        if let item = items.first {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Image(systemName: item.symbol).widgetAccentable()
                    if let start = item.start {
                        Text(start <= entry.date ? String(localized: "Now") : start.formatted(date: .omitted, time: .shortened))
                            .fontWeight(.semibold)
                    }
                }
                .font(.caption)
                Text(item.title).font(.system(.headline, design: .rounded)).lineLimit(1)
                if let start = item.start, start > entry.date {
                    Text(start, style: .relative).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else if let place = item.place {
                    Text(place).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } else {
            VStack(alignment: .leading, spacing: 1) {
                Label("TripLune", systemImage: "moon.stars.fill").font(.caption.weight(.semibold)).widgetAccentable()
                Text(s.tripID == nil ? "No trip coming up" : "Nothing else planned").font(.headline).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
