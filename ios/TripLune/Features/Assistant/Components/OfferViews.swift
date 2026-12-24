import SwiftData
import SwiftUI

// MARK: - Actions on an offer

/// "Add to trip" + "Book…" for a priced offer, or "Check prices on <provider>" for a search link.
/// Booking always goes through `CheckoutSheet`, which re-checks the price before anything is confirmed.
struct OfferActionButtons: View {
    let offer: AIOffer
    var compact = false
    @Environment(\.aiContext) private var ctx
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL
    @State private var picking: Purpose?
    @State private var checkout: CheckoutTarget?
    @State private var browsing: LivePriceRequest?
    @State private var added = false

    enum Purpose: String, Identifiable { case add, book; var id: String { rawValue } }
    struct CheckoutTarget: Identifiable {
        let trip: Trip
        let eventID: UUID?
        var id: UUID { trip.id }
    }

    var body: some View {
        Group {
            if offer.isLinkOnly {
                if let url = offer.url {
                    Button {
                        if LivePriceRequest.supports(offer) {
                            browsing = LivePriceRequest(url: url, offer: offer, tripID: ctx.contextTripID)
                        } else {
                            openURL(url)
                        }
                    } label: {
                        Label("Live prices on \(offer.providerName ?? String(localized: "provider"))", systemImage: "eye")
                            .frame(maxWidth: compact ? nil : .infinity)
                    }
                    .buttonStyle(.luneQuiet)
                    .accessibilityHint(Text("Opens the site in TripLune and reads the prices it shows."))
                }
            } else {
                HStack(spacing: 10) {
                    Button {
                        picking = .add
                    } label: {
                        Label(added ? "Added" : "Add to trip", systemImage: added ? "checkmark" : "plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.luneQuiet)
                    .disabled(added)
                    if offer.offerID != nil {
                        Button {
                            picking = .book
                        } label: {
                            Label(bookTitle, systemImage: "creditcard").frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.luneProminent)
                        .accessibilityHint(Text("Re-checks the price before you confirm anything."))
                    }
                }
                .sensoryFeedback(.success, trigger: added)
            }
        }
        .sheet(item: $picking) { purpose in
            AITripPickerSheet(preferredID: ctx.contextTripID, title: purpose == .add ? "Add to which trip?" : "Book for which trip?") { trip in
                handle(purpose, trip: trip)
            }
        }
        .sheet(item: $checkout) { target in
            CheckoutSheet(offerID: offer.offerID ?? "", trip: target.trip, eventID: target.eventID)
        }
        .sheet(item: $browsing) { LivePriceBrowser(request: $0) }
    }

    private var bookTitle: LocalizedStringKey {
        offer.isBookableInApp ? "Book…" : "Book on \(offer.providerName ?? String(localized: "site"))…"
    }

    private func handle(_ purpose: Purpose, trip: Trip) {
        let existing = trip.liveEvents.first { $0.offerID != nil && $0.offerID == offer.offerID }
        var event = existing
        if event == nil {
            switch offer.category {
            case "flight": event = AssistantTripWriter.addFlight(offer, to: trip, context: context).first
            case "stay": event = AssistantTripWriter.addStay(offer, to: trip, context: context)
            case "transport": event = AssistantTripWriter.addTransport(offer, to: trip, context: context)
            default:
                let day = offer.travelDate.flatMap(ISO8601.parse)
                event = AssistantTripWriter.addExperience(offer, to: trip, onDay: day, context: context)
            }
        }
        added = true
        switch purpose {
        case .add:
            appState.show(existing == nil ? String(localized: "Added to \(trip.title)") : String(localized: "Already in \(trip.title)"))
        case .book:
            // Present after the picker sheet has gone.
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                checkout = CheckoutTarget(trip: trip, eventID: event?.id)
            }
        }
    }
}

/// Buttons for a group of search links (Google Flights, Skyscanner, Booking.com, Airbnb…). Each opens the site inside
/// TripLune, where the prices it shows are read into comparable cards ("Check live prices").
struct LinkOnlyOffers: View {
    let offers: [AIOffer]
    @Environment(\.openURL) private var openURL
    @Environment(\.aiContext) private var ctx
    @State private var browsing: LivePriceRequest?

    var body: some View {
        if !offers.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Label("Live prices on other sites", systemImage: "eye").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text("Opens each site in TripLune with your dates and reads the prices it shows.")
                    .font(.caption2).foregroundStyle(.tertiary)
                FlowLayout(spacing: 8) {
                    ForEach(offers) { o in
                        if let url = o.url {
                            Button {
                                if LivePriceRequest.supports(o) {
                                    browsing = LivePriceRequest(url: url, offer: o, tripID: ctx.contextTripID)
                                } else {
                                    openURL(url)
                                }
                            } label: {
                                Label(o.providerName ?? String(localized: "provider"), systemImage: "eye")
                                    .font(.footnote.weight(.semibold))
                            }
                            .buttonStyle(.luneQuiet)
                            .accessibilityLabel(Text("Live prices on \(o.providerName ?? String(localized: "provider"))"))
                        }
                    }
                }
            }
            .sheet(item: $browsing) { LivePriceBrowser(request: $0) }
        }
    }
}

// MARK: - Flight card

struct FlightOfferCard: View {
    let offer: AIOffer
    var party: Int? = nil
    var showActions = true
    @State private var showWhy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(offer.airline ?? offer.title).font(.headline).lineLimit(1)
                    if !offer.badges.isEmpty {
                        // Wrap whole tags onto a new line rather than breaking a word inside a tag.
                        FlowLayout(spacing: 6) {
                            ForEach(Array(offer.badges.prefix(3).enumerated()), id: \.offset) { i, b in
                                Pill(text: LocalizedStringKey(b), tint: i == 0 ? Lune.coral : Lune.accent, filled: i == 0)
                            }
                        }
                    }
                }
                Spacer(minLength: 8)
                AIPrice(amount: offer.priceTotal, currency: offer.currency, basis: priceBasis)
            }

            ForEach(Array(offer.slices.enumerated()), id: \.offset) { _, slice in SliceRow(slice: slice) }

            FlowLayout(spacing: 6) {
                if let checked = offer.checkedBags {
                    fact(checked > 0 ? "\(checked) checked bag" : "No checked bag", "suitcase.rolling.fill", checked > 0 ? Lune.lagoon : Lune.warning)
                }
                if let carry = offer.carryOnBags, carry > 0 { fact("Cabin bag", "bag.fill", Lune.lagoon) }
                if let refundable = offer.refundable {
                    if refundable, let p = offer.refundPenalty, p > 0 {
                        fact("Refundable (\(AIFormat.money(p, offer.penaltyCurrency)) fee)", "arrow.uturn.backward", Lune.accent)
                    } else {
                        fact(refundable ? "Refundable" : "Non-refundable", refundable ? "arrow.uturn.backward" : "nosign", refundable ? Lune.lagoon : .secondary)
                    }
                }
                if offer.changeable == true {
                    if let p = offer.changePenalty, p > 0 {
                        fact("Changes \(AIFormat.money(p, offer.penaltyCurrency))", "arrow.left.arrow.right", .secondary)
                    } else {
                        fact("Free changes", "arrow.left.arrow.right", Lune.lagoon)
                    }
                }
                if let kg = offer.emissionsKg { fact("\(Int(kg)) kg CO₂", "leaf.fill", .secondary) }
            }

            if let tc = offer.totalCost, let extra = tc.transfersEstimate, extra > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "function").foregroundStyle(Lune.gold).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("≈ \(AIFormat.money(tc.totalEstimate, offer.currency)) door to door")
                            .font(.subheadline.weight(.semibold))
                        Text("Includes an estimated \(AIFormat.money(extra, "EUR")) for airport transfers\(tc.transferMinutes.map { " (~\(AIFormat.duration($0)))" } ?? "") — estimate, not a quote.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Lune.gold.opacity(0.1), in: .rect(cornerRadius: 12, style: .continuous))
                .accessibilityElement(children: .combine)
            }

            if !offer.pros.isEmpty || !offer.cons.isEmpty {
                DisclosureGroup(isExpanded: $showWhy) {
                    ProsCons(pros: offer.pros, cons: offer.cons).padding(.top, 6)
                } label: {
                    Text("Trade-offs").font(.subheadline.weight(.semibold))
                }
                .tint(.primary)
            }

            HStack {
                AIProvenance(provider: offer.providerName, verification: offer.verification, freshness: offer.freshness,
                             checkedAt: offer.checkedAt)
                Spacer()
                if offer.isTestMode { Pill(text: "Test mode", systemImage: "testtube.2", tint: Lune.warning) }
            }
            if showActions { OfferActionButtons(offer: offer) }
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground).opacity(0.6), in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Lune.Radius.m, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }

    private var priceBasis: String? {
        guard offer.priceTotal != nil else { return nil }
        if let pp = offer.perPerson, let party = offer.json["party_size"]?.int ?? party, party > 1 {
            return String(localized: "total · \(AIFormat.money(pp, offer.currency)) pp")
        }
        return String(localized: "total")
    }

    private func fact(_ text: LocalizedStringKey, _ symbol: String, _ tint: Color) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption.weight(.medium))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .foregroundStyle(tint)
            .background(tint.opacity(0.1), in: .capsule)
    }
}

struct SliceRow: View {
    let slice: AIFlightSlice

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(slice.departure.map(AIFormat.time) ?? "—").font(.title3.weight(.semibold)).monospacedDigit()
                Text(slice.origin ?? "").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            VStack(spacing: 3) {
                if let m = slice.durationMinutes { Text(AIFormat.duration(m)).font(.caption2).foregroundStyle(.secondary) }
                ZStack {
                    Capsule().fill(Color.primary.opacity(0.15)).frame(height: 2)
                    HStack(spacing: 10) {
                        ForEach(0..<min(slice.stops ?? 0, 3), id: \.self) { _ in
                            Circle().fill(Lune.warning).frame(width: 6, height: 6)
                        }
                    }
                    Image(systemName: "airplane").font(.caption2).foregroundStyle(EventKind.flight.color)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                Text(stopsText).font(.caption2.weight(.semibold)).foregroundStyle((slice.stops ?? 0) == 0 ? Lune.lagoon : Lune.warning)
            }
            .frame(maxWidth: .infinity)
            VStack(alignment: .trailing, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(slice.arrival.map(AIFormat.time) ?? "—").font(.title3.weight(.semibold)).monospacedDigit()
                    if let shift = slice.dayShift, shift > 0 {
                        Text("+\(shift)").font(.caption2.weight(.bold)).foregroundStyle(Lune.warning)
                    }
                }
                Text(slice.destination ?? "").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    private var stopsText: String {
        guard let stops = slice.stops else { return "" }
        if stops == 0 { return String(localized: "Direct") }
        let via = slice.segments.dropFirst().compactMap(\.origin).joined(separator: ", ")
        return stops == 1 ? String(localized: "1 stop\(via.isEmpty ? "" : " · \(via)")") : String(localized: "\(stops) stops")
    }

    private var accessibilityText: String {
        var parts = [String(localized: "From \(slice.originName ?? slice.origin ?? "") to \(slice.destinationName ?? slice.destination ?? "")")]
        if let d = slice.departure { parts.append(String(localized: "departs \(AIFormat.time(d))")) }
        if let a = slice.arrival { parts.append(String(localized: "arrives \(AIFormat.time(a))")) }
        if let m = slice.durationMinutes { parts.append(AIFormat.duration(m)) }
        if !stopsText.isEmpty { parts.append(stopsText) }
        return parts.joined(separator: ", ")
    }
}

struct ProsCons: View {
    let pros: [String]
    let cons: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(pros, id: \.self) { p in
                Label { Text(p) } icon: { Image(systemName: "plus.circle.fill").foregroundStyle(Lune.lagoon) }.font(.caption)
            }
            ForEach(cons, id: \.self) { c in
                Label { Text(c) } icon: { Image(systemName: "minus.circle.fill").foregroundStyle(Lune.warning) }.font(.caption)
            }
        }
    }
}

// MARK: - flight_comparison

struct FlightComparisonComponent: View {
    let component: AIComponent
    @State private var sort: Sort = .score
    @State private var directOnly = false
    @State private var showAll = false

    enum Sort: String, CaseIterable, Identifiable {
        case score, price, duration, departure
        var id: String { rawValue }
        var label: LocalizedStringKey {
            switch self { case .score: "Best value"; case .price: "Cheapest"; case .duration: "Fastest"; case .departure: "Departure" }
        }
    }

    private var offers: [AIOffer] { component.items(kind: "offer").map(AIOffer.init) }
    private var priced: [AIOffer] { offers.filter { !$0.isLinkOnly } }
    private var links: [AIOffer] { offers.filter(\.isLinkOnly) }

    private var shown: [AIOffer] {
        var list = priced
        if directOnly { list = list.filter { $0.maxStops == 0 } }
        switch sort {
        case .score: list.sort { ($0.score ?? -1) > ($1.score ?? -1) }
        case .price: list.sort { ($0.priceTotal ?? .infinity) < ($1.priceTotal ?? .infinity) }
        case .duration: list.sort { ($0.totalMinutes ?? .max) < ($1.totalMinutes ?? .max) }
        case .departure: list.sort { ($0.firstDeparture ?? "~") < ($1.firstDeparture ?? "~") }
        }
        return list
    }

    var body: some View {
        AICard(title: component.title ?? String(localized: "Flights"), subtitle: subtitle, symbol: "airplane", tint: EventKind.flight.color) {
            if !priced.isEmpty {
                HStack(spacing: 8) {
                    Menu {
                        Picker("Sort by", selection: $sort) {
                            ForEach(Sort.allCases) { Text($0.label).tag($0) }
                        }
                    } label: {
                        Label { Text(sort.label) } icon: { Image(systemName: "arrow.up.arrow.down") }
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(.thinMaterial, in: .capsule)
                    }
                    .accessibilityLabel(Text("Sort flights"))
                    .accessibilityValue(Text(sort.label))
                    ChoiceChip(title: "Direct only", symbol: "arrow.right", isOn: directOnly) {
                        withAnimation(.snappy) { directOnly.toggle() }
                    }
                    Spacer()
                }
                .sensoryFeedback(.selection, trigger: sort)

                if shown.isEmpty {
                    Text("No direct flights among these results.").font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(showAll ? shown : Array(shown.prefix(3))) { offer in
                    FlightOfferCard(offer: offer)
                }
                if shown.count > 3 {
                    Button(showAll ? "Show fewer" : "Show all \(shown.count) flights") {
                        withAnimation(.snappy) { showAll.toggle() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                }
            } else if !links.isEmpty {
                Text("No live flight prices are available right now. These sites can show you current fares:")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            LinkOnlyOffers(offers: links)
        }
        .animation(.snappy, value: sort)
        .animation(.snappy, value: directOnly)
    }

    private var subtitle: String? {
        let first = priced.first ?? offers.first
        guard let slice = first?.slices.first, let o = slice.origin, let d = slice.destination else {
            return priced.isEmpty ? nil : String(localized: "\(priced.count) options")
        }
        let date = slice.departure.map(AIFormat.day)
        return [String(localized: "\(o) → \(d)"), date, priced.isEmpty ? nil : String(localized: "\(priced.count) options")]
            .compactMap { $0 }.joined(separator: " · ")
    }
}
