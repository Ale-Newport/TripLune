import SwiftData
import SwiftUI
import UIKit

/// One bookable thing in a trip: a `Booking` (with its itinerary item when linked) or an itinerary item that still
/// needs booking. Values are read live from the SwiftData models.
struct BookableEntry: Identifiable {
    let booking: Booking?
    let event: TripEvent?

    var id: UUID { booking?.id ?? event?.id ?? UUID() }
    var kind: EventKind { booking?.category ?? event?.kind ?? .other }
    var title: String {
        if let b = booking, !b.title.isEmpty { return b.title }
        return event?.title ?? ""
    }
    var status: BookingStatus { booking?.status ?? event?.status ?? .proposal }
    var start: Date? { booking?.startAt ?? event?.startAt }
    var end: Date? { booking?.endAt ?? event?.endAt }
    var provider: String? { booking?.provider?.nonBlankOrNil }
    var code: String? { (booking?.confirmationCode ?? event?.confirmationCode)?.nonBlankOrNil }
    var price: Double? { booking?.priceAmount ?? event?.priceAmount }
    var currency: String? { booking?.priceCurrency ?? event?.priceCurrency }
    var manageURL: URL? { booking?.manageURL.flatMap(BookingLinker.webURL) }
    /// Where the item can be booked (first itinerary link), for items not booked yet.
    var bookingPageURL: URL? { event?.links.lazy.compactMap { BookingLinker.webURL($0.url) }.first }
    var isOpen: Bool { [.proposal, .selected, .pending, .in_progress].contains(status) }
}

enum BookingLinker {
    static let bookableKinds: [EventKind] = [.flight, .train, .bus, .ferry, .cruise, .car_rental, .transfer, .stay, .activity,
                                             .tour, .restaurant, .nightlife, .insurance, .other]
    /// Pipeline order shown in the UI (cancelled is off to the side).
    static let pipeline: [BookingStatus] = [.proposal, .selected, .pending, .in_progress, .confirmed]

    static func webURL(_ string: String) -> URL? {
        guard let url = URL(string: string.trimmingCharacters(in: .whitespaces)), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        return url
    }

    /// Itinerary items that need (or have) a reservation. Free sights and notes stay out of the bookings list unless
    /// they've moved into the booking pipeline or have a price/offer attached.
    static func isBookable(_ e: TripEvent) -> Bool {
        switch e.kind {
        case .flight, .stay, .train, .bus, .ferry, .cruise, .car_rental, .transfer, .insurance:
            return true
        case .activity, .tour, .restaurant, .nightlife:
            return e.priceAmount != nil || e.offerID != nil || e.bookingID != nil
                || [.pending, .in_progress, .confirmed].contains(e.status)
        default:
            return false
        }
    }

    static func linkedEvent(for booking: Booking, in events: [TripEvent]) -> TripEvent? {
        if let raw = booking.details["event_id"], let id = UUID(uuidString: raw), let e = events.first(where: { $0.id == id }) {
            return e
        }
        return events.first { $0.bookingID == booking.id }
    }

    static func linkedBooking(for event: TripEvent, in trip: Trip) -> Booking? {
        let bookings = trip.liveBookings
        if let id = event.bookingID, let b = bookings.first(where: { $0.id == id }) { return b }
        return bookings.first { $0.details["event_id"] == event.id.uuidString }
    }

    static func entries(for trip: Trip) -> [BookableEntry] {
        let events = trip.liveEvents
        var linked = Set<UUID>()
        var out: [BookableEntry] = []
        for b in trip.liveBookings {
            let e = linkedEvent(for: b, in: events)
            if let e { linked.insert(e.id) }
            out.append(BookableEntry(booking: b, event: e))
        }
        for e in events where !linked.contains(e.id) && isBookable(e) {
            out.append(BookableEntry(booking: nil, event: e))
        }
        return out.sorted { a, b in
            switch (a.start, b.start) {
            case let (x?, y?): return x < y
            case (nil, _?): return false
            case (_?, nil): return true
            default: return a.title.localizedStandardCompare(b.title) == .orderedAscending
            }
        }
    }

    static func documents(for entry: BookableEntry, in trip: Trip) -> [TripDocument] {
        trip.documents.filter { doc in
            if let b = entry.booking, doc.bookingID == b.id || b.documentID == doc.id { return true }
            if let e = entry.event, doc.eventID == e.id { return true }
            return false
        }
        .sorted { $0.createdAt < $1.createdAt }
    }

    static func zone(for entry: BookableEntry, in trip: Trip) -> TimeZone {
        TripClock.zone(for: entry.start, event: entry.event, in: trip)
    }

    /// "Fri 5 Mar, 08:15 – 11:00" in the place's local time.
    static func timeText(for entry: BookableEntry, in trip: Trip) -> String? {
        guard let start = entry.start else { return nil }
        let tz = zone(for: entry, in: trip)
        var text = TripClock.dayTime(start, in: tz)
        if let end = entry.end, end > start {
            let sameDay = TripClock.dayKey(start, in: tz) == TripClock.dayKey(end, in: tz)
            text += " – " + (sameDay ? TripClock.time(end, in: tz) : TripClock.dayTime(end, in: tz))
        }
        return text
    }

    // MARK: Status changes

    /// Moves an entry through the pipeline. `.confirmed` requires a confirmation code (the caller asks for one);
    /// an itinerary item confirmed without a booking gets a Booking record linked to it.
    static func setStatus(_ status: BookingStatus, for entry: BookableEntry, code: String?, trip: Trip, context: ModelContext) {
        let code = code?.trimmingCharacters(in: .whitespacesAndNewlines).nonBlankOrNil
        if let b = entry.booking {
            b.status = status
            if let code, code != b.confirmationCode {
                b.confirmationCode = code
                b.touch("confirmationCode")
            }
            if let e = entry.event, e.status != status {
                e.status = status
                if let code { e.confirmationCode = code }
            }
        } else if let e = entry.event {
            if status == .confirmed {
                let b = Booking(category: e.kind, title: e.title, confirmationCode: code ?? e.confirmationCode, source: "manual")
                b.startAt = e.startAt
                b.endAt = e.endAt
                b.priceAmount = e.priceAmount
                b.priceCurrency = e.priceCurrency
                b.details = ["event_id": e.id.uuidString]
                b.manageURL = e.links.first?.url
                b.trip = trip
                context.insert(b)
                e.bookingID = b.id
            }
            e.status = status
            if let code { e.confirmationCode = code }
        }
        context.saveQuietly()
        SyncEngine.shared.schedule(context)
        Task { await NotificationService.reschedule(for: trip) }
    }
}

extension String {
    /// nil for empty/whitespace-only strings.
    nonisolated var nonBlankOrNil: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}

// MARK: - Shared booking UI pieces

/// Confirmation code that copies on tap (with haptic + toast).
struct CopyableCodeChip: View {
    let code: String
    var compact = false
    @Environment(AppState.self) private var appState
    @State private var copied = 0

    var body: some View {
        Button {
            UIPasteboard.general.string = code
            copied += 1
            appState.show(String(localized: "Copied \(code)"), symbol: "doc.on.doc.fill")
        } label: {
            HStack(spacing: 6) {
                if !compact { Text("Code").font(.caption2.weight(.semibold)).foregroundStyle(.secondary) }
                Text(code).font(.subheadline.weight(.bold)).monospaced().textSelection(.enabled)
                Image(systemName: "doc.on.doc").font(.caption)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .foregroundStyle(Lune.lagoon)
            .background(Lune.lagoon.opacity(0.12), in: .capsule)
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.success, trigger: copied)
        .accessibilityLabel(Text("Confirmation code \(code.map(String.init).joined(separator: " "))"))
        .accessibilityHint(Text("Copies the code"))
    }
}

/// Five-step pipeline indicator (Idea → Confirmed); cancelled shows as a red bar.
struct BookingPipelineBar: View {
    let status: BookingStatus

    var body: some View {
        let index = BookingLinker.pipeline.firstIndex(of: status) ?? -1
        HStack(spacing: 3) {
            ForEach(Array(BookingLinker.pipeline.enumerated()), id: \.offset) { i, _ in
                Capsule()
                    .fill(status == .cancelled ? Lune.danger.opacity(0.35) : (i <= index ? status.color : Color.primary.opacity(0.08)))
                    .frame(height: 4)
            }
        }
        .animation(.spring(duration: 0.35), value: status)
        .accessibilityElement()
        .accessibilityLabel(Text("Booking progress"))
        .accessibilityValue(Text(status.label))
    }
}

/// Asks for the confirmation code before marking something as confirmed.
struct ConfirmBookingSheet: View {
    let title: String
    var initialCode: String = ""
    let onConfirm: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. ABC123", text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.title3.monospaced().weight(.semibold))
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit(confirm)
                } header: {
                    Text("Confirmation code")
                } footer: {
                    Text("Find it in the provider's confirmation email or app. An opened checkout isn't a booking until you have a code.")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Confirm", action: confirm).disabled(code.nonBlankOrNil == nil)
                }
            }
            .onAppear {
                code = initialCode
                focused = true
            }
        }
        .presentationDetents([.medium])
    }

    private func confirm() {
        guard let value = code.nonBlankOrNil else { return }
        onConfirm(value)
        dismiss()
    }
}
