import MapKit
import SwiftData
import SwiftUI

/// Editor for every traveller-profile field. Saved on device; pushed to the server (when signed in) so the assistant
/// can plan with it.
struct ProfilePreferencesView: View {
    var standalone = false
    @Environment(\.modelContext) private var context
    @Query private var profiles: [TravelerProfile]

    var body: some View {
        if let p = profiles.first {
            ProfilePreferencesForm(profile: p, standalone: standalone)
        } else {
            ProgressView().onAppear { _ = Store.profile(in: context); context.saveQuietly() }
        }
    }
}

struct ProfileChoice: Identifiable {
    let value: String
    let label: LocalizedStringResource
    var symbol: String?
    var id: String { value }
}

struct ProfilePreferencesForm: View {
    @Bindable var profile: TravelerProfile
    let standalone: Bool
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @State private var initialHome: String?
    @State private var airportDraft = ""
    @State private var saved = false

    private static let emojis = ["🧳", "🌍", "✈️", "🏔️", "🏝️", "🚂", "🚲", "🎒", "📸", "🌸", "🦊", "🐢", "🌞", "🌙", "⛵️", "🍜"]
    private static let languages = ["en", "es", "fr", "de", "it", "pt", "nl", "ca", "ja", "zh", "ko", "ar"]

    var body: some View {
        Form {
            Section("You") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Self.emojis, id: \.self) { e in
                            Button { profile.emoji = e } label: {
                                Text(e).font(.title2).frame(width: 44, height: 44)
                                    .background(profile.emoji == e ? Lune.accent.opacity(0.22) : .clear, in: .circle)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Avatar \(e)"))
                            .accessibilityAddTraits(profile.emoji == e ? .isSelected : [])
                        }
                    }
                }
                TextField("Name", text: $profile.displayName).textContentType(.name)
                TextField("Home city", text: Binding(get: { profile.homeCity ?? "" }, set: { profile.homeCity = $0.isEmpty ? nil : $0 }))
                    .textContentType(.addressCity)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Home airports")
                    FlowLayout(spacing: 6) {
                        ForEach(profile.homeAirports, id: \.self) { code in
                            Button { profile.homeAirports.removeAll { $0 == code } } label: {
                                HStack(spacing: 4) { Text(code).monospaced(); Image(systemName: "xmark.circle.fill") }
                                    .font(.subheadline.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Lune.accent.opacity(0.15), in: .capsule)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Remove \(code)"))
                        }
                    }
                    HStack {
                        TextField("IATA code, e.g. LHR", text: $airportDraft)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                            .onSubmit(addAirport)
                        Button("Add", action: addAirport).disabled(airportDraft.trimmingCharacters(in: .whitespaces).count != 3)
                    }
                }
            }

            Section("Language & currency") {
                Picker("Language", selection: $profile.language) {
                    ForEach(Array(Set(Self.languages + [profile.language])).sorted(), id: \.self) { code in
                        Text(Locale.current.localizedString(forLanguageCode: code)?.capitalized ?? code).tag(code)
                    }
                }
                NavigationLink {
                    MoneyCurrencyPicker(selection: $profile.currency, suggested: [Locale.current.currency?.identifier ?? "EUR", "EUR", "USD", "GBP"])
                } label: {
                    LabeledContent("Currency", value: profile.currency)
                }
            }

            Section("Travel style") {
                Picker("Budget", selection: Binding(get: { profile.budgetStyle ?? "" }, set: { profile.budgetStyle = $0.isEmpty ? nil : $0 })) {
                    Text("Not set").tag("")
                    Text("Shoestring").tag("shoestring")
                    Text("Moderate").tag("moderate")
                    Text("Comfort").tag("comfort")
                    Text("Luxury").tag("luxury")
                }
                Picker("Pace", selection: Binding(get: { profile.pace }, set: { profile.pace = $0 })) {
                    ForEach(Pace.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                }
                ProfileChipPicker(title: "Trip types", options: Self.tripTypes, selection: $profile.tripTypes)
                ProfileChipPicker(title: "Interests", options: Self.interests, selection: $profile.interests, allowCustom: true)
                ProfileChipPicker(title: "Where you like to stay", options: Self.accommodation, selection: $profile.accommodation)
                ProfileChipPicker(title: "Avoid", options: Self.avoid, selection: $profile.avoid, allowCustom: true)
            }

            Section("Getting around") {
                ProfileChipPicker(title: "Transport", options: Self.transport, selection: $profile.transport)
                Toggle("Direct flights only", isOn: $profile.directFlightsOnly)
                ProfileChipPicker(title: "Preferred departure times", options: Self.times, selection: $profile.preferredDepartureTimes)
                Picker("Luggage", selection: Binding(get: { profile.baggage ?? "" }, set: { profile.baggage = $0.isEmpty ? nil : $0 })) {
                    Text("Not set").tag("")
                    Text("Personal item only").tag("personal")
                    Text("Cabin bag").tag("cabin")
                    Text("Checked bag").tag("checked")
                }
            }

            Section("Food & accessibility") {
                ProfileChipPicker(title: "Dietary needs", options: Self.dietary, selection: $profile.dietary, allowCustom: true)
                ProfileChipPicker(title: "Accessibility", options: Self.accessibility, selection: $profile.accessibility, allowCustom: true)
            }

            Section {
                ForEach($profile.companions) { $c in
                    HStack {
                        TextField("Emoji", text: $c.emoji).frame(width: 44).multilineTextAlignment(.center)
                        TextField("Name", text: $c.name)
                        Toggle("Child", isOn: $c.isChild).fixedSize()
                    }
                }
                .onDelete { profile.companions.remove(atOffsets: $0) }
                Button { profile.companions.append(CompanionRef(name: "")) } label: { Label("Add companion", systemImage: "person.badge.plus") }
            } header: {
                Text("Usual companions")
            } footer: {
                Text("Helps the assistant plan for families and groups.")
            }

            Section {
                optionalField("Emergency contact", \.emergencyName, content: .name)
                optionalField("Emergency phone", \.emergencyPhone, content: .telephoneNumber, keyboard: .phonePad)
                optionalField("Insurance provider", \.insuranceProvider, content: .organizationName)
                optionalField("Policy number", \.insurancePolicy)
                optionalField("Insurance phone", \.insurancePhone, content: .telephoneNumber, keyboard: .phonePad)
            } header: {
                Text("Emergency & insurance")
            } footer: {
                Text("Kept on this iPhone only — never sent to the server or the assistant.")
            }

            Section {
                Button("Show the welcome tour again") {
                    profile.onboardingCompleted = false
                    context.saveQuietly()
                    appState.show(String(localized: "You'll see the welcome tour next time you open TripLune"))
                }
            }
        }
        .navigationTitle("Travel preferences")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if standalone {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { save(); dismiss() } }
            }
        }
        .onAppear { if initialHome == nil { initialHome = profile.homeCity ?? "" } }
        .onDisappear { if !saved { save() } }
    }

    private func optionalField(_ title: LocalizedStringKey, _ keyPath: ReferenceWritableKeyPath<TravelerProfile, String?>,
                               content: UITextContentType? = nil, keyboard: UIKeyboardType = .default) -> some View {
        TextField(title, text: Binding(get: { profile[keyPath: keyPath] ?? "" }, set: { profile[keyPath: keyPath] = $0.isEmpty ? nil : $0 }))
            .textContentType(content)
            .keyboardType(keyboard)
    }

    private func addAirport() {
        let code = airportDraft.trimmingCharacters(in: .whitespaces).uppercased()
        guard code.count == 3, code.allSatisfy({ $0.isLetter }), !profile.homeAirports.contains(code) else { return }
        profile.homeAirports.append(code)
        airportDraft = ""
    }

    private func save() {
        saved = true
        profile.companions.removeAll { $0.name.trimmingCharacters(in: .whitespaces).isEmpty }
        profile.updatedAt = .now
        context.saveQuietly()
        let homeChanged = (profile.homeCity ?? "") != (initialHome ?? "")
        let p = profile
        Task {
            if homeChanged { await geocodeHome(p) }
            await AuthService.shared.pushProfile(p)
        }
    }

    private func geocodeHome(_ p: TravelerProfile) async {
        guard let city = p.homeCity, !city.isEmpty else { p.homeLat = nil; p.homeLon = nil; return }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = city
        request.resultTypes = .address
        if let item = try? await MKLocalSearch(request: request).start().mapItems.first {
            p.homeLat = item.location.coordinate.latitude
            p.homeLon = item.location.coordinate.longitude
            context.saveQuietly()
        }
    }

    // MARK: Options (values are stable English ids shared with the server)

    static let tripTypes: [ProfileChoice] = [
        .init(value: "city", label: "City breaks", symbol: "building.2.fill"), .init(value: "beach", label: "Beach", symbol: "beach.umbrella.fill"),
        .init(value: "nature", label: "Nature", symbol: "leaf.fill"), .init(value: "road_trip", label: "Road trips", symbol: "car.fill"),
        .init(value: "culture", label: "Culture", symbol: "building.columns.fill"), .init(value: "food", label: "Food", symbol: "fork.knife"),
        .init(value: "adventure", label: "Adventure", symbol: "mountain.2.fill"), .init(value: "wellness", label: "Wellness", symbol: "sparkles"),
        .init(value: "family", label: "Family", symbol: "figure.2.and.child.holdinghands"), .init(value: "romantic", label: "Romantic", symbol: "heart.fill"),
        .init(value: "ski", label: "Ski", symbol: "snowflake"),
    ]
    static let interests: [ProfileChoice] = [
        .init(value: "museums", label: "Museums"), .init(value: "history", label: "History"), .init(value: "art", label: "Art"),
        .init(value: "architecture", label: "Architecture"), .init(value: "food", label: "Local food"), .init(value: "markets", label: "Markets"),
        .init(value: "coffee", label: "Coffee"), .init(value: "wine", label: "Wine"), .init(value: "nightlife", label: "Nightlife"),
        .init(value: "music", label: "Live music"), .init(value: "hiking", label: "Hiking"), .init(value: "beaches", label: "Beaches"),
        .init(value: "photography", label: "Photography"), .init(value: "shopping", label: "Shopping"), .init(value: "sports", label: "Sports"),
        .init(value: "wildlife", label: "Wildlife"),
    ]
    static let accommodation: [ProfileChoice] = [
        .init(value: "hotel", label: "Hotels"), .init(value: "boutique", label: "Boutique hotels"), .init(value: "apartment", label: "Apartments"),
        .init(value: "hostel", label: "Hostels"), .init(value: "bnb", label: "B&Bs"), .init(value: "resort", label: "Resorts"),
        .init(value: "camping", label: "Camping"), .init(value: "unique", label: "Unique stays"),
    ]
    static let avoid: [ProfileChoice] = [
        .init(value: "early_starts", label: "Early starts"), .init(value: "long_walks", label: "Long walks"), .init(value: "crowds", label: "Crowds"),
        .init(value: "red_eye", label: "Red-eye flights"), .init(value: "layovers", label: "Long layovers"), .init(value: "stairs", label: "Lots of stairs"),
        .init(value: "tourist_traps", label: "Tourist traps"),
    ]
    static let transport: [ProfileChoice] = [
        .init(value: "plane", label: "Plane", symbol: "airplane"), .init(value: "train", label: "Train", symbol: "tram.fill"),
        .init(value: "bus", label: "Bus", symbol: "bus.fill"), .init(value: "car", label: "Car", symbol: "car.fill"),
        .init(value: "ferry", label: "Ferry", symbol: "ferry.fill"), .init(value: "bike", label: "Bike", symbol: "bicycle"),
        .init(value: "walk", label: "Walking", symbol: "figure.walk"),
    ]
    static let times: [ProfileChoice] = [
        .init(value: "early_morning", label: "Early morning"), .init(value: "morning", label: "Morning"),
        .init(value: "afternoon", label: "Afternoon"), .init(value: "evening", label: "Evening"), .init(value: "night", label: "Night"),
    ]
    static let dietary: [ProfileChoice] = [
        .init(value: "vegetarian", label: "Vegetarian"), .init(value: "vegan", label: "Vegan"), .init(value: "pescatarian", label: "Pescatarian"),
        .init(value: "gluten_free", label: "Gluten-free"), .init(value: "lactose_free", label: "Lactose-free"), .init(value: "halal", label: "Halal"),
        .init(value: "kosher", label: "Kosher"), .init(value: "nut_allergy", label: "Nut allergy"), .init(value: "shellfish_allergy", label: "Shellfish allergy"),
    ]
    static let accessibility: [ProfileChoice] = [
        .init(value: "step_free", label: "Step-free access"), .init(value: "wheelchair", label: "Wheelchair user"),
        .init(value: "limited_walking", label: "Limited walking"), .init(value: "low_vision", label: "Low vision"),
        .init(value: "hearing", label: "Hearing support"), .init(value: "quiet_spaces", label: "Quiet spaces"),
        .init(value: "service_animal", label: "Service animal"),
    ]
}

/// Multi-select chips over stable values, with optional custom entries.
struct ProfileChipPicker: View {
    let title: LocalizedStringKey
    let options: [ProfileChoice]
    @Binding var selection: [String]
    var allowCustom = false
    @State private var custom = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
            FlowLayout(spacing: 6) {
                ForEach(options) { o in
                    ChoiceChip(title: LocalizedStringKey(String(localized: o.label)), symbol: o.symbol, isOn: selection.contains(o.value)) {
                        toggle(o.value)
                    }
                }
                ForEach(selection.filter { v in !options.contains { $0.value == v } }, id: \.self) { v in
                    ChoiceChip(title: "\(v)", symbol: "xmark", isOn: true) { toggle(v) }
                }
            }
            if allowCustom {
                HStack {
                    TextField("Add your own", text: $custom).onSubmit(addCustom)
                    Button("Add", action: addCustom).disabled(custom.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .font(.subheadline)
            }
        }
        .padding(.vertical, 4)
    }

    private func toggle(_ v: String) {
        if let i = selection.firstIndex(of: v) { selection.remove(at: i) } else { selection.append(v) }
    }

    private func addCustom() {
        let v = custom.trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty, !selection.contains(v) else { return }
        selection.append(v)
        custom = ""
    }
}
