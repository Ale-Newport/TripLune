import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Import reservations from confirmation emails, PDFs, screenshots and paper tickets. Images are read on the device
/// (Vision); the server extracts the reservation and the user reviews every field before anything is added.
/// Present as a sheet wrapped in a NavigationStack (it sets its title and Cancel/Done toolbar buttons).
struct ImportReservationsView: View {
    var trip: Trip? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL
    @Query private var allTrips: [Trip]

    enum Phase: Equatable { case sources, working(String), review, done }

    struct OriginalFile {
        var data: Data
        var filename: String
        var contentType: String
    }

    struct Outcome {
        var created: Int
        var duplicates: Int
        var titles: [String]
    }

    @State private var phase: Phase = .sources
    @State private var pastedText = ""
    @State private var showFiles = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showScanner = false
    @State private var cameraDenied = false
    @State private var scannerUnavailable = false
    @State private var drafts: [ImportDraft] = []
    @State private var documentID: String?
    @State private var original: OriginalFile?
    @State private var keepOriginal = true
    @State private var targetTripID: UUID?
    @State private var errorMessage: String?
    @State private var outcome: Outcome?
    @State private var manualEntry = false
    @State private var addedCount = 0
    @FocusState private var textFocused: Bool

    private var serverReady: Bool { APIClient.shared.baseURL != nil && APIClient.shared.isSignedIn }
    private var trips: [Trip] {
        allTrips.filter { !$0.isRemoved }.sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
    }
    private var targetTrip: Trip? { trip ?? trips.first { $0.id == targetTripID } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Lune.Space.xl) {
                switch phase {
                case .sources: sources
                case .working(let message): working(message)
                case .review: review
                case .done: done
                }
            }
            .padding(Lune.Space.l)
            .animation(.spring(duration: 0.35), value: phase)
        }
        .scrollDismissesKeyboard(.interactively)
        .luneScreenBackground()
        .navigationTitle(phase == .review ? "Review" : "Import bookings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(phase == .done ? "Done" : "Cancel") { dismiss() }
            }
            if phase == .review {
                ToolbarItem(placement: .primaryAction) {
                    Button("Start over", systemImage: "arrow.counterclockwise") { reset() }
                }
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.pdf, .emailMessage, .html, .plainText, .image]) { result in
            if case .success(let url) = result { Task { await importFile(url) } }
        }
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await importPhotos(items) }
        }
        .fullScreenCover(isPresented: $showScanner) {
            VaultDocumentScanner { images in
                showScanner = false
                Task { await importScan(images) }
            } onCancel: { showScanner = false }
            .ignoresSafeArea()
        }
        .sheet(isPresented: $manualEntry) {
            if let target = targetTrip ?? trips.first { BookingEditorView(trip: target) }
        }
        .alert("Camera access is off", isPresented: $cameraDenied) {
            Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Allow camera access in Settings to scan paper tickets. You can still import files and screenshots.")
        }
        .alert("Scanning isn't available", isPresented: $scannerUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This device can't run the document scanner. Take a photo or import a file instead.")
        }
        .sensoryFeedback(.success, trigger: addedCount)
        .onAppear { if targetTripID == nil { targetTripID = defaultTrip()?.id } }
    }

    // MARK: Sources

    @ViewBuilder private var sources: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Add your reservations").font(.luneTitle2)
            Text("Paste a confirmation, pick a PDF or email, or scan a ticket. You'll check everything TripLune finds before it's added.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        if let errorMessage { errorBanner(errorMessage) }
        if serverReady {
            pasteCard
            sourceGrid
            forwardingCard
            Label("Screenshots and scans are read on this iPhone. Only the recognised text and the file you choose are sent to your TripLune server.",
                  systemImage: "hand.raised.fill")
                .font(.footnote).foregroundStyle(.secondary)
            Button { manualEntry = true } label: { Label("Enter a booking manually", systemImage: "square.and.pencil") }
                .disabled(targetTrip == nil && trips.isEmpty)
        } else {
            serverNeededCard
        }
    }

    private var pasteCard: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            HStack {
                Label("Paste confirmation text", systemImage: "doc.on.clipboard").font(.luneHeadline)
                Spacer()
                PasteButton(payloadType: String.self) { strings in
                    if let first = strings.first { pastedText = first }
                }
                .buttonBorderShape(.capsule)
                .labelStyle(.iconOnly)
            }
            ZStack(alignment: .topLeading) {
                if pastedText.isEmpty {
                    Text("Paste the email or message here…").foregroundStyle(.tertiary).padding(.top, 8).padding(.leading, 5)
                        .accessibilityHidden(true)
                }
                TextEditor(text: $pastedText)
                    .focused($textFocused)
                    .frame(minHeight: 110, maxHeight: 220)
                    .scrollContentBackground(.hidden)
                    .accessibilityLabel(Text("Confirmation text"))
            }
            .padding(6)
            .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: 12, style: .continuous))
            Button {
                textFocused = false
                Task { await importText() }
            } label: { Label("Find reservations", systemImage: "sparkle.magnifyingglass") }
            .buttonStyle(.lunePrimary)
            .disabled(pastedText.trimmingCharacters(in: .whitespacesAndNewlines).count < 5)
        }
        .luneCard()
    }

    private var sourceGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: Lune.Space.m), GridItem(.flexible(), spacing: Lune.Space.m)], spacing: Lune.Space.m) {
            sourceTile("PDF or email", subtitle: "From Files", symbol: "doc.richtext", tint: EventKind.flight.color) { showFiles = true }
            PhotosPicker(selection: $photoItems, maxSelectionCount: 5, matching: .images) {
                ImportSourceTile(title: "Screenshot", subtitle: "From Photos", symbol: "photo.on.rectangle", tint: Lune.coral)
            }
            .buttonStyle(.pressable)
            sourceTile("Paper ticket", subtitle: "Scan with camera", symbol: "doc.viewfinder", tint: Lune.lagoon) { startScanner() }
            sourceTile("Manual", subtitle: "Type it in", symbol: "square.and.pencil", tint: Lune.accent) { manualEntry = true }
                .disabled(targetTrip == nil && trips.isEmpty)
        }
    }

    private func sourceTile(_ title: LocalizedStringKey, subtitle: LocalizedStringKey, symbol: String, tint: Color,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) { ImportSourceTile(title: title, subtitle: subtitle, symbol: symbol, tint: tint) }
            .buttonStyle(.pressable)
    }

    @ViewBuilder private var forwardingCard: some View {
        if let userID = APIClient.shared.userID {
            let address = "trips+\(userID.lowercased())@in.triplune.app"
            VStack(alignment: .leading, spacing: Lune.Space.s) {
                Label("Forward confirmation emails", systemImage: "envelope.arrow.triangle.branch").font(.luneHeadline)
                Text(address).font(.footnote.monospaced()).textSelection(.enabled).lineLimit(2)
                HStack {
                    Button {
                        UIPasteboard.general.string = address
                        appState.show(String(localized: "Address copied"), symbol: "doc.on.doc.fill")
                    } label: { Label("Copy address", systemImage: "doc.on.doc") }
                    .buttonStyle(.bordered)
                    Spacer()
                }
                Text("Forwarded emails appear for review once your TripLune server's inbound email webhook is set up. Until then, paste or share the email here.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .luneCard()
        }
    }

    private var serverNeededCard: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            Label("Automatic import needs your TripLune server", systemImage: "server.rack").font(.luneHeadline)
            Text("Reading reservations out of emails, PDFs and screenshots runs on your TripLune server. Connect and sign in from Profile, or add the booking by hand — it works offline.")
                .font(.subheadline).foregroundStyle(.secondary)
            if trip == nil, !trips.isEmpty { tripPicker }
            Button { manualEntry = true } label: { Label("Enter a booking manually", systemImage: "square.and.pencil") }
                .buttonStyle(.lunePrimary)
                .disabled(targetTrip == nil)
            Button {
                dismiss()
                appState.tab = .profile
            } label: { Label("Connect in Profile", systemImage: "person.crop.circle") }
            .buttonStyle(.bordered)
            if trips.isEmpty, trip == nil {
                Text("Create a trip first to add bookings to it.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .luneCard()
    }

    private func working(_ message: String) -> some View {
        VStack(spacing: Lune.Space.l) {
            ProgressView().controlSize(.large)
            Text(message).font(.headline).multilineTextAlignment(.center)
            Text("This usually takes a few seconds.").font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
        .accessibilityElement(children: .combine)
    }

    private func errorBanner(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(Lune.warning)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Lune.Space.m)
            .background(Lune.warning.opacity(0.12), in: .rect(cornerRadius: Lune.Radius.s, style: .continuous))
    }

    // MARK: Review

    @ViewBuilder private var review: some View {
        let uncertain = drafts.filter(\.include).reduce(0) { $0 + $1.uncertainCount }
        VStack(alignment: .leading, spacing: 4) {
            Text(drafts.count == 1 ? "1 reservation found" : "\(drafts.count) reservations found").font(.luneTitle2)
            Text(uncertain > 0
                 ? "Check the \(uncertain) highlighted fields — TripLune wasn't sure about them."
                 : "Everything looks clear. Edit anything that's wrong before adding.")
                .font(.subheadline).foregroundStyle(.secondary)
        }
        if let errorMessage { errorBanner(errorMessage) }
        if trip == nil { tripPicker.luneCard() }
        ForEach($drafts) { $draft in
            ImportDraftCard(draft: $draft, zoneChoices: zoneChoices)
        }
        if original != nil {
            Toggle(isOn: $keepOriginal) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep the original in Documents").font(.subheadline.weight(.semibold))
                    Text("Saved on this iPhone so it opens offline.").font(.caption).foregroundStyle(.secondary)
                }
            }
            .tint(Lune.accent)
            .luneCard()
        }
        let count = min(drafts.filter(\.include).count, 20)
        Button {
            Task { await confirm() }
        } label: {
            Text(count == 1 ? "Add 1 booking" : "Add \(count) bookings")
        }
        .buttonStyle(.lunePrimary)
        .disabled(count == 0 || targetTrip == nil)
    }

    private var tripPicker: some View {
        Picker(selection: $targetTripID) {
            Text("Choose a trip").tag(UUID?.none)
            ForEach(trips) { t in Text(t.title).tag(UUID?.some(t.id)) }
        } label: {
            Label("Add to trip", systemImage: "suitcase.fill")
        }
        .pickerStyle(.menu)
    }

    private var zoneChoices: [TimeZone] {
        var ids: [String] = []
        for s in targetTrip?.liveStops ?? [] { if let z = s.timezone, !ids.contains(z) { ids.append(z) } }
        for id in [TimeZone.current.identifier, "UTC"] where !ids.contains(id) { ids.append(id) }
        return ids.compactMap(TimeZone.init(identifier:))
    }

    // MARK: Done

    @ViewBuilder private var done: some View {
        if let outcome {
            VStack(spacing: Lune.Space.m) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(Lune.lagoon)
                    .symbolEffect(.bounce, value: outcome.created)
                Text(outcome.created == 1 ? "1 booking added" : "\(outcome.created) bookings added").font(.luneTitle2)
                if outcome.duplicates > 0 {
                    Text(outcome.duplicates == 1 ? "1 was already in this trip." : "\(outcome.duplicates) were already in this trip.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if let t = targetTrip { Text("Added to \(t.title) as confirmed bookings with itinerary items.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 40)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(outcome.titles, id: \.self) { title in
                    Label(title, systemImage: "checkmark.circle.fill").foregroundStyle(.primary)
                }
            }
            .luneCard()
            Button("Done") { dismiss() }.buttonStyle(.lunePrimary)
            Button("Import another") { reset() }.frame(maxWidth: .infinity)
        }
    }

    // MARK: Actions

    private func reset() {
        withAnimation {
            phase = .sources
            drafts = []
            documentID = nil
            original = nil
            errorMessage = nil
            outcome = nil
            pastedText = ""
        }
    }

    private func defaultTrip(near date: Date? = nil) -> Trip? {
        if let date, let t = trips.first(where: { t in
            guard let s = t.startDate else { return false }
            let e = Calendar.current.date(byAdding: .day, value: 1, to: t.endDate ?? s) ?? s
            return Calendar.current.startOfDay(for: s) <= date && date < e
        }) { return t }
        return trips.first { $0.phase() == .active } ?? trips.first { $0.phase() == .upcoming } ?? trips.first
    }

    private func startScanner() {
        Task {
            switch await CameraAccess.request() {
            case .allowed: showScanner = true
            case .denied: cameraDenied = true
            case .unavailable: scannerUnavailable = true
            }
        }
    }

    private var hints: ImportZoneHints {
        var h = ImportZoneHints()
        for s in targetTrip?.liveStops ?? [] {
            if let cc = s.countryCode?.uppercased(), let tz = s.timezone, h.zoneByCountry[cc] == nil { h.zoneByCountry[cc] = tz }
        }
        h.tripZone = targetTrip?.liveStops.lazy.compactMap(\.timezone).first
        return h
    }

    /// The trip id the server knows (unsynced local trips are pushed first).
    private func serverTripID() async -> String? {
        guard let t = targetTrip else { return nil }
        if t.remoteVersion == 0 { await syncNow() }
        return t.remoteVersion > 0 ? t.id.uuidString : nil
    }

    private func syncNow() async {
        var waited = 0
        while SyncEngine.shared.isSyncing, waited < 40 {
            try? await Task.sleep(for: .milliseconds(250))
            waited += 1
        }
        await SyncEngine.shared.sync(context)
    }

    private func run(_ message: String, _ request: () async throws -> JSON) async {
        errorMessage = nil
        phase = .working(message)
        do {
            let json = try await request()
            documentID = json["document_id"]?.string
            let found = ImportParsing.drafts(from: json, hints: hints)
            guard !found.isEmpty else {
                errorMessage = String(localized: "No reservation found. Make sure it's a booking confirmation, or enter it manually.")
                phase = .sources
                return
            }
            drafts = found
            if trip == nil, let first = found.first?["start_at"]?.date, let t = defaultTrip(near: first) { targetTripID = t.id }
            phase = .review
        } catch {
            errorMessage = Self.describe(error)
            phase = .sources
        }
    }

    static func describe(_ error: Error) -> String {
        if case APIError.server(413, _) = error { return String(localized: "That file is too large to import.") }
        if case APIError.server(415, _) = error { return String(localized: "That file type can't be imported. Try a PDF, email (.eml), HTML or a screenshot.") }
        return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    private func importText() async {
        let text = pastedText.trimmingCharacters(in: .whitespacesAndNewlines)
        original = OriginalFile(data: Data(text.utf8), filename: String(localized: "Confirmation.txt"), contentType: "text/plain")
        await run(String(localized: "Finding reservations…")) {
            var body: [String: JSON] = ["text": .string(text)]
            if let id = await serverTripID() { body["trip_id"] = .string(id) }
            return try await APIClient.shared.perform("POST", "/v1/imports/text", body: JSON.object(body).data)
        }
    }

    private func importFile(_ url: URL) async {
        let data: Data
        do { data = try VaultFiles.read(url) } catch {
            errorMessage = String(localized: "Couldn't read that file.")
            return
        }
        let mime = VaultFileType.mimeType(for: url)
        if mime.hasPrefix("image/") {
            await importImages([VaultImaging.jpeg(data) ?? data], keepAs: nil)
            return
        }
        original = OriginalFile(data: data, filename: url.lastPathComponent, contentType: mime)
        await upload(data: data, filename: url.lastPathComponent, mime: mime, ocrText: nil)
    }

    private func importPhotos(_ items: [PhotosPickerItem]) async {
        phase = .working(String(localized: "Reading your screenshots…"))
        var images: [Data] = []
        for item in items {
            if let raw = try? await item.loadTransferable(type: Data.self), let jpeg = VaultImaging.jpeg(raw) { images.append(jpeg) }
        }
        photoItems = []
        guard !images.isEmpty else {
            errorMessage = String(localized: "Couldn't load those photos.")
            phase = .sources
            return
        }
        await importImages(images, keepAs: nil)
    }

    private func importScan(_ pages: [UIImage]) async {
        let images = pages.compactMap { VaultImaging.downscaled($0, maxSide: 2400).jpegData(compressionQuality: 0.8) }
        guard !images.isEmpty else { return }
        await importImages(images, keepAs: VaultImaging.pdf(from: pages))
    }

    /// OCR on device, then upload the first image with all recognised text (the server never runs OCR).
    private func importImages(_ images: [Data], keepAs pdf: Data?) async {
        phase = .working(String(localized: "Reading text on this iPhone…"))
        let text: String
        do { text = try await OnDeviceOCR.recognize(images) } catch { text = "" }
        guard text.count >= 5 else {
            errorMessage = String(localized: "No text found in the image. Try a sharper screenshot or paste the text instead.")
            phase = .sources
            return
        }
        if let keep = pdf ?? (images.count > 1 ? VaultImaging.pdf(from: images.compactMap { UIImage(data: $0) }) : nil) {
            original = OriginalFile(data: keep, filename: String(localized: "Scanned confirmation.pdf"), contentType: "application/pdf")
        } else if let first = images.first {
            original = OriginalFile(data: first, filename: String(localized: "Confirmation screenshot.jpg"), contentType: "image/jpeg")
        }
        await upload(data: images[0], filename: "screenshot.jpg", mime: "image/jpeg", ocrText: text)
    }

    private func upload(data: Data, filename: String, mime: String, ocrText: String?) async {
        await run(String(localized: "Finding reservations…")) {
            var fields: [String: String] = [:]
            if let id = await serverTripID() { fields["trip_id"] = id }
            if let ocrText { fields["ocr_text"] = ocrText }
            return try await APIClient.shared.upload("/v1/imports/file", fileData: data, filename: filename, mimeType: mime, fields: fields)
        }
    }

    private func confirm() async {
        guard let target = targetTrip else { return }
        let included = Array(drafts.filter(\.include).prefix(20))
        guard !included.isEmpty else { return }
        errorMessage = nil
        phase = .working(String(localized: "Adding to \(target.title)…"))
        if target.remoteVersion == 0 { await syncNow() }
        guard target.remoteVersion > 0 else {
            errorMessage = String(localized: "This trip hasn't reached your TripLune server yet. Check your connection and try again.")
            phase = .review
            return
        }
        do {
            var body: [String: JSON] = ["trip_id": .string(target.id.uuidString), "items": .array(included.map(ImportParsing.payload))]
            if let documentID { body["document_id"] = .string(documentID) }
            let response: JSON = try await APIClient.shared.perform("POST", "/v1/imports/confirm", body: JSON.object(body).data)
            let results = response["results"]?.array ?? []
            let created = results.filter { $0["status"]?.string == "created" }
            let bookingIDs = created.compactMap { $0["booking_id"]?.string.flatMap(UUID.init(uuidString:)) }
            let eventIDs = created.compactMap { $0["event_id"]?.string.flatMap(UUID.init(uuidString:)) }
            await syncNow()
            if keepOriginal, let original { saveOriginal(original, to: target, bookingIDs: bookingIDs, eventID: eventIDs.first, title: included[0].title) }
            outcome = Outcome(created: created.count, duplicates: results.count - created.count,
                              titles: zip(included, results).filter { $0.1["status"]?.string == "created" }.map { $0.0.title })
            addedCount += 1
            phase = .done
            Task { await NotificationService.reschedule(for: target) }
        } catch {
            errorMessage = Self.describe(error)
            phase = .review
        }
    }

    private func saveOriginal(_ file: OriginalFile, to trip: Trip, bookingIDs: [UUID], eventID: UUID?, title: String) {
        let kind: VaultKind = file.contentType.hasPrefix("image/") && drafts.first?.category == "flight" ? .boarding_pass : .confirmation
        let doc = TripDocument(kind: kind.rawValue, title: String(localized: "Confirmation · \(title)"), filename: file.filename,
                               contentType: file.contentType, data: file.data)
        doc.remoteID = documentID
        doc.bookingID = bookingIDs.first
        doc.eventID = eventID
        doc.trip = trip
        context.insert(doc)
        for b in trip.bookings where bookingIDs.contains(b.id) { b.documentID = doc.id }
        context.saveQuietly()
    }
}

nonisolated struct ImportSourceTile: View {
    let title: LocalizedStringKey
    let subtitle: LocalizedStringKey
    let symbol: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.title2).foregroundStyle(tint)
            Text(title).font(.headline).foregroundStyle(.primary)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - Review card

struct ImportDraftCard: View {
    @Binding var draft: ImportDraft
    let zoneChoices: [TimeZone]

    private var kind: EventKind { EventKind(rawValue: draft.category) ?? .other }

    var body: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            HStack(spacing: Lune.Space.m) {
                CategoryIcon(kind: kind, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(draft.title).font(.headline).lineLimit(2)
                    Menu {
                        Picker("Type", selection: Binding(get: { draft.category }, set: { draft.category = $0; draft.edited = true })) {
                            ForEach(ImportParsing.categories, id: \.self) { c in
                                Label((EventKind(rawValue: c) ?? .other).label, systemImage: (EventKind(rawValue: c) ?? .other).symbol).tag(c)
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(kind.label)
                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .accessibilityLabel(Text("Type"))
                    .accessibilityValue(Text(kind.label))
                }
                Spacer()
                Toggle("Add", isOn: $draft.include).labelsHidden().tint(Lune.lagoon)
                    .accessibilityLabel(Text("Include \(draft.title)"))
            }
            if draft.duplicateOf != nil {
                Label("Looks like this booking is already in the trip. It's skipped unless you switch it on.",
                      systemImage: "square.on.square.badge.person.crop.fill")
                    .font(.footnote).foregroundStyle(Lune.warning)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Lune.warning.opacity(0.12), in: .rect(cornerRadius: 10, style: .continuous))
            }
            if draft.include {
                ForEach($draft.fields) { $field in
                    ImportFieldRow(field: $field, zoneChoices: zoneChoices) { draft.edited = true }
                }
            }
        }
        .luneCard()
        .opacity(draft.include ? 1 : 0.7)
        .animation(.spring(duration: 0.3), value: draft.include)
    }
}

struct ImportFieldRow: View {
    @Binding var field: ImportField
    let zoneChoices: [TimeZone]
    let onEdit: () -> Void

    private var zone: TimeZone { field.zoneID.flatMap(TimeZone.init(identifier:)) ?? .current }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(ImportParsing.label(for: field.key)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if field.needsReview {
                    Label(isEmpty ? "Missing" : "Please check", systemImage: "exclamationmark.circle.fill")
                        .font(.caption2.weight(.bold)).foregroundStyle(Lune.warning)
                }
            }
            editor
            if field.kind == .dateTime, field.date != nil {
                zoneMenu
            }
        }
        .padding(10)
        .background(field.needsReview ? Lune.warning.opacity(0.08) : Color.primary.opacity(0.03),
                    in: .rect(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(field.needsReview ? Lune.warning.opacity(0.6) : .clear, lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityHint(field.needsReview ? Text("TripLune isn't sure about this value. Please check it.") : Text(""))
    }

    private var isEmpty: Bool { field.kind == .dateTime || field.kind == .date ? field.date == nil : field.text.nonBlankOrNil == nil }

    @ViewBuilder private var editor: some View {
        switch field.kind {
        case .dateTime, .date:
            if let date = field.date {
                DatePicker(ImportParsing.label(for: field.key), selection: Binding(get: { date }, set: { field.date = $0; edited() }),
                           displayedComponents: field.kind == .date ? [.date] : [.date, .hourAndMinute])
                    .labelsHidden()
                    .environment(\.timeZone, field.kind == .date ? (TimeZone(identifier: "UTC") ?? .current) : zone)
            } else {
                Button {
                    field.date = Calendar.current.startOfDay(for: .now).addingTimeInterval(12 * 3600)
                    edited()
                } label: { Label("Add date", systemImage: "calendar.badge.plus") }
                .font(.subheadline)
            }
        case .number:
            TextField("0", text: Binding(get: { field.text }, set: { field.text = $0; edited() }))
                .keyboardType(.decimalPad)
                .font(.body.monospacedDigit())
        case .list:
            TextField("Names, separated by commas", text: Binding(get: { field.text }, set: { field.text = $0; edited() }))
                .textContentType(.name)
        case .text:
            TextField(ImportParsing.label(for: field.key), text: Binding(get: { field.text }, set: { field.text = $0; edited() }))
                .textInputAutocapitalization(field.key == "confirmation_code" || field.key == "flight_number" || field.key == "price_currency" ? .characters : .sentences)
                .autocorrectionDisabled(field.key != "title")
                .keyboardType(field.key == "manage_url" ? .URL : .default)
                .font(field.key == "confirmation_code" ? .body.monospaced().weight(.semibold) : .body)
        }
    }

    private var zoneMenu: some View {
        Menu {
            ForEach(zoneChoices, id: \.identifier) { tz in
                Button {
                    // Keep the wall-clock time, change the zone it's in.
                    if let d = field.date {
                        let offset = TimeInterval(zone.secondsFromGMT(for: d) - tz.secondsFromGMT(for: d))
                        field.date = d.addingTimeInterval(offset)
                    }
                    field.zoneID = tz.identifier
                    field.zoneAssumed = false
                    edited()
                } label: {
                    Text("\(tz.identifier.replacingOccurrences(of: "_", with: " ")) (\(TripClock.zoneLabel(tz)))")
                }
            }
        } label: {
            Label {
                Text(field.zoneAssumed
                     ? "Local time in \(zone.identifier.replacingOccurrences(of: "_", with: " ")) — assumed, tap to change"
                     : "Local time in \(zone.identifier.replacingOccurrences(of: "_", with: " "))")
            } icon: { Image(systemName: "globe") }
            .font(.caption)
            .foregroundStyle(field.zoneAssumed ? Lune.warning : .secondary)
        }
    }

    private func edited() {
        field.needsReview = false
        onEdit()
    }
}
