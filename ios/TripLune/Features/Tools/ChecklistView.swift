import SwiftData
import SwiftUI

/// Packing and to-do lists for a trip: categories, quantities, progress, reordering, and rule-based suggestions that
/// each say why they're suggested. Stored on device; works offline. Push inside a NavigationStack.
struct ChecklistView: View {
    let trip: Trip
    var list: String = "packing"

    init(trip: Trip, list: String = "packing") {
        self.trip = trip
        self.list = list
        _current = State(initialValue: list)
    }

    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Query private var profiles: [TravelerProfile]

    @State private var current: String
    @State private var packingContext: PackingContext?
    @State private var newTitle = ""
    @State private var newCategory = ""
    @State private var editing: ChecklistItem?
    @State private var dismissed: Set<String> = []
    @State private var pulse = 0
    @FocusState private var addFocused: Bool

    private var lists: [String] {
        var out = ["packing", "todo"]
        if !out.contains(current) { out.append(current) }
        return out
    }

    private var items: [ChecklistItem] {
        trip.checklist.filter { $0.listRaw == current }.sorted { ($0.position, $0.title) < ($1.position, $1.title) }
    }

    private var categories: [String] {
        var seen = Set<String>()
        return items.map(\.category).filter { seen.insert($0).inserted }
    }

    private var suggestions: [ChecklistSuggestion] {
        guard let packingContext else { return [] }
        return PackingAdvisor.suggestions(list: current, context: packingContext, existing: items.map(\.title), dismissed: dismissed)
    }

    private var defaultCategory: String { current == "todo" ? String(localized: "Tasks") : String(localized: "General") }

    var body: some View {
        List {
            Section { header }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))

            suggestionSection

            ForEach(categories, id: \.self) { category in
                Section(category) {
                    ForEach(items.filter { $0.category == category }) { item in row(item) }
                        .onMove { move(in: category, from: $0, to: $1) }
                        .onDelete { offsets in
                            let group = items.filter { $0.category == category }
                            for i in offsets { context.delete(group[i]) }
                            context.saveQuietly()
                        }
                }
            }

            Section {
                addRow
            } footer: {
                Text(current == "todo" ? "Tasks with a due date appear in Today when they're due." : "Saved on this iPhone. Works offline.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .luneScreenBackground()
        .navigationTitle(current == "todo" ? "To-do" : current == "packing" ? "Packing" : "Checklist")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { EditButton() }
        }
        .sheet(item: $editing) { item in ChecklistItemEditor(item: item, categories: categories) }
        .sensoryFeedback(.selection, trigger: pulse)
        .task(id: trip.id) {
            dismissed = Set(UserDefaults.standard.stringArray(forKey: dismissedKey) ?? [])
            packingContext = await PackingContextBuilder.build(trip: trip, profile: profiles.first)
        }
        .onChange(of: current) { newCategory = "" }
    }

    // MARK: Header

    private var header: some View {
        let done = items.filter(\.isDone).count
        let total = items.count
        let progress = total == 0 ? 0 : Double(done) / Double(total)
        return VStack(spacing: Lune.Space.l) {
            Picker("List", selection: $current) {
                ForEach(lists, id: \.self) { l in
                    Text(l == "packing" ? "Packing" : l == "todo" ? "To-do" : l.capitalized).tag(l)
                }
            }
            .pickerStyle(.segmented)
            HStack(spacing: Lune.Space.l) {
                ChecklistProgressRing(progress: progress)
                    .frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text(total == 0 ? "Nothing yet" : done == total ? "All done" : "\(done) of \(total) done")
                        .font(.luneTitle3)
                        .contentTransition(.numericText())
                    Text(trip.title).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    if let nights = trip.nights, nights > 0, current == "packing" {
                        Text(nights == 1 ? "1 night" : "\(nights) nights").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(Lune.Space.l)
            .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.l, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(Text("\(done) of \(total) done"))
        }
        .padding(.vertical, Lune.Space.s)
    }

    // MARK: Suggestions

    @ViewBuilder private var suggestionSection: some View {
        Section {
            if packingContext == nil {
                HStack { ProgressView(); Text("Looking at your trip…").foregroundStyle(.secondary) }
            } else if suggestions.isEmpty {
                Text(current == "todo" ? "No more pre-trip tasks to suggest." : "Nothing more to suggest from your trip details.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(suggestions.prefix(12)) { s in suggestionRow(s) }
                if suggestions.count > 1 {
                    Button {
                        withAnimation { for s in suggestions { add(s) } }
                    } label: { Label("Add all \(suggestions.count)", systemImage: "plus.circle.fill") }
                }
            }
            Button {
                appState.ask(aiPrompt, tripID: trip.id)
            } label: { Label("Suggest more with AI", systemImage: "sparkles") }
        } header: {
            Text(current == "todo" ? "Before you go" : "Suggested for this trip")
        } footer: {
            if let w = packingContext?.weather {
                Text(w.isClimate ? "Weather suggestions use typical climate for your dates." : "Weather suggestions use the latest forecast.")
            } else if packingContext != nil, current == "packing" {
                Text("No forecast covers your dates yet, so there are no weather suggestions.")
            }
        }
    }

    private func suggestionRow(_ s: ChecklistSuggestion) -> some View {
        HStack(spacing: Lune.Space.m) {
            Image(systemName: s.symbol).foregroundStyle(Lune.accent).frame(width: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(s.title).font(.subheadline.weight(.semibold))
                    if s.quantity > 1 { Text("×\(s.quantity)").font(.subheadline).foregroundStyle(.secondary) }
                }
                Text(s.reason)
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .foregroundStyle(Lune.accent)
                    .background(Lune.accent.opacity(0.12), in: .capsule)
                if let due = s.dueDate {
                    Label(due.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar").font(.caption2).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Button { withAnimation { add(s) } } label: {
                Image(systemName: "plus.circle.fill").font(.title2)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(Text("Add \(s.title)"))
        }
        .swipeActions(edge: .trailing) {
            Button("Not needed", systemImage: "xmark") { dismiss(s) }.tint(.gray)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Suggested because: \(s.reason)"))
        .accessibilityActions {
            Button("Add") { add(s) }
            Button("Not needed") { dismiss(s) }
        }
    }

    private var aiPrompt: String {
        let have = items.prefix(40).map(\.title).joined(separator: ", ")
        let listName = current == "todo" ? String(localized: "pre-trip to-do") : String(localized: "packing")
        return have.isEmpty
            ? String(localized: "Suggest a \(listName) list for my trip \(trip.title). Consider the weather, my plans and who's travelling.")
            : String(localized: "Suggest more for my \(listName) list for \(trip.title). I already have: \(have). Consider the weather, my plans and who's travelling.")
    }

    // MARK: Rows

    private func row(_ item: ChecklistItem) -> some View {
        HStack(spacing: Lune.Space.m) {
            Button { toggle(item) } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.title2)
                    .foregroundStyle(item.isDone ? Lune.lagoon : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(item.title)
                        .strikethrough(item.isDone, color: .secondary)
                        .foregroundStyle(item.isDone ? .secondary : .primary)
                    if item.quantity > 1 {
                        Text("×\(item.quantity)").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                if let reason = item.reason, item.isSuggested {
                    Text(reason).font(.caption2).foregroundStyle(Lune.accent).lineLimit(1)
                }
                if let due = item.dueDate {
                    Label(due.formatted(date: .abbreviated, time: .shortened), systemImage: "calendar")
                        .font(.caption2)
                        .foregroundStyle(!item.isDone && due < .now ? Lune.danger : .secondary)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { editing = item }
            Spacer(minLength: 0)
        }
        .swipeActions(edge: .leading) {
            Button(item.isDone ? "Not done" : "Done", systemImage: item.isDone ? "arrow.uturn.backward" : "checkmark") { toggle(item) }
                .tint(Lune.lagoon)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) { delete(item) }
            Button("Edit", systemImage: "pencil") { editing = item }.tint(Lune.accent)
        }
        .contextMenu {
            Button { toggle(item) } label: { Label(item.isDone ? "Mark as not done" : "Mark as done", systemImage: "checkmark.circle") }
            if current != "todo" {
                Button { item.quantity += 1; context.saveQuietly() } label: { Label("Add one more", systemImage: "plus") }
                if item.quantity > 1 {
                    Button { item.quantity -= 1; context.saveQuietly() } label: { Label("One fewer", systemImage: "minus") }
                }
            }
            Button { editing = item } label: { Label("Edit", systemImage: "pencil") }
            Button(role: .destructive) { delete(item) } label: { Label("Delete", systemImage: "trash") }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(item.quantity > 1 ? "\(item.title), \(item.quantity)" : item.title))
        .accessibilityValue(item.isDone ? Text("Done") : Text("Not done"))
        .accessibilityAddTraits(item.isDone ? .isSelected : [])
        .accessibilityAction { toggle(item) }
        .accessibilityActions {
            Button("Edit") { editing = item }
            Button("Delete") { delete(item) }
        }
    }

    private var addRow: some View {
        HStack(spacing: Lune.Space.s) {
            Image(systemName: "plus.circle.fill").foregroundStyle(Lune.accent).font(.title2).accessibilityHidden(true)
            TextField(current == "todo" ? "Add a task" : "Add an item", text: $newTitle)
                .focused($addFocused)
                .submitLabel(.done)
                .onSubmit(addTyped)
            Menu {
                ForEach(Array(Set(categories + [defaultCategory])).sorted(), id: \.self) { c in
                    Button(c) { newCategory = c }
                }
            } label: {
                Text(newCategory.isEmpty ? defaultCategory : newCategory)
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06), in: .capsule)
            }
            .accessibilityLabel(Text("Category"))
            .accessibilityValue(Text(newCategory.isEmpty ? defaultCategory : newCategory))
        }
    }

    // MARK: Actions

    private var dismissedKey: String { "checklistDismissed-\(trip.id.uuidString)" }

    private var nextPosition: Int { (trip.checklist.filter { $0.listRaw == current }.map(\.position).max() ?? -1) + 1 }

    private func addTyped() {
        guard let title = newTitle.nonBlankOrNil else { return }
        let item = ChecklistItem(list: current, title: title, category: newCategory.isEmpty ? defaultCategory : newCategory, position: nextPosition)
        item.trip = trip
        context.insert(item)
        context.saveQuietly()
        newTitle = ""
        addFocused = true
        pulse += 1
    }

    private func add(_ s: ChecklistSuggestion) {
        let item = ChecklistItem(list: current, title: s.title, category: s.category, quantity: s.quantity, suggested: true,
                                 reason: s.reason, position: nextPosition)
        item.dueDate = s.dueDate
        item.trip = trip
        context.insert(item)
        context.saveQuietly()
        pulse += 1
    }

    private func dismiss(_ s: ChecklistSuggestion) {
        withAnimation { _ = dismissed.insert(s.id) }
        UserDefaults.standard.set(Array(dismissed), forKey: dismissedKey)
    }

    private func toggle(_ item: ChecklistItem) {
        withAnimation(.snappy) { item.isDone.toggle() }
        context.saveQuietly()
        pulse += 1
    }

    private func delete(_ item: ChecklistItem) {
        withAnimation { context.delete(item) }
        context.saveQuietly()
    }

    /// Reorders within a category, then renumbers the whole list in display order.
    private func move(in category: String, from source: IndexSet, to destination: Int) {
        var ordered: [ChecklistItem] = []
        for c in categories {
            var group = items.filter { $0.category == c }
            if c == category { group.move(fromOffsets: source, toOffset: destination) }
            ordered += group
        }
        for (i, item) in ordered.enumerated() where item.position != i { item.position = i }
        context.saveQuietly()
    }
}

// MARK: - Progress ring

struct ChecklistProgressRing: View {
    let progress: Double

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: 10)
            Circle()
                .trim(from: 0, to: max(0.001, progress))
                .stroke(AngularGradient(colors: [Lune.accent, Lune.coral, Lune.accent], center: .center),
                        style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text(progress, format: .percent.precision(.fractionLength(0)))
                .font(.display(17))
                .monospacedDigit()
                .contentTransition(.numericText())
        }
        .animation(.spring(duration: 0.5), value: progress)
        .accessibilityElement()
        .accessibilityLabel(Text("Progress"))
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    }
}

// MARK: - Item editor

struct ChecklistItemEditor: View {
    @Bindable var item: ChecklistItem
    let categories: [String]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var hasDue = false
    @State private var due = Date()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $item.title)
                    HStack {
                        TextField("Category", text: $item.category)
                        Menu {
                            ForEach(categories, id: \.self) { c in Button(c) { item.category = c } }
                        } label: { Image(systemName: "list.bullet").accessibilityLabel(Text("Choose category")) }
                    }
                    if item.listRaw != "todo" {
                        Stepper(value: $item.quantity, in: 1...99) {
                            Text("Quantity: \(item.quantity)")
                        }
                    }
                    Toggle("Done", isOn: $item.isDone)
                }
                Section {
                    Toggle("Due date", isOn: $hasDue.animation())
                    if hasDue { DatePicker("Due", selection: $due) }
                } footer: {
                    if item.listRaw == "todo" { Text("Due tasks show up in Today.") }
                }
                if let reason = item.reason, item.isSuggested {
                    Section("Why it was suggested") { Text(reason) }
                }
                Section {
                    Button("Delete", role: .destructive) {
                        context.delete(item)
                        context.saveQuietly()
                        dismiss()
                    }
                }
            }
            .navigationTitle("Edit item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        item.dueDate = hasDue ? due : nil
                        if item.title.nonBlankOrNil == nil { item.title = String(localized: "Untitled") }
                        context.saveQuietly()
                        dismiss()
                    }
                }
            }
            .onAppear {
                hasDue = item.dueDate != nil
                due = item.dueDate ?? Calendar.current.date(byAdding: .day, value: 1, to: .now) ?? .now
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - Context builder

enum PackingContextBuilder {
    static func build(trip: Trip, profile: TravelerProfile?) async -> PackingContext {
        var c = PackingContext()
        c.nights = trip.nights
        c.tripKind = trip.kindRaw
        c.tripStart = trip.startDate
        let events = trip.liveEvents.filter { $0.status != .cancelled }
        c.eventKinds = Set(events.map(\.kindRaw))
        c.keywords = (events.map(\.title) + [trip.title, trip.notes]).map { PackingAdvisor.normalize($0) }
        c.activityCount = events.filter { [.activity, .tour].contains($0.kind) }.count
        c.hasEveningPlans = events.contains { e in
            if e.kind == .nightlife { return true }
            guard e.kind == .restaurant, [.pending, .in_progress, .confirmed].contains(e.status), let start = e.startAt else { return false }
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TripClock.zone(for: start, event: e, in: trip)
            return cal.component(.hour, from: start) >= 19
        }
        c.withChildren = trip.liveTravelers.contains(where: \.isChild)
        c.homeCountry = Locale.current.region?.identifier
        c.homeCurrency = profile?.currency ?? Locale.current.currency?.identifier
        c.countries = ToolsCountry.codes(in: trip)
        for cc in c.countries {
            c.countryNames[cc] = ToolsCountry.name(cc)
            c.currencies[cc] = ToolsCountry.currency(cc)
        }
        c.flights = events.filter { $0.kind == .flight }.compactMap { e in
            guard let start = e.startAt else { return nil }
            return PackingContext.Journey(title: e.title, start: start, minutes: e.endAt.map { Int($0.timeIntervalSince(start) / 60) })
        }
        c.hasCarRental = c.eventKinds.contains("car_rental") || trip.liveBookings.contains { $0.category == .car_rental }
        c.hasInsurance = profile?.insuranceProvider?.nonBlankOrNil != nil
            || trip.liveBookings.contains { $0.category == .insurance }
            || events.contains { $0.kind == .insurance }
            || trip.documents.contains { VaultKind(raw: $0.kindRaw) == .insurance }
        c.bookingsWithoutDocuments = BookingLinker.entries(for: trip)
            .filter { $0.status == .confirmed && BookingLinker.documents(for: $0, in: trip).isEmpty && $0.kind != .insurance }.count
        if let cc = c.firstForeignCountry, let lang = PhraseLanguage.language(forCountry: cc),
           lang.languageCode != Locale.current.language.languageCode {
            c.foreignLanguage = PhraseLanguage.displayName(lang)
        }
        c.weather = await weatherFacts(trip)
        return c
    }

    /// Aggregates forecast (or the server's climate summary) for each stop's dates. Days outside the trip are ignored.
    private static func weatherFacts(_ trip: Trip) async -> PackingContext.WeatherFacts? {
        var facts = PackingContext.WeatherFacts()
        var found = false
        for stop in trip.liveStops.prefix(4) {
            guard let lat = stop.lat, let lon = stop.lon else { continue }
            let start = stop.arriveDate ?? trip.startDate
            let end = stop.departDate ?? trip.endDate ?? start
            guard let start, let end else { continue }
            var report: WeatherReport?
            if Connectivity.shared.isOnline { report = try? await WeatherService.shared.report(lat: lat, lon: lon, start: start, end: end) }
            if report == nil { report = WeatherService.shared.cached(lat: lat, lon: lon) }
            guard let report else { continue }
            let first = ISO8601.day(start), last = ISO8601.day(end)
            let days = report.daily.filter { $0.date >= first && $0.date <= last }
            guard !days.isEmpty else { continue }
            found = true
            facts.isClimate = facts.isClimate || report.kind == "climate"
            facts.days += days.count
            facts.wetDays += days.filter(\.isWet).count
            if let lo = days.compactMap(\.tempMin).min(), lo < (facts.minTemp ?? .infinity) { facts.minTemp = lo; facts.minPlace = stop.name }
            if let hi = days.compactMap(\.tempMax).max(), hi > (facts.maxTemp ?? -.infinity) { facts.maxTemp = hi; facts.maxPlace = stop.name }
        }
        return found ? facts : nil
    }
}
