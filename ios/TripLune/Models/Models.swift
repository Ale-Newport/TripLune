import Foundation
import SwiftData

/// Local, offline-first store. Itinerary entities carry sync metadata (`remoteVersion`, `fieldVersions`,
/// `dirtyFields`) so edits made offline can be merged field-by-field by the backend.
nonisolated protocol SyncableEntity: AnyObject {
    var id: UUID { get }
    var remoteVersion: Int { get set }
    var dirtyFields: [String] { get set }
    var isRemoved: Bool { get set }
    var updatedAt: Date { get set }
}

nonisolated extension SyncableEntity {
    /// Mark local property names as edited (see `Mapping.serverKeys`) so the next sync sends them.
    func touch(_ fields: String...) {
        for f in fields where !dirtyFields.contains(f) { dirtyFields.append(f) }
        updatedAt = .now
    }
}

extension SyncableEntity where Self: PersistentModel {
    /// Delete locally; entities the server already knows are soft-deleted so the deletion syncs to collaborators.
    func remove(from context: ModelContext) {
        if remoteVersion == 0 {
            context.delete(self)
        } else {
            isRemoved = true
            touch("deleted")
        }
    }
}

@Model
final class Trip: SyncableEntity {
    @Attribute(.unique) var id: UUID
    var title: String
    var statusRaw: String
    var kindRaw: String?
    var startDate: Date?
    var endDate: Date?
    var flexibleMonth: Int?
    var flexibleNights: Int?
    var originName: String?
    var originLat: Double?
    var originLon: Double?
    var returnName: String?
    var returnLat: Double?
    var returnLon: Double?
    var currency: String
    var budgetTotal: Double?
    var budgetByCategory: [String: Double]
    var paceRaw: String
    var cover: ImageInfo?
    @Attribute(.externalStorage) var coverImageData: Data?
    var notes: String
    var themeHue: Double
    var variantOf: UUID?
    var variantLabel: String?
    var isShared: Bool
    var myRole: String
    var createdAt: Date
    var updatedAt: Date
    // sync
    var remoteVersion: Int
    var dirtyFields: [String]
    var isRemoved: Bool
    var lastSyncedAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \Stop.trip) var stops: [Stop] = []
    @Relationship(deleteRule: .cascade, inverse: \TripEvent.trip) var events: [TripEvent] = []
    @Relationship(deleteRule: .cascade, inverse: \Traveler.trip) var travelers: [Traveler] = []
    @Relationship(deleteRule: .cascade, inverse: \Booking.trip) var bookings: [Booking] = []
    @Relationship(deleteRule: .cascade, inverse: \Expense.trip) var expenses: [Expense] = []
    @Relationship(deleteRule: .cascade, inverse: \TripDocument.trip) var documents: [TripDocument] = []
    @Relationship(deleteRule: .cascade, inverse: \ChecklistItem.trip) var checklist: [ChecklistItem] = []
    @Relationship(deleteRule: .cascade, inverse: \JournalEntry.trip) var journal: [JournalEntry] = []
    @Relationship(deleteRule: .cascade, inverse: \MemoryPhoto.trip) var photos: [MemoryPhoto] = []

    init(id: UUID = UUID(), title: String, startDate: Date? = nil, endDate: Date? = nil, currency: String = "EUR",
         pace: Pace = .balanced) {
        self.id = id
        self.title = title
        self.statusRaw = TripStatus.planning.rawValue
        self.startDate = startDate
        self.endDate = endDate
        self.currency = currency
        self.budgetByCategory = [:]
        self.paceRaw = pace.rawValue
        self.notes = ""
        self.themeHue = Double(abs(title.hashValue % 360)) / 360.0
        self.isShared = false
        self.myRole = "owner"
        self.createdAt = .now
        self.updatedAt = .now
        self.remoteVersion = 0
        self.dirtyFields = []
        self.isRemoved = false
    }

    var pace: Pace {
        get { Pace(rawValue: paceRaw) ?? .balanced }
        set { paceRaw = newValue.rawValue; touch("pace") }
    }
    var status: TripStatus {
        get { TripStatus(rawValue: statusRaw) ?? .planning }
        set { statusRaw = newValue.rawValue; touch("status") }
    }

    var liveEvents: [TripEvent] { events.filter { !$0.isRemoved }.sorted(by: TripEvent.chronological) }
    var liveStops: [Stop] { stops.filter { !$0.isRemoved }.sorted { $0.position < $1.position } }
    var liveTravelers: [Traveler] { travelers.filter { !$0.isRemoved } }
    var liveExpenses: [Expense] { expenses.filter { !$0.isRemoved } }
    var liveBookings: [Booking] { bookings.filter { !$0.isRemoved } }

    var nights: Int? {
        guard let s = startDate, let e = endDate else { return flexibleNights }
        return Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: s), to: Calendar.current.startOfDay(for: e)).day
    }

    enum Phase { case upcoming, active, past, undated }
    func phase(now: Date = .now) -> Phase {
        guard let s = startDate else { return .undated }
        let end = Calendar.current.date(byAdding: .day, value: 1, to: endDate ?? s) ?? s
        if now < Calendar.current.startOfDay(for: s) { return .upcoming }
        if now < end { return .active }
        return .past
    }

    /// Each calendar day of the trip (empty for undated trips).
    var days: [Date] {
        guard let s = startDate else { return [] }
        let e = endDate ?? s
        var out: [Date] = []
        var d = Calendar.current.startOfDay(for: s)
        while d <= e, out.count < 400 {
            out.append(d)
            d = Calendar.current.date(byAdding: .day, value: 1, to: d)!
        }
        return out
    }
}

@Model
final class Stop: SyncableEntity {
    @Attribute(.unique) var id: UUID
    var position: Int
    var name: String
    var countryCode: String?
    var lat: Double?
    var lon: Double?
    var timezone: String?
    var arriveDate: Date?
    var departDate: Date?
    var image: ImageInfo?
    var summary: String?
    var updatedAt: Date
    var remoteVersion: Int
    var dirtyFields: [String]
    var isRemoved: Bool
    var trip: Trip?

    init(id: UUID = UUID(), name: String, position: Int = 0, lat: Double? = nil, lon: Double? = nil,
         countryCode: String? = nil, timezone: String? = nil) {
        self.id = id
        self.name = name
        self.position = position
        self.lat = lat
        self.lon = lon
        self.countryCode = countryCode
        self.timezone = timezone
        self.updatedAt = .now
        self.remoteVersion = 0
        self.dirtyFields = []
        self.isRemoved = false
    }
}

@Model
final class TripEvent: SyncableEntity {
    @Attribute(.unique) var id: UUID
    var kindRaw: String
    var title: String
    var details: String
    var startAt: Date?
    var endAt: Date?
    var timezone: String?
    var allDay: Bool
    var durationMinutes: Int?
    var location: PlaceRef?
    var endLocation: PlaceRef?
    var priceAmount: Double?
    var priceCurrency: String?
    var statusRaw: String
    var priority: Int
    var flexibilityRaw: String
    var indoor: Bool?
    var links: [LinkRef]
    var notes: String
    var participantIDs: [UUID]
    var alternatives: [AlternativeRef]
    var travelToNext: TravelLeg?
    var images: [ImageInfo]
    var offerID: String?
    var bookingID: UUID?
    var stopID: UUID?
    var confirmationCode: String?
    var verification: String?
    var priceCheckedAt: Date?
    var createdAt: Date
    var updatedAt: Date
    var updatedByName: String?
    var remoteVersion: Int
    var dirtyFields: [String]
    var isRemoved: Bool
    var trip: Trip?

    init(id: UUID = UUID(), kind: EventKind = .activity, title: String, startAt: Date? = nil, endAt: Date? = nil,
         location: PlaceRef? = nil, status: BookingStatus = .proposal) {
        self.id = id
        self.kindRaw = kind.rawValue
        self.title = title
        self.details = ""
        self.startAt = startAt
        self.endAt = endAt
        self.allDay = false
        self.location = location
        self.statusRaw = status.rawValue
        self.priority = 2
        self.flexibilityRaw = Flexibility.flexible.rawValue
        self.links = []
        self.notes = ""
        self.participantIDs = []
        self.alternatives = []
        self.images = []
        self.createdAt = .now
        self.updatedAt = .now
        self.remoteVersion = 0
        self.dirtyFields = []
        self.isRemoved = false
    }

    var kind: EventKind {
        get { EventKind(rawValue: kindRaw) ?? .other }
        set { kindRaw = newValue.rawValue; touch("kind") }
    }
    var status: BookingStatus {
        get { BookingStatus(rawValue: statusRaw) ?? .proposal }
        set { statusRaw = newValue.rawValue; touch("status") }
    }
    var flexibility: Flexibility {
        get { Flexibility(rawValue: flexibilityRaw) ?? .flexible }
        set { flexibilityRaw = newValue.rawValue; touch("flexibility") }
    }
    var effectiveEnd: Date? {
        if let endAt { return endAt }
        guard let startAt else { return nil }
        return startAt.addingTimeInterval(TimeInterval((durationMinutes ?? 60) * 60))
    }
    var timeZone: TimeZone { timezone.flatMap(TimeZone.init(identifier:)) ?? .current }

    static func chronological(_ a: TripEvent, _ b: TripEvent) -> Bool {
        switch (a.startAt, b.startAt) {
        case let (x?, y?): return x < y
        case (nil, _?): return false
        case (_?, nil): return true
        default: return a.createdAt < b.createdAt
        }
    }
}

@Model
final class Traveler: SyncableEntity {
    @Attribute(.unique) var id: UUID
    var name: String
    var emoji: String
    var isChild: Bool
    var isMe: Bool
    var userID: String?
    var arriveDate: Date?
    var departDate: Date?
    var updatedAt: Date
    var remoteVersion: Int
    var dirtyFields: [String]
    var isRemoved: Bool
    var trip: Trip?

    init(id: UUID = UUID(), name: String, emoji: String = "🙂", isMe: Bool = false) {
        self.id = id
        self.name = name
        self.emoji = emoji
        self.isChild = false
        self.isMe = isMe
        self.updatedAt = .now
        self.remoteVersion = 0
        self.dirtyFields = []
        self.isRemoved = false
    }
}

@Model
final class Booking: SyncableEntity {
    @Attribute(.unique) var id: UUID
    var categoryRaw: String
    var provider: String?
    var title: String
    var confirmationCode: String?
    var statusRaw: String
    var startAt: Date?
    var endAt: Date?
    var priceAmount: Double?
    var priceCurrency: String?
    var details: [String: String]
    var travelerNames: [String]
    var manageURL: String?
    var sourceRaw: String
    var documentID: UUID?
    var updatedAt: Date
    var remoteVersion: Int
    var dirtyFields: [String]
    var isRemoved: Bool
    var trip: Trip?

    init(id: UUID = UUID(), category: EventKind, title: String, confirmationCode: String? = nil, source: String = "manual") {
        self.id = id
        self.categoryRaw = category.rawValue
        self.title = title
        self.confirmationCode = confirmationCode
        self.statusRaw = BookingStatus.confirmed.rawValue
        self.details = [:]
        self.travelerNames = []
        self.sourceRaw = source
        self.updatedAt = .now
        self.remoteVersion = 0
        self.dirtyFields = []
        self.isRemoved = false
    }

    var category: EventKind { EventKind(rawValue: categoryRaw) ?? .other }
    var status: BookingStatus {
        get { BookingStatus(rawValue: statusRaw) ?? .confirmed }
        set { statusRaw = newValue.rawValue; touch("status") }
    }
}

@Model
final class Expense: SyncableEntity {
    @Attribute(.unique) var id: UUID
    var title: String
    var categoryRaw: String
    var amount: Double
    var currency: String
    var fxRateToTrip: Double?
    var paidByID: UUID?
    var splitMode: String  // equal | exact | shares
    var splitParts: [String: Double]  // traveler UUID string -> amount/shares
    var participantIDs: [UUID]
    var spentOn: Date
    @Attribute(.externalStorage) var receiptImage: Data?
    var isSettlement: Bool
    var eventID: UUID?
    var updatedAt: Date
    var remoteVersion: Int
    var dirtyFields: [String]
    var isRemoved: Bool
    var trip: Trip?

    init(id: UUID = UUID(), title: String, amount: Double, currency: String, category: BudgetCategory = .other,
         paidBy: UUID? = nil, spentOn: Date = .now) {
        self.id = id
        self.title = title
        self.amount = amount
        self.currency = currency
        self.categoryRaw = category.rawValue
        self.paidByID = paidBy
        self.splitMode = "equal"
        self.splitParts = [:]
        self.participantIDs = []
        self.spentOn = spentOn
        self.isSettlement = false
        self.updatedAt = .now
        self.remoteVersion = 0
        self.dirtyFields = []
        self.isRemoved = false
    }

    var category: BudgetCategory {
        get { BudgetCategory(rawValue: categoryRaw) ?? .other }
        set { categoryRaw = newValue.rawValue; touch("category") }
    }
}

/// Documents are stored on device (file protection: complete until first unlock) so tickets work offline.
@Model
final class TripDocument {
    @Attribute(.unique) var id: UUID
    var kindRaw: String  // ticket | boarding_pass | confirmation | insurance | passport_copy | receipt | other
    var title: String
    var filename: String
    var contentType: String
    @Attribute(.externalStorage) var data: Data?
    var remoteID: String?
    var eventID: UUID?
    var bookingID: UUID?
    var createdAt: Date
    var trip: Trip?

    init(id: UUID = UUID(), kind: String, title: String, filename: String, contentType: String, data: Data?) {
        self.id = id
        self.kindRaw = kind
        self.title = title
        self.filename = filename
        self.contentType = contentType
        self.data = data
        self.createdAt = .now
    }
}

@Model
final class ChecklistItem {
    @Attribute(.unique) var id: UUID
    var listRaw: String  // packing | todo | documents
    var title: String
    var category: String
    var quantity: Int
    var isDone: Bool
    var isSuggested: Bool
    var reason: String?
    var dueDate: Date?
    var position: Int
    var trip: Trip?

    init(id: UUID = UUID(), list: String, title: String, category: String = "General", quantity: Int = 1,
         suggested: Bool = false, reason: String? = nil, position: Int = 0) {
        self.id = id
        self.listRaw = list
        self.title = title
        self.category = category
        self.quantity = quantity
        self.isDone = false
        self.isSuggested = suggested
        self.reason = reason
        self.position = position
    }
}

@Model
final class JournalEntry {
    @Attribute(.unique) var id: UUID
    var kindRaw: String  // note | moment | restaurant | anecdote | return_to | voice
    var date: Date
    var title: String
    var text: String
    var mood: String?
    var rating: Int?
    var isFavorite: Bool
    var placeName: String?
    var lat: Double?
    var lon: Double?
    @Attribute(.externalStorage) var voiceNote: Data?
    var photoIDs: [String]
    var aiGenerated: Bool
    var trip: Trip?

    init(id: UUID = UUID(), kind: String = "note", date: Date = .now, title: String = "", text: String = "") {
        self.id = id
        self.kindRaw = kind
        self.date = date
        self.title = title
        self.text = text
        self.isFavorite = false
        self.photoIDs = []
        self.aiGenerated = false
    }
}

/// A reference to a photo in the user's library (PHAsset local identifier). Photos are not copied or uploaded.
@Model
final class MemoryPhoto {
    @Attribute(.unique) var id: UUID
    var assetID: String
    var takenAt: Date?
    var lat: Double?
    var lon: Double?
    var placeName: String?
    var eventID: UUID?
    var stopID: UUID?
    var isFavorite: Bool
    var isHidden: Bool
    var caption: String?
    var locationSource: String?  // exif | manual | itinerary
    var trip: Trip?

    init(id: UUID = UUID(), assetID: String, takenAt: Date?, lat: Double?, lon: Double?) {
        self.id = id
        self.assetID = assetID
        self.takenAt = takenAt
        self.lat = lat
        self.lon = lon
        self.isFavorite = false
        self.isHidden = false
        self.locationSource = lat != nil ? "exif" : nil
    }
}

@Model
final class WishlistItem {
    @Attribute(.unique) var id: UUID
    var kindRaw: String  // country | city | stay | experience | restaurant | place
    var title: String
    var subtitle: String?
    var countryCode: String?
    var lat: Double?
    var lon: Double?
    var image: ImageInfo?
    var url: String?
    var notes: String
    var createdAt: Date

    init(id: UUID = UUID(), kind: String, title: String, subtitle: String? = nil) {
        self.id = id
        self.kindRaw = kind
        self.title = title
        self.subtitle = subtitle
        self.notes = ""
        self.createdAt = .now
    }
}

@Model
final class ChatThread {
    @Attribute(.unique) var id: UUID
    var title: String
    var tripID: UUID?
    var remoteConversationID: String?
    var createdAt: Date
    var updatedAt: Date
    @Relationship(deleteRule: .cascade, inverse: \ChatMessage.thread) var messages: [ChatMessage] = []

    init(id: UUID = UUID(), title: String, tripID: UUID? = nil) {
        self.id = id
        self.title = title
        self.tripID = tripID
        self.createdAt = .now
        self.updatedAt = .now
    }

    var sortedMessages: [ChatMessage] { messages.sorted { $0.createdAt < $1.createdAt } }
}

@Model
final class ChatMessage {
    @Attribute(.unique) var id: UUID
    var roleRaw: String  // user | assistant | error
    var text: String
    var componentsJSON: Data?
    var artifactsJSON: Data?
    var suggestions: [String]
    var jobID: String?
    var mode: String?
    var createdAt: Date
    var thread: ChatThread?

    init(id: UUID = UUID(), role: String, text: String) {
        self.id = id
        self.roleRaw = role
        self.text = text
        self.suggestions = []
        self.createdAt = .now
    }
}

/// Pending local change not yet acknowledged by the server.
@Model
final class OutboxChange {
    @Attribute(.unique) var id: UUID
    var entity: String
    var entityID: UUID
    var tripID: UUID
    var op: String
    var fieldsJSON: Data
    var baseVersion: Int?
    var createdAt: Date
    var attempts: Int

    init(entity: String, entityID: UUID, tripID: UUID, op: String, fieldsJSON: Data, baseVersion: Int?) {
        self.id = UUID()
        self.entity = entity
        self.entityID = entityID
        self.tripID = tripID
        self.op = op
        self.fieldsJSON = fieldsJSON
        self.baseVersion = baseVersion
        self.createdAt = .now
        self.attempts = 0
    }
}

@Model
final class TravelerProfile {
    @Attribute(.unique) var id: UUID
    var displayName: String
    var emoji: String
    var homeCity: String?
    var homeLat: Double?
    var homeLon: Double?
    var homeAirports: [String]
    var language: String
    var currency: String
    var budgetStyle: String?
    var accommodation: [String]
    var transport: [String]
    var tripTypes: [String]
    var interests: [String]
    var avoid: [String]
    var paceRaw: String
    var directFlightsOnly: Bool
    var preferredDepartureTimes: [String]
    var baggage: String?
    var dietary: [String]
    var accessibility: [String]
    var companions: [CompanionRef]
    var emergencyName: String?
    var emergencyPhone: String?
    var insuranceProvider: String?
    var insurancePolicy: String?
    var insurancePhone: String?
    var visitedCountries: [String]
    var onboardingCompleted: Bool
    var updatedAt: Date

    init() {
        self.id = UUID()
        self.displayName = ""
        self.emoji = "🧳"
        self.homeAirports = []
        self.language = Locale.current.language.languageCode?.identifier ?? "en"
        self.currency = Locale.current.currency?.identifier ?? "EUR"
        self.accommodation = []
        self.transport = []
        self.tripTypes = []
        self.interests = []
        self.avoid = []
        self.paceRaw = Pace.balanced.rawValue
        self.directFlightsOnly = false
        self.preferredDepartureTimes = []
        self.dietary = []
        self.accessibility = []
        self.companions = []
        self.visitedCountries = []
        self.onboardingCompleted = false
        self.updatedAt = .now
    }

    var pace: Pace {
        get { Pace(rawValue: paceRaw) ?? .balanced }
        set { paceRaw = newValue.rawValue }
    }
}

enum AppSchema {
    static let models: [any PersistentModel.Type] = [
        Trip.self, Stop.self, TripEvent.self, Traveler.self, Booking.self, Expense.self, TripDocument.self,
        ChecklistItem.self, JournalEntry.self, MemoryPhoto.self, WishlistItem.self, ChatThread.self, ChatMessage.self,
        OutboxChange.self, TravelerProfile.self,
    ]
}
