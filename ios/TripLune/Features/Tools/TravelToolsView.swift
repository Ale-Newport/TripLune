import SwiftData
import SwiftUI

/// Travel tools for a trip (or any country): currency, phrasebook, local time, emergency numbers, official advice
/// and entry requirements, checklists and documents. Push inside a NavigationStack.
struct TravelToolsView: View {
    var trip: Trip? = nil

    @Environment(AppState.self) private var appState
    @Query private var profiles: [TravelerProfile]
    @State private var country: String?
    @State private var pickingCountry = false
    @State private var advice: TravelAdvice?

    private var profile: TravelerProfile? { profiles.first }
    private var tripCountries: [String] { ToolsCountry.codes(in: trip) }
    private var stopForCountry: Stop? {
        guard let trip else { return nil }
        let stops = trip.liveStops.filter { $0.countryCode?.uppercased() == country }
        let current = TripClock.stop(in: trip)
        return stops.first { $0.id == current?.id } ?? stops.first
    }
    private var localZone: TimeZone? {
        if let tz = stopForCountry?.timezone.flatMap(TimeZone.init(identifier:)) { return tz }
        return nil
    }
    private var homeCurrency: String { profile?.currency ?? Locale.current.currency?.identifier ?? "EUR" }
    private var localCurrency: String? { country.flatMap(ToolsCountry.currency) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Lune.Space.xl) {
                countryHeader
                if let localZone { timeCard(localZone) }
                currencyCard
                VStack(spacing: Lune.Space.s) {
                    EmergencyNumbersCard(countryCode: country, compact: true)
                    NavigationLink { EmergencyInfoView(countryCode: country, trip: trip) } label: {
                        toolRow("Emergency info", subtitle: "Your contacts, insurance and the nearest hospital", symbol: "cross.case.fill", tint: Lune.danger)
                    }
                    .buttonStyle(.pressable)
                }
                phrasebookCard
                adviceCard
                if let trip { tripToolsCard(trip) }
                NavigationLink { NotificationSettingsView() } label: {
                    toolRow("Notifications", subtitle: "Departure, check-in and rain reminders", symbol: "bell.badge.fill", tint: Lune.coral)
                }
                .buttonStyle(.pressable)
            }
            .padding(Lune.Space.l)
        }
        .luneScreenBackground()
        .navigationTitle("Travel tools")
        .sheet(isPresented: $pickingCountry) { ToolsCountryPicker(selection: $country, suggested: tripCountries) }
        .onAppear {
            if country == nil {
                country = trip.flatMap { TripClock.stop(in: $0)?.countryCode?.uppercased() } ?? tripCountries.first ?? Locale.current.region?.identifier
            }
            if let p = profile { Task { await HomeZoneResolver.shared.resolve(lat: p.homeLat, lon: p.homeLon) } }
        }
        .task(id: country) {
            guard let country else { advice = nil; return }
            advice = TravelAdviceStore.cached(country)
            if let local = localCurrency, local != homeCurrency { _ = try? await CurrencyService.shared.rates(base: local) }
        }
    }

    // MARK: Sections

    private var countryHeader: some View {
        Button { pickingCountry = true } label: {
            HStack(spacing: Lune.Space.m) {
                Text(country.map(ToolsCountry.flag) ?? "🌍").font(.system(size: 40)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(country.map(ToolsCountry.name) ?? String(localized: "Choose a country")).font(.luneTitle2).foregroundStyle(.primary)
                    Text(trip?.title ?? String(localized: "Tools for any destination")).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Text("Change").font(.subheadline.weight(.semibold))
            }
            .luneCard()
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Text("Country: \(country.map(ToolsCountry.name) ?? "")"))
        .accessibilityHint(Text("Choose another country"))
    }

    private func timeCard(_ local: TimeZone) -> some View {
        let home = HomeZoneResolver.shared.zone ?? .current
        let homeLabel: LocalizedStringKey = HomeZoneResolver.shared.zone == nil ? "This iPhone" : "At home"
        return TimelineView(.everyMinute) { ctx in
            VStack(alignment: .leading, spacing: Lune.Space.m) {
                Label("Local time", systemImage: "clock.fill").font(.luneHeadline)
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(stopForCountry?.name ?? ToolsCountry.name(country ?? "")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(TripClock.time(ctx.date, in: local)).font(.display(30)).monospacedDigit()
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(homeLabel).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(TripClock.time(ctx.date, in: home)).font(.display(30)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                Text(offsetSentence(local, home: home, at: ctx.date))
                    .font(.subheadline)
            }
            .luneCard()
            .accessibilityElement(children: .combine)
        }
    }

    private func offsetSentence(_ local: TimeZone, home: TimeZone, at date: Date) -> String {
        let place = stopForCountry?.name ?? ToolsCountry.name(country ?? "")
        let isHome = HomeZoneResolver.shared.zone != nil
        let diff = local.secondsFromGMT(for: date) - home.secondsFromGMT(for: date)
        if diff == 0 { return isHome ? String(localized: "Same time as home") : String(localized: "Same time as this iPhone") }
        let amount = TripClock.duration(TimeInterval(abs(diff)))
        switch (diff > 0, isHome) {
        case (true, true): return String(localized: "\(place) is \(amount) ahead of home")
        case (false, true): return String(localized: "\(place) is \(amount) behind home")
        case (true, false): return String(localized: "\(place) is \(amount) ahead of this iPhone")
        case (false, false): return String(localized: "\(place) is \(amount) behind this iPhone")
        }
    }

    @ViewBuilder private var currencyCard: some View {
        if let local = localCurrency {
            NavigationLink {
                CurrencyConverterView(from: local, to: local == homeCurrency ? (local == "EUR" ? "USD" : "EUR") : homeCurrency)
            } label: {
                VStack(alignment: .leading, spacing: Lune.Space.s) {
                    HStack {
                        Label("Currency", systemImage: "banknote.fill").font(.luneHeadline).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    if local == homeCurrency {
                        Text("\(ToolsCountry.name(country ?? "")) uses \(local), the same as your home currency.").font(.subheadline).foregroundStyle(.secondary)
                    } else if let r = CurrencyService.shared.convertCached(1, from: local, to: homeCurrency) {
                        Text("1 \(local) = \(r.formatted(.number.precision(.significantDigits(3...5)))) \(homeCurrency)").font(.title3.weight(.semibold)).foregroundStyle(.primary)
                        Text("ECB reference rate\(rateDate(local).map { " · \($0)" } ?? "")").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("\(ToolsCountry.name(country ?? "")) uses \(local). Open the converter to load rates.").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .luneCard()
            }
            .buttonStyle(.pressable)
        }
    }

    private func rateDate(_ base: String) -> String? {
        guard let raw = CurrencyService.shared.tables[base]?.date ?? CurrencyService.shared.tables[homeCurrency]?.date,
              let d = ISO8601.parse(raw) else { return nil }
        return d.formatted(date: .abbreviated, time: .omitted)
    }

    private var phrasebookCard: some View {
        let language = country.flatMap(PhraseLanguage.language(forCountry:))
        return NavigationLink {
            PhrasebookView(countryCode: country, dietary: profile?.dietary ?? [])
        } label: {
            toolRow("Phrasebook & translator",
                    subtitle: LocalizedStringKey(language.map { String(localized: "\(PhraseLanguage.displayName($0)) · works offline once downloaded") }
                        ?? String(localized: "Translate on this iPhone")),
                    symbol: "character.bubble.fill", tint: Lune.accent)
        }
        .buttonStyle(.pressable)
    }

    @ViewBuilder private var adviceCard: some View {
        if let country {
            NavigationLink { TravelAdviceView(countryCode: country) } label: {
                VStack(alignment: .leading, spacing: Lune.Space.s) {
                    HStack {
                        Label("Official travel advice", systemImage: "checkmark.shield.fill").font(.luneHeadline).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    Text("Official — UK FCDO, written for British nationals").font(.caption.weight(.semibold)).foregroundStyle(Lune.lagoon)
                    if let entry = advice?.entryRequirements {
                        Text("Entry requirements").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        Text(entry.text).font(.subheadline).foregroundStyle(.secondary).lineLimit(4).multilineTextAlignment(.leading)
                        if let updated = advice?.updated {
                            Text("Updated \(updated.formatted(date: .abbreviated, time: .omitted))").font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Text(APIClient.shared.isSignedIn ? "Entry requirements, safety and health — saved for offline reading."
                                                         : "Connect your TripLune server in Profile to read official advice.")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    }
                    Text("Verify with the official source for your nationality.").font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .luneCard()
            }
            .buttonStyle(.pressable)
        }
    }

    private func tripToolsCard(_ trip: Trip) -> some View {
        let packing = trip.checklist.filter { $0.listRaw == "packing" }
        let todo = trip.checklist.filter { $0.listRaw == "todo" }
        return VStack(spacing: Lune.Space.s) {
            NavigationLink { ChecklistView(trip: trip, list: "packing") } label: {
                toolRow("Packing list", subtitle: packing.isEmpty ? "Suggestions for this trip" : "\(packing.filter(\.isDone).count) of \(packing.count) packed",
                        symbol: "suitcase.rolling.fill", tint: Lune.lagoon)
            }
            NavigationLink { ChecklistView(trip: trip, list: "todo") } label: {
                toolRow("Before you go", subtitle: todo.isEmpty ? "Check-in, insurance and documents" : "\(todo.filter(\.isDone).count) of \(todo.count) done",
                        symbol: "checklist", tint: Lune.gold)
            }
            NavigationLink { DocumentsView(trip: trip) } label: {
                toolRow("Documents", subtitle: "\(trip.documents.count) saved offline", symbol: "doc.on.doc.fill", tint: EventKind.flight.color)
            }
        }
        .buttonStyle(.pressable)
    }

    private func toolRow(_ title: LocalizedStringKey, subtitle: LocalizedStringKey, symbol: String, tint: Color) -> some View {
        HStack(spacing: Lune.Space.m) {
            Image(systemName: symbol)
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(tint.gradient, in: .rect(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(.primary)
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
        .accessibilityElement(children: .combine)
    }
}
