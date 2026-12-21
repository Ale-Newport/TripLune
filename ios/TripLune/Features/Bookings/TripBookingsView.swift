import SwiftData
import SwiftUI

/// Everything bookable in a trip, grouped by category, with a clear status pipeline
/// (Idea → Selected → To book → Booking… → Confirmed, or Cancelled). Works offline from local data.
/// Shown as a section of the trip screen (no navigation title of its own; add one when pushing it).
struct TripBookingsView: View {
    let trip: Trip

    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL

    enum Filter: String, CaseIterable, Identifiable {
        case all, open, confirmed, cancelled
        var id: String { rawValue }
        var label: LocalizedStringKey {
            switch self { case .all: "All"; case .open: "To do"; case .confirmed: "Confirmed"; case .cancelled: "Cancelled" }
        }
    }

    @State private var filter: Filter = .all
    @State private var showImport = false
    @State private var newBooking = false
    @State private var editing: Booking?
    @State private var bookingEvent: TripEvent?
    @State private var confirming: BookableEntry?
    @State private var openRequest: TripDocument?
    @State private var confirmedPulse = 0

    private var entries: [BookableEntry] { BookingLinker.entries(for: trip) }

    private func filtered(_ all: [BookableEntry]) -> [BookableEntry] {
        switch filter {
        case .all: all
        case .open: all.filter(\.isOpen)
        case .confirmed: all.filter { $0.status == .confirmed }
        case .cancelled: all.filter { $0.status == .cancelled }
        }
    }

    var body: some View {
        let all = entries
        let shown = filtered(all)
        ScrollView {
            VStack(alignment: .leading, spacing: Lune.Space.xl) {
                BookingSummaryHeader(trip: trip, entries: all)
                if all.isEmpty {
                    EmptyStateView(symbol: "ticket", title: "Nothing to book yet",
                                   message: "Flights, stays and tickets you add or import show up here with their status and confirmation codes.")
                    actionButtons
                } else {
                    filterBar(all)
                    if shown.isEmpty {
                        Text("Nothing here.").font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity).padding(.vertical, 24)
                    }
                    ForEach(groups(shown), id: \.kind) { group in
                        VStack(alignment: .leading, spacing: Lune.Space.m) {
                            HStack(spacing: 8) {
                                CategoryIcon(kind: group.kind, size: 26)
                                Text(group.kind.label).font(.luneTitle3)
                                Text("\(group.items.count)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isHeader)
                            ForEach(group.items) { entry in
                                BookingCard(trip: trip, entry: entry,
                                            onStatus: { change($0, for: entry) },
                                            onEdit: { edit(entry) },
                                            onOpenDocument: { openRequest = $0 },
                                            onOpenBookingPage: { openBookingPage(entry) })
                                    .transition(.opacity.combined(with: .scale(scale: 0.98)))
                            }
                        }
                    }
                }
            }
            .padding(Lune.Space.l)
            .animation(.spring(duration: 0.35), value: filter)
        }
        .luneScreenBackground()
        // Embedded under the trip's own toolbar, so actions float over the content (like Money and Memories)
        // instead of overflowing the navigation bar.
        .overlay(alignment: .bottomTrailing) {
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    NavigationLink { DocumentsView(trip: trip) } label: {
                        Label("Documents", systemImage: "doc.on.doc").labelStyle(.iconOnly).font(.headline).padding(14)
                    }
                    .buttonStyle(.luneQuiet)
                    Menu {
                        Button { newBooking = true } label: { Label("Add manually", systemImage: "square.and.pencil") }
                        Button { showImport = true } label: { Label("Import confirmation", systemImage: "tray.and.arrow.down") }
                    } label: {
                        Label("Add booking", systemImage: "plus").font(.headline).padding(.horizontal, 20).padding(.vertical, 14)
                    }
                    .buttonStyle(.luneProminent)
                    .tint(Lune.coral)
                }
            }
            .padding(.trailing, Lune.Space.l)
            .padding(.bottom, Lune.Space.l)
        }
        .sheet(isPresented: $showImport) { NavigationStack { ImportReservationsView(trip: trip) } }
        .sheet(isPresented: $newBooking) { BookingEditorView(trip: trip) }
        .sheet(item: $editing) { b in BookingEditorView(trip: trip, booking: b) }
        .sheet(item: $bookingEvent) { e in BookingEditorView(trip: trip, event: e) }
        .sheet(item: $confirming) { entry in
            ConfirmBookingSheet(title: entry.title, initialCode: entry.code ?? "") { code in
                BookingLinker.setStatus(.confirmed, for: entry, code: code, trip: trip, context: context)
                confirmedPulse += 1
                appState.show(String(localized: "Marked as confirmed"), symbol: "checkmark.seal.fill")
            }
        }
        .vaultOpener($openRequest)
        .sensoryFeedback(.success, trigger: confirmedPulse)
        .task { _ = try? await CurrencyService.shared.rates(base: trip.currency) }
    }

    private var actionButtons: some View {
        VStack(spacing: Lune.Space.s) {
            Button { showImport = true } label: { Label("Import a confirmation", systemImage: "tray.and.arrow.down") }
                .buttonStyle(.lunePrimary)
            Button { newBooking = true } label: { Label("Add manually", systemImage: "square.and.pencil") }
                .buttonStyle(.bordered).controlSize(.large)
        }
    }

    private func filterBar(_ all: [BookableEntry]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Filter.allCases) { f in
                    let count = filtered(all, f).count
                    if f == .all || count > 0 {
                        ChoiceChip(title: "\(Text(f.label)) \(count)", isOn: filter == f) { filter = f }
                    }
                }
            }
        }
        .scrollClipDisabled()
    }

    private func filtered(_ all: [BookableEntry], _ f: Filter) -> [BookableEntry] {
        switch f {
        case .all: all
        case .open: all.filter(\.isOpen)
        case .confirmed: all.filter { $0.status == .confirmed }
        case .cancelled: all.filter { $0.status == .cancelled }
        }
    }

    private struct Group { let kind: EventKind; let items: [BookableEntry] }

    private func groups(_ entries: [BookableEntry]) -> [Group] {
        let byKind = Dictionary(grouping: entries, by: \.kind)
        return EventKind.allCases.compactMap { k in byKind[k].map { Group(kind: k, items: $0) } }
    }

    // MARK: Actions

    private func change(_ status: BookingStatus, for entry: BookableEntry) {
        guard status != entry.status else { return }
        if status == .confirmed && entry.code == nil {
            confirming = entry
            return
        }
        withAnimation(.spring(duration: 0.35)) {
            BookingLinker.setStatus(status, for: entry, code: nil, trip: trip, context: context)
        }
        if status == .confirmed { confirmedPulse += 1 }
    }

    private func edit(_ entry: BookableEntry) {
        if let b = entry.booking { editing = b } else { bookingEvent = entry.event }
    }

    /// Opening a provider page never confirms anything: the item moves to "Booking…" until a code is entered.
    private func openBookingPage(_ entry: BookableEntry) {
        guard let url = entry.bookingPageURL ?? entry.manageURL else { return }
        openURL(url)
        if [.proposal, .selected, .pending].contains(entry.status) {
            BookingLinker.setStatus(.in_progress, for: entry, code: nil, trip: trip, context: context)
        }
    }
}

// MARK: - Summary

struct BookingSummaryHeader: View {
    let trip: Trip
    let entries: [BookableEntry]

    var body: some View {
        let confirmed = entries.filter { $0.status == .confirmed }
        let pending = entries.filter { [.selected, .pending, .in_progress].contains($0.status) }
        let ideas = entries.filter { $0.status == .proposal }
        let total = bookedTotal(confirmed)
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Booked so far").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                    Text(total.amount, format: .currency(code: trip.currency).precision(.fractionLength(0)))
                        .font(.display(34)).monospacedDigit().foregroundStyle(.white)
                        .contentTransition(.numericText())
                }
                Spacer()
                Image(systemName: "ticket.fill").font(.title).foregroundStyle(.white.opacity(0.85)).accessibilityHidden(true)
            }
            if total.unconverted > 0 {
                Text(total.unconverted == 1 ? "Excludes 1 price in another currency (no saved exchange rate)."
                     : "Excludes \(total.unconverted) prices in other currencies (no saved exchange rate).")
                    .font(.caption).foregroundStyle(.white.opacity(0.8))
            }
            if total.converted {
                Text("Other currencies converted at saved ECB reference rates (approximate).")
                    .font(.caption2).foregroundStyle(.white.opacity(0.7))
            }
            HStack(spacing: Lune.Space.s) {
                stat("\(confirmed.count)", "Confirmed", "checkmark.seal.fill")
                stat("\(pending.count)", "To book", "clock.fill")
                stat("\(ideas.count)", "Ideas", "lightbulb.fill")
            }
        }
        .padding(Lune.Space.l)
        .background(Lune.dusk, in: .rect(cornerRadius: Lune.Radius.l, style: .continuous))
        .shadow(color: Lune.accent.opacity(0.25), radius: 16, y: 8)
        .accessibilityElement(children: .combine)
    }

    private func stat(_ value: String, _ label: LocalizedStringKey, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(value, systemImage: symbol).font(.headline.monospacedDigit())
            Text(label).font(.caption)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.white.opacity(0.14), in: .rect(cornerRadius: 12, style: .continuous))
    }

    private func bookedTotal(_ confirmed: [BookableEntry]) -> (amount: Double, unconverted: Int, converted: Bool) {
        var sum = 0.0, missing = 0, converted = false
        for e in confirmed {
            guard let amount = e.price else { continue }
            let currency = e.currency ?? trip.currency
            if currency == trip.currency { sum += amount; continue }
            if let v = CurrencyService.shared.convertCached(amount, from: currency, to: trip.currency) {
                sum += v
                converted = true
            } else {
                missing += 1
            }
        }
        return (sum, missing, converted)
    }
}

// MARK: - Card

struct BookingCard: View {
    let trip: Trip
    let entry: BookableEntry
    let onStatus: (BookingStatus) -> Void
    let onEdit: () -> Void
    let onOpenDocument: (TripDocument) -> Void
    let onOpenBookingPage: () -> Void

    var body: some View {
        let docs = BookingLinker.documents(for: entry, in: trip)
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            HStack(alignment: .top, spacing: Lune.Space.m) {
                CategoryIcon(kind: entry.kind, size: 40)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.title).font(.headline).lineLimit(3)
                    if let provider = entry.provider {
                        Text(provider).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                StatusBadge(status: entry.status)
            }
            BookingPipelineBar(status: entry.status)
            if let time = BookingLinker.timeText(for: entry, in: trip) {
                let tz = BookingLinker.zone(for: entry, in: trip)
                HStack(spacing: 6) {
                    Image(systemName: "calendar").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(time)
                    if TripClock.differsFromDevice(tz, at: entry.start ?? .now) {
                        Text(TripClock.zoneLabel(tz, at: entry.start ?? .now)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
            HStack(alignment: .center) {
                if let code = entry.code {
                    CopyableCodeChip(code: code)
                } else if entry.status == .in_progress {
                    Label("Waiting for your confirmation code", systemImage: "hourglass").font(.caption).foregroundStyle(Lune.warning)
                }
                Spacer()
                if entry.price != nil {
                    PriceText(amount: entry.price, currency: entry.currency ?? trip.currency, font: .headline)
                }
            }
            if let travellers = entry.booking?.travelerNames, !travellers.isEmpty {
                Label(travellers.joined(separator: ", "), systemImage: "person.2.fill")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !docs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(docs) { doc in VaultDocumentChip(document: doc, open: onOpenDocument) }
                    }
                }
                .scrollClipDisabled()
            }
            actions
        }
        .luneCard()
        .contextMenu { statusMenuItems; Button { onEdit() } label: { Label("Edit", systemImage: "pencil") } }
    }

    private var actions: some View {
        HStack(spacing: Lune.Space.s) {
            Menu {
                statusMenuItems
            } label: {
                Label("Status", systemImage: "arrow.triangle.branch")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(Text("Change status"))
            .accessibilityValue(Text(entry.status.label))
            if entry.isOpen, entry.status != .in_progress, entry.bookingPageURL != nil {
                Button(action: onOpenBookingPage) { Label("Book", systemImage: "arrow.up.right.square") }
                    .buttonStyle(.bordered)
                    .accessibilityHint(Text("Opens the provider's page and marks this as Booking…"))
            } else if let manage = entry.manageURL {
                Link(destination: manage) { Label("Manage", systemImage: "arrow.up.right.square") }
                    .buttonStyle(.bordered)
            }
            Spacer()
            Button(action: onEdit) { Image(systemName: "pencil") }
                .buttonStyle(.bordered)
                .accessibilityLabel(Text("Edit \(entry.title)"))
        }
        .font(.subheadline)
        .controlSize(.small)
    }

    @ViewBuilder private var statusMenuItems: some View {
        ForEach(BookingLinker.pipeline + [.cancelled]) { s in
            Button {
                onStatus(s)
            } label: {
                if s == entry.status {
                    Label(s.label, systemImage: "checkmark")
                } else {
                    Label(s.label, systemImage: s.symbol)
                }
            }
        }
    }
}
