import PhotosUI
import SwiftData
import SwiftUI

/// Trip memories: photos (picked or found by date, stored as library references only), a journal with voice notes,
/// a day-by-day timeline, the route map and recap outputs (story, collage, video, stats). Private by default.
struct TripMemoriesView: View {
    let trip: Trip
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @State private var section: MemorySection = .timeline
    @State private var showPicker = false
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showFind = false
    @State private var journalTarget: MemoryJournalTarget?
    @State private var viewer: MemoryViewerTarget?
    @State private var importing: Int?
    @State private var added = 0

    enum MemorySection: String, CaseIterable, Identifiable {
        case timeline, photos, journal, map, recap
        var id: String { rawValue }
        var label: LocalizedStringKey {
            switch self { case .timeline: "Days"; case .photos: "Photos"; case .journal: "Journal"; case .map: "Map"; case .recap: "Recap" }
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Lune.Space.xl, pinnedViews: []) {
                MemoryHeader(trip: trip)
                Picker("Section", selection: $section.animation(.snappy)) {
                    ForEach(MemorySection.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                if let importing {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Adding \(importing) photos…").font(.subheadline)
                    }
                    .frame(maxWidth: .infinity).luneCard(padding: Lune.Space.m)
                }
                switch section {
                case .timeline:
                    MemoryTimelineSection(trip: trip, openPhotos: openPhotos, openEntry: { journalTarget = .edit($0) },
                                          newEntry: { journalTarget = .new(kind: .note, date: $0) }, addPhotos: { showPicker = true })
                case .photos:
                    MemoryPhotosSection(trip: trip, openPhotos: openPhotos, addPhotos: { showPicker = true },
                                        findPhotos: { showFind = true })
                case .journal:
                    MemoryJournalSection(trip: trip, openEntry: { journalTarget = .edit($0) },
                                         newEntry: { journalTarget = .new(kind: $0, date: defaultEntryDate) })
                case .map:
                    MemoryMapSection(trip: trip, openPhotos: openPhotos)
                case .recap:
                    MemoryRecapSection(trip: trip, editEntry: { journalTarget = .edit($0) })
                }
            }
            .padding(.horizontal, Lune.Space.l)
            .padding(.bottom, 100)
        }
        .luneScreenBackground()
        .overlay(alignment: .bottomTrailing) {
            Menu {
                Button { showPicker = true } label: { Label("Choose photos", systemImage: "photo.on.rectangle.angled") }
                Button { showFind = true } label: { Label("Find photos from this trip", systemImage: "sparkle.magnifyingglass") }
                Divider()
                Button { journalTarget = .new(kind: .note, date: defaultEntryDate) } label: { Label("Journal entry", systemImage: "square.and.pencil") }
                Button { journalTarget = .new(kind: .voice, date: defaultEntryDate) } label: { Label("Voice note", systemImage: "mic") }
            } label: {
                Label("Add memory", systemImage: "plus")
                    .font(.headline)
                    .padding(.horizontal, 20).padding(.vertical, 14)
            }
            .buttonStyle(.glassProminent)
            .tint(Lune.accent)
            .padding(.trailing, Lune.Space.l)
            .padding(.bottom, Lune.Space.l)
            .accessibilityHint(Text("Add photos, a journal entry or a voice note"))
        }
        .photosPicker(isPresented: $showPicker, selection: $pickerItems, maxSelectionCount: 200, selectionBehavior: .ordered,
                      matching: .images, photoLibrary: .shared())
        .onChange(of: pickerItems) { _, items in
            guard !items.isEmpty else { return }
            Task { await addPicked(items) }
        }
        .sheet(isPresented: $showFind) {
            NavigationStack { MemoryFindPhotosSheet(trip: trip) }
        }
        .sheet(item: $journalTarget) { target in
            NavigationStack { MemoryJournalEditor(trip: trip, target: target) }
        }
        .fullScreenCover(item: $viewer) { target in
            MemoryPhotoViewer(trip: trip, photos: target.photos, selection: target.start)
        }
        .sensoryFeedback(.success, trigger: added)
    }

    private var defaultEntryDate: Date {
        let phase = trip.phase()
        if phase == .active || trip.startDate == nil { return .now }
        if phase == .past { return trip.endDate ?? .now }
        return trip.startDate ?? .now
    }

    private func openPhotos(_ photos: [MemoryPhoto], _ start: MemoryPhoto) {
        viewer = MemoryViewerTarget(photos: photos, start: start.id)
    }

    private func addPicked(_ items: [PhotosPickerItem]) async {
        importing = items.count
        defer {
            importing = nil
            pickerItems = []
        }
        let existing = Set(trip.photos.map(\.assetID))
        var count = 0
        for item in items {
            if let id = item.itemIdentifier, existing.contains(id) { continue }
            let data = try? await item.loadTransferable(type: Data.self)
            var date: Date?, lat: Double?, lon: Double?
            if let id = item.itemIdentifier, let info = MemoryPhotoSource.info(for: id) {
                (date, lat, lon) = (info.date, info.lat, info.lon)
            } else if let data {
                (date, lat, lon) = MemoryPhotoSource.metadata(data)
            }
            let photo = MemoryPhoto(assetID: item.itemIdentifier ?? "picked-\(UUID().uuidString)", takenAt: date, lat: lat, lon: lon)
            photo.trip = trip
            context.insert(photo)
            if let data {
                let id = photo.id
                await Task.detached(priority: .utility) { MemoryThumbCache.save(original: data, for: id) }.value
            }
            count += 1
        }
        MemoryModelBridge.organise(trip)
        context.saveQuietly()
        if count > 0 {
            added += 1
            appState.show(count == 1 ? String(localized: "Added 1 photo") : String(localized: "Added \(count) photos"))
        }
    }
}

enum MemoryJournalTarget: Identifiable {
    case new(kind: MemoryJournalKind, date: Date)
    case edit(JournalEntry)
    var id: String {
        switch self {
        case .new(let kind, let date): "new-\(kind.rawValue)-\(date.timeIntervalSince1970)"
        case .edit(let e): e.id.uuidString
        }
    }
}

struct MemoryViewerTarget: Identifiable {
    let id = UUID()
    let photos: [MemoryPhoto]
    let start: UUID
}

// MARK: - Header

struct MemoryHeader: View {
    let trip: Trip

    var body: some View {
        let photos = trip.photos.filter { !$0.isHidden }
        let favourites = photos.filter(\.isFavorite).sorted { ($0.takenAt ?? .distantPast) < ($1.takenAt ?? .distantPast) }
        let cover = favourites.first ?? photos.sorted { ($0.takenAt ?? .distantPast) < ($1.takenAt ?? .distantPast) }.first
        ZStack(alignment: .bottomLeading) {
            Group {
                if let cover {
                    MemoryPhotoImage(photo: cover, pixel: 1200)
                } else if let data = trip.coverImageData, let img = UIImage(data: data) {
                    FillImage(image: img)
                } else if let url = trip.cover?.url.flatMap(URL.init(string:)) {
                    RemoteImage(url: url)
                } else {
                    LinearGradient(colors: [Lune.tripColor(hue: trip.themeHue), Color(red: 0.13, green: 0.10, blue: 0.33)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                }
            }
            .frame(height: 210).frame(maxWidth: .infinity).clipped()
            .accessibilityHidden(true)
            Lune.imageScrim
            VStack(alignment: .leading, spacing: 6) {
                Text(trip.title).font(.luneTitle2).foregroundStyle(.white).lineLimit(2)
                HStack(spacing: 14) {
                    Label("\(photos.count)", systemImage: "photo.stack").accessibilityLabel(Text("\(photos.count) photos"))
                    Label("\(trip.journal.count)", systemImage: "book.closed").accessibilityLabel(Text("\(trip.journal.count) journal entries"))
                    if favourites.count > 0 {
                        Label("\(favourites.count)", systemImage: "heart.fill").accessibilityLabel(Text("\(favourites.count) favourites"))
                    }
                    Spacer()
                    Label("Private", systemImage: "lock.fill").font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 4).background(.black.opacity(0.3), in: .capsule)
                        .accessibilityLabel(Text("Memories are private to this device"))
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.92))
            }
            .padding(Lune.Space.l)
        }
        .clipShape(.rect(cornerRadius: Lune.Radius.l, style: .continuous))
        .padding(.top, Lune.Space.s)
    }
}

// MARK: - Timeline

struct MemoryTimelineSection: View {
    let trip: Trip
    let openPhotos: ([MemoryPhoto], MemoryPhoto) -> Void
    let openEntry: (JournalEntry) -> Void
    let newEntry: (Date) -> Void
    let addPhotos: () -> Void

    enum Item: Identifiable {
        case event(TripEvent)
        case photos([MemoryPhoto])
        case entry(JournalEntry)
        var id: String {
            switch self {
            case .event(let e): "e-\(e.id)"
            case .photos(let p): "p-\(p.first?.id.uuidString ?? "")"
            case .entry(let j): "j-\(j.id)"
            }
        }
    }

    var body: some View {
        let cal = MemoryModelBridge.calendar(for: trip)
        let model = build(cal)
        if model.days.isEmpty && model.undated.isEmpty {
            EmptyStateView(symbol: "book.pages", title: "Your trip story starts here",
                           message: "Add photos and journal entries — they'll appear day by day alongside your plans.",
                           actionTitle: "Add photos", action: addPhotos)
                .luneCard()
        }
        ForEach(model.days) { day in
            dayView(index: model.dayNumber(day.day), date: day.day, items: day.items, cal: cal)
        }
        if !model.undated.isEmpty {
            VStack(alignment: .leading, spacing: Lune.Space.m) {
                Text("Photos without a date").font(.luneTitle3).accessibilityAddTraits(.isHeader)
                MemoryPhotoStrip(photos: model.undated) { openPhotos(model.undated, $0) }
            }
        }
    }

    struct DayModel: Identifiable {
        var day: Date
        var items: [Item]
        var id: Date { day }
    }

    private struct Model {
        var days: [DayModel]
        var undated: [MemoryPhoto]
        var tripDays: [Date]
        func dayNumber(_ d: Date) -> Int? { tripDays.firstIndex(of: d).map { $0 + 1 } }
    }

    private func build(_ cal: Calendar) -> Model {
        let tripDays = tripDayList(cal)
        let photos = trip.photos.filter { !$0.isHidden }
        let events = trip.liveEvents.filter { $0.status != .cancelled && $0.startAt != nil && $0.kind != .note }
        let entries = trip.journal.filter { $0.kindRaw != "story" }
        var dated: [Date: [(Date, Item)]] = [:]
        for e in events { dated[cal.startOfDay(for: e.startAt!), default: []].append((e.startAt!, .event(e))) }
        for j in entries { dated[cal.startOfDay(for: j.date), default: []].append((j.date, .entry(j))) }
        var photoBuckets: [Date: [MemoryPhoto]] = [:]
        for p in photos { if let t = p.takenAt { photoBuckets[cal.startOfDay(for: t), default: []].append(p) } }
        let allDays = Set(tripDays).union(dated.keys).union(photoBuckets.keys).sorted()
        var days: [DayModel] = []
        for d in allDays {
            // Merge events/entries with photos, grouping consecutive photos into one strip.
            var timeline = (dated[d] ?? []).sorted { $0.0 < $1.0 }
            let dayPhotos = (photoBuckets[d] ?? []).sorted { $0.takenAt! < $1.takenAt! }
            var items: [Item] = []
            var strip: [MemoryPhoto] = []
            var pi = 0
            func flush() { if !strip.isEmpty { items.append(.photos(strip)); strip = [] } }
            while !timeline.isEmpty || pi < dayPhotos.count {
                if pi < dayPhotos.count, timeline.isEmpty || dayPhotos[pi].takenAt! < timeline[0].0 {
                    strip.append(dayPhotos[pi]); pi += 1
                } else {
                    flush()
                    items.append(timeline.removeFirst().1)
                }
            }
            flush()
            days.append(DayModel(day: d, items: items))
        }
        return Model(days: days, undated: photos.filter { $0.takenAt == nil }, tripDays: tripDays)
    }

    private func tripDayList(_ cal: Calendar) -> [Date] {
        guard let s = trip.startDate else { return [] }
        let e = trip.endDate ?? s
        let cs = Calendar.current.dateComponents([.year, .month, .day], from: s)
        let ce = Calendar.current.dateComponents([.year, .month, .day], from: e)
        guard var d = cal.date(from: cs), let end = cal.date(from: ce) else { return [] }
        var out: [Date] = []
        while d <= end, out.count < 400 {
            out.append(d)
            d = cal.date(byAdding: .day, value: 1, to: d) ?? end.addingTimeInterval(1)
        }
        return out
    }

    private func stops(on day: Date, cal: Calendar) -> [Stop] {
        trip.liveStops.filter { s in
            guard let a = s.arriveDate else { return false }
            let start = cal.startOfDay(for: a)
            let end = s.departDate.map { cal.startOfDay(for: $0) } ?? start
            return day >= start && day <= end
        }
    }

    private func dayView(index: Int?, date: Date, items: [Item], cal: Calendar) -> some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    if let index {
                        Text("Day \(index)").font(.luneTitle3)
                    }
                    Text(date, format: .dateTime.weekday(.wide).day().month(.wide))
                        .font(index == nil ? .luneTitle3 : .subheadline).foregroundStyle(index == nil ? .primary : .secondary)
                }
                Spacer()
                Button { newEntry(noon(of: date, cal: cal)) } label: {
                    Image(systemName: "square.and.pencil").font(.body.weight(.semibold)).padding(8)
                        .background(Lune.accent.opacity(0.12), in: .circle)
                }
                .accessibilityLabel(Text("Add a journal entry for this day"))
            }
            .accessibilityElement(children: .contain)
            let dayStops = stops(on: date, cal: cal)
            if !dayStops.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(dayStops) { Pill(text: "\($0.name)", systemImage: "mappin.and.ellipse", tint: Lune.tripColor(hue: trip.themeHue)) }
                }
            }
            if items.isEmpty {
                Text("Nothing recorded yet.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                        MemoryTimelineRow(isLast: i == items.count - 1) {
                            switch item {
                            case .event(let e): MemoryEventRow(event: e, photoCount: trip.photos.filter { $0.eventID == e.id && !$0.isHidden }.count)
                            case .photos(let p): MemoryPhotoStrip(photos: p) { openPhotos(p, $0) }
                            case .entry(let j):
                                Button { openEntry(j) } label: { MemoryJournalCard(entry: j, trip: trip, compact: true) }
                                    .buttonStyle(.pressable)
                            }
                        } marker: {
                            marker(for: item)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func marker(for item: Item) -> some View {
        switch item {
        case .event(let e): CategoryIcon(kind: e.kind, size: 28)
        case .photos: Image(systemName: "camera.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
            .frame(width: 28, height: 28).background(Lune.coral.gradient, in: .circle)
        case .entry(let j): Image(systemName: MemoryJournalKind(raw: j.kindRaw).symbol).font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white).frame(width: 28, height: 28).background(Lune.accent.gradient, in: .circle)
        }
    }

    private func noon(of day: Date, cal: Calendar) -> Date { cal.date(bySettingHour: 12, minute: 0, second: 0, of: day) ?? day }
}

struct MemoryTimelineRow<Content: View, Marker: View>: View {
    let isLast: Bool
    @ViewBuilder var content: Content
    @ViewBuilder var marker: Marker

    var body: some View {
        HStack(alignment: .top, spacing: Lune.Space.m) {
            VStack(spacing: 0) {
                marker.accessibilityHidden(true)
                if !isLast {
                    Rectangle().fill(Color.primary.opacity(0.12)).frame(width: 2).frame(maxHeight: .infinity)
                }
            }
            .frame(width: 28)
            content.padding(.bottom, isLast ? 0 : Lune.Space.l).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct MemoryEventRow: View {
    let event: TripEvent
    var photoCount = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(event.title).font(.subheadline.weight(.semibold))
            HStack(spacing: 6) {
                if let s = event.startAt {
                    Text(s.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: event.timeZone)))
                }
                if let place = event.location?.name, !place.isEmpty, place != event.title {
                    Text(verbatim: "·"); Text(place).lineLimit(1)
                }
                if photoCount > 0 {
                    Text(verbatim: "·"); Label("\(photoCount)", systemImage: "photo").labelStyle(.titleAndIcon)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
    }
}

struct MemoryPhotoStrip: View {
    let photos: [MemoryPhoto]
    let open: (MemoryPhoto) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 6) {
                ForEach(photos) { p in
                    Button { open(p) } label: {
                        MemoryPhotoImage(photo: p, pixel: 300)
                            .frame(width: 104, height: 104)
                            .clipShape(.rect(cornerRadius: 14, style: .continuous))
                            .overlay(alignment: .topTrailing) {
                                if p.isFavorite {
                                    Image(systemName: "heart.fill").font(.caption).foregroundStyle(.white)
                                        .shadow(radius: 2).padding(6)
                                }
                            }
                    }
                    .buttonStyle(.pressable)
                }
            }
        }
        .frame(height: 104)
        .scrollClipDisabled()
    }
}

// MARK: - Journal list

struct MemoryJournalSection: View {
    let trip: Trip
    let openEntry: (JournalEntry) -> Void
    let newEntry: (MemoryJournalKind) -> Void
    @State private var filter: MemoryJournalKind?
    @State private var favouritesOnly = false

    var body: some View {
        let all = trip.journal.sorted { $0.date > $1.date }
        let shown = all.filter { (filter == nil || $0.kindRaw == filter!.rawValue) && (!favouritesOnly || $0.isFavorite) }
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ChoiceChip(title: "All", isOn: filter == nil && !favouritesOnly) { filter = nil; favouritesOnly = false }
                    ChoiceChip(title: "Favourites", symbol: "heart.fill", isOn: favouritesOnly) { favouritesOnly.toggle() }
                    ForEach(MemoryJournalKind.allCases) { k in
                        if all.contains(where: { $0.kindRaw == k.rawValue }) {
                            ChoiceChip(title: LocalizedStringKey(String(localized: k.label)), symbol: k.symbol, isOn: filter == k) {
                                filter = filter == k ? nil : k
                            }
                        }
                    }
                }
            }
            .scrollClipDisabled()
            SectionHeader(title: "Add to your journal")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(MemoryJournalKind.editable) { k in
                    Button { newEntry(k) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: k.symbol).foregroundStyle(Lune.accent).frame(width: 22)
                            Text(k.label).font(.subheadline.weight(.medium)).foregroundStyle(.primary).lineLimit(1)
                                .minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
                    }
                    .buttonStyle(.pressable)
                }
            }
            if shown.isEmpty {
                Text(all.isEmpty ? "Write notes, favourite moments, restaurant tips and places to come back to — or record a voice note."
                     : "Nothing matches this filter.")
                    .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, Lune.Space.m)
            } else {
                ForEach(shown) { entry in
                    Button { openEntry(entry) } label: { MemoryJournalCard(entry: entry, trip: trip) }
                        .buttonStyle(.pressable)
                }
            }
        }
    }
}

struct MemoryJournalCard: View {
    let entry: JournalEntry
    let trip: Trip
    var compact = false

    var body: some View {
        let kind = MemoryJournalKind(raw: entry.kindRaw)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label { Text(kind.label) } icon: { Image(systemName: kind.symbol) }
                    .font(.caption.weight(.semibold)).foregroundStyle(Lune.accent)
                if entry.aiGenerated { Pill(text: "AI draft", systemImage: "sparkles", tint: Lune.accent) }
                Spacer()
                if entry.isFavorite {
                    Image(systemName: "heart.fill").foregroundStyle(Lune.coral).font(.caption).accessibilityLabel(Text("Favourite"))
                }
                if !compact {
                    Text(entry.date, format: .dateTime.day().month(.abbreviated)).font(.caption).foregroundStyle(.secondary)
                }
            }
            if !entry.title.isEmpty {
                Text(entry.title).font(.headline).foregroundStyle(.primary).multilineTextAlignment(.leading)
            }
            if !entry.text.isEmpty {
                Text(entry.text).font(.subheadline).foregroundStyle(.primary.opacity(0.85))
                    .lineLimit(compact ? 3 : 6).multilineTextAlignment(.leading)
            }
            HStack(spacing: 10) {
                if let rating = entry.rating, rating > 0 {
                    HStack(spacing: 1) {
                        ForEach(1...5, id: \.self) { i in
                            Image(systemName: i <= rating ? "star.fill" : "star").font(.caption2)
                                .foregroundStyle(i <= rating ? Lune.gold : .secondary)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("Rated \(rating) out of 5"))
                }
                if let mood = entry.mood { Text(mood).accessibilityLabel(Text("Mood \(mood)")) }
                if let place = entry.placeName, !place.isEmpty {
                    Label(place, systemImage: "mappin").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let voice = entry.voiceNote { MemoryVoicePlayButton(data: voice) }
            }
            if !entry.photoIDs.isEmpty {
                let photos = trip.photos.filter { entry.photoIDs.contains($0.id.uuidString) }
                if !photos.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(photos.prefix(5)) { p in
                            MemoryPhotoImage(photo: p, pixel: 160).frame(width: 46, height: 46)
                                .clipShape(.rect(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Opens the entry"))
    }
}
