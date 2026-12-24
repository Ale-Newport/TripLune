import SwiftUI
import WidgetKit

@main
struct TripLuneWidgetBundle: WidgetBundle {
    var body: some Widget {
        CountdownWidget()
        NextUpWidget()
        NextStepLiveActivity()
    }
}

// MARK: - Timeline

nonisolated struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    var isPlaceholder = false
}

/// Reads the App Group snapshot written by the app. Entries refresh at midnight (countdown) and as items start.
nonisolated struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: .now, snapshot: .empty, isPlaceholder: true)
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        completion(SnapshotEntry(date: .now, snapshot: WidgetSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let snapshot = WidgetSnapshot.load()
        let now = Date()
        let cal = Calendar.current
        var dates: Set<Date> = [now]
        var midnight = cal.startOfDay(for: now)
        for _ in 0..<4 {
            midnight = cal.date(byAdding: .day, value: 1, to: midnight) ?? midnight.addingTimeInterval(86_400)
            dates.insert(midnight)
        }
        for item in snapshot.next {
            guard let start = item.start, start > now, start < now.addingTimeInterval(36 * 3600) else { continue }
            dates.insert(start)
            dates.insert(start.addingTimeInterval(3600))
        }
        let entries = dates.sorted().map { SnapshotEntry(date: $0, snapshot: snapshot) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

// MARK: - Shared styling (the extension can't use the app's design system)

enum WidgetPalette {
    static func trip(_ hue: Double) -> Color { Color(hue: hue, saturation: 0.62, brightness: 0.86) }
    static func deep(_ hue: Double) -> Color { Color(hue: hue, saturation: 0.78, brightness: 0.30) }
    static let night = Color(red: 0.12, green: 0.23, blue: 0.37)
    static let violet = Color(red: 0.64, green: 0.27, blue: 0.16)
    static let coral = Color(red: 0.71, green: 0.33, blue: 0.18)

    static func gradient(_ hue: Double) -> LinearGradient {
        LinearGradient(colors: [trip(hue), deep(hue)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func color(hex: String) -> Color {
        let v = UInt64(hex, radix: 16) ?? 0x6C5CE7
        return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

enum WidgetLinks {
    static func trip(_ snapshot: WidgetSnapshot) -> URL {
        if let id = snapshot.tripID, let url = URL(string: "triplune://trip/\(id)") { return url }
        return today
    }
    static let today = URL(string: "triplune://today")!
}

/// What the countdown should say right now.
enum WidgetCountdown {
    enum State {
        case none
        case upcoming(days: Int)
        case today
        case during(day: Int, of: Int)
    }

    static func state(_ s: WidgetSnapshot, at date: Date) -> State {
        guard s.tripID != nil, let start = s.startDate else { return .none }
        let cal = Calendar.current
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: start)).day ?? 0
        if days > 0 { return .upcoming(days: days) }
        let end = s.endDate ?? start
        let total = (cal.dateComponents([.day], from: cal.startOfDay(for: start), to: cal.startOfDay(for: end)).day ?? 0) + 1
        let n = (cal.dateComponents([.day], from: cal.startOfDay(for: start), to: cal.startOfDay(for: date)).day ?? 0) + 1
        if days == 0 { return .today }
        return .during(day: min(max(n, 1), total), of: total)
    }

    static func dates(_ s: WidgetSnapshot) -> String? {
        guard let start = s.startDate else { return nil }
        guard let end = s.endDate, end > start, !Calendar.current.isDate(start, inSameDayAs: end) else {
            return start.formatted(.dateTime.day().month(.abbreviated))
        }
        return (start..<end).formatted(.interval.day().month(.abbreviated))
    }
}

struct WidgetEmptyView: View {
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: "moon.stars.fill").font(.title3).foregroundStyle(.white)
            Spacer(minLength: 0)
            Text("No trip coming up").font(.system(compact ? .subheadline : .headline, design: .rounded).weight(.bold))
                .foregroundStyle(.white)
            Text("Plan one in TripLune").font(.caption).foregroundStyle(.white.opacity(0.8))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
