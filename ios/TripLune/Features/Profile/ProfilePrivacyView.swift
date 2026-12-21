import ActivityKit
import AVFoundation
import Photos
import Speech
import SwiftData
import SwiftUI
import UserNotifications

/// Privacy & data: export, account deletion (double confirmation), local wipe and an explanation of every permission.
struct ProfilePrivacyView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    @State private var exportFile: URL?
    @State private var exporting = false
    @State private var exportError: String?
    @State private var confirmDeleteAccount = false
    @State private var typeToDelete = false
    @State private var deleteText = ""
    @State private var deletingAccount = false
    @State private var deleteError: String?
    @State private var confirmWipe = false
    @State private var permissions: [ProfilePermission] = []

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    promise("Your trips, documents and memories live on this iPhone first.", "iphone")
                    promise("Photos stay in your library — TripLune keeps references, never uploads them.", "photo.on.rectangle")
                    promise("Location is used only while you use the app, and shared at city level unless you choose otherwise.", "location")
                    promise("Sharing is off until you invite someone or create a link — and links can be revoked.", "link")
                    promise("TripLune never moves money: settle-up only suggests who pays whom.", "creditcard")
                }
                .padding(.vertical, 4)
            } header: {
                Text("Our promise")
            }

            Section {
                if ServerGate.isReady {
                    Button {
                        Task { await exportData() }
                    } label: {
                        HStack { Text("Prepare my data export"); Spacer(); if exporting { ProgressView() } }
                    }
                    .disabled(exporting)
                    if let exportFile {
                        ShareLink(item: exportFile) { Label("Save or share export (JSON)", systemImage: "square.and.arrow.up") }
                    }
                    if let exportError { Text(exportError).font(.footnote).foregroundStyle(Lune.warning) }
                    Button("Delete my account…", role: .destructive) { confirmDeleteAccount = true }
                        .disabled(deletingAccount)
                    if let deleteError { Text(deleteError).font(.footnote).foregroundStyle(Lune.warning) }
                } else {
                    Text("Export and account deletion are available when you're signed in to a TripLune server.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    NavigationLink("Connection & account") { AccountConnectionView() }
                }
            } header: {
                Text("Your account")
            } footer: {
                Text("The export contains your account, trips, itinerary items, expenses, conversations and document records. Stored secrets aren't included.")
            }

            Section {
                Button("Delete all data on this iPhone…", role: .destructive) { confirmWipe = true }
            } footer: {
                Text("Removes trips, journal, wishlist, chats and cached files from this device. Trips synced to your server download again next time you sync.")
            }

            Section {
                ForEach(permissions) { p in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label(p.name, systemImage: p.symbol)
                            Spacer()
                            Text(p.state).font(.caption.weight(.semibold)).foregroundStyle(p.color)
                                .padding(.horizontal, 8).padding(.vertical, 3).background(p.color.opacity(0.12), in: .capsule)
                        }
                        Text(p.why).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                }
                Button("Change in Settings") { AppSettingsOpener.open() }
            } header: {
                Text("Permissions")
            } footer: {
                Text("TripLune asks for each permission only when you use the feature that needs it. Everything else keeps working if you say no.")
            }
        }
        .navigationTitle("Privacy & data")
        .navigationBarTitleDisplayMode(.inline)
        .task { permissions = await ProfilePermission.current() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { permissions = await ProfilePermission.current() } }
        }
        .confirmationDialog("Delete your TripLune account?", isPresented: $confirmDeleteAccount, titleVisibility: .visible) {
            Button("Continue", role: .destructive) { deleteText = ""; typeToDelete = true }
        } message: {
            Text("Trips you own are deleted on the server (shared trips pass to another member). This can't be undone.")
        }
        .alert("Type DELETE to confirm", isPresented: $typeToDelete) {
            TextField("DELETE", text: $deleteText).textInputAutocapitalization(.characters)
            Button("Delete account", role: .destructive) {
                guard deleteText.trimmingCharacters(in: .whitespaces).uppercased() == "DELETE" else { return }
                Task { await deleteAccount() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your account and server data will be permanently deleted. Data on this iPhone stays until you delete it below.")
        }
        .confirmationDialog("Delete all data on this iPhone?", isPresented: $confirmWipe, titleVisibility: .visible) {
            Button("Delete everything on this iPhone", role: .destructive) { wipeLocal() }
        } message: {
            Text("Trips that only exist on this iPhone will be lost for good.")
        }
    }

    private func promise(_ text: LocalizedStringKey, _ symbol: String) -> some View {
        Label { Text(text).font(.subheadline) } icon: { Image(systemName: symbol).foregroundStyle(Lune.accent) }
    }

    private func exportData() async {
        exporting = true
        defer { exporting = false }
        exportError = nil
        do {
            let json: JSON = try await APIClient.shared.perform("GET", "/v1/me/export")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            let data = try encoder.encode(json)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("TripLune-export-\(ISO8601.day(.now)).json")
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            exportFile = url
        } catch {
            exportError = error.localizedDescription
        }
    }

    private func deleteAccount() async {
        deletingAccount = true
        defer { deletingAccount = false }
        do {
            let _: Empty = try await APIClient.shared.perform("DELETE", "/v1/me")
            await AuthService.shared.signOut()
            appState.show(String(localized: "Your account was deleted"))
        } catch {
            deleteError = error.localizedDescription
        }
    }

    private func wipeLocal() {
        for t in (try? context.fetch(FetchDescriptor<Trip>())) ?? [] { context.delete(t) }
        for w in (try? context.fetch(FetchDescriptor<WishlistItem>())) ?? [] { context.delete(w) }
        for c in (try? context.fetch(FetchDescriptor<ChatThread>())) ?? [] { context.delete(c) }
        for o in (try? context.fetch(FetchDescriptor<OutboxChange>())) ?? [] { context.delete(o) }
        let p = Store.profile(in: context)
        p.displayName = ""
        p.emoji = "🧳"
        p.homeCity = nil; p.homeLat = nil; p.homeLon = nil
        p.homeAirports = []; p.accommodation = []; p.transport = []; p.tripTypes = []; p.interests = []; p.avoid = []
        p.preferredDepartureTimes = []; p.dietary = []; p.accessibility = []; p.companions = []; p.visitedCountries = []
        p.budgetStyle = nil; p.baggage = nil; p.directFlightsOnly = false
        p.emergencyName = nil; p.emergencyPhone = nil; p.insuranceProvider = nil; p.insurancePolicy = nil; p.insurancePhone = nil
        p.updatedAt = .now
        context.saveQuietly()
        MemoryThumbCache.removeAll()
        ExpenseExtrasStore.shared.removeAll()
        SyncEngine.shared.resetCursor()
        SyncEngine.shared.conflicts = []
        WidgetBridge.refresh(context: context)
        appState.show(String(localized: "Data on this iPhone was deleted"))
    }
}

struct ProfilePermission: Identifiable {
    let id: String
    let name: LocalizedStringKey
    let symbol: String
    let state: LocalizedStringKey
    let color: Color
    let why: LocalizedStringKey

    static func current() async -> [ProfilePermission] {
        func make(_ id: String, _ name: LocalizedStringKey, _ symbol: String, granted: Bool?, partial: Bool = false,
                  _ why: LocalizedStringKey) -> ProfilePermission {
            let state: LocalizedStringKey = partial ? "Limited" : granted == nil ? "Not asked" : granted! ? "Allowed" : "Off"
            let color: Color = partial ? Lune.gold : granted == nil ? .secondary : granted! ? Lune.lagoon : Lune.warning
            return ProfilePermission(id: id, name: name, symbol: symbol, state: state, color: color, why: why)
        }
        let loc = LocationService.shared.authorization
        let photos = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        let photosAdd = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let camera = AVCaptureDevice.authorizationStatus(for: .video)
        let mic = AVAudioApplication.shared.recordPermission
        let speech = SFSpeechRecognizer.authorizationStatus()
        let notif = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        return [
            make("location", "Location", "location.fill",
                 granted: loc == .notDetermined ? nil : (loc == .authorizedWhenInUse || loc == .authorizedAlways),
                 "Shows where you are on the trip map and when to leave for your next plan. Only while you use the app."),
            make("photos", "Photos", "photo.on.rectangle",
                 granted: photos == .notDetermined ? nil : photos == .authorized, partial: photos == .limited,
                 "Finds photos from a trip's dates for your memories. Limited access works fine."),
            make("photosAdd", "Add to Photos", "square.and.arrow.down",
                 granted: photosAdd == .notDetermined ? nil : (photosAdd == .authorized || photosAdd == .limited),
                 "Saves recap videos and share cards you create."),
            make("camera", "Camera", "camera.fill", granted: camera == .notDetermined ? nil : camera == .authorized,
                 "Scans tickets and photographs receipts."),
            make("mic", "Microphone", "mic.fill", granted: mic == .undetermined ? nil : mic == .granted,
                 "Records journal voice notes and lets you talk to the assistant."),
            make("speech", "Speech recognition", "waveform", granted: speech == .notDetermined ? nil : speech == .authorized,
                 "Turns what you say into requests for the assistant, on device when possible."),
            make("notifications", "Notifications", "bell.badge.fill",
                 granted: notif == .notDetermined ? nil : (notif == .authorized || notif == .provisional || notif == .ephemeral),
                 "Reminders for departures, check-in and what's next — scheduled on this iPhone."),
            make("live", "Live Activities", "platter.filled.bottom.iphone", granted: ActivityAuthorizationInfo().areActivitiesEnabled,
                 "Shows your next step on the Lock Screen and Dynamic Island during a trip."),
        ]
    }
}

// MARK: - About

struct ProfileAboutView: View {
    private struct Source: Identifiable {
        let id = UUID()
        let name: String
        let licence: LocalizedStringKey
        let use: LocalizedStringKey
        let url: String
    }

    private let sources: [Source] = [
        Source(name: "OpenStreetMap", licence: "© OpenStreetMap contributors · ODbL 1.0", use: "Places, opening hours and addresses",
               url: "https://www.openstreetmap.org/copyright"),
        Source(name: "Wikimedia Commons & Wikipedia", licence: "CC BY-SA (per image; author shown on each photo)",
               use: "Destination photos and summaries", url: "https://commons.wikimedia.org/wiki/Commons:Reusing_content_outside_Wikimedia"),
        Source(name: "Open-Meteo", licence: "CC BY 4.0", use: "Weather forecasts and climate", url: "https://open-meteo.com/en/license"),
        Source(name: "European Central Bank via Frankfurter", licence: "ECB reference rates, free reuse with attribution",
               use: "Currency conversion (rates published on working days)", url: "https://frankfurter.dev"),
        Source(name: "GOV.UK Foreign travel advice", licence: "Open Government Licence v3.0", use: "Entry requirements and safety advice",
               url: "https://www.nationalarchives.gov.uk/doc/open-government-licence/version/3/"),
        Source(name: "Transitous", licence: "Open transit data, licences per feed", use: "Public transport journeys",
               url: "https://transitous.org"),
        Source(name: "OurAirports", licence: "Public domain", use: "Airport names and codes", url: "https://ourairports.com/data/"),
        Source(name: "Apple Maps", licence: "© Apple and data providers (shown on maps)", use: "Maps, routes and travel times",
               url: "https://www.apple.com/legal/internet-services/maps/"),
    ]

    var body: some View {
        List {
            Section {
                HStack(spacing: Lune.Space.m) {
                    Image(systemName: "moon.stars.fill").font(.largeTitle).foregroundStyle(.white)
                        .frame(width: 64, height: 64).background(Lune.dusk, in: .rect(cornerRadius: 16, style: .continuous))
                    VStack(alignment: .leading) {
                        Text("TripLune").font(.luneTitle3)
                        Text("Version \(version)").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
            Section {
                ForEach(sources) { s in
                    if let url = URL(string: s.url) {
                        Link(destination: url) {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text(s.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                    Spacer()
                                    Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
                                }
                                Text(s.licence).font(.caption).foregroundStyle(Lune.accent)
                                Text(s.use).font(.caption).foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
            } header: {
                Text("Data sources & licences")
            } footer: {
                Text("Prices, opening hours and travel advice can change — TripLune shows when each was last checked. Always confirm important details with the provider.")
            }
        }
        .navigationTitle("About & licences")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let b = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(v) (\(b))"
    }
}
