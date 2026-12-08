import Photos
import SwiftData
import SwiftUI

// MARK: - Photos grid (by day / stop / event) with manual corrections

struct MemoryPhotosSection: View {
    let trip: Trip
    let openPhotos: ([MemoryPhoto], MemoryPhoto) -> Void
    let addPhotos: () -> Void
    let findPhotos: () -> Void
    @Environment(\.modelContext) private var context
    @State private var grouping: Grouping = .day
    @State private var showHidden = false
    @State private var captionTarget: MemoryPhoto?
    @State private var captionDraft = ""
    @State private var moveTarget: MemoryPhoto?
    @State private var removeTarget: MemoryPhoto?
    @State private var reorganised = 0

    enum Grouping: String, CaseIterable, Identifiable {
        case day, stop, event
        var id: String { rawValue }
        var label: LocalizedStringKey { switch self { case .day: "By day"; case .stop: "By place"; case .event: "By plan" } }
    }

    struct PhotoGroup: Identifiable {
        let id: String
        let title: String
        let subtitle: String?
        let photos: [MemoryPhoto]
    }

    var body: some View {
        let visible = trip.photos.filter { !$0.isHidden }.sorted { ($0.takenAt ?? .distantFuture) < ($1.takenAt ?? .distantFuture) }
        let hidden = trip.photos.filter(\.isHidden)
        VStack(alignment: .leading, spacing: Lune.Space.l) {
            if trip.photos.isEmpty {
                VStack(spacing: Lune.Space.m) {
                    EmptyStateView(symbol: "photo.stack", title: "No photos yet",
                                   message: "Choose photos, or let TripLune find the ones you took during the trip. They stay in your library — TripLune only keeps a reference.")
                    Button(action: findPhotos) { Label("Find photos from this trip", systemImage: "sparkle.magnifyingglass") }
                        .buttonStyle(.lunePrimary)
                    Button(action: addPhotos) { Label("Choose photos", systemImage: "photo.on.rectangle.angled") }
                        .buttonStyle(.bordered)
                }
                .luneCard()
            } else {
                Picker("Group photos", selection: $grouping.animation(.snappy)) {
                    ForEach(Grouping.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                ForEach(groups(visible)) { group in
                    VStack(alignment: .leading, spacing: Lune.Space.s) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(group.title).font(.luneHeadline)
                            if let subtitle = group.subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
                            Spacer()
                            Text("\(group.photos.count)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)
                        grid(group.photos)
                    }
                }
                organiseCard(visible: visible)
                if !hidden.isEmpty {
                    DisclosureGroup(isExpanded: $showHidden) {
                        grid(hidden).padding(.top, Lune.Space.s)
                    } label: {
                        Label("Hidden (\(hidden.count))", systemImage: "eye.slash").font(.subheadline.weight(.semibold))
                    }
                    .luneCard(padding: Lune.Space.m)
                }
            }
        }
        .alert("Caption", isPresented: Binding(get: { captionTarget != nil }, set: { if !$0 { captionTarget = nil } })) {
            TextField("Say something about this photo", text: $captionDraft)
            Button("Save") {
                captionTarget?.caption = captionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : captionDraft
                context.saveQuietly()
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $moveTarget) { photo in
            NavigationStack { MemoryMoveSheet(trip: trip, photo: photo) }
        }
        .confirmationDialog("Remove from this trip?", isPresented: Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } }),
                            titleVisibility: .visible, presenting: removeTarget) { photo in
            Button("Remove from trip", role: .destructive) { MemoryPhotoActions.remove(photo, context: context) }
        } message: { _ in
            Text("The photo stays in your library.")
        }
        .sensoryFeedback(.success, trigger: reorganised)
    }

    private func grid(_ photos: [MemoryPhoto]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 3)], spacing: 3) {
            ForEach(photos) { p in
                Button { openPhotos(photos, p) } label: {
                    Color.clear.aspectRatio(1, contentMode: .fit)
                        .overlay { MemoryPhotoImage(photo: p, pixel: 300) }
                        .clipped()
                        .overlay(alignment: .bottomLeading) {
                            HStack(spacing: 3) {
                                if p.isFavorite { Image(systemName: "heart.fill") }
                                if p.caption?.isEmpty == false { Image(systemName: "text.bubble.fill") }
                                if p.lat == nil { Image(systemName: "location.slash.fill").accessibilityLabel(Text("No location")) }
                            }
                            .font(.caption2).foregroundStyle(.white).shadow(radius: 2).padding(5)
                        }
                        .opacity(p.isHidden ? 0.5 : 1)
                }
                .buttonStyle(.plain)
                .contextMenu { menu(p) } preview: {
                    MemoryPhotoImage(photo: p, pixel: 900, fill: false).frame(width: 300, height: 300)
                }
            }
        }
        .clipShape(.rect(cornerRadius: Lune.Radius.m, style: .continuous))
    }

    @ViewBuilder
    private func menu(_ p: MemoryPhoto) -> some View {
        Button { p.isFavorite.toggle(); context.saveQuietly() } label: {
            Label(p.isFavorite ? "Remove from favourites" : "Favourite", systemImage: p.isFavorite ? "heart.slash" : "heart")
        }
        Button { captionDraft = p.caption ?? ""; captionTarget = p } label: { Label("Caption", systemImage: "text.bubble") }
        Button { moveTarget = p } label: { Label("Move…", systemImage: "arrow.up.and.down.and.arrow.left.and.right") }
        Button { p.isHidden.toggle(); context.saveQuietly() } label: {
            Label(p.isHidden ? "Show in memories" : "Hide", systemImage: p.isHidden ? "eye" : "eye.slash")
        }
        Divider()
        Button(role: .destructive) { removeTarget = p } label: { Label("Remove from trip", systemImage: "minus.circle") }
    }

    private func groups(_ photos: [MemoryPhoto]) -> [PhotoGroup] {
        let cal = MemoryModelBridge.calendar(for: trip)
        switch grouping {
        case .day:
            let tripStart = trip.startDate.map { Calendar.current.dateComponents([.year, .month, .day], from: $0) }.flatMap(cal.date(from:))
            let grouped = Dictionary(grouping: photos.filter { $0.takenAt != nil }) { cal.startOfDay(for: $0.takenAt!) }
            var out = grouped.keys.sorted().map { day -> PhotoGroup in
                let n = tripStart.flatMap { cal.dateComponents([.day], from: $0, to: day).day }.map { $0 + 1 }
                return PhotoGroup(id: "d\(day.timeIntervalSince1970)",
                             title: day.formatted(.dateTime.weekday(.wide).day().month(.wide)),
                             subtitle: n.flatMap { $0 >= 1 && $0 <= max(trip.days.count, 1) ? String(localized: "Day \($0)") : nil },
                             photos: grouped[day]!)
            }
            let undated = photos.filter { $0.takenAt == nil }
            if !undated.isEmpty { out.append(PhotoGroup(id: "undated", title: String(localized: "No date"), subtitle: nil, photos: undated)) }
            return out
        case .stop:
            var out: [PhotoGroup] = trip.liveStops.compactMap { s in
                let ps = photos.filter { $0.stopID == s.id }
                return ps.isEmpty ? nil : PhotoGroup(id: s.id.uuidString, title: s.name, subtitle: nil, photos: ps)
            }
            let unplaced = photos.filter { p in p.stopID == nil || !trip.liveStops.contains { $0.id == p.stopID } }
            if !unplaced.isEmpty {
                out.append(PhotoGroup(id: "unplaced", title: String(localized: "Not placed"),
                                 subtitle: String(localized: "No location, or far from every stop"), photos: unplaced))
            }
            return out
        case .event:
            var out: [PhotoGroup] = trip.liveEvents.compactMap { e in
                let ps = photos.filter { $0.eventID == e.id }
                return ps.isEmpty ? nil : PhotoGroup(id: e.id.uuidString, title: e.title,
                                                subtitle: e.startAt?.formatted(.dateTime.weekday(.abbreviated).hour().minute()), photos: ps)
            }
            let other = photos.filter { p in p.eventID == nil || !trip.liveEvents.contains { $0.id == p.eventID } }
            if !other.isEmpty {
                out.append(PhotoGroup(id: "other", title: String(localized: "Other moments"),
                                 subtitle: String(localized: "Not taken during a plan"), photos: other))
            }
            return out
        }
    }

    private func organiseCard(visible: [MemoryPhoto]) -> some View {
        let unlocated = visible.filter { $0.lat == nil }.count
        return VStack(alignment: .leading, spacing: 8) {
            Label("How photos are organised", systemImage: "wand.and.stars").font(.subheadline.weight(.semibold))
            Text("Photos with a location go to the nearest stop, and to a plan when they were taken during it less than 1 km away. Photos without a location are never guessed — move them yourself.")
                .font(.caption).foregroundStyle(.secondary)
            if unlocated > 0 {
                Text("\(unlocated) photo(s) have no location.").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            Button {
                MemoryModelBridge.organise(trip)
                context.saveQuietly()
                reorganised += 1
            } label: {
                Label("Re-organise automatically", systemImage: "arrow.triangle.2.circlepath")
            }
            .font(.subheadline.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
    }
}

enum MemoryPhotoActions {
    static func remove(_ photo: MemoryPhoto, context: ModelContext) {
        MemoryThumbCache.remove(photo.id)
        if let trip = photo.trip {
            for j in trip.journal where j.photoIDs.contains(photo.id.uuidString) { j.photoIDs.removeAll { $0 == photo.id.uuidString } }
        }
        context.delete(photo)
        context.saveQuietly()
    }
}

// MARK: - Viewer

struct MemoryPhotoViewer: View {
    let trip: Trip
    let photos: [MemoryPhoto]
    @State var selection: UUID
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var editingCaption = false
    @State private var captionDraft = ""
    @State private var moveTarget: MemoryPhoto?
    @State private var confirmRemove = false
    @State private var chromeHidden = false

    private var current: MemoryPhoto? { photos.first { $0.id == selection } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $selection) {
                ForEach(photos) { p in
                    MemoryPhotoImage(photo: p, pixel: 2048, fill: false)
                        .tag(p.id)
                        .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { chromeHidden.toggle() } }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            if !chromeHidden, let p = current {
                VStack {
                    HStack {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark").font(.headline).frame(width: 44, height: 44)
                        }
                        .buttonStyle(.glass)
                        .accessibilityLabel(Text("Close"))
                        Spacer()
                        if let index = photos.firstIndex(where: { $0.id == selection }) {
                            Text("\(index + 1) of \(photos.count)").font(.subheadline.weight(.semibold)).monospacedDigit()
                                .padding(.horizontal, 12).padding(.vertical, 8).luneGlass(radius: 20)
                        }
                    }
                    .padding(.horizontal)
                    Spacer()
                    infoPanel(p)
                }
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .alert("Caption", isPresented: $editingCaption) {
            TextField("Say something about this photo", text: $captionDraft)
            Button("Save") {
                current?.caption = captionDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : captionDraft
                context.saveQuietly()
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $moveTarget) { photo in NavigationStack { MemoryMoveSheet(trip: trip, photo: photo) } }
        .confirmationDialog("Remove from this trip?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove from trip", role: .destructive) {
                if let p = current {
                    let next = photos.first { $0.id != p.id }
                    MemoryPhotoActions.remove(p, context: context)
                    if let next { selection = next.id } else { dismiss() }
                }
            }
        } message: {
            Text("The photo stays in your library.")
        }
    }

    private func infoPanel(_ p: MemoryPhoto) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let caption = p.caption, !caption.isEmpty {
                Text(caption).font(.body.weight(.medium))
            }
            HStack(spacing: 8) {
                if let t = p.takenAt {
                    Text(t, format: .dateTime.weekday(.abbreviated).day().month().hour().minute())
                }
                if let place = p.placeName {
                    Label(place, systemImage: "mappin.and.ellipse").lineLimit(1)
                } else if p.lat == nil {
                    Label("No location", systemImage: "location.slash")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 0) {
                action(p.isFavorite ? "Favourite" : "Favourite", p.isFavorite ? "heart.fill" : "heart", tint: p.isFavorite ? Lune.coral : .primary) {
                    p.isFavorite.toggle(); context.saveQuietly()
                }
                .sensoryFeedback(.impact(weight: .light), trigger: p.isFavorite)
                action("Caption", "text.bubble") { captionDraft = p.caption ?? ""; editingCaption = true }
                action("Move", "arrow.up.and.down.and.arrow.left.and.right") { moveTarget = p }
                action(p.isHidden ? "Unhide" : "Hide", p.isHidden ? "eye" : "eye.slash") { p.isHidden.toggle(); context.saveQuietly() }
                action("Remove", "minus.circle") { confirmRemove = true }
            }
        }
        .padding(Lune.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .luneGlass(radius: Lune.Radius.l)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }

    private func action(_ title: LocalizedStringKey, _ symbol: String, tint: Color = .primary, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.title3).foregroundStyle(tint)
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Move (manual placement)

struct MemoryMoveSheet: View {
    let trip: Trip
    let photo: MemoryPhoto
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var takenAt = Date.now
    @State private var setDate = false

    var body: some View {
        List {
            Section {
                Button {
                    photo.locationSource = photo.lat != nil ? "exif" : nil
                    MemoryModelBridge.organise(trip)
                    context.saveQuietly()
                    dismiss()
                } label: {
                    Label("Place automatically", systemImage: "wand.and.stars")
                }
                Button {
                    assign(stop: nil, event: nil, name: nil)
                } label: {
                    Label("Not placed", systemImage: "questionmark.circle")
                }
            } footer: {
                Text(photo.lat == nil ? "This photo has no location, so TripLune won't place it on its own."
                     : "Manual choices are kept when photos are re-organised.")
            }
            if photo.takenAt == nil {
                Section("Date") {
                    Toggle("Set the day it was taken", isOn: $setDate)
                    if setDate {
                        DatePicker("Taken", selection: $takenAt, in: dateRange)
                        Button("Save date") {
                            photo.takenAt = takenAt
                            context.saveQuietly()
                            dismiss()
                        }
                    }
                }
            }
            if !trip.liveStops.isEmpty {
                Section("Stops") {
                    ForEach(trip.liveStops) { s in
                        row(title: s.name, symbol: "mappin.and.ellipse", selected: photo.stopID == s.id && photo.eventID == nil) {
                            assign(stop: s.id, event: nil, name: s.name)
                        }
                    }
                }
            }
            let events = trip.liveEvents.filter { $0.status != .cancelled }
            if !events.isEmpty {
                Section("Plans") {
                    ForEach(events) { e in
                        row(title: e.title, subtitle: e.startAt?.formatted(.dateTime.weekday(.abbreviated).day().hour().minute()),
                            symbol: e.kind.symbol, selected: photo.eventID == e.id) {
                            assign(stop: e.stopID ?? photo.stopID, event: e.id, name: e.title)
                        }
                    }
                }
            }
        }
        .navigationTitle("Move photo")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        .onAppear { takenAt = trip.startDate ?? .now }
    }

    private var dateRange: ClosedRange<Date> {
        let s = trip.startDate.map { Calendar.current.date(byAdding: .day, value: -7, to: $0)! } ?? .distantPast
        let e = (trip.endDate ?? trip.startDate).map { Calendar.current.date(byAdding: .day, value: 8, to: $0)! } ?? .now
        return s...max(s, e)
    }

    private func row(title: String, subtitle: String? = nil, symbol: String, selected: Bool, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack {
                Image(systemName: symbol).foregroundStyle(Lune.accent).frame(width: 24)
                VStack(alignment: .leading) {
                    Text(title).foregroundStyle(.primary)
                    if let subtitle { Text(subtitle).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(Lune.accent) }
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func assign(stop: UUID?, event: UUID?, name: String?) {
        photo.stopID = stop
        photo.eventID = event
        photo.placeName = name
        photo.locationSource = "manual"
        context.saveQuietly()
        dismiss()
    }
}

// MARK: - Find photos from this trip (opt-in library read)

struct MemoryFindPhotosSheet: View {
    let trip: Trip
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @State private var status: PHAuthorizationStatus = MemoryPhotoSource.status
    @State private var assets: [MemoryPhotoSource.AssetInfo] = []
    @State private var selected: Set<String> = []
    @State private var loading = false
    @State private var asked = false

    var body: some View {
        Group {
            if trip.startDate == nil {
                EmptyStateView(symbol: "calendar.badge.exclamationmark", title: "Add trip dates first",
                               message: "TripLune looks for photos taken between the trip's start and end dates.")
            } else if !asked && status == .notDetermined {
                intro
            } else if status == .denied || status == .restricted {
                VStack(spacing: Lune.Space.l) {
                    EmptyStateView(symbol: "photo.badge.exclamationmark", title: "Photo access is off",
                                   message: "Allow access to your photos in Settings, or add photos one by one with the picker — that works without access.")
                    Button("Open Settings") { AppSettingsOpener.open() }.buttonStyle(.lunePrimary)
                }
                .padding()
            } else if loading {
                ProgressView("Looking through your library…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if assets.isEmpty {
                VStack(spacing: Lune.Space.l) {
                    EmptyStateView(symbol: "photo.on.rectangle", title: "No new photos found",
                                   message: status == .limited ? "TripLune can only see the photos you've shared with it. You can share more in Settings."
                                   : "There are no photos from these dates that aren't already in your memories.")
                    if status == .limited { Button("Open Settings") { AppSettingsOpener.open() } }
                }
                .padding()
            } else {
                results
            }
        }
        .navigationTitle("Find trip photos")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            if !assets.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button(selected.count == assets.count ? "Select none" : "Select all") {
                        selected = selected.count == assets.count ? [] : Set(assets.map(\.id))
                    }
                }
            }
        }
        .task { if status != .notDetermined { await load() } }
    }

    private var intro: some View {
        ScrollView {
            VStack(spacing: Lune.Space.xl) {
                Image(systemName: "sparkle.magnifyingglass").font(.system(size: 56)).foregroundStyle(Lune.accent)
                    .padding(.top, Lune.Space.xxl)
                Text("Find photos from this trip").font(.luneTitle2).multilineTextAlignment(.center)
                VStack(alignment: .leading, spacing: Lune.Space.m) {
                    Label("TripLune looks for photos taken between \(dateText).", systemImage: "calendar")
                    Label("You choose which ones to add. Nothing is added automatically.", systemImage: "checkmark.circle")
                    Label("Photos stay in your library. TripLune keeps a reference, never a copy on a server.", systemImage: "lock.fill")
                    Label("Limited access is fine — share only the albums you want.", systemImage: "rectangle.stack.badge.person.crop")
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .luneCard()
                Button {
                    Task {
                        asked = true
                        status = await MemoryPhotoSource.requestRead()
                        await load()
                    }
                } label: {
                    Text("Continue")
                }
                .buttonStyle(.lunePrimary)
            }
            .padding()
        }
    }

    private var results: some View {
        VStack(spacing: 0) {
            if status == .limited {
                Label("Limited access: showing only photos you've shared with TripLune.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal).padding(.vertical, 8)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 3)], spacing: 3) {
                    ForEach(assets) { a in
                        let on = selected.contains(a.id)
                        Button {
                            if on { selected.remove(a.id) } else { selected.insert(a.id) }
                        } label: {
                            Color.clear.aspectRatio(1, contentMode: .fit)
                                .overlay { MemoryAssetThumbnail(assetID: a.id) }
                                .clipped()
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                        .font(.title3).foregroundStyle(on ? Lune.accent : .white)
                                        .background(on ? Color.white : .clear, in: .circle)
                                        .shadow(radius: 2).padding(6)
                                }
                                .overlay(alignment: .bottomLeading) {
                                    if a.lat == nil {
                                        Image(systemName: "location.slash.fill").font(.caption2).foregroundStyle(.white)
                                            .shadow(radius: 2).padding(6)
                                    }
                                }
                                .opacity(on ? 1 : 0.55)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(a.date.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? String(localized: "Photo")))
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            Button {
                add()
            } label: {
                Text(selected.count == 1 ? "Add 1 photo" : "Add \(selected.count) photos")
            }
            .buttonStyle(.lunePrimary)
            .disabled(selected.isEmpty)
            .padding()
        }
    }

    private var dateText: String {
        guard let s = trip.startDate else { return "" }
        let e = trip.endDate ?? s
        return "\(s.formatted(date: .abbreviated, time: .omitted)) and \(e.formatted(date: .abbreviated, time: .omitted))"
    }

    private func load() async {
        guard MemoryPhotoSource.canRead, let s = trip.startDate else { return }
        loading = true
        let start = Calendar.current.startOfDay(for: s)
        let end = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: trip.endDate ?? s))!
        let existing = Set(trip.photos.map(\.assetID))
        let found = await Task.detached(priority: .userInitiated) {
            MemoryPhotoSource.assets(from: start, to: end, excluding: existing)
        }.value
        assets = found
        selected = Set(found.map(\.id))
        loading = false
    }

    private func add() {
        for a in assets where selected.contains(a.id) {
            let p = MemoryPhoto(assetID: a.id, takenAt: a.date, lat: a.lat, lon: a.lon)
            p.trip = trip
            context.insert(p)
        }
        MemoryModelBridge.organise(trip)
        context.saveQuietly()
        appState.show(selected.count == 1 ? String(localized: "Added 1 photo") : String(localized: "Added \(selected.count) photos"))
        dismiss()
    }
}

struct MemoryAssetThumbnail: View {
    let assetID: String
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image { FillImage(image: image) } else { Rectangle().fill(.quaternary) }
        }
        .task(id: assetID) {
            let key = "\(assetID)#300"
            if let hit = MemoryImageCache.shared.get(key) { image = hit; return }
            let loaded = await MemoryPhotoSource.image(assetID: assetID, target: CGSize(width: 300, height: 300))
            if let loaded { MemoryImageCache.shared.set(loaded, key) }
            image = loaded
        }
    }
}
