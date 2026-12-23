import SwiftData
import SwiftUI

/// Booking checkout for an offer. The price is always re-checked with the provider first (`checkout/prepare`); the user
/// sees the refreshed price and conditions and confirms that exact amount. In-app bookings (Duffel, test mode today)
/// need passenger details; every other provider opens its own page and the item is marked "Booking…" — never
/// "Confirmed" — until the confirmation is imported.
struct CheckoutSheet: View {
    let offerID: String
    let trip: Trip
    var eventID: UUID? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @State private var phase: Phase = .loading
    @State private var quote: Quote?
    @State private var passengers: [PassengerForm] = []
    @State private var notice: String?
    @State private var error: String?
    @State private var working = false
    @State private var safari: IdentifiedURL?
    @State private var showPassengerErrors = false
    /// One key per confirmation attempt: a repeated tap or network retry reuses it, so the server books once.
    @State private var attemptKey = UUID().uuidString

    enum Phase: Equatable { case loading, ready, needsSignIn, notSynced, failed, booked(String?), inProgress, unresolved(String) }

    struct Quote: Equatable {
        let json: JSON
        var quoteID: String { json["quote_id"]?.string ?? "" }
        var mode: String { json["mode"]?.string ?? "provider_link" }
        var url: URL? { json["url"]?.url }
        var price: Double? { json["price_total"]?.number }
        var currency: String? { json["currency"]?.string }
        var oldPrice: Double? { json["old_price"]?.number }
        var changed: Bool { json["price_changed"]?.bool == true }
        var checkedAt: Date? { json["checked_at"]?.date }
        var validUntil: Date? { json["valid_until"]?.date }
        var testMode: Bool { json["test_mode"]?.bool == true }
        var requiresPassengers: Bool { json["requires_passengers"]?.bool == true }
        var passengerIDs: [String?] { json["passenger_ids"]?.array.map(\.string) ?? [] }
        /// A hotel needs only the lead guest's name and contact; a flight needs every passenger as on the passport.
        var guestsOnly: Bool { json["passenger_kind"]?.string == "guest" }
        var isLiteAPI: Bool { json["provider"]?.string == "liteapi" }
        var message: String? { json["message"]?.string }
        var refundable: Bool? { json["cancellation"]?["refundable"]?.bool }
        var refundPenalty: Double? { json["cancellation"]?["refund_penalty"]?.number }
        var changeable: Bool? { json["cancellation"]?["changeable"]?.bool }
        var changePenalty: Double? { json["cancellation"]?["change_penalty"]?.number }
        var penaltyCurrency: String? { json["cancellation"]?["penalty_currency"]?.string ?? currency }
        var freeCancellation: Bool? { json["cancellation"]?["free_cancellation"]?.bool }
        var checkedBags: Int? { json["inclusions"]?["baggage"]?["checked"]?.int }
        var carryOn: Int? { json["inclusions"]?["baggage"]?["carry_on"]?.int }
        var board: String? { json["inclusions"]?["board"]?.string }
        /// The server rejects confirmations of price checks older than 20 minutes or past the provider's expiry.
        var deadline: Date? {
            let twenty = checkedAt?.addingTimeInterval(20 * 60)
            switch (validUntil, twenty) {
            case let (v?, t?): return min(v, t)
            case let (v?, nil): return v
            case let (nil, t?): return t
            default: return nil
            }
        }
        var expectedTotal: String {
            guard let price else { return "0" }
            return price.rounded() == price ? String(Int(price)) : String(format: "%.2f", price)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Lune.Space.l) {
                    content
                }
                .padding(Lune.Space.l)
            }
            .luneScreenBackground()
            .navigationTitle("Checkout")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isDone ? "Done" : "Cancel") { dismiss() }
                }
            }
            .task { await prepare() }
            .sheet(item: $safari, onDismiss: { if phase == .inProgress { Task { await SyncEngine.shared.sync(context) } } }) {
                AssistantSafariView(url: $0.url).ignoresSafeArea()
            }
        }
        .interactiveDismissDisabled(working)
    }

    private var isDone: Bool {
        if case .booked = phase { return true }
        return phase == .inProgress
    }

    @ViewBuilder private var content: some View {
        switch phase {
        case .loading:
            VStack(spacing: 14) {
                ProgressView().controlSize(.large)
                Text("Checking the latest price with the provider…").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 260)
        case .needsSignIn:
            EmptyStateView(symbol: "person.crop.circle.badge.exclamationmark", title: "Sign in to book",
                           message: "Booking re-checks prices with providers through your TripLune account. Connect to your server and sign in from Profile.",
                           actionTitle: "Open Profile") {
                dismiss()
                appState.tab = .profile
            }
        case .notSynced:
            EmptyStateView(symbol: "icloud.slash", title: "Sync this trip first",
                           message: "“\(trip.title)” only exists on this iPhone so far. Once it syncs to your TripLune account you can book for it.",
                           actionTitle: "Sync now") {
                Task { await prepare() }
            }
        case .failed:
            EmptyStateView(symbol: "exclamationmark.triangle", title: "Couldn't check the price",
                           message: LocalizedStringKey(error ?? String(localized: "Please try again in a moment.")),
                           actionTitle: "Try again") {
                Task { await prepare() }
            }
        case .booked(let code):
            bookedView(code: code)
        case .unresolved(let message):
            EmptyStateView(symbol: "questionmark.circle", title: "Booking not confirmed yet",
                           message: LocalizedStringKey(message), actionTitle: "Done") { dismiss() }
        case .inProgress:
            inProgressView
        case .ready:
            if let quote { readyView(quote) }
        }
    }

    // MARK: Ready

    @ViewBuilder private func readyView(_ q: Quote) -> some View {
        if q.testMode {
            Label(q.guestsOnly ? "Test mode — this creates a test booking. The hotel isn't reserved and nothing is charged."
                               : "Test mode — this creates a test booking. No ticket is issued and nothing is charged.",
                  systemImage: "testtube.2")
                .font(.footnote.weight(.semibold)).foregroundStyle(Lune.warning)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Lune.warning.opacity(0.12), in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
        }
        if let notice {
            Label(notice, systemImage: "arrow.triangle.2.circlepath").font(.footnote.weight(.semibold)).foregroundStyle(Lune.coral)
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Lune.coral.opacity(0.12), in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
        }
        priceCard(q)
        conditions(q)
        if q.mode == "in_app" {
            if q.requiresPassengers { passengerSection(q) }
            confirmSection(q)
        } else if q.mode == "provider_unavailable" {
            Label("In-app booking isn't available for this offer right now. You can still keep it in your trip and book later.",
                  systemImage: "info.circle")
                .font(.subheadline).foregroundStyle(.secondary)
        } else {
            providerLinkSection(q)
        }
        if let error {
            Label(error, systemImage: "xmark.octagon.fill").font(.footnote).foregroundStyle(Lune.danger)
        }
    }

    private func priceCard(_ q: Quote) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(trip.title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(q.changed ? "Price changed" : "Current price").font(.subheadline.weight(.semibold))
                        .foregroundStyle(q.changed ? Lune.coral : .secondary)
                    if let price = q.price {
                        Text(AIFormat.money(price, q.currency)).font(.display(40)).monospacedDigit()
                            .foregroundStyle(q.changed ? Lune.coral : .primary)
                            .contentTransition(.numericText())
                    } else {
                        Text("Shown on the provider's site").font(.title3.weight(.semibold))
                    }
                    if q.changed, let old = q.oldPrice {
                        Text("Was \(AIFormat.money(old, q.currency))").font(.subheadline).strikethrough().foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            HStack {
                if q.price != nil { VerificationBadge(verification: .live, checkedAt: q.checkedAt) }
                if let checked = q.checkedAt {
                    Text("Checked \(checked.formatted(date: .omitted, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let deadline = q.deadline, q.price != nil { ValidityCountdown(deadline: deadline) }
            }
            if let m = q.message { Text(m).font(.caption).foregroundStyle(.secondary) }
        }
        .padding(Lune.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.l, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Lune.Radius.l, style: .continuous).strokeBorder(q.changed ? Lune.coral.opacity(0.6) : .clear, lineWidth: 2))
        .accessibilityElement(children: .combine)
    }

    private struct ConditionRow: Identifiable {
        let text: String
        let symbol: String
        let tint: Color
        var id: String { text }
    }

    private func conditionRows(_ q: Quote) -> [ConditionRow] {
        var rows: [ConditionRow] = []
        if let r = q.refundable {
            let text: String
            if r, let fee = q.refundPenalty, fee > 0 {
                text = String(localized: "Refundable, \(AIFormat.money(fee, q.penaltyCurrency)) fee")
            } else {
                text = r ? String(localized: "Refundable") : String(localized: "Non-refundable")
            }
            rows.append(ConditionRow(text: text, symbol: r ? "arrow.uturn.backward" : "nosign", tint: r ? Lune.lagoon : .secondary))
        }
        if let c = q.changeable {
            let text: String
            if c, let fee = q.changePenalty, fee > 0 {
                text = String(localized: "Changes allowed, \(AIFormat.money(fee, q.penaltyCurrency)) fee")
            } else {
                text = c ? String(localized: "Changes allowed") : String(localized: "No changes")
            }
            rows.append(ConditionRow(text: text, symbol: "arrow.left.arrow.right", tint: c ? Lune.lagoon : .secondary))
        }
        if let f = q.freeCancellation {
            rows.append(ConditionRow(text: f ? String(localized: "Free cancellation") : String(localized: "No free cancellation"),
                                     symbol: "checkmark.shield", tint: f ? Lune.lagoon : .secondary))
        }
        if let bags = q.checkedBags {
            rows.append(ConditionRow(text: bags > 0 ? String(localized: "\(bags) checked bag included") : String(localized: "No checked bag"),
                                     symbol: "suitcase.rolling", tint: bags > 0 ? Lune.lagoon : Lune.warning))
        }
        if let carry = q.carryOn, carry > 0 {
            rows.append(ConditionRow(text: String(localized: "Cabin bag included"), symbol: "bag", tint: Lune.lagoon))
        }
        if let board = q.board, !board.isEmpty {
            rows.append(ConditionRow(text: board, symbol: "fork.knife", tint: .secondary))
        }
        return rows
    }

    @ViewBuilder private func conditions(_ q: Quote) -> some View {
        let rows = conditionRows(q)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Conditions").font(.luneHeadline)
                ForEach(rows) { row in
                    Label { Text(row.text) } icon: { Image(systemName: row.symbol).foregroundStyle(row.tint) }.font(.subheadline)
                }
                Text("From the provider's latest offer. The provider's terms apply.").font(.caption2).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .luneCard()
        }
    }

    // MARK: Passengers

    private func passengerSection(_ q: Quote) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if q.guestsOnly {
                Text("Lead guest").font(.luneHeadline)
                Text("Name and contact for the reservation. Sent only to the hotel's booking system.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text(passengers.count == 1 ? "Passenger" : "Passengers").font(.luneHeadline)
                Text("Exactly as on the passport. Sent only to the airline's booking system.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach($passengers) { $p in
                PassengerFormView(form: $p, index: passengers.firstIndex { $0.id == p.id } ?? 0, total: passengers.count,
                                  showErrors: showPassengerErrors)
            }
        }
    }

    private func confirmSection(_ q: Quote) -> some View {
        let expired = q.deadline.map { $0 < .now } ?? false
        return VStack(spacing: 10) {
            if expired {
                Button { Task { await prepare(keepPassengers: true) } } label: { Label("Check the price again", systemImage: "arrow.clockwise") }
                    .buttonStyle(.lunePrimary(Lune.coral))
            } else if let price = q.price {
                Button {
                    Task { await confirmInApp(q) }
                } label: {
                    HStack {
                        if working { ProgressView().tint(.white) }
                        Text("Confirm and book for \(AIFormat.money(price, q.currency))")
                    }
                }
                .buttonStyle(.lunePrimary)
                .disabled(working)
                .accessibilityHint(Text(q.testMode ? "Creates a test booking" : "Books and charges this amount"))
            }
            Text(q.isLiteAPI
                 ? (q.testMode ? "Test booking in LiteAPI's sandbox." : "You're booking the hotel through LiteAPI. TripLune never stores card details.")
                 : (q.testMode ? "Test booking through Duffel's sandbox." : "You're booking directly with the airline through Duffel. TripLune never stores card details."))
                .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
    }

    // MARK: Provider link

    @ViewBuilder private func providerLinkSection(_ q: Quote) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let url = q.url {
                Text("You'll finish booking on \(url.host() ?? String(localized: "the provider's site")). TripLune marks this item as “Booking…” — not confirmed — until you import the confirmation email.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button {
                    Task { await openProvider(q, url: url) }
                } label: {
                    HStack {
                        if working { ProgressView().tint(.white) }
                        Label("Continue on \(url.host()?.replacingOccurrences(of: "www.", with: "") ?? String(localized: "provider"))",
                              systemImage: "arrow.up.right.square")
                    }
                }
                .buttonStyle(.lunePrimary)
                .disabled(working)
            } else {
                Label("This provider doesn't offer a booking page through TripLune yet. Keep the option in your trip and book directly with them.",
                      systemImage: "info.circle")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Done states

    private func bookedView(code: String?) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 64)).foregroundStyle(Lune.lagoon)
                .symbolEffect(.bounce, value: code)
            Text(quote?.testMode == true ? "Test booking confirmed" : "Booking confirmed").font(.luneTitle2)
            if let code {
                VStack(spacing: 4) {
                    Text("Booking reference").font(.caption).foregroundStyle(.secondary)
                    Text(code).font(.system(.title, design: .monospaced).weight(.bold)).textSelection(.enabled)
                }
            }
            Text("It's in “\(trip.title)” with the booking reference. Keep the airline's email for check-in.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Open trip") {
                dismiss()
                appState.openTrip(trip.id)
            }
            .buttonStyle(.lunePrimary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 30)
    }

    private var inProgressView: some View {
        VStack(spacing: 16) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill").font(.system(size: 60)).foregroundStyle(Lune.warning)
            Text("Booking in progress").font(.luneTitle2)
            Text("Finish the purchase on the provider's site. When the confirmation email arrives, import it in the trip's Bookings to mark this item as confirmed.")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let url = quote?.url {
                Button("Reopen provider page") { safari = IdentifiedURL(url: url) }.buttonStyle(.luneQuiet)
            }
            Button("Done") { dismiss() }.buttonStyle(.lunePrimary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 30)
    }

    // MARK: Actions

    private func prepare(keepPassengers: Bool = false) async {
        guard AssistantAPI.isReady else { phase = .needsSignIn; return }
        let previous = quote?.price
        phase = quote == nil ? .loading : phase
        error = nil
        // The trip (and the item, when given) must exist on the server before it can be booked.
        let event = eventID.flatMap { id in trip.events.first { $0.id == id } }
        if trip.remoteVersion == 0 || (event.map { $0.remoteVersion == 0 } ?? false) { await SyncEngine.shared.sync(context) }
        guard trip.remoteVersion > 0 else { phase = .notSynced; return }
        do {
            let json = try await AssistantAPI.prepareCheckout(offerID: offerID, tripID: trip.id, eventID: syncedEventID)
            let q = Quote(json: json)
            if let previous, let now = q.price, previous != now {
                notice = String(localized: "The price changed to \(AIFormat.money(now, q.currency)). Review it before confirming.")
            }
            withAnimation(.snappy) { quote = q }
            if q.requiresPassengers && (!keepPassengers || passengers.isEmpty) { await setUpPassengers(q) }
            phase = .ready
        } catch {
            self.error = AssistantRunner.describe(error)
            phase = quote == nil ? .failed : .ready
        }
    }

    private func setUpPassengers(_ q: Quote) async {
        let ids = q.passengerIDs.isEmpty ? [nil] : q.passengerIDs
        let profile = Store.profile(in: context)
        var email: String?
        if let me = try? await AssistantAPI.me() { email = me["email"]?.string }
        let others = trip.liveTravelers.filter { !$0.isMe && !$0.isChild }
        passengers = ids.enumerated().map { i, id in
            var form = PassengerForm(passengerID: id)
            form.isGuest = q.guestsOnly
            let name = i == 0 ? profile.displayName : (others.indices.contains(i - 1) ? others[i - 1].name : "")
            let parts = name.split(separator: " ", maxSplits: 1).map(String.init)
            form.givenName = parts.first ?? ""
            form.familyName = parts.count > 1 ? parts[1] : ""
            if i == 0 { form.email = email ?? "" }
            return form
        }
    }

    private func confirmInApp(_ q: Quote) async {
        if q.requiresPassengers, passengers.contains(where: { !$0.isValid }) {
            showPassengerErrors = true
            error = String(localized: "Check the passenger details highlighted above.")
            return
        }
        working = true
        error = nil
        defer { working = false }
        do {
            let res = try await AssistantAPI.confirmCheckout(quoteID: q.quoteID, tripID: trip.id, eventID: syncedEventID,
                                                             expectedTotal: q.expectedTotal, currency: q.currency ?? "",
                                                             passengers: passengers.map(\.json), idempotencyKey: attemptKey)
            let code = res["booking"]?["confirmation_code"]?.string
            await SyncEngine.shared.sync(context)
            phase = .booked(code)
            appState.show(code.map { String(localized: "Booked · \($0)") } ?? String(localized: "Booked"), symbol: "checkmark.seal.fill")
        } catch APIError.bookingUnresolved(let message) {
            // The provider may have booked it: never retry automatically.
            phase = .unresolved(message)
        } catch APIError.conflict(let message) {
            // Price changed or the check expired: fetch the new price and ask again (a new attempt).
            notice = message
            attemptKey = UUID().uuidString
            await prepare(keepPassengers: true)
        } catch {
            attemptKey = UUID().uuidString  // refused by the provider: a later confirmation is a new attempt
            self.error = AssistantRunner.describe(error)
        }
    }

    private func openProvider(_ q: Quote, url: URL) async {
        working = true
        defer { working = false }
        do {
            _ = try await AssistantAPI.confirmCheckout(quoteID: q.quoteID, tripID: trip.id, eventID: syncedEventID,
                                                       expectedTotal: q.expectedTotal, currency: q.currency ?? trip.currency,
                                                       passengers: [])
        } catch APIError.conflict(let message) {
            notice = message
            await prepare()
            return
        } catch {
            // Tracking failed, but the user can still continue to the provider.
            self.error = AssistantRunner.describe(error)
        }
        if let id = eventID, let event = trip.events.first(where: { $0.id == id }), event.status != .confirmed {
            event.status = .in_progress
            context.saveQuietly()
            SyncEngine.shared.schedule(context)
        }
        phase = .inProgress
        safari = IdentifiedURL(url: url)
    }

    private var syncedEventID: UUID? {
        guard let id = eventID, let e = trip.events.first(where: { $0.id == id }), e.remoteVersion > 0 else { return nil }
        return id
    }
}

// MARK: - Validity countdown

private struct ValidityCountdown: View {
    let deadline: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let remaining = max(0, Int(deadline.timeIntervalSince(ctx.date)))
            Label {
                Text(remaining > 0 ? "Valid for \(remaining / 60):\(String(format: "%02d", remaining % 60))" : "Expired")
                    .monospacedDigit()
            } icon: {
                Image(systemName: remaining > 0 ? "timer" : "exclamationmark.circle")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(remaining > 120 ? Color.secondary : (remaining > 0 ? Lune.warning : Lune.danger))
            .accessibilityLabel(Text(remaining > 0 ? "Price valid for \(remaining / 60) minutes" : "Price check expired"))
        }
    }
}

// MARK: - Passenger form

struct PassengerForm: Identifiable, Equatable {
    let id = UUID()
    var passengerID: String?
    /// Hotel lead guest: no passport fields (title, birth date, gender) are asked or sent.
    var isGuest = false
    var title = "mr"
    var givenName = ""
    var familyName = ""
    var bornOn = Calendar.current.date(byAdding: .year, value: -30, to: .now) ?? .now
    var gender = "f"
    var email = ""
    var phone = "+"

    var normalizedPhone: String { "+" + phone.filter(\.isNumber) }
    var nameValid: Bool {
        let g = givenName.trimmingCharacters(in: .whitespaces), f = familyName.trimmingCharacters(in: .whitespaces)
        return !g.isEmpty && !f.isEmpty && g.count <= 60 && f.count <= 60
    }
    var emailValid: Bool { email.contains("@") && email.contains(".") && email.count <= 200 }
    var phoneValid: Bool { (7...16).contains(normalizedPhone.count) }
    var birthValid: Bool { bornOn < .now }
    var isValid: Bool { nameValid && emailValid && phoneValid && (isGuest || birthValid) }

    /// Backend `PassengerBody`.
    var json: JSON {
        var o: [String: JSON] = [
            "given_name": .string(givenName.trimmingCharacters(in: .whitespaces)),
            "family_name": .string(familyName.trimmingCharacters(in: .whitespaces)),
            "email": .string(email.trimmingCharacters(in: .whitespaces)), "phone_number": .string(normalizedPhone),
        ]
        if !isGuest {
            o["born_on"] = .string(ISO8601.day(bornOn)); o["gender"] = .string(gender); o["title"] = .string(title)
        }
        if let passengerID { o["id"] = .string(passengerID) }
        return .object(o)
    }
}

private struct PassengerFormView: View {
    @Binding var form: PassengerForm
    let index: Int
    let total: Int
    let showErrors: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if total > 1 { Text("Passenger \(index + 1)").font(.subheadline.weight(.semibold)) }
            if !form.isGuest {
                Picker("Title", selection: $form.title) {
                    Text("Mr").tag("mr"); Text("Ms").tag("ms"); Text("Mrs").tag("mrs"); Text("Miss").tag("miss"); Text("Dr").tag("dr")
                }
                .pickerStyle(.segmented)
            }
            field("Given names", text: $form.givenName, invalid: showErrors && form.givenName.trimmingCharacters(in: .whitespaces).isEmpty)
                .textContentType(.givenName)
            field("Surname", text: $form.familyName, invalid: showErrors && form.familyName.trimmingCharacters(in: .whitespaces).isEmpty)
                .textContentType(.familyName)
            if !form.isGuest {
                DatePicker("Date of birth", selection: $form.bornOn, in: ...Date.now, displayedComponents: .date)
                Picker("Gender on passport", selection: $form.gender) {
                    Text("Female").tag("f"); Text("Male").tag("m")
                }
            }
            field("Email", text: $form.email, invalid: showErrors && !form.emailValid)
                .textContentType(.emailAddress).keyboardType(.emailAddress).textInputAutocapitalization(.never)
            field("Phone (with country code, e.g. +44…)", text: $form.phone, invalid: showErrors && !form.phoneValid)
                .textContentType(.telephoneNumber).keyboardType(.phonePad)
        }
        .padding(Lune.Space.l)
        .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.l, style: .continuous))
    }

    private func field(_ label: LocalizedStringKey, text: Binding<String>, invalid: Bool) -> some View {
        TextField(label, text: text)
            .autocorrectionDisabled()
            .padding(12)
            .background(Color.primary.opacity(0.05), in: .rect(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(invalid ? Lune.danger : .clear))
            .accessibilityValue(invalid ? Text("Needs attention") : Text(""))
    }
}
