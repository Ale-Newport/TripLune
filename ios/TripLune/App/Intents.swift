import AppIntents
import Foundation
import SwiftData

/// Siri & Shortcuts. Intents read the same on-device store as the app, so they work offline.
@MainActor
enum IntentStore {
    static var container: ModelContainer { Store.sharedContainer() }

    static func activeOrNextTrip() -> Trip? {
        let trips = ((try? container.mainContext.fetch(FetchDescriptor<Trip>())) ?? []).filter { !$0.isRemoved }
        if let active = trips.first(where: { $0.phase() == .active }) { return active }
        return trips.filter { $0.phase() == .upcoming }.min { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
    }
}

struct WhatsNextIntent: AppIntent {
    static let title: LocalizedStringResource = "What's next on my trip"
    static let description = IntentDescription("Tells you the next plan of your current or upcoming trip.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let trip = IntentStore.activeOrNextTrip() else {
            return .result(dialog: "You don't have any upcoming trips in TripLune.")
        }
        guard let next = trip.liveEvents.first(where: { ($0.startAt ?? .distantPast) > .now && $0.status != .cancelled }),
              let start = next.startAt else {
            return .result(dialog: "Nothing else is scheduled for \(trip.title).")
        }
        let time = start.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened).locale(.current))
        if let place = next.location?.name, place != next.title {
            return .result(dialog: "Next: \(next.title) at \(place), \(time).")
        }
        return .result(dialog: "Next: \(next.title), \(time).")
    }
}

struct TripCountdownIntent: AppIntent {
    static let title: LocalizedStringResource = "Trip countdown"
    static let description = IntentDescription("How many days until your next trip.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let trip = IntentStore.activeOrNextTrip(), let start = trip.startDate else {
            return .result(dialog: "You don't have any dated trips yet.")
        }
        if trip.phase() == .active { return .result(dialog: "You're on \(trip.title) right now. Enjoy!") }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now),
                                                   to: Calendar.current.startOfDay(for: start)).day ?? 0
        return .result(dialog: "\(days) days until \(trip.title).")
    }
}

struct AskTripLuneIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask TripLune"
    static let description = IntentDescription("Opens the travel assistant with your request.")

    @Parameter(title: "Request", requestValueDialog: "What would you like to plan?")
    var prompt: String

    @MainActor
    func perform() async throws -> some IntentResult & OpensIntent {
        var comps = URLComponents(string: "triplune://assistant")!
        comps.queryItems = [URLQueryItem(name: "q", value: prompt)]
        return .result(opensIntent: OpenURLIntent(comps.url!))
    }
}

struct AddExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a trip expense"
    static let description = IntentDescription("Adds an expense you paid to your current trip, split equally.")

    @Parameter(title: "Amount") var amount: Double
    @Parameter(title: "What for", default: "Expense") var title: String
    @Parameter(title: "Currency (e.g. EUR)") var currency: String?

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let trip = IntentStore.activeOrNextTrip() else {
            return .result(dialog: "There's no current or upcoming trip to add it to.")
        }
        let context = IntentStore.container.mainContext
        let me = trip.liveTravelers.first(where: \.isMe) ?? trip.liveTravelers.first
        let code = (currency?.uppercased()).flatMap { $0.count == 3 ? $0 : nil } ?? trip.currency
        let expense = Expense(title: title, amount: amount, currency: code, category: .other, paidBy: me?.id)
        expense.participantIDs = trip.liveTravelers.map(\.id)
        expense.trip = trip
        context.insert(expense)
        context.saveQuietly()
        let formatted = amount.formatted(.currency(code: code))
        return .result(dialog: "Added \(formatted) for \(title) to \(trip.title).")
    }
}

struct TripLuneShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: WhatsNextIntent(), phrases: ["What's next in \(.applicationName)", "What's my next plan in \(.applicationName)"],
                    shortTitle: "What's next", systemImageName: "clock.arrow.circlepath")
        AppShortcut(intent: TripCountdownIntent(), phrases: ["How long until my trip in \(.applicationName)", "\(.applicationName) countdown"],
                    shortTitle: "Trip countdown", systemImageName: "calendar.badge.clock")
        AppShortcut(intent: AskTripLuneIntent(), phrases: ["Ask \(.applicationName)", "Plan a trip with \(.applicationName)"],
                    shortTitle: "Ask TripLune", systemImageName: "sparkles")
        AppShortcut(intent: AddExpenseIntent(), phrases: ["Add an expense in \(.applicationName)", "Log a trip expense in \(.applicationName)"],
                    shortTitle: "Add expense", systemImageName: "eurosign.circle")
    }
}
