import SwiftData
import SwiftUI

/// One trip: a floating section switcher over Overview, Plan (itinerary + calendar), Map, Bookings, Money and
/// Memories, with sharing, collaboration, the assistant and version tools in the toolbar.
struct TripDetailView: View {
    let trip: Trip

    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(filter: #Predicate<Trip> { $0.isRemoved == false }) private var allTrips: [Trip]

    @State private var selection = TripSelection()
    @State private var weather = TripWeather()
    @State private var sheet: DetailSheet?
    @State private var confirmDelete = false
    @State private var savingVersion = false
    @State private var versionName = ""
    @State private var confirmCalendarExport = false
    @State private var exportingCalendar = false
    @State private var creatingVariant = false
    @State private var leaving = false

    enum DetailSheet: String, Identifiable {
        case share, collaborate, edit, versions, compare
        var id: String { rawValue }
    }

    private var canEdit: Bool { TripsUI.canEdit(trip) }
    private var family: [Trip] { TripVariants.family(of: trip, in: allTrips) }

    var body: some View {
        @Bindable var selection = selection
        ZStack {
            switch selection.section {
            case .overview: TripOverviewView(trip: trip).transition(.opacity)
            case .plan: TripPlanView(trip: trip).transition(.opacity)
            case .map: TripMapView(trip: trip).transition(.opacity)
            case .bookings: TripBookingsView(trip: trip).transition(.opacity)
            case .money: TripMoneyView(trip: trip).transition(.opacity)
            case .memories: TripMemoriesView(trip: trip).transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: selection.section)
        .safeAreaBar(edge: .top, spacing: 0) {
            TripSectionSwitcher(selection: $selection.section, tint: TripsUI.tint(hue: trip.themeHue))
                .padding(.horizontal, Lune.Space.l)
                .padding(.bottom, Lune.Space.s)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .environment(selection)
        .environment(weather)
        .navigationTitle(trip.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .task(id: trip.liveStops.map(\.id)) { await weather.load(for: trip) }
        .sheet(item: $sheet) { which in
            switch which {
            case .share: ShareCardSheet(trip: trip)
            case .collaborate: TripCollaborationView(trip: trip)
            case .edit: TripEditSheet(trip: trip)
            case .versions: TripVersionsView(trip: trip)
            case .compare: CompareVariantsView(trip: trip)
            }
        }
        .alert("Save a version", isPresented: $savingVersion) {
            TextField("Name (optional)", text: $versionName)
            Button("Save") { saveVersion() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A snapshot of the dates, stops, travellers and plan is kept on this device so you can go back to it.")
        }
        .confirmationDialog(Text("Add this trip to Apple Calendar?"), isPresented: $confirmCalendarExport, titleVisibility: .visible) {
            Button("Add \(TripCalendarExport.exportableCount(trip)) items") { exportToCalendar() }
        } message: {
            Text(calendarExportMessage)
        }
        .confirmationDialog(Text("Delete “\(trip.title)”?"), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete trip", role: .destructive) {
                // Leave the screen first so nothing renders the deleted trip.
                leaving = true
                dismiss()
                let trip = trip, context = context, appState = appState
                Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    TripMutations.deleteTrip(trip, context: context)
                    appState.show(String(localized: "Trip deleted"), symbol: "trash")
                }
            }
        } message: {
            Text(trip.isShared ? "The trip is removed for everyone it's shared with." : "The trip and its plan are removed from this device. This can't be undone.")
        }
        .onChange(of: trip.isRemoved) { _, removed in
            // A collaborator deleted the trip (arrives through sync).
            if removed, !leaving { leaving = true; dismiss() }
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            if selection.section != .overview {
                Text(trip.title).font(.headline).lineLimit(1)
            } else {
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { sheet = .share } label: { Label("Share", systemImage: "square.and.arrow.up") }
            Button { sheet = .collaborate } label: { Label("Plan together", systemImage: "person.2") }
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItemGroup(placement: .topBarTrailing) {
            askMenu
            moreMenu
        }
    }

    private var askMenu: some View {
        Menu {
            Section("Ask about this trip") {
                Button { ask(String(localized: "Review the plan for my trip “\(trip.title)” and tell me what to fix or improve.")) } label: {
                    Label("Review my plan", systemImage: "checklist")
                }
                if let city = trip.liveStops.first?.name {
                    Button { ask(String(localized: "What are the best things to do in \(city) that fit my trip “\(trip.title)”?")) } label: {
                        Label("Ideas for \(city)", systemImage: "lightbulb")
                    }
                }
                Button { ask(String(localized: "Is the pace of my trip “\(trip.title)” realistic? Suggest where to slow down.")) } label: {
                    Label("Is the pace realistic?", systemImage: "gauge.with.dots.needle.33percent")
                }
                Button { ask(String(localized: "What should I pack for my trip “\(trip.title)”?")) } label: {
                    Label("What should I pack?", systemImage: "suitcase")
                }
            }
            Button { ask("") } label: { Label("Ask something else…", systemImage: "text.bubble") }
        } label: {
            Label("Ask about this trip", systemImage: "sparkles")
        }
    }

    private var moreMenu: some View {
        Menu {
            Button { sheet = .edit } label: { Label("Edit trip details", systemImage: "pencil") }
                .disabled(!canEdit)
            Section("Versions") {
                Button { Task { await duplicateVariant() } } label: {
                    Label("Duplicate as \(TripVariants.nextLabel(for: trip, family: family))", systemImage: "square.on.square")
                }
                .disabled(creatingVariant)
                Button { versionName = ""; savingVersion = true } label: { Label("Save version", systemImage: "clock.badge.checkmark") }
                Button { sheet = .versions } label: { Label("Version history", systemImage: "clock.arrow.circlepath") }
                Button { sheet = .compare } label: { Label("Compare variants", systemImage: "rectangle.split.2x1") }
                    .disabled(family.count < 2)
            }
            Section("Export") {
                Button { confirmCalendarExport = true } label: { Label("Add to Apple Calendar", systemImage: "calendar.badge.plus") }
                    .disabled(TripCalendarExport.exportableCount(trip) == 0 || exportingCalendar)
                ShareLink(item: TripCalendarExport.icsFile(for: trip),
                          preview: SharePreview(Text("\(trip.title) itinerary"), image: Image(systemName: "calendar"))) {
                    Label("Share calendar file (.ics)", systemImage: "doc.badge.arrow.up")
                }
            }
            Section {
                Button {
                    TripMutations.setArchived(trip, trip.status != .archived, context: context)
                } label: {
                    Label(trip.status == .archived ? "Unarchive" : "Archive", systemImage: "archivebox")
                }
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete trip", systemImage: "trash") }
                    .disabled(trip.myRole != "owner")
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
    }

    // MARK: Actions

    private func ask(_ prompt: String) {
        appState.ask(prompt, tripID: trip.id)
    }

    private func saveVersion() {
        let name = versionName.trimmingCharacters(in: .whitespaces)
        do {
            try SnapshotStore.save(trip, label: name.isEmpty ? String(localized: "Saved version") : name)
            appState.show(String(localized: "Version saved"), symbol: "clock.badge.checkmark")
        } catch {
            appState.show(String(localized: "Couldn't save the version: \(error.localizedDescription)"), symbol: "exclamationmark.triangle", error: true)
        }
    }

    private func duplicateVariant() async {
        creatingVariant = true
        defer { creatingVariant = false }
        let label = TripVariants.nextLabel(for: trip, family: family)
        let copy = await TripVariants.duplicate(trip, label: label, context: context)
        appState.show(String(localized: "\(label) created"), symbol: "square.on.square")
        appState.tripPath.append(TripRoute.trip(copy.id))
    }

    private var calendarExportMessage: String {
        var text = String(localized: "TripLune only gets permission to add events, not to read your calendar, so exporting again adds the items again.")
        if let last = TripCalendarExport.lastExport(for: trip) {
            text += " " + String(localized: "Last added \(last.formatted(.relative(presentation: .named))).")
        }
        return text
    }

    private func exportToCalendar() {
        exportingCalendar = true
        Task {
            defer { exportingCalendar = false }
            do {
                let n = try await TripCalendarExport.addToCalendar(trip)
                appState.show(String(localized: "Added \(n) items to Calendar"), symbol: "calendar.badge.checkmark")
            } catch {
                appState.show(error.localizedDescription, symbol: "calendar.badge.exclamationmark", error: true)
            }
        }
    }
}

extension TripsUI {
    /// Darker version of the trip colour, readable behind white text.
    static func tint(hue: Double) -> Color { Color(hue: hue, saturation: 0.7, brightness: 0.62) }
}

// MARK: - Section switcher

/// Floating Liquid Glass switcher: the selected section shows its name, the others stay compact icons.
struct TripSectionSwitcher: View {
    @Binding var selection: TripSection
    var tint: Color
    @Namespace private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar
            ScrollView(.horizontal, showsIndicators: false) { bar }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private var bar: some View {
        HStack(spacing: 2) {
            ForEach(TripSection.allCases) { s in
                let isOn = s == selection
                Button {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.18)) { selection = s }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: s.symbol)
                        if isOn { Text(s.title).lineLimit(1).fixedSize() }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .padding(.horizontal, isOn ? 14 : 11)
                    .frame(minWidth: 44, minHeight: 40)
                    .background {
                        if isOn { Capsule().fill(tint.gradient).matchedGeometryEffect(id: "selected", in: namespace) }
                    }
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(s.title))
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(4)
        .glassEffect(.regular.interactive(), in: .capsule)
        .fixedSize(horizontal: true, vertical: false)
        .frame(maxWidth: .infinity)
    }
}
