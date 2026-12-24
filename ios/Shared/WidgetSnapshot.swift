import ActivityKit
import Foundation

/// Data the app shares with its widgets through the App Group (a small JSON file, no personal documents).
nonisolated struct WidgetSnapshot: Codable, Sendable {
    struct Item: Codable, Hashable, Sendable {
        var title: String
        var symbol: String
        var start: Date?
        var place: String?
        var colorHex: String
    }

    var tripID: String?
    var tripTitle: String?
    var startDate: Date?
    var endDate: Date?
    var hue: Double
    var cityName: String?
    var next: [Item]
    var generatedAt: Date

    static let empty = WidgetSnapshot(tripID: nil, tripTitle: nil, startDate: nil, endDate: nil, hue: 0.7, cityName: nil,
                                      next: [], generatedAt: .now)

    static let appGroup = "group.com.alejandronewport.triplune"

    nonisolated static var fileURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appendingPathComponent("widget.json")
    }

    nonisolated static func load() -> WidgetSnapshot {
        guard let url = fileURL, let data = try? Data(contentsOf: url) else { return .empty }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(WidgetSnapshot.self, from: data)) ?? .empty
    }

    nonisolated func save() {
        guard let url = Self.fileURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(self).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    var daysToGo: Int? {
        guard let startDate else { return nil }
        let cal = Calendar.current
        return cal.dateComponents([.day], from: cal.startOfDay(for: .now), to: cal.startOfDay(for: startDate)).day
    }
}

/// Live Activity for "what's next" during a trip (Lock Screen + Dynamic Island).
nonisolated struct NextStepAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var symbol: String
        var start: Date
        var place: String?
        var leaveBy: Date?
        var colorHex: String
    }

    var tripTitle: String
}
