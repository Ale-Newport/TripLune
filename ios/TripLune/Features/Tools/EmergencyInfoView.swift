import SwiftData
import SwiftUI

/// Emergency numbers for a country (bundled, offline), the traveller's own emergency contact and insurance, and quick
/// links to the nearest hospital or pharmacy.
struct EmergencyInfoView: View {
    let countryCode: String?
    var trip: Trip? = nil

    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL
    @Query private var profiles: [TravelerProfile]
    @State private var openRequest: TripDocument?

    private var numbers: EmergencyNumbers? { EmergencyDirectory.numbers(for: countryCode) }
    private var profile: TravelerProfile? { profiles.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Lune.Space.xl) {
                EmergencyNumbersCard(countryCode: countryCode)
                nearbyHelp
                contactsCard
                if let code = countryCode {
                    NavigationLink { TravelAdviceView(countryCode: code) } label: {
                        Label("Official travel advice", systemImage: "checkmark.shield").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered).controlSize(.large)
                }
            }
            .padding(Lune.Space.l)
        }
        .luneScreenBackground()
        .navigationTitle("Emergency")
        .vaultOpener($openRequest)
    }

    private var nearbyHelp: some View {
        HStack(spacing: Lune.Space.s) {
            helpButton("Hospital", query: "Hospital", symbol: "cross.fill")
            helpButton("Pharmacy", query: "Pharmacy", symbol: "pills.fill")
            helpButton("Police station", query: "Police station", symbol: "shield.fill")
        }
    }

    private func helpButton(_ title: LocalizedStringKey, query: String, symbol: String) -> some View {
        Button {
            var comps = URLComponents(string: "https://maps.apple.com/")!
            var items = [URLQueryItem(name: "q", value: query)]
            if let here = LocationService.shared.location?.coordinate {
                items.append(URLQueryItem(name: "sll", value: "\(here.latitude),\(here.longitude)"))
            } else if let trip, let stop = TripClock.stop(in: trip), let lat = stop.lat, let lon = stop.lon {
                items.append(URLQueryItem(name: "sll", value: "\(lat),\(lon)"))
            }
            comps.queryItems = items
            if let url = comps.url { openURL(url) }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.title3)
                Text(title).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .foregroundStyle(Lune.danger)
            .background(Lune.danger.opacity(0.1), in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Text("Find the nearest \(Text(title)) in Maps"))
    }

    private var contactsCard: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            SectionHeader(title: "Your contacts")
            if let name = profile?.emergencyName?.nonBlankOrNil, let phone = profile?.emergencyPhone?.nonBlankOrNil {
                ToolsCallButton(label: "Emergency contact · \(name)", number: phone, symbol: "person.fill", tint: Lune.accent)
            }
            if let provider = profile?.insuranceProvider?.nonBlankOrNil {
                VStack(alignment: .leading, spacing: 6) {
                    Label(provider, systemImage: "cross.case.fill").font(.headline)
                    if let policy = profile?.insurancePolicy?.nonBlankOrNil {
                        CopyableCodeChip(code: policy)
                            .accessibilityHint(Text("Copies your policy number"))
                    }
                }
                if let phone = profile?.insurancePhone?.nonBlankOrNil {
                    ToolsCallButton(label: "Insurance assistance", number: phone, symbol: "phone.arrow.up.right", tint: Lune.coral)
                }
            }
            let insuranceDocs = (trip?.documents ?? []).filter { VaultKind(raw: $0.kindRaw) == .insurance }
            if !insuranceDocs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(insuranceDocs) { VaultDocumentChip(document: $0) { openRequest = $0 } } }
                }
                .scrollClipDisabled()
            }
            if profile?.emergencyPhone?.nonBlankOrNil == nil || profile?.insuranceProvider?.nonBlankOrNil == nil {
                Text("Add an emergency contact and your travel insurance in Profile so they're here when you need them, even offline.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button { appState.tab = .profile } label: { Label("Open Profile", systemImage: "person.crop.circle") }
                    .buttonStyle(.bordered)
            }
        }
        .luneCard()
    }
}

/// The numbers themselves, reused in the tools hub.
struct EmergencyNumbersCard: View {
    let countryCode: String?
    var compact = false

    var body: some View {
        let numbers = EmergencyDirectory.numbers(for: countryCode)
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            HStack {
                Label("Emergency numbers", systemImage: "sos").font(.luneHeadline).foregroundStyle(Lune.danger)
                Spacer()
                if let code = countryCode { Text("\(ToolsCountry.flag(code)) \(ToolsCountry.name(code))").font(.subheadline).foregroundStyle(.secondary) }
            }
            if let numbers {
                if let general = numbers.general {
                    ToolsCallButton(label: numbers.isSingleNumber ? "All emergencies" : "General emergency", number: general, symbol: "sos", prominent: true)
                }
                if !numbers.isSingleNumber || numbers.general == nil {
                    let services: [(LocalizedStringKey, String?, String)] = [("Police", numbers.police, "shield.fill"),
                                                                             ("Ambulance", numbers.ambulance, "cross.case.fill"),
                                                                             ("Fire", numbers.fire, "flame.fill")]
                    ForEach(Array(services.enumerated()), id: \.offset) { _, s in
                        if let n = s.1, n != numbers.general || numbers.general == nil {
                            ToolsCallButton(label: s.0, number: n, symbol: s.2)
                        }
                    }
                }
                if let tourist = numbers.touristPolice {
                    ToolsCallButton(label: "Tourist police", number: tourist, symbol: "person.badge.shield.checkmark.fill", tint: Lune.accent)
                }
                if !compact {
                    if let notes = numbers.notes { Text(notes).font(.footnote).foregroundStyle(.secondary) }
                    if EmergencyDirectory.isEU(countryCode) {
                        Text("112 is free from any phone anywhere in the EU.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("From TripLune's built-in list of public emergency numbers. Available offline.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else if countryCode == nil {
                Text("Choose a country to see its emergency numbers.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("TripLune doesn't have emergency numbers for this country. Ask your accommodation for the local numbers and check official travel advice.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .luneCard()
    }
}
