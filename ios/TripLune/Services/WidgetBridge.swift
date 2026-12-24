import ActivityKit
import Foundation
import SwiftData
import SwiftUI
import WidgetKit

/// Keeps the widgets' snapshot and the "next step" Live Activity in sync with the itinerary.
enum WidgetBridge {
    static func refresh(context: ModelContext) {
        let trips = ((try? context.fetch(FetchDescriptor<Trip>())) ?? []).filter { !$0.isRemoved }
        let now = Date()
        let active = trips.first { $0.phase(now: now) == .active }
        let upcoming = trips.filter { $0.phase(now: now) == .upcoming }.sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }.first
        guard let trip = active ?? upcoming else {
            WidgetSnapshot.empty.save()
            WidgetCenter.shared.reloadAllTimelines()
            return
        }
        let next = trip.liveEvents.filter { ($0.effectiveEnd ?? $0.startAt ?? .distantPast) > now && $0.status != .cancelled }.prefix(4)
        let snapshot = WidgetSnapshot(
            tripID: trip.id.uuidString, tripTitle: trip.title, startDate: trip.startDate, endDate: trip.endDate,
            hue: trip.themeHue, cityName: trip.liveStops.first(where: { stop in
                guard let a = stop.arriveDate, let d = stop.departDate else { return false }
                return a <= now && now < d
            })?.name ?? trip.liveStops.first?.name,
            next: next.map { WidgetSnapshot.Item(title: $0.title, symbol: $0.kind.symbol, start: $0.startAt, place: $0.location?.name,
                                                  colorHex: $0.kind.color.hex) },
            generatedAt: now)
        snapshot.save()
        WidgetCenter.shared.reloadAllTimelines()
        if active != nil { Task { await updateLiveActivity(trip: trip, next: next.first) } }
    }

    /// Starts or updates the Live Activity for the next timed item today (only while a trip is active).
    static func updateLiveActivity(trip: Trip, next: TripEvent?) async {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, UserDefaults.standard.object(forKey: "liveActivitiesEnabled") as? Bool ?? true else { return }
        let current = Activity<NextStepAttributes>.activities.first
        guard let next, let start = next.startAt, start.timeIntervalSinceNow < 12 * 3600 else {
            if let current { await current.end(nil, dismissalPolicy: .immediate) }
            return
        }
        // travelToNext lives on the item *before* `next` (the leg that gets you there).
        let events = trip.liveEvents
        let previous = events.firstIndex(where: { $0.id == next.id }).flatMap { $0 > 0 ? events[$0 - 1] : nil }
        let leaveBy = previous?.travelToNext.map { LeaveByCalculator.leaveBy(start: start, travelMinutes: $0.minutes, kind: next.kind) }
        let state = NextStepAttributes.ContentState(title: next.title, symbol: next.kind.symbol, start: start,
                                                    place: next.location?.name, leaveBy: leaveBy, colorHex: next.kind.color.hex)
        let content = ActivityContent(state: state, staleDate: start.addingTimeInterval(3600))
        if let current {
            await current.update(content)
        } else {
            _ = try? Activity.request(attributes: NextStepAttributes(tripTitle: trip.title), content: content)
        }
    }
}

extension Color {
    var hex: String {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int(r * 255), Int(g * 255), Int(b * 255))
    }

    init(hex: String) {
        let v = UInt64(hex, radix: 16) ?? 0x6C5CE7
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}
