import Charts
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// Trip money: budget vs planned/booked/spent, charts, per-category budgets, expenses, balances and settle-up
/// suggestions (computed on device with the same algorithm as the server). TripLune never moves money.
struct TripMoneyView: View {
    let trip: Trip
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @State private var showNewExpense = false
    @State private var editingExpense: Expense?
    @State private var showBudgetEditor = false
    @State private var pendingSettlement: MoneyMath.Transfer?
    @State private var deletingExpense: Expense?
    @State private var chartScope: ChartScope = .committed
    @State private var showAddTraveler = false
    @State private var settledCount = 0

    enum ChartScope: String, CaseIterable, Identifiable {
        case committed, spent
        var id: String { rawValue }
        var label: LocalizedStringKey { self == .committed ? "All costs" : "Spent" }
    }

    private var canEdit: Bool { trip.myRole != "viewer" }

    var body: some View {
        let ledger = MoneyLedger(trip: trip)
        ScrollView {
            VStack(spacing: Lune.Space.xl) {
                MoneyOverviewCard(summary: ledger.summary, currency: ledger.currency, canEdit: canEdit) {
                    showBudgetEditor = true
                }
                if ledger.summary.committed > 0 {
                    chartsCard(ledger)
                }
                categoriesCard(ledger)
                peopleSection(ledger)
                expensesSection(ledger)
            }
            .padding(.horizontal, Lune.Space.l)
            .padding(.top, Lune.Space.m)
            .padding(.bottom, 96)
        }
        .luneScreenBackground()
        .overlay(alignment: .bottomTrailing) {
            if canEdit {
                Button { showNewExpense = true } label: {
                    Label("Add expense", systemImage: "plus")
                        .font(.headline)
                        .padding(.horizontal, 20).padding(.vertical, 14)
                }
                .buttonStyle(.glassProminent)
                .tint(Lune.coral)
                .padding(.trailing, Lune.Space.l)
                .padding(.bottom, Lune.Space.l)
                .accessibilityHint(Text("Records a new expense"))
            }
        }
        .sheet(isPresented: $showNewExpense) {
            NavigationStack { ExpenseEditorView(trip: trip, expense: nil) }
        }
        .sheet(item: $editingExpense) { x in
            NavigationStack { ExpenseEditorView(trip: trip, expense: x) }
        }
        .sheet(isPresented: $showBudgetEditor) {
            NavigationStack { BudgetEditorView(trip: trip) }
        }
        .sheet(isPresented: $showAddTraveler) {
            NavigationStack { MoneyAddTravelerSheet(trip: trip) }.presentationDetents([.medium])
        }
        .confirmationDialog(settlementTitle(ledger), isPresented: Binding(get: { pendingSettlement != nil },
                                                                         set: { if !$0 { pendingSettlement = nil } }),
                            titleVisibility: .visible, presenting: pendingSettlement) { transfer in
            Button("Mark as paid") { markAsPaid(transfer, ledger: ledger) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("TripLune never moves money. This only records the payment so everyone's balance updates.")
        }
        .confirmationDialog("Delete this expense?", isPresented: Binding(get: { deletingExpense != nil },
                                                                         set: { if !$0 { deletingExpense = nil } }),
                            titleVisibility: .visible, presenting: deletingExpense) { x in
            Button("Delete “\(x.title)”", role: .destructive) { delete(x) }
        }
        .sensoryFeedback(.success, trigger: settledCount)
        .task(id: currencyKey) { await prepareRates() }
    }

    private var csvName: String {
        let safe = trip.title.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        return "\(safe.isEmpty ? "Trip" : safe)-expenses.csv"
    }

    private var currencyKey: String {
        Set(trip.liveExpenses.map { $0.currency.uppercased() } + trip.liveEvents.compactMap { $0.priceCurrency?.uppercased() })
            .sorted().joined(separator: ",")
    }

    // MARK: Charts

    private func chartsCard(_ ledger: MoneyLedger) -> some View {
        let rows = ledger.summary.categories.compactMap { row -> (BudgetCategory, Double)? in
            let v = MoneyMath.double(chartScope == .spent ? row.spent : row.committed)
            guard v > 0, let cat = BudgetCategory(rawValue: row.category) else { return nil }
            return (cat, v)
        }
        let total = rows.reduce(0) { $0 + $1.1 }
        let days = dailySpend(ledger)
        return VStack(alignment: .leading, spacing: Lune.Space.l) {
            HStack {
                Text("Where it goes").font(.luneTitle3).accessibilityAddTraits(.isHeader)
                Spacer()
                Picker("Chart scope", selection: $chartScope.animation(.snappy)) {
                    ForEach(ChartScope.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 190)
            }
            if rows.isEmpty {
                Text("No expenses recorded yet.").font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                HStack(alignment: .center, spacing: Lune.Space.l) {
                    Chart(rows, id: \.0) { cat, value in
                        SectorMark(angle: .value("Amount", value), innerRadius: .ratio(0.62), angularInset: 1.5)
                            .cornerRadius(4)
                            .foregroundStyle(cat.color.gradient)
                            .accessibilityLabel(Text(cat.label))
                            .accessibilityValue(Text(MoneyFormat.string(value, ledger.currency)))
                    }
                    .chartBackground { _ in
                        VStack(spacing: 0) {
                            Text(MoneyFormat.string(total, ledger.currency)).font(.display(17)).monospacedDigit()
                                .minimumScaleFactor(0.6).lineLimit(1)
                            Text(chartScope == .spent ? "spent" : "total").font(.caption2).foregroundStyle(.secondary)
                        }
                        .padding(22)
                    }
                    .frame(width: 150, height: 150)
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(rows, id: \.0) { cat, value in
                            HStack(spacing: 8) {
                                Circle().fill(cat.color).frame(width: 9, height: 9)
                                Text(cat.label).font(.footnote).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(total > 0 ? (value / total).formatted(.percent.precision(.fractionLength(0))) : "")
                                    .font(.footnote.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            if !days.isEmpty {
                Divider()
                Text("Spending by day").font(.subheadline.weight(.semibold))
                Chart(days, id: \.day) { item in
                    BarMark(x: .value("Day", item.day, unit: .day), y: .value("Spent", item.amount))
                        .foregroundStyle(Lune.coral.gradient)
                        .cornerRadius(5)
                        .accessibilityLabel(Text(item.day, format: .dateTime.weekday(.wide).day().month()))
                        .accessibilityValue(Text(MoneyFormat.string(item.amount, ledger.currency)))
                }
                .chartYAxis {
                    AxisMarks(position: .leading) { value in
                        AxisGridLine()
                        AxisValueLabel {
                            if let v = value.as(Double.self) { Text(v, format: .currency(code: ledger.currency).precision(.fractionLength(0))) }
                        }
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day, count: max(1, days.count / 6))) { _ in
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    }
                }
                .frame(height: 160)
            }
        }
        .luneCard()
    }

    private func dailySpend(_ ledger: MoneyLedger) -> [(day: Date, amount: Double)] {
        var byDay: [Date: Double] = [:]
        for item in ledger.summary.spentByDay {
            if let d = ISO8601.parse(item.day) { byDay[Calendar.current.startOfDay(for: d), default: 0] += MoneyMath.double(item.amount) }
        }
        guard !byDay.isEmpty else { return [] }
        for d in trip.days where byDay[d] == nil { byDay[d] = 0 }
        return byDay.sorted { $0.key < $1.key }.map { (day: $0.key, amount: $0.value) }
    }

    // MARK: Categories

    private func categoriesCard(_ ledger: MoneyLedger) -> some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            SectionHeader(title: "By category", subtitle: "Planned, booked and spent against each budget",
                          action: canEdit ? (title: "Edit budgets", run: { showBudgetEditor = true }) : nil)
            VStack(spacing: 0) {
                ForEach(ledger.summary.categories) { row in
                    if let cat = BudgetCategory(rawValue: row.category), row.committed > 0 || row.budget != nil {
                        MoneyCategoryRow(category: cat, row: row, currency: ledger.currency)
                        if row.id != ledger.summary.categories.last(where: { $0.committed > 0 || $0.budget != nil })?.id {
                            Divider().padding(.leading, 48)
                        }
                    }
                }
                if ledger.summary.categories.allSatisfy({ $0.committed == 0 && $0.budget == nil }) {
                    Text("Add prices to your plans or record expenses to see each category here.")
                        .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .luneCard()
        }
    }

    // MARK: People

    @ViewBuilder
    private func peopleSection(_ ledger: MoneyLedger) -> some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            SectionHeader(title: "Balances", subtitle: "Who paid what, and the simplest way to settle up")
            if ledger.travelers.count < 2 {
                VStack(alignment: .leading, spacing: Lune.Space.m) {
                    Label("Splitting costs works when two or more people are on the trip.", systemImage: "person.2")
                        .font(.subheadline)
                    if canEdit {
                        Button { showAddTraveler = true } label: { Label("Add a traveller", systemImage: "person.badge.plus") }
                            .buttonStyle(.bordered)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .luneCard()
            } else {
                VStack(spacing: Lune.Space.m) {
                    ForEach(ledger.travelers) { t in
                        let key = MoneyLedger.key(t.id)
                        MoneyBalanceRow(traveler: t, balance: ledger.balances[key] ?? 0,
                                        total: ledger.totals[key] ?? MoneyMath.TravelerTotal(), currency: ledger.currency,
                                        maxMagnitude: ledger.balances.values.map { abs($0) }.max() ?? 0)
                    }
                }
                .luneCard()

                VStack(alignment: .leading, spacing: Lune.Space.m) {
                    Label("Settle up", systemImage: "arrow.left.arrow.right").font(.luneHeadline)
                    if ledger.transfers.isEmpty {
                        Label("Everyone is square.", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(Lune.lagoon).font(.subheadline.weight(.semibold))
                    } else {
                        ForEach(ledger.transfers, id: \.self) { transfer in
                            HStack(spacing: Lune.Space.m) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(ledger.name(transfer.from)) pays \(ledger.name(transfer.to))")
                                        .font(.subheadline.weight(.semibold))
                                    Text(MoneyFormat.string(transfer.amount, ledger.currency, cents: true))
                                        .font(.display(20)).monospacedDigit()
                                }
                                Spacer()
                                if canEdit {
                                    Button("Mark as paid") { pendingSettlement = transfer }
                                        .buttonStyle(.borderedProminent)
                                        .tint(Lune.lagoon)
                                        .accessibilityHint(Text("Records a settlement. No money is sent."))
                                }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    Text("Suggestions only — TripLune never transfers money. Pay each other however you like, then mark it as paid.")
                        .font(.caption).foregroundStyle(.secondary)
                    if !ledger.unconvertedExpenses.isEmpty {
                        Label("\(ledger.unconvertedExpenses.count) expense(s) in other currencies aren't included until a rate is available.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(Lune.warning)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .luneCard()
            }
        }
    }

    // MARK: Expenses

    @ViewBuilder
    private func expensesSection(_ ledger: MoneyLedger) -> some View {
        let all = trip.liveExpenses.sorted { ($0.spentOn, $0.updatedAt) > ($1.spentOn, $1.updatedAt) }
        let groups = Dictionary(grouping: all) { Calendar.current.startOfDay(for: $0.spentOn) }.sorted { $0.key > $1.key }
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                SectionHeader(title: "Expenses", subtitle: all.isEmpty ? nil : "\(all.count) recorded")
                if !all.isEmpty {
                    ShareLink(item: MoneyCSVExport(filename: csvName, csv: ledger.csv(tripTitle: trip.title)),
                              preview: SharePreview(Text(verbatim: csvName), image: Image(systemName: "tablecells"))) {
                        Label("CSV", systemImage: "square.and.arrow.up").font(.subheadline.weight(.semibold))
                    }
                    .accessibilityLabel(Text("Export expenses as CSV"))
                    .accessibilityHint(Text("Shares all expenses as a spreadsheet file"))
                }
            }
            if all.isEmpty {
                EmptyStateView(symbol: "creditcard", title: "No expenses yet",
                               message: "Record what you spend — in any currency — and TripLune converts it with ECB reference rates.",
                               actionTitle: canEdit ? "Add expense" : nil, action: canEdit ? { showNewExpense = true } : nil)
                    .luneCard()
            } else {
                ForEach(groups, id: \.key) { day, items in
                    VStack(alignment: .leading, spacing: Lune.Space.s) {
                        Text(day, format: .dateTime.weekday(.wide).day().month(.wide))
                            .font(.footnote.weight(.semibold)).foregroundStyle(.secondary).textCase(.uppercase)
                            .accessibilityAddTraits(.isHeader)
                        VStack(spacing: 0) {
                            ForEach(items) { x in
                                Button { if canEdit { editingExpense = x } } label: {
                                    MoneyExpenseRow(expense: x, ledger: ledger)
                                }
                                .buttonStyle(.pressable)
                                .contextMenu {
                                    if canEdit {
                                        Button { editingExpense = x } label: { Label("Edit", systemImage: "pencil") }
                                        Button(role: .destructive) { deletingExpense = x } label: { Label("Delete", systemImage: "trash") }
                                    }
                                }
                                .accessibilityAction(named: Text("Delete")) { if canEdit { deletingExpense = x } }
                                if x.id != items.last?.id { Divider().padding(.leading, 56) }
                            }
                        }
                        .luneCard(padding: Lune.Space.m)
                    }
                }
            }
        }
    }

    // MARK: Actions

    private func settlementTitle(_ ledger: MoneyLedger) -> String {
        guard let t = pendingSettlement else { return "" }
        return String(localized: "Record that \(ledger.name(t.from)) paid \(ledger.name(t.to)) \(MoneyFormat.string(t.amount, ledger.currency, cents: true))?")
    }

    private func markAsPaid(_ transfer: MoneyMath.Transfer, ledger: MoneyLedger) {
        guard let from = ledger.traveler(transfer.from), let to = ledger.traveler(transfer.to) else { return }
        let amount = MoneyMath.double(transfer.amount)
        let x = Expense(title: String(localized: "\(from.name) paid \(to.name)"), amount: amount, currency: trip.currency,
                        category: .other, paidBy: from.id, spentOn: .now)
        x.isSettlement = true
        x.splitMode = "exact"
        x.splitParts = [MoneyLedger.key(to.id): amount]
        x.participantIDs = [to.id]
        x.trip = trip
        context.insert(x)
        x.touch("isSettlement", "split", "paidBy", "amount")
        context.saveQuietly()
        SyncEngine.shared.schedule(context)
        settledCount += 1
        appState.show(String(localized: "Settlement recorded"))
    }

    private func delete(_ x: Expense) {
        ExpenseExtrasStore.shared.set(.init(), for: x.id)
        x.remove(from: context)
        context.saveQuietly()
        SyncEngine.shared.schedule(context)
    }

    /// Load ECB tables for the currencies in use; freeze a rate on expenses that don't have one yet.
    private func prepareRates() async {
        let tripCcy = trip.currency.uppercased()
        let currencies = Set(currencyKey.split(separator: ",").map(String.init)).subtracting([tripCcy, ""])
        for ccy in currencies {
            guard let table = try? await CurrencyService.shared.rates(base: ccy), let rate = table.rates[tripCcy] else { continue }
            guard canEdit else { continue }
            for x in trip.liveExpenses where x.currency.uppercased() == ccy && x.fxRateToTrip == nil {
                x.fxRateToTrip = rate
                x.touch("fx")
                var extras = ExpenseExtrasStore.shared.extras(for: x.id)
                extras.fxDate = table.date
                ExpenseExtrasStore.shared.set(extras, for: x.id)
            }
        }
        if context.hasChanges {
            context.saveQuietly()
            SyncEngine.shared.schedule(context)
        }
    }
}

// MARK: - Overview

struct MoneyOverviewCard: View {
    let summary: MoneyMath.BudgetSummary
    let currency: String
    let canEdit: Bool
    let editBudget: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Lune.Space.l) {
            HStack(alignment: .center, spacing: Lune.Space.l) {
                MoneyBudgetRing(summary: summary, currency: currency)
                    .frame(width: 150, height: 150)
                VStack(alignment: .leading, spacing: 10) {
                    legendRow("Booked", summary.booked, Lune.lagoon, "Confirmed bookings")
                    legendRow("Spent", summary.spent, Lune.coral, "Recorded expenses")
                    legendRow("Planned", summary.planned, Lune.accent.opacity(0.55), "Prices in the plan, not booked yet")
                }
            }
            if let budget = summary.budgetTotal {
                HStack {
                    Text("Budget").foregroundStyle(.secondary)
                    Spacer()
                    Text(MoneyFormat.string(budget, currency)).monospacedDigit().fontWeight(.semibold)
                    if canEdit {
                        Button("Edit", action: editBudget).font(.subheadline.weight(.semibold))
                            .accessibilityLabel(Text("Edit budget"))
                    }
                }
                .font(.subheadline)
                if summary.overBudget, let remaining = summary.remaining {
                    Label("Over budget by \(MoneyFormat.string(-remaining, currency))", systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Lune.danger)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Lune.danger.opacity(0.1), in: .rect(cornerRadius: Lune.Radius.s))
                }
            } else if canEdit {
                Button(action: editBudget) {
                    Label("Set a trip budget", systemImage: "target")
                }
                .buttonStyle(.lunePrimary)
            }
            if summary.unconvertedItems > 0 {
                Label("\(summary.unconvertedItems) itinerary price(s) in other currencies couldn't be converted yet.",
                      systemImage: "arrow.triangle.2.circlepath")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .luneCard()
    }

    private func legendRow(_ title: LocalizedStringKey, _ value: Decimal, _ color: Color, _ hint: LocalizedStringKey) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.caption).foregroundStyle(.secondary)
                Text(MoneyFormat.string(value, currency)).font(.headline).monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(hint))
    }
}

/// Stacked progress ring: booked + spent + planned against the budget (overflow turns red).
struct MoneyBudgetRing: View {
    let summary: MoneyMath.BudgetSummary
    let currency: String
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let total = MoneyMath.double(summary.budgetTotal ?? max(summary.committed, 1))
        let parts: [(Double, Color)] = [
            (MoneyMath.double(summary.booked), Lune.lagoon), (MoneyMath.double(summary.spent), Lune.coral),
            (MoneyMath.double(summary.planned), Lune.accent.opacity(0.55)),
        ]
        ZStack {
            Circle().stroke(Color.primary.opacity(0.08), lineWidth: 16)
            ForEach(Array(parts.enumerated()), id: \.offset) { i, part in
                let start = parts.prefix(i).reduce(0) { $0 + $1.0 } / max(total, 0.01)
                let end = start + part.0 / max(total, 0.01)
                Circle()
                    .trim(from: min(start, 1), to: appeared ? min(end, 1) : min(start, 1))
                    .stroke(part.1, style: StrokeStyle(lineWidth: 16, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            if summary.overBudget {
                Circle().stroke(Lune.danger.opacity(0.8), style: StrokeStyle(lineWidth: 4, dash: [3, 4])).padding(-12)
            }
            VStack(spacing: 2) {
                if let remaining = summary.remaining {
                    Text(MoneyFormat.string(abs(remaining), currency)).font(.display(20)).monospacedDigit()
                        .minimumScaleFactor(0.5).lineLimit(1)
                        .foregroundStyle(remaining < 0 ? Lune.danger : .primary)
                        .contentTransition(.numericText())
                    Text(remaining < 0 ? "over" : "left").font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(MoneyFormat.string(summary.committed, currency)).font(.display(20)).monospacedDigit()
                        .minimumScaleFactor(0.5).lineLimit(1)
                    Text("no budget set").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(24)
        }
        .onAppear {
            if reduceMotion { appeared = true } else { withAnimation(.spring(duration: 0.9).delay(0.1)) { appeared = true } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Budget"))
        .accessibilityValue(Text(accessibilityValue))
    }

    private var accessibilityValue: String {
        if let remaining = summary.remaining {
            return remaining < 0 ? String(localized: "\(MoneyFormat.string(-remaining, currency)) over budget")
                : String(localized: "\(MoneyFormat.string(remaining, currency)) left of \(MoneyFormat.string(summary.budgetTotal ?? 0, currency))")
        }
        return String(localized: "\(MoneyFormat.string(summary.committed, currency)) in total, no budget set")
    }
}

struct MoneyCategoryRow: View {
    let category: BudgetCategory
    let row: MoneyMath.CategoryRow
    let currency: String

    var body: some View {
        let committed = MoneyMath.double(row.committed)
        let budget = row.budget.map(MoneyMath.double)
        HStack(spacing: Lune.Space.m) {
            Image(systemName: category.symbol)
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(category.color.gradient, in: .rect(cornerRadius: 11, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(category.label).font(.subheadline.weight(.semibold))
                    if row.overBudget {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Lune.danger).font(.caption)
                            .accessibilityLabel(Text("Over budget"))
                    }
                    Spacer()
                    Text(MoneyFormat.string(row.committed, currency)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    if let budget {
                        Text("/ \(MoneyFormat.string(budget, currency))").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                GeometryReader { geo in
                    let scale = max(budget ?? committed, committed, 0.01)
                    HStack(spacing: 1) {
                        bar(row.booked, Lune.lagoon, geo.size.width, scale)
                        bar(row.spent, Lune.coral, geo.size.width, scale)
                        bar(row.planned, Lune.accent.opacity(0.5), geo.size.width, scale)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 6)
                    .background(Color.primary.opacity(0.07), in: .capsule)
                    .clipShape(.capsule)
                    .overlay(alignment: .leading) {
                        if let budget, committed > budget {
                            Rectangle().fill(Lune.danger).frame(width: 2, height: 12)
                                .offset(x: geo.size.width * budget / scale - 1)
                        }
                    }
                }
                .frame(height: 6)
                if row.overBudget, let budget {
                    Text("Over by \(MoneyFormat.string(committed - budget, currency))").font(.caption).foregroundStyle(Lune.danger)
                }
            }
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private func bar(_ value: Decimal, _ color: Color, _ width: CGFloat, _ scale: Double) -> some View {
        Rectangle().fill(color).frame(width: max(0, width * MoneyMath.double(value) / scale))
    }
}

struct MoneyBalanceRow: View {
    let traveler: Traveler
    let balance: Decimal
    let total: MoneyMath.TravelerTotal
    let currency: String
    let maxMagnitude: Decimal

    var body: some View {
        let value = MoneyMath.double(balance)
        let scale = max(MoneyMath.double(maxMagnitude), 0.01)
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(traveler.emoji).font(.title3)
                    .frame(width: 36, height: 36).background(Color.primary.opacity(0.06), in: .circle)
                VStack(alignment: .leading, spacing: 1) {
                    Text(traveler.isMe ? String(localized: "\(traveler.name) (you)") : traveler.name).font(.subheadline.weight(.semibold))
                    Text("Paid \(MoneyFormat.string(total.paid, currency)) · Share \(MoneyFormat.string(total.share, currency))")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    Text(MoneyFormat.string(abs(balance), currency, cents: true)).font(.headline).monospacedDigit()
                        .foregroundStyle(value > 0.004 ? Lune.lagoon : value < -0.004 ? Lune.coral : .secondary)
                    Text(value > 0.004 ? "is owed" : value < -0.004 ? "owes" : "settled").font(.caption2).foregroundStyle(.secondary)
                }
            }
            GeometryReader { geo in
                let half = geo.size.width / 2
                let w = half * min(abs(value) / scale, 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.06))
                    Rectangle().fill(Color.primary.opacity(0.2)).frame(width: 1).offset(x: half)
                    Capsule().fill(value >= 0 ? Lune.lagoon : Lune.coral)
                        .frame(width: w)
                        .offset(x: value >= 0 ? half : half - w)
                }
            }
            .frame(height: 5)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

struct MoneyExpenseRow: View {
    let expense: Expense
    let ledger: MoneyLedger

    var body: some View {
        let x = expense
        let converted = ledger.amountTrip(of: x)
        HStack(spacing: Lune.Space.m) {
            ZStack(alignment: .bottomTrailing) {
                Image(systemName: x.isSettlement ? "arrow.left.arrow.right" : x.category.symbol)
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background((x.isSettlement ? Lune.lagoon : x.category.color).gradient, in: .rect(cornerRadius: 12, style: .continuous))
                if x.receiptImage != nil {
                    Image(systemName: "doc.text.fill").font(.system(size: 10)).foregroundStyle(.white)
                        .padding(3).background(Lune.ink, in: .circle).offset(x: 4, y: 4)
                        .accessibilityLabel(Text("Has receipt"))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(x.title.isEmpty ? String(localized: "Expense") : x.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    .foregroundStyle(.primary)
                Group {
                    if x.isSettlement {
                        Text("Settlement")
                    } else if let payer = x.paidByID.map(MoneyLedger.key).map(ledger.name) {
                        Text("Paid by \(payer) · \(splitLabel)")
                    } else {
                        Text(splitLabel)
                    }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(MoneyFormat.string(x.amount, x.currency)).font(.subheadline.weight(.semibold)).monospacedDigit()
                    .foregroundStyle(.primary)
                if x.currency.uppercased() != ledger.currency {
                    if let converted {
                        Text("≈ \(MoneyFormat.string(converted, ledger.currency, cents: true))").font(.caption).foregroundStyle(.secondary)
                            .monospacedDigit()
                    } else {
                        Text("No rate yet").font(.caption).foregroundStyle(Lune.warning)
                    }
                }
            }
        }
        .padding(.vertical, 8)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }

    private var splitLabel: String {
        switch expense.splitMode {
        case "exact": String(localized: "exact split")
        case "shares", "percent": String(localized: "split by shares")
        default:
            expense.participantIDs.isEmpty ? String(localized: "split equally")
                : String(localized: "split \(expense.participantIDs.count) ways")
        }
    }
}

// MARK: - CSV

nonisolated struct MoneyCSVExport: Transferable, Sendable {
    let filename: String
    let csv: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .commaSeparatedText) { file in
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(file.filename)
            try Data(file.csv.utf8).write(to: url, options: .atomic)
            return SentTransferredFile(url)
        }
    }
}

// MARK: - Add traveller

struct MoneyAddTravelerSheet: View {
    let trip: Trip
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var emoji = "🙂"
    private let emojis = ["🙂", "😎", "🌞", "🧳", "🏄", "🧗", "🎒", "🌍", "🐼", "🦊", "🌸", "⭐️"]

    var body: some View {
        Form {
            TextField("Name", text: $name).textContentType(.name)
            Section("Emoji") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6)) {
                    ForEach(emojis, id: \.self) { e in
                        Button { emoji = e } label: {
                            Text(e).font(.title2).frame(width: 44, height: 44)
                                .background(emoji == e ? Lune.accent.opacity(0.2) : .clear, in: .circle)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(e))
                        .accessibilityAddTraits(emoji == e ? .isSelected : [])
                    }
                }
            }
        }
        .navigationTitle("Add traveller")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Add") {
                    let t = Traveler(name: name.trimmingCharacters(in: .whitespaces), emoji: emoji)
                    t.trip = trip
                    context.insert(t)
                    t.touch("name")
                    context.saveQuietly()
                    SyncEngine.shared.schedule(context)
                    dismiss()
                }
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
}
