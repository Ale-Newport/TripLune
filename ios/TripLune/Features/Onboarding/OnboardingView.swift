import AuthenticationServices
import SwiftData
import SwiftUI

/// Quick, visual onboarding. Every step can be skipped; preferences are refined later when they become useful.
struct OnboardingView: View {
    var onFinish: () -> Void
    @Environment(\.modelContext) private var context
    @State private var step = 0
    @State private var profile: TravelerProfile?
    @State private var citySearch = CitySearchModel()
    @State private var airports: [AirportsDB.Airport] = []
    @State private var notificationsAsked = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let steps = 4

    var body: some View {
        ZStack {
            Lune.night.ignoresSafeArea()
            StarField().ignoresSafeArea().opacity(0.6)
            VStack(spacing: 0) {
                if step > 0 {
                    HStack {
                        Button { withAnimation(.snappy) { step -= 1 } } label: { Image(systemName: "chevron.left") }
                            .buttonStyle(.glass)
                            .accessibilityLabel("Back")
                        ProgressView(value: Double(step), total: Double(steps - 1)).tint(.white)
                        Button("Skip") { finish() }.foregroundStyle(.white.opacity(0.8))
                    }
                    .padding(.horizontal).padding(.top, 8)
                }
                TabView(selection: $step) {
                    welcome.tag(0)
                    home.tag(1)
                    style.tag(2)
                    connect.tag(3)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(.snappy, value: step)
            }
            .foregroundStyle(.white)
        }
        .onAppear { profile = Store.profile(in: context) }
        .interactiveDismissDisabled()
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 28) {
            Spacer()
            MoonMark().frame(width: 150, height: 150)
            VStack(spacing: 12) {
                Text("TripLune").font(.display(44))
                Text("Plan with real data, travel with a companion, keep every memory.")
                    .font(.title3).multilineTextAlignment(.center).foregroundStyle(.white.opacity(0.85))
            }
            VStack(alignment: .leading, spacing: 14) {
                Feature(symbol: "sparkles", text: "Research flights, stays and things to do — with sources and live prices when available")
                Feature(symbol: "map.fill", text: "Day plans, maps and calendars that stay in sync")
                Feature(symbol: "wifi.slash", text: "Tickets, plans and addresses work offline")
                Feature(symbol: "photo.stack.fill", text: "Turn your photos into a route map and a recap video")
            }
            .padding(.horizontal, 8)
            Spacer()
            Button("Get started") { withAnimation(.snappy) { step = 1 } }
                .buttonStyle(.lunePrimary(Lune.coral))
                .accessibilityIdentifier("onboarding.start")
        }
        .padding(28)
    }

    private var home: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                StepTitle(title: "Where do you usually start your trips?", subtitle: "We'll use it to suggest routes and nearby airports.")
                CitySearchField(model: $citySearch, prompt: "Home city") { place in
                    profile?.homeCity = place.name
                    profile?.homeLat = place.lat
                    profile?.homeLon = place.lon
                    airports = AirportsDB.nearest(lat: place.lat, lon: place.lon, limit: 4, maxKm: 120).map(\.0)
                    profile?.homeAirports = airports.filter(\.large).prefix(2).map(\.iata)
                }
                .colorScheme(.dark)
                if let city = profile?.homeCity {
                    Label(city, systemImage: "house.fill").font(.headline)
                }
                if !airports.isEmpty {
                    Text("Airports you use").font(.headline)
                    FlowLayout {
                        ForEach(airports) { a in
                            ChoiceChip(title: "\(a.iata) · \(a.name)", isOn: profile?.homeAirports.contains(a.iata) ?? false) {
                                toggle(a.iata, in: \.homeAirports)
                            }
                        }
                    }
                }
                Text("Currency").font(.headline)
                Picker("Currency", selection: Binding(get: { profile?.currency ?? "EUR" }, set: { profile?.currency = $0 })) {
                    ForEach(["EUR", "GBP", "USD", "CHF", "JPY", "AUD", "CAD", "MXN", "SEK", "DKK", "NOK", "PLN"], id: \.self) { Text($0) }
                }
                .pickerStyle(.segmented)
                .colorScheme(.dark)
                Spacer(minLength: 40)
                Button("Continue") { withAnimation(.snappy) { step = 2 } }.buttonStyle(.lunePrimary)
            }
            .padding(24)
        }
    }

    private var style: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                StepTitle(title: "How do you like to travel?", subtitle: "Pick anything that fits — you can change it later.")
                Text("Trips you enjoy").font(.headline)
                FlowLayout {
                    ForEach(Self.tripTypes, id: \.0) { key, title, symbol in
                        ChoiceChip(title: LocalizedStringKey(title), symbol: symbol, isOn: profile?.tripTypes.contains(key) ?? false) {
                            toggle(key, in: \.tripTypes)
                        }
                    }
                }
                Text("What you love doing").font(.headline)
                FlowLayout {
                    ForEach(Self.interests, id: \.0) { key, title, symbol in
                        ChoiceChip(title: LocalizedStringKey(title), symbol: symbol, isOn: profile?.interests.contains(key) ?? false) {
                            toggle(key, in: \.interests)
                        }
                    }
                }
                Text("Pace").font(.headline)
                HStack {
                    ForEach(Pace.allCases) { pace in
                        ChoiceChip(title: pace.label, symbol: pace.symbol, isOn: profile?.pace == pace) { profile?.pace = pace }
                    }
                }
                Text("Budget style").font(.headline)
                FlowLayout {
                    ForEach([("shoestring", "Shoestring"), ("moderate", "Moderate"), ("comfort", "Comfort"), ("luxury", "Luxury")], id: \.0) { key, title in
                        ChoiceChip(title: LocalizedStringKey(title), isOn: profile?.budgetStyle == key) { profile?.budgetStyle = key }
                    }
                }
                Toggle("Prefer direct flights", isOn: Binding(get: { profile?.directFlightsOnly ?? false }, set: { profile?.directFlightsOnly = $0 }))
                    .tint(Lune.coral)
                Text("Food & accessibility (optional)").font(.headline)
                FlowLayout {
                    ForEach(["vegetarian", "vegan", "gluten_free", "halal", "kosher", "nut_allergy", "step_free", "wheelchair"], id: \.self) { key in
                        let isAccess = key == "step_free" || key == "wheelchair"
                        ChoiceChip(title: LocalizedStringKey(key.replacingOccurrences(of: "_", with: " ").capitalized),
                                   isOn: (isAccess ? profile?.accessibility : profile?.dietary)?.contains(key) ?? false) {
                            toggle(key, in: isAccess ? \.accessibility : \.dietary)
                        }
                    }
                }
                Spacer(minLength: 40)
                Button("Continue") { withAnimation(.snappy) { step = 3 } }.buttonStyle(.lunePrimary)
            }
            .padding(24)
        }
    }

    private var connect: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                StepTitle(title: "Almost there", subtitle: "Everything you organise works on this iPhone, even offline. Connect an account for AI research, sync and travelling with friends.")
                VStack(alignment: .leading, spacing: 12) {
                    Label("Reminders for departures, check-in and plans", systemImage: "bell.badge.fill").font(.headline)
                    Button(notificationsAsked ? "Reminders set up" : "Allow reminders") {
                        Task { _ = await NotificationService.requestPermission(); notificationsAsked = true }
                    }
                    .buttonStyle(.glass)
                    .disabled(notificationsAsked)
                }
                .padding().background(.white.opacity(0.08), in: .rect(cornerRadius: Lune.Radius.l))

                VStack(alignment: .leading, spacing: 12) {
                    Label("Your name", systemImage: "person.fill").font(.headline)
                    TextField("What should we call you?", text: Binding(get: { profile?.displayName ?? "" }, set: { profile?.displayName = $0 }))
                        .textContentType(.givenName)
                        .padding(12).background(.white.opacity(0.12), in: .rect(cornerRadius: 12))
                }
                .padding().background(.white.opacity(0.08), in: .rect(cornerRadius: Lune.Radius.l))

                if APIClient.shared.baseURL != nil {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Account (optional)", systemImage: "icloud.fill").font(.headline)
                        Text("Sign in to use AI planning, sync across devices and share trips.").font(.subheadline).foregroundStyle(.white.opacity(0.8))
                        SignInWithAppleButton(.signIn) { request in
                            request.requestedScopes = [.fullName, .email]
                        } onCompletion: { result in
                            Task { if await AuthService.shared.handleApple(result: result) { finish() } }
                        }
                        .signInWithAppleButtonStyle(.white)
                        .frame(height: 50)
                        .clipShape(.capsule)
                        if let error = AuthService.shared.lastError {
                            Text(error).font(.footnote).foregroundStyle(Lune.warning)
                        }
                    }
                    .padding().background(.white.opacity(0.08), in: .rect(cornerRadius: Lune.Radius.l))
                }
                Spacer(minLength: 30)
                Button("Start exploring") { finish() }
                    .buttonStyle(.lunePrimary(Lune.coral))
                    .accessibilityIdentifier("onboarding.finish")
            }
            .padding(24)
        }
    }

    // MARK: Helpers

    private func toggle(_ value: String, in keyPath: ReferenceWritableKeyPath<TravelerProfile, [String]>) {
        guard let profile else { return }
        if let i = profile[keyPath: keyPath].firstIndex(of: value) { profile[keyPath: keyPath].remove(at: i) }
        else { profile[keyPath: keyPath].append(value) }
    }

    private func finish() {
        profile?.onboardingCompleted = true
        profile?.updatedAt = .now
        context.saveQuietly()
        if let profile { Task { await AuthService.shared.pushProfile(profile) } }
        onFinish()
    }

    static let tripTypes: [(String, String, String)] = [
        ("city_break", "City breaks", "building.2.fill"), ("romantic", "Romantic", "heart.fill"), ("beach", "Beach", "beach.umbrella.fill"),
        ("road_trip", "Road trips", "car.fill"), ("backpacking", "Backpacking", "backpack.fill"), ("family", "Family", "figure.2.and.child.holdinghands"),
        ("ski", "Ski", "snowflake"), ("adventure", "Adventure", "mountain.2.fill"), ("business", "Business", "briefcase.fill"),
        ("interrail", "Rail journeys", "tram.fill"), ("cruise", "Cruises", "ferry.fill"), ("camping", "Camping", "tent.fill"),
    ]
    static let interests: [(String, String, String)] = [
        ("food", "Food", "fork.knife"), ("culture", "Culture", "building.columns.fill"), ("museums", "Museums", "paintpalette.fill"),
        ("nature", "Nature", "leaf.fill"), ("hiking", "Hiking", "figure.hiking"), ("nightlife", "Nightlife", "music.note"),
        ("history", "History", "scroll.fill"), ("shopping", "Shopping", "bag.fill"), ("photography", "Photography", "camera.fill"),
        ("relax", "Wellness", "sparkles"), ("sports", "Sports", "figure.run"), ("architecture", "Architecture", "building.fill"),
    ]
}

private struct StepTitle: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.display(30)).fixedSize(horizontal: false, vertical: true)
            Text(subtitle).font(.body).foregroundStyle(.white.opacity(0.8))
        }
        .padding(.top, 12)
    }
}

private struct Feature: View {
    let symbol: String
    let text: LocalizedStringKey
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(Lune.gold).frame(width: 28)
            Text(text).font(.body).foregroundStyle(.white.opacity(0.9))
        }
        .accessibilityElement(children: .combine)
    }
}

/// Brand mark: crescent moon with an orbiting dotted route.
struct MoonMark: View {
    @State private var spin = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().fill(Lune.gold.opacity(0.25)).blur(radius: 30)
            Circle()
                .fill(Color(red: 1, green: 0.93, blue: 0.75))
                .mask {
                    ZStack {
                        Circle()
                        Circle().offset(x: 34, y: -26).blendMode(.destinationOut)
                    }
                    .compositingGroup()
                }
                .padding(22)
            Circle()
                .trim(from: 0, to: 0.62)
                .stroke(.white.opacity(0.85), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [2, 9]))
                .rotationEffect(.degrees(spin ? 360 : 0))
                .padding(4)
            Image(systemName: "paperplane.fill")
                .font(.system(size: 18))
                .offset(x: 0, y: -71)
                .rotationEffect(.degrees(spin ? 360 + 223 : 223))
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 18).repeatForever(autoreverses: false)) { spin = true }
        }
        .accessibilityHidden(true)
    }
}

private struct StarField: View {
    var body: some View {
        Canvas { ctx, size in
            for i in 0..<70 {
                let x = CGFloat((i * 7919) % 1000) / 1000 * size.width
                let y = CGFloat((i * 104729) % 1000) / 1000 * size.height * 0.7
                let r = CGFloat(1 + i % 2)
                ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(.white.opacity(0.7)))
            }
        }
        .allowsHitTesting(false)
    }
}
