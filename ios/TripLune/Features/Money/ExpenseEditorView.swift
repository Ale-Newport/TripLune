import AVFoundation
import PhotosUI
import SwiftData
import SwiftUI

/// Add or edit an expense: amount in any currency (converted with ECB reference rates), category, date, payer and an
/// equal / exact / shares split among chosen travellers, a receipt photo (camera or library) and notes.
struct ExpenseEditorView: View {
    let trip: Trip
    let expense: Expense?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    enum SplitMode: String, CaseIterable, Identifiable {
        case equal, exact, shares
        var id: String { rawValue }
        var label: LocalizedStringKey {
            switch self { case .equal: "Equally"; case .exact: "Amounts"; case .shares: "Shares" }
        }
    }

    enum FXState: Equatable { case none, loading, ready, unavailable }

    @State private var title = ""
    @State private var amount: Double?
    @State private var currency = "EUR"
    @State private var category: BudgetCategory = .food
    @State private var date = Date.now
    @State private var paidBy: UUID?
    @State private var mode: SplitMode = .equal
    @State private var participants: Set<UUID> = []
    @State private var exact: [UUID: Double] = [:]
    @State private var shares: [UUID: Double] = [:]
    @State private var receipt: Data?
    @State private var notes = ""
    @State private var fxRate: Double?
    @State private var fxDate: String?
    @State private var fxState: FXState = .none
    @State private var useManualRate = false
    @State private var manualRate: Double?
    @State private var receiptItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var cameraDenied = false
    @State private var showReceipt = false
    @State private var confirmDelete = false
    @State private var loaded = false
    @State private var saved = 0
    @FocusState private var amountFocused: Bool

    private var travelers: [Traveler] { MoneyLedger.orderedTravelers(trip) }
    private var tripCurrency: String { trip.currency.uppercased() }
    private var needsFX: Bool { currency.uppercased() != tripCurrency }
    private var effectiveRate: Double? { needsFX ? (useManualRate ? manualRate : fxRate) : 1 }

    var body: some View {
        Form {
            amountSection
            Section {
                TextField("What was it?", text: $title)
                    .textInputAutocapitalization(.sentences)
                Picker("Category", selection: $category) {
                    ForEach(BudgetCategory.allCases) { c in Label(c.label, systemImage: c.symbol).tag(c) }
                }
                DatePicker("Date", selection: $date, displayedComponents: .date)
            }
            if !travelers.isEmpty {
                paidBySection
                splitSection
            }
            receiptSection
            Section {
                TextField("Notes", text: $notes, axis: .vertical).lineLimit(2...6)
            } header: {
                Text("Notes")
            } footer: {
                Text("Notes stay on this device.")
            }
            if expense != nil {
                Section {
                    Button("Delete expense", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .navigationTitle(expense == nil ? "New expense" : "Edit expense")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).disabled(validationMessage != nil)
            }
        }
        .onAppear(perform: load)
        .task(id: currency) { await loadRate() }
        .onChange(of: receiptItem) { _, item in Task { await loadReceipt(item) } }
        .fullScreenCover(isPresented: $showCamera) {
            MoneyCameraPicker { image in receipt = MoneyImageTools.jpeg(image, maxPixel: 1800) }
                .ignoresSafeArea()
        }
        .sheet(isPresented: $showReceipt) {
            if let receipt, let img = UIImage(data: receipt) { MoneyReceiptViewer(image: img) }
        }
        .alert("Camera access is off", isPresented: $cameraDenied) {
            Button("Open Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow camera access in Settings to photograph receipts, or choose a photo from your library instead.")
        }
        .confirmationDialog("Delete this expense?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let expense {
                    ExpenseExtrasStore.shared.set(.init(), for: expense.id)
                    expense.remove(from: context)
                    context.saveQuietly()
                    SyncEngine.shared.schedule(context)
                }
                dismiss()
            }
        }
        .sensoryFeedback(.success, trigger: saved)
    }

    // MARK: Sections

    private var amountSection: some View {
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("0", value: $amount, format: .number.precision(.fractionLength(0...2)))
                    .font(.display(40))
                    .keyboardType(.decimalPad)
                    .focused($amountFocused)
                    .monospacedDigit()
                    .accessibilityLabel(Text("Amount"))
                NavigationLink {
                    MoneyCurrencyPicker(selection: $currency, suggested: suggestedCurrencies)
                } label: {
                    Text(currency).font(.title3.weight(.semibold)).monospaced()
                }
                .fixedSize()
                .accessibilityLabel(Text("Currency"))
                .accessibilityValue(Text(Locale.current.localizedString(forCurrencyCode: currency) ?? currency))
            }
            if needsFX { fxRows }
        } footer: {
            if let message = validationMessage, loaded, amount != nil {
                Text(message).foregroundStyle(Lune.warning)
            }
        }
    }

    @ViewBuilder
    private var fxRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch fxState {
            case .loading:
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Fetching the ECB reference rate…") }
                    .font(.footnote).foregroundStyle(.secondary)
            case .unavailable where !useManualRate:
                Label("No rate available offline. It'll be converted to \(tripCurrency) when a rate is available, or enter your own.",
                      systemImage: "wifi.slash")
                    .font(.footnote).foregroundStyle(Lune.warning)
            default:
                EmptyView()
            }
            if let rate = effectiveRate, let amount {
                Text("≈ \(MoneyFormat.string(amount * rate, tripCurrency))")
                    .font(.headline).monospacedDigit()
                if useManualRate {
                    Text("Your rate: 1 \(currency) = \(rate.formatted(.number.precision(.significantDigits(1...6)))) \(tripCurrency)")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("ECB reference rate 1 \(currency) = \(rate.formatted(.number.precision(.significantDigits(1...6)))) \(tripCurrency)")
                        .font(.caption).foregroundStyle(.secondary)
                    if let fxDate, let d = ISO8601.parse(fxDate) {
                        Text("Published \(d.formatted(date: .abbreviated, time: .omitted)) · via Frankfurter")
                            .font(.caption2).foregroundStyle(.secondary)
                    } else if expense?.fxRateToTrip != nil {
                        Text("Rate saved with this expense").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
        }
        Toggle("Use my own rate", isOn: $useManualRate.animation())
        if useManualRate {
            HStack {
                Text("1 \(currency) =")
                TextField("Rate", value: $manualRate, format: .number.precision(.significantDigits(1...8)))
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                Text(tripCurrency)
            }
            .monospacedDigit()
        }
    }

    private var paidBySection: some View {
        Section("Paid by") {
            Picker("Paid by", selection: $paidBy) {
                Text("Not recorded").tag(UUID?.none)
                ForEach(travelers) { t in Text("\(t.emoji) \(t.name)").tag(UUID?.some(t.id)) }
            }
            .pickerStyle(.menu)
        }
    }

    private var splitSection: some View {
        Section {
            Picker("Split", selection: $mode.animation(.snappy)) {
                ForEach(SplitMode.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            ForEach(travelers) { t in
                splitRow(t)
            }
        } header: {
            Text("Split")
        } footer: {
            switch mode {
            case .equal: Text("Choose who shares this cost; it's divided equally to the cent.")
            case .exact:
                if let amount {
                    let left = amount - exact.filter { participants.contains($0.key) }.values.reduce(0, +)
                    Text(abs(left) < 0.005 ? "Every cent is assigned." : "\(MoneyFormat.string(left, currency)) left to assign.")
                        .foregroundStyle(abs(left) < 0.005 ? Color.secondary : Lune.warning)
                }
            case .shares: Text("For example 2 shares for a couple and 1 for a solo traveller.")
            }
        }
    }

    @ViewBuilder
    private func splitRow(_ t: Traveler) -> some View {
        let on = participants.contains(t.id)
        HStack {
            Button {
                if on { participants.remove(t.id) } else { participants.insert(t.id) }
            } label: {
                HStack {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(on ? Lune.accent : .secondary).font(.title3)
                    Text("\(t.emoji) \(t.name)").foregroundStyle(.primary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
            .accessibilityLabel(Text(t.name))
            .accessibilityHint(Text("Includes or excludes this person from the split"))
            Spacer()
            if on {
                switch mode {
                case .equal:
                    if let share = previewShare(t) {
                        Text(MoneyFormat.string(share, currency)).foregroundStyle(.secondary).monospacedDigit()
                    }
                case .exact:
                    TextField("0", value: Binding(get: { exact[t.id] }, set: { exact[t.id] = $0 }),
                              format: .number.precision(.fractionLength(0...2)))
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(maxWidth: 110).monospacedDigit()
                        .accessibilityLabel(Text("Amount for \(t.name)"))
                case .shares:
                    Stepper(value: Binding(get: { shares[t.id] ?? 1 }, set: { shares[t.id] = $0 }), in: 0...20, step: 1) {
                        Text("\(Int(shares[t.id] ?? 1))×").monospacedDigit()
                    }
                    .fixedSize()
                    .accessibilityLabel(Text("Shares for \(t.name)"))
                }
            }
        }
    }

    private var receiptSection: some View {
        Section("Receipt") {
            if let receipt, let img = UIImage(data: receipt) {
                HStack(spacing: Lune.Space.m) {
                    Button { showReceipt = true } label: {
                        Image(uiImage: img).resizable().scaledToFill().frame(width: 64, height: 64)
                            .clipShape(.rect(cornerRadius: 10))
                    }
                    .accessibilityLabel(Text("View receipt"))
                    Spacer()
                    Button("Remove", role: .destructive) { self.receipt = nil; receiptItem = nil }
                }
            }
            HStack {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { openCamera() } label: { Label("Take photo", systemImage: "camera") }
                        .buttonStyle(.borderless)
                    Spacer()
                }
                PhotosPicker(selection: $receiptItem, matching: .images) {
                    Label("Choose photo", systemImage: "photo.on.rectangle")
                }
                .buttonStyle(.borderless)
            }
        }
    }

    // MARK: Logic

    private var suggestedCurrencies: [String] {
        var out = [tripCurrency]
        if let p = try? context.fetch(FetchDescriptor<TravelerProfile>()).first { out.append(p.currency.uppercased()) }
        out += trip.liveExpenses.map { $0.currency.uppercased() }
        if let local = Locale.current.currency?.identifier { out.append(local) }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    private var draftSplit: (mode: String, parts: [String: Double], participants: [UUID]) {
        let chosen = travelers.filter { participants.contains($0.id) }.map(\.id)
        switch mode {
        case .equal:
            return ("equal", [:], chosen)
        case .exact:
            // Exact parts are stored in the trip currency (that's how the server reads them).
            let rate = effectiveRate ?? 1
            var parts: [String: Double] = [:]
            for id in chosen { parts[MoneyLedger.key(id)] = ((exact[id] ?? 0) * rate * 100).rounded() / 100 }
            if rate != 1, let amount, let last = chosen.last(where: { (exact[$0] ?? 0) > 0 }) {
                // Let one person absorb conversion rounding so the parts add up to the converted total.
                let total = MoneyMath.double(MoneyMath.q(MoneyMath.dec(amount) * MoneyMath.dec(rate)))
                let others = chosen.filter { $0 != last }.reduce(0) { $0 + (parts[MoneyLedger.key($1)] ?? 0) }
                parts[MoneyLedger.key(last)] = ((total - others) * 100).rounded() / 100
            }
            return ("exact", parts, chosen)
        case .shares:
            var parts: [String: Double] = [:]
            for id in chosen { parts[MoneyLedger.key(id)] = shares[id] ?? 1 }
            return ("shares", parts, chosen)
        }
    }

    private func previewShare(_ t: Traveler) -> Double? {
        guard let amount, amount > 0 else { return nil }
        let split = draftSplit
        let entry = MoneyMath.Entry(amountTrip: MoneyMath.dec(amount), paidBy: nil,
                                    split: MoneyMath.Split(mode: split.mode, parts: [], participants: split.participants.map(MoneyLedger.key)))
        return MoneyMath.shares(entry, travelers: travelers.map { MoneyLedger.key($0.id) })[MoneyLedger.key(t.id)].map(MoneyMath.double)
    }

    private var validationMessage: String? {
        guard let amount, amount > 0 else { return String(localized: "Enter an amount.") }
        if !travelers.isEmpty {
            if participants.isEmpty { return String(localized: "Choose at least one person to split with.") }
            switch mode {
            case .exact:
                let sum = travelers.filter { participants.contains($0.id) }.reduce(0) { $0 + (exact[$1.id] ?? 0) }
                if abs(sum - amount) > 0.005 { return String(localized: "The split amounts must add up to the total.") }
            case .shares:
                let sum = travelers.filter { participants.contains($0.id) }.reduce(0) { $0 + (shares[$1.id] ?? 1) }
                if sum <= 0 { return String(localized: "Give at least one person a share.") }
            case .equal: break
            }
        }
        if needsFX, useManualRate, (manualRate ?? 0) <= 0 { return String(localized: "Enter your exchange rate.") }
        return nil
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let all = Set(travelers.map(\.id))
        if let x = expense {
            title = x.title
            amount = x.amount
            currency = x.currency.uppercased()
            category = x.category
            date = x.spentOn
            paidBy = x.paidByID
            receipt = x.receiptImage
            let extras = ExpenseExtrasStore.shared.extras(for: x.id)
            notes = extras.notes ?? ""
            fxRate = x.fxRateToTrip
            fxDate = extras.fxDate
            if extras.fxDate == "manual" { useManualRate = true; manualRate = x.fxRateToTrip; fxDate = nil }
            let byKey = Dictionary(travelers.map { (MoneyLedger.key($0.id), $0.id) }, uniquingKeysWith: { a, _ in a })
            switch x.splitMode {
            case "exact":
                mode = .exact
                let rate = x.currency.uppercased() == tripCurrency ? 1 : (x.fxRateToTrip ?? 1)
                for (k, v) in x.splitParts { if let id = byKey[MoneyLedger.key(k)] { exact[id] = (v / rate * 100).rounded() / 100 } }
                participants = Set(exact.keys)
            case "shares", "percent":
                mode = .shares
                for (k, v) in x.splitParts { if let id = byKey[MoneyLedger.key(k)] { shares[id] = v } }
                participants = Set(shares.keys)
            default:
                mode = .equal
                participants = x.participantIDs.isEmpty ? all : Set(x.participantIDs).intersection(all)
            }
        } else {
            currency = tripCurrency
            participants = all
            paidBy = travelers.first(where: \.isMe)?.id ?? travelers.first?.id
            if let days = trip.days.first, let last = trip.days.last, !(days...last.addingTimeInterval(86_399)).contains(.now) {
                date = trip.phase() == .upcoming ? .now : last
            }
            amountFocused = true
        }
    }

    private func loadRate() async {
        guard needsFX else { fxState = .none; return }
        let base = currency.uppercased()
        // Keep the rate already stored on an existing expense in the same currency (never re-rate silently).
        if let x = expense, x.currency.uppercased() == base, let stored = x.fxRateToTrip {
            if !useManualRate { fxRate = stored }
            fxState = .ready
            return
        }
        fxState = .loading
        if let table = try? await CurrencyService.shared.rates(base: base), let rate = table.rates[tripCurrency] {
            fxRate = rate
            fxDate = table.date
            fxState = .ready
        } else if let table = CurrencyService.shared.tables[base], let rate = table.rates[tripCurrency] {
            fxRate = rate
            fxDate = table.date
            fxState = .ready
        } else if let rate = CurrencyService.shared.convertCached(1, from: base, to: tripCurrency) {
            fxRate = rate
            fxDate = CurrencyService.shared.tables[tripCurrency]?.date
            fxState = .ready
        } else {
            fxRate = nil
            fxDate = nil
            fxState = .unavailable
        }
    }

    private func loadReceipt(_ item: PhotosPickerItem?) async {
        guard let item, let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) else { return }
        receipt = MoneyImageTools.jpeg(img, maxPixel: 1800)
    }

    private func openCamera() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted: cameraDenied = true
        default: showCamera = true
        }
    }

    private func save() {
        guard let amount, validationMessage == nil else { return }
        let x: Expense
        if let expense {
            x = expense
        } else {
            x = Expense(title: "", amount: amount, currency: currency, category: category, paidBy: paidBy, spentOn: date)
            x.trip = trip
            context.insert(x)
        }
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalTitle = cleanTitle.isEmpty ? String(localized: String.LocalizationValue(categoryTitle)) : cleanTitle
        if x.title != finalTitle { x.title = finalTitle; x.touch("title") }
        if x.amount != amount { x.amount = amount; x.touch("amount") }
        if x.currency != currency { x.currency = currency; x.touch("currency") }
        if x.categoryRaw != category.rawValue { x.categoryRaw = category.rawValue; x.touch("category") }
        if !Calendar.current.isDate(x.spentOn, inSameDayAs: date) || expense == nil { x.spentOn = date; x.touch("spentOn") }
        if x.paidByID != paidBy { x.paidByID = paidBy; x.touch("paidBy") }
        if !travelers.isEmpty {
            let split = draftSplit
            if x.splitMode != split.mode || x.splitParts != split.parts || x.participantIDs != split.participants {
                x.splitMode = split.mode
                x.splitParts = split.parts
                x.participantIDs = split.participants
                x.touch("split")
            }
        }
        let rate: Double? = needsFX ? effectiveRate : nil
        if x.fxRateToTrip != rate { x.fxRateToTrip = rate; x.touch("fx") }
        x.receiptImage = receipt
        var extras = ExpenseExtrasStore.shared.extras(for: x.id)
        extras.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        extras.fxDate = needsFX ? (useManualRate ? "manual" : fxDate) : nil
        ExpenseExtrasStore.shared.set(extras, for: x.id)
        context.saveQuietly()
        SyncEngine.shared.schedule(context)
        saved += 1
        dismiss()
    }

    private var categoryTitle: String {
        switch category {
        case .transport: "Transport"; case .accommodation: "Accommodation"; case .food: "Food & drink"
        case .activities: "Activities"; case .shopping: "Shopping"; case .other: "Expense"
        }
    }
}

// MARK: - Budget editor

struct BudgetEditorView: View {
    let trip: Trip
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var total: Double?
    @State private var perCategory: [BudgetCategory: Double] = [:]
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                HStack {
                    Text("Trip budget")
                    Spacer()
                    TextField("None", value: $total, format: .currency(code: trip.currency).precision(.fractionLength(0...2)))
                        .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                }
            } footer: {
                Text("Everything is shown in \(trip.currency), the trip's currency. Planned prices, bookings and expenses all count against it.")
            }
            Section {
                ForEach(BudgetCategory.allCases) { cat in
                    HStack {
                        Label(cat.label, systemImage: cat.symbol).foregroundStyle(.primary)
                        Spacer()
                        TextField("No limit", value: Binding(get: { perCategory[cat] }, set: { perCategory[cat] = $0 }),
                                  format: .currency(code: trip.currency).precision(.fractionLength(0...2)))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                            .frame(maxWidth: 140)
                    }
                }
            } header: {
                Text("Category budgets")
            } footer: {
                let sum = perCategory.values.reduce(0, +)
                if let total, sum > total {
                    Text("Category budgets add up to \(MoneyFormat.string(sum, trip.currency)), more than the trip budget.")
                        .foregroundStyle(Lune.warning)
                } else {
                    Text("You'll see a warning when a category goes over its budget.")
                }
            }
            if total != nil || !perCategory.isEmpty {
                Section {
                    Button("Clear all budgets", role: .destructive) { total = nil; perCategory = [:] }
                }
            }
        }
        .navigationTitle("Budget")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            total = trip.budgetTotal
            for (k, v) in trip.budgetByCategory { if let c = BudgetCategory(rawValue: k) { perCategory[c] = v } }
        }
    }

    private func save() {
        let cleanTotal = total.flatMap { $0 > 0 ? $0 : nil }
        if trip.budgetTotal != cleanTotal { trip.budgetTotal = cleanTotal; trip.touch("budgetTotal") }
        var byCat: [String: Double] = [:]
        for (c, v) in perCategory where v > 0 { byCat[c.rawValue] = v }
        if trip.budgetByCategory != byCat { trip.budgetByCategory = byCat; trip.touch("budgetByCategory") }
        context.saveQuietly()
        SyncEngine.shared.schedule(context)
        dismiss()
    }
}

// MARK: - Currency picker

struct MoneyCurrencyPicker: View {
    @Binding var selection: String
    var suggested: [String] = []
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private static let all: [String] = Locale.commonISOCurrencyCodes

    var body: some View {
        List {
            if query.isEmpty, !suggested.isEmpty {
                Section("Suggested") { ForEach(suggested, id: \.self, content: row) }
            }
            Section(query.isEmpty ? "All currencies" : "Results") {
                ForEach(filtered, id: \.self, content: row)
            }
        }
        .searchable(text: $query, prompt: Text("Currency or code"))
        .navigationTitle("Currency")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var filtered: [String] {
        guard !query.isEmpty else { return Self.all }
        return Self.all.filter { code in
            code.localizedCaseInsensitiveContains(query)
                || (Locale.current.localizedString(forCurrencyCode: code)?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private func row(_ code: String) -> some View {
        Button {
            selection = code
            dismiss()
        } label: {
            HStack {
                Text(code).font(.body.monospaced().weight(.semibold)).frame(width: 52, alignment: .leading)
                Text(Locale.current.localizedString(forCurrencyCode: code) ?? code).foregroundStyle(.primary)
                Spacer()
                if selection == code { Image(systemName: "checkmark").foregroundStyle(Lune.accent) }
            }
        }
        .accessibilityAddTraits(selection == code ? .isSelected : [])
    }
}

// MARK: - Camera & receipt viewer

struct MoneyCameraPicker: UIViewControllerRepresentable {
    var onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onImage: onImage, dismiss: { dismiss() }) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImage: (UIImage) -> Void
        let dismiss: () -> Void
        init(onImage: @escaping (UIImage) -> Void, dismiss: @escaping () -> Void) {
            self.onImage = onImage
            self.dismiss = dismiss
        }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { onImage(image) }
            dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { dismiss() }
    }
}

struct MoneyReceiptViewer: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @State private var scale: CGFloat = 1

    var body: some View {
        NavigationStack {
            Image(uiImage: image).resizable().scaledToFit()
                .scaleEffect(scale)
                .gesture(MagnifyGesture().onChanged { scale = max(1, min($0.magnification, 5)) }.onEnded { _ in
                    withAnimation(.spring) { scale = max(1, scale) }
                })
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .accessibilityLabel(Text("Receipt photo"))
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: Image(uiImage: image), preview: SharePreview(Text("Receipt"), image: Image(uiImage: image)))
                    }
                }
        }
    }
}

enum MoneyImageTools {
    /// Downscaled JPEG so receipts don't bloat the store.
    static func jpeg(_ image: UIImage, maxPixel: CGFloat, quality: CGFloat = 0.72) -> Data? {
        let size = image.size
        let scale = min(1, maxPixel / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
        return resized.jpegData(compressionQuality: quality)
    }
}
