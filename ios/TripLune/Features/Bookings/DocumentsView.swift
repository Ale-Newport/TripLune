import PhotosUI
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Offline vault for a trip's tickets, boarding passes, confirmations, insurance and ID copies. Everything is stored
/// on this device (SwiftData external storage with file protection) and opens without a connection.
struct DocumentsView: View {
    let trip: Trip
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL

    @AppStorage(VaultLock.defaultsKey) private var lockSensitive = true
    @State private var unlocked = false
    @State private var filter: VaultKind?
    @State private var openRequest: TripDocument?
    @State private var showFiles = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showScanner = false
    @State private var cameraDenied = false
    @State private var scannerUnavailable = false
    @State private var editing: TripDocument?
    @State private var linking: TripDocument?
    @State private var renaming: TripDocument?
    @State private var renameText = ""
    @State private var deleting: TripDocument?
    @State private var share: VaultShareItem?
    @State private var remote: [RemoteDoc] = []
    @State private var downloading: Set<String> = []
    @State private var working = false

    private var documents: [TripDocument] {
        trip.documents.sorted { $0.createdAt > $1.createdAt }
    }
    private var visible: [TripDocument] {
        guard let filter else { return documents }
        return documents.filter { VaultKind(raw: $0.kindRaw) == filter }
    }
    private var kindsPresent: [VaultKind] {
        let set = Set(documents.map { VaultKind(raw: $0.kindRaw) })
        return VaultKind.allCases.filter { set.contains($0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Lune.Space.xl) {
                header
                if documents.isEmpty && remote.isEmpty {
                    EmptyStateView(symbol: "doc.on.doc", title: "No documents yet",
                                   message: "Add tickets, boarding passes, confirmations and insurance so they open even without a connection.")
                    addButtons
                } else {
                    if kindsPresent.count > 1 { filterBar }
                    LazyVStack(spacing: Lune.Space.m) {
                        ForEach(visible) { doc in row(doc) }
                    }
                    if !remote.isEmpty { remoteSection }
                }
                lockCard
            }
            .padding(Lune.Space.l)
        }
        .luneScreenBackground()
        .navigationTitle("Documents")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { addMenu }
        }
        .vaultOpener($openRequest)
        .fileImporter(isPresented: $showFiles, allowedContentTypes: VaultFileType.importableTypes, allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { addFiles(urls) }
        }
        .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 10, matching: .images)
        .onChange(of: photoItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await addPhotos(items) }
        }
        .fullScreenCover(isPresented: $showScanner) {
            VaultDocumentScanner { images in
                showScanner = false
                addScan(images)
            } onCancel: { showScanner = false }
            .ignoresSafeArea()
        }
        .sheet(item: $editing) { doc in VaultDocumentEditor(trip: trip, document: doc, isNew: true) }
        .sheet(item: $linking) { doc in VaultDocumentEditor(trip: trip, document: doc, isNew: false) }
        .sheet(item: $share) { item in VaultActivitySheet(url: item.url).presentationDetents([.medium, .large]) }
        .alert("Rename document", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") {
                if let doc = renaming, let name = renameText.nonBlankOrNil { doc.title = name; context.saveQuietly() }
                renaming = nil
            }
        }
        .confirmationDialog("Delete document?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { doc in
            Button("Delete “\(doc.title)”", role: .destructive) { delete(doc) }
        } message: { doc in
            Text(doc.remoteID != nil
                 ? "It's removed from this device and from your TripLune server. This can't be undone."
                 : "It's removed from this device. This can't be undone.")
        }
        .alert("Camera access is off", isPresented: $cameraDenied) {
            Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) } }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("Allow camera access in Settings to scan tickets and documents. You can still add files and photos.")
        }
        .alert("Scanning isn't available", isPresented: $scannerUnavailable) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This device can't run the document scanner. Add a photo or a file instead.")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { unlocked = false }
        }
        .task {
            VaultFiles.cleanUpLeftoversOnce()
            await loadRemote()
        }
        .overlay { if working { ProgressView().controlSize(.large).padding(24).luneGlass(radius: 20) } }
    }

    // MARK: Sections

    private var header: some View {
        HStack(spacing: Lune.Space.m) {
            Image(systemName: "lock.doc.fill")
                .font(.title2)
                .foregroundStyle(.white)
                .frame(width: 48, height: 48)
                .background(Lune.dusk, in: .rect(cornerRadius: 14, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(documents.count) documents").font(.luneHeadline)
                Text("Stored on this iPhone · open without a connection").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ChoiceChip(title: "All", isOn: filter == nil) { withAnimation(.snappy) { filter = nil } }
                ForEach(kindsPresent) { kind in
                    ChoiceChip(title: kind.label, symbol: kind.symbol, isOn: filter == kind) {
                        withAnimation(.snappy) { filter = filter == kind ? nil : kind }
                    }
                }
            }
        }
        .scrollClipDisabled()
    }

    private var addMenu: some View {
        Menu {
            Button { showFiles = true } label: { Label("From Files", systemImage: "folder") }
            Button { showPhotos = true } label: { Label("From Photos", systemImage: "photo.on.rectangle") }
            Button { startScanner() } label: { Label("Scan document", systemImage: "doc.viewfinder") }
        } label: {
            Label("Add document", systemImage: "plus")
        }
    }

    private var addButtons: some View {
        VStack(spacing: Lune.Space.s) {
            Button { startScanner() } label: { Label("Scan a document", systemImage: "doc.viewfinder") }
                .buttonStyle(.lunePrimary)
            HStack(spacing: Lune.Space.s) {
                Button { showFiles = true } label: { Label("Files", systemImage: "folder").frame(maxWidth: .infinity) }
                Button { showPhotos = true } label: { Label("Photos", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity) }
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
        }
    }

    private func row(_ doc: TripDocument) -> some View {
        let kind = VaultKind(raw: doc.kindRaw)
        let locked = lockSensitive && kind.isSensitive && !unlocked
        return Button { openRequest = doc } label: {
            HStack(spacing: Lune.Space.m) {
                VaultThumbnail(document: doc, locked: locked)
                VStack(alignment: .leading, spacing: 4) {
                    Text(doc.title).font(.headline).foregroundStyle(.primary).lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 6) {
                        Label(kind.label, systemImage: kind.symbol).foregroundStyle(kind.tint)
                        if let size = VaultFiles.byteCount(doc) { Text("· \(size)").foregroundStyle(.secondary) }
                    }
                    .font(.caption.weight(.semibold))
                    if let linked = linkedTitle(doc) {
                        Label(linked, systemImage: "link").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    if doc.data != nil { OfflineBadge() }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
        }
        .buttonStyle(.pressable)
        .contextMenu {
            Button { openRequest = doc } label: { Label("Open", systemImage: "eye") }
            Button { shareDocument(doc) } label: { Label("Share", systemImage: "square.and.arrow.up") }
            Button { renameText = doc.title; renaming = doc } label: { Label("Rename", systemImage: "pencil") }
            Button { linking = doc } label: { Label("Kind & link…", systemImage: "link") }
            Divider()
            Button(role: .destructive) { deleting = doc } label: { Label("Delete", systemImage: "trash") }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(locked ? "Locked. Double-tap to unlock and open." : "Double-tap to open."))
        .accessibilityActions {
            Button("Share") { shareDocument(doc) }
            Button("Rename") { renameText = doc.title; renaming = doc }
            Button("Change kind or link") { linking = doc }
            Button("Delete") { deleting = doc }
        }
    }

    private var remoteSection: some View {
        VStack(alignment: .leading, spacing: Lune.Space.s) {
            SectionHeader(title: "On your TripLune server", subtitle: "Download to keep a copy on this iPhone")
            ForEach(remote) { item in
                HStack {
                    Image(systemName: "icloud").foregroundStyle(.secondary).accessibilityHidden(true)
                    VStack(alignment: .leading) {
                        Text(item.filename).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(VaultKind(raw: item.kind).label).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if downloading.contains(item.id) {
                        ProgressView()
                    } else {
                        Button("Download") { Task { await download(item) } }
                            .buttonStyle(.bordered)
                            .disabled(!Connectivity.shared.isOnline)
                    }
                }
                .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
            }
        }
    }

    private var lockCard: some View {
        VStack(alignment: .leading, spacing: Lune.Space.s) {
            Toggle(isOn: $lockSensitive) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lock sensitive documents").font(.subheadline.weight(.semibold))
                    Text("Passport, visa, ID and insurance copies need \(Text(VaultLock.biometryName)) to open.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .tint(Lune.accent)
            if lockSensitive, documents.contains(where: { VaultKind(raw: $0.kindRaw).isSensitive }), !unlocked {
                Button {
                    Task {
                        let outcome = await VaultLock.authenticate(reason: String(localized: "Show previews of sensitive documents"))
                        withAnimation { unlocked = outcome != .cancelled }
                    }
                } label: { Label("Show sensitive previews", systemImage: "lock.open") }
                .font(.subheadline.weight(.semibold))
            }
            Text("Documents stay on this device. Nothing is uploaded unless you import a confirmation.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .luneCard()
    }

    // MARK: Actions

    private func linkedTitle(_ doc: TripDocument) -> String? {
        if let id = doc.bookingID, let b = trip.liveBookings.first(where: { $0.id == id }) { return b.title }
        if let id = doc.eventID, let e = trip.liveEvents.first(where: { $0.id == id }) { return e.title }
        return nil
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

    @discardableResult
    private func insert(data: Data, filename: String, contentType: String, title: String) -> TripDocument {
        let kind = VaultKind.guess(filename: filename, contentType: contentType)
        let doc = TripDocument(kind: kind.rawValue, title: title, filename: filename, contentType: contentType, data: data)
        doc.trip = trip
        context.insert(doc)
        context.saveQuietly()
        return doc
    }

    private func addFiles(_ urls: [URL]) {
        var last: TripDocument?
        var failed = 0
        for url in urls {
            do {
                let data = try VaultFiles.read(url)
                let name = url.lastPathComponent
                last = insert(data: data, filename: name, contentType: VaultFileType.mimeType(for: url),
                              title: url.deletingPathExtension().lastPathComponent)
            } catch {
                failed += 1
            }
        }
        if failed > 0 { appState.show(String(localized: "\(failed) file(s) couldn't be read"), symbol: "exclamationmark.triangle.fill", error: true) }
        if urls.count == 1, let last { editing = last } else if last != nil { appState.show(String(localized: "Documents added")) }
        rescheduleReminders()
    }

    private func addPhotos(_ items: [PhotosPickerItem]) async {
        working = true
        defer { working = false; photoItems = [] }
        var added: [TripDocument] = []
        for (i, item) in items.enumerated() {
            guard let raw = try? await item.loadTransferable(type: Data.self), let data = VaultImaging.jpeg(raw) else { continue }
            let name = items.count > 1 ? String(localized: "Photo \(i + 1)") : String(localized: "Photo")
            added.append(insert(data: data, filename: "\(name).jpg", contentType: "image/jpeg", title: name))
        }
        if added.count == 1 { editing = added[0] } else if !added.isEmpty { appState.show(String(localized: "\(added.count) photos added")) }
        rescheduleReminders()
    }

    private func addScan(_ images: [UIImage]) {
        guard !images.isEmpty else { return }
        let pdf = VaultImaging.pdf(from: images)
        let title = String(localized: "Scan \(Date.now.formatted(date: .abbreviated, time: .shortened))")
        editing = insert(data: pdf, filename: "\(title).pdf", contentType: "application/pdf", title: title)
        rescheduleReminders()
    }

    private func shareDocument(_ doc: TripDocument) {
        Task {
            if VaultLock.needsUnlock(doc), await VaultLock.authenticate(reason: String(localized: "Share “\(doc.title)”")) == .cancelled { return }
            do { share = VaultShareItem(url: try VaultFiles.temporaryCopy(of: doc)) } catch {
                appState.show(String(localized: "This document isn't stored on this device"), symbol: "icloud.slash", error: true)
            }
        }
    }

    private func delete(_ doc: TripDocument) {
        let remoteID = doc.remoteID
        for b in trip.bookings where b.documentID == doc.id { b.documentID = nil }
        context.delete(doc)
        context.saveQuietly()
        appState.show(String(localized: "Document deleted"), symbol: "trash.fill")
        rescheduleReminders()
        if let remoteID, APIClient.shared.baseURL != nil, APIClient.shared.isSignedIn {
            Task { _ = try? await APIClient.shared.perform("DELETE", "/v1/documents/\(remoteID)") as Empty }
        }
    }

    private func rescheduleReminders() {
        Task { await TripExtraReminders.reschedule(for: trip) }
    }

    // MARK: Server copies (imports and forwarded emails)

    nonisolated struct RemoteDoc: Identifiable, Decodable, Sendable {
        let id: String
        let filename: String
        let kind: String
        let contentType: String?
        enum CodingKeys: String, CodingKey { case id, filename, kind; case contentType = "content_type" }
    }

    private func loadRemote() async {
        guard APIClient.shared.baseURL != nil, APIClient.shared.isSignedIn, trip.remoteVersion > 0, Connectivity.shared.isOnline else { return }
        guard let list: [RemoteDoc] = try? await APIClient.shared.send("GET", "/v1/trips/\(trip.id.uuidString.lowercased())/documents") else { return }
        let local = Set(trip.documents.compactMap { $0.remoteID?.lowercased() })
        remote = list.filter { !local.contains($0.id.lowercased()) }
    }

    private func download(_ item: RemoteDoc) async {
        downloading.insert(item.id)
        defer { downloading.remove(item.id) }
        do {
            let request = try APIClient.shared.request("GET", "/v1/documents/\(item.id)/content")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError.notFound }
            let doc = insert(data: data, filename: item.filename, contentType: item.contentType ?? "application/octet-stream",
                             title: (item.filename as NSString).deletingPathExtension)
            doc.kindRaw = VaultKind(raw: item.kind).rawValue
            doc.remoteID = item.id
            context.saveQuietly()
            withAnimation { remote.removeAll { $0.id == item.id } }
            appState.show(String(localized: "Saved for offline use"), symbol: "arrow.down.circle.fill")
        } catch {
            appState.show(String(localized: "Download failed"), symbol: "exclamationmark.triangle.fill", error: true)
        }
    }
}

// MARK: - Thumbnail

struct VaultThumbnail: View {
    let document: TripDocument
    var locked: Bool
    @State private var image: UIImage?
    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 56

    var body: some View {
        let kind = VaultKind(raw: document.kindRaw)
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(kind.tint.opacity(0.14))
            if let image, !locked {
                FillImage(image: image)
            } else {
                Image(systemName: locked ? "lock.fill" : VaultFileType.symbol(for: document))
                    .font(.title3).foregroundStyle(kind.tint)
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .task(id: document.id) { image = VaultImaging.thumbnail(for: document) }
        .accessibilityHidden(true)
    }
}

// MARK: - Edit kind, title and link

/// Name a document, choose its kind and link it to a booking or itinerary item.
struct VaultDocumentEditor: View {
    let trip: Trip
    let document: TripDocument
    var isNew: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var title = ""
    @State private var kind: VaultKind = .other
    @State private var link: LinkChoice = .none

    enum LinkChoice: Hashable { case none, booking(UUID), event(UUID) }

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") {
                    TextField("Title", text: $title)
                }
                Section {
                    Picker("Kind", selection: $kind) {
                        ForEach(VaultKind.allCases) { k in Label(k.label, systemImage: k.symbol).tag(k) }
                    }
                } footer: {
                    if kind.isSensitive && VaultLock.isEnabled {
                        Text("This kind is locked behind \(Text(VaultLock.biometryName)).")
                    }
                }
                Section("Linked to") {
                    Picker("Booking or plan", selection: $link) {
                        Text("Nothing").tag(LinkChoice.none)
                        if !trip.liveBookings.isEmpty {
                            Section("Bookings") {
                                ForEach(trip.liveBookings) { b in Text(b.title).tag(LinkChoice.booking(b.id)) }
                            }
                        }
                        Section("Itinerary") {
                            ForEach(trip.liveEvents.filter { $0.kind != .note }) { e in Text(e.title).tag(LinkChoice.event(e.id)) }
                        }
                    }
                    .pickerStyle(.navigationLink)
                }
            }
            .navigationTitle(isNew ? "New document" : "Edit document")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done", action: save).disabled(title.nonBlankOrNil == nil) }
                if !isNew { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            }
            .onAppear {
                title = document.title
                kind = VaultKind(raw: document.kindRaw)
                if let id = document.bookingID { link = .booking(id) } else if let id = document.eventID { link = .event(id) }
            }
        }
    }

    private func save() {
        document.title = title.nonBlankOrNil ?? document.title
        document.kindRaw = kind.rawValue
        for b in trip.bookings where b.documentID == document.id { b.documentID = nil }
        switch link {
        case .none:
            document.bookingID = nil
            document.eventID = nil
        case .booking(let id):
            document.bookingID = id
            let booking = trip.liveBookings.first { $0.id == id }
            document.eventID = booking.flatMap { BookingLinker.linkedEvent(for: $0, in: trip.liveEvents)?.id }
            booking?.documentID = document.id
        case .event(let id):
            document.eventID = id
            document.bookingID = trip.liveEvents.first { $0.id == id }.flatMap { BookingLinker.linkedBooking(for: $0, in: trip)?.id }
        }
        context.saveQuietly()
        Task { await TripExtraReminders.reschedule(for: trip) }
        dismiss()
    }
}
