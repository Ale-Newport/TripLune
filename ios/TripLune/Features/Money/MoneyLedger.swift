import Foundation
import SwiftData
import SwiftUI

/// Builds `MoneyMath` inputs from a trip's SwiftData entities and computes everything the Money screen shows.
struct MoneyLedger {
    let currency: String
    let travelers: [Traveler]
    let travelerKeys: [String]
    let entries: [(expense: Expense, entry: MoneyMath.Entry)]
    let unconvertedExpenses: [Expense]
    let summary: MoneyMath.BudgetSummary
    let balances: [String: Decimal]
    let transfers: [MoneyMath.Transfer]
    let totals: [String: MoneyMath.TravelerTotal]

    init(trip: Trip) {
        currency = trip.currency.uppercased()
        travelers = MoneyLedger.orderedTravelers(trip)
        travelerKeys = travelers.map { MoneyLedger.key($0.id) }
        var built: [(Expense, MoneyMath.Entry)] = []
        var unconverted: [Expense] = []
        for x in trip.liveExpenses.sorted(by: { ($0.spentOn, $0.updatedAt) > ($1.spentOn, $1.updatedAt) }) {
            guard let amount = MoneyLedger.amountInTrip(x, tripCurrency: currency) else {
                unconverted.append(x)
                continue
            }
            built.append((x, MoneyLedger.entry(x, amountTrip: amount, travelerKeys: travelerKeys)))
        }
        entries = built
        unconvertedExpenses = unconverted
        let events = trip.liveEvents.map { e -> MoneyMath.PricedEvent in
            let ccy = (e.priceCurrency ?? trip.currency).uppercased()
            var priceTrip: Decimal?
            if let p = e.priceAmount {
                if ccy == trip.currency.uppercased() { priceTrip = MoneyMath.dec(p) }
                else if let v = CurrencyService.shared.convertCached(p, from: ccy, to: trip.currency.uppercased()) {
                    priceTrip = MoneyMath.dec(v)
                }
            }
            return MoneyMath.PricedEvent(kind: e.kindRaw, priceAmount: e.priceAmount.map(MoneyMath.dec), priceCurrency: ccy,
                                         priceTrip: priceTrip, status: e.statusRaw, deleted: e.isRemoved)
        }
        let plain = built.map(\.1)
        summary = MoneyMath.budgetSummary(
            budgetTotal: trip.budgetTotal.map(MoneyMath.dec),
            budgetByCategory: trip.budgetByCategory.mapValues(MoneyMath.dec), events: events, expenses: plain,
            currency: currency)
        balances = MoneyMath.balances(plain, travelers: travelerKeys)
        transfers = MoneyMath.settle(balances)
        totals = MoneyMath.travelerTotals(plain, travelers: travelerKeys)
    }

    // MARK: Helpers

    /// Canonical key for a traveller in money maths (lower-case UUID, the backend's `str(uuid)` form).
    static func key(_ id: UUID) -> String { id.uuidString.lowercased() }
    static func key(_ raw: String) -> String { UUID(uuidString: raw).map(key) ?? raw.lowercased() }

    static func orderedTravelers(_ trip: Trip) -> [Traveler] {
        trip.liveTravelers.sorted { a, b in
            if a.isMe != b.isMe { return a.isMe }
            if a.name != b.name { return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending }
            return a.id.uuidString < b.id.uuidString
        }
    }

    /// Expense amount in the trip currency: same currency, the stored rate, or the cached ECB table (else nil).
    static func amountInTrip(_ x: Expense, tripCurrency: String) -> Decimal? {
        let ccy = x.currency.uppercased()
        if ccy == tripCurrency.uppercased() { return MoneyMath.dec(x.amount) }
        if let rate = x.fxRateToTrip, rate > 0 {
            // Backend: float(Decimal(str(amount)) * Decimal(str(rate))), later read back with Decimal(str(...)).
            return MoneyMath.dec(MoneyMath.double(MoneyMath.dec(x.amount) * MoneyMath.dec(rate)))
        }
        if let v = CurrencyService.shared.convertCached(x.amount, from: ccy, to: tripCurrency.uppercased()) {
            return MoneyMath.dec(v)
        }
        return nil
    }

    static func entry(_ x: Expense, amountTrip: Decimal, travelerKeys: [String]) -> MoneyMath.Entry {
        let participants = x.participantIDs.map(key)
        // Swift dictionaries are unordered: order parts by the expense's participants, then the trip's travellers.
        let order = participants + travelerKeys
        let parts = x.splitParts.map { MoneyMath.Part(key($0.key), MoneyMath.dec($0.value)) }
            .sorted { a, b in
                let ia = order.firstIndex(of: a.key) ?? Int.max, ib = order.firstIndex(of: b.key) ?? Int.max
                return ia != ib ? ia < ib : a.key < b.key
            }
        return MoneyMath.Entry(amountTrip: amountTrip, paidBy: x.paidByID.map(key),
                               split: MoneyMath.Split(mode: x.splitMode, parts: parts, participants: participants),
                               category: x.categoryRaw, spentOn: ISO8601.day(x.spentOn), isSettlement: x.isSettlement)
    }

    func traveler(_ key: String) -> Traveler? { travelers.first { MoneyLedger.key($0.id) == key } }
    func name(_ key: String) -> String { traveler(key)?.name ?? String(localized: "Former traveller") }

    func amountTrip(of x: Expense) -> Decimal? { entries.first { $0.expense.id == x.id }?.entry.amountTrip }

    // MARK: CSV export

    func csv(tripTitle: String) -> String {
        var rows: [[String]] = [[
            "date", "title", "category", "amount", "currency", "amount_\(currency.lowercased())", "fx_rate_to_trip",
            "fx_rate_date", "paid_by", "split_mode", "split", "settlement", "notes",
        ]]
        let all = entries.map { ($0.expense, Optional($0.entry)) } + unconvertedExpenses.map { ($0, MoneyMath.Entry?.none) }
        for (x, entry) in all.sorted(by: { $0.0.spentOn < $1.0.spentOn }) {
            let extras = ExpenseExtrasStore.shared.extras(for: x.id)
            let split: String = {
                guard let entry else { return "" }
                return MoneyMath.shares(entry, travelers: travelerKeys)
                    .sorted { name($0.key) < name($1.key) }
                    .map { "\(name($0.key)): \(MoneyFormat.plain($0.value))" }.joined(separator: "; ")
            }()
            rows.append([
                ISO8601.day(x.spentOn), x.title, x.categoryRaw, MoneyFormat.plain(MoneyMath.dec(x.amount)), x.currency,
                entry.map { MoneyFormat.plain($0.amountTrip) } ?? "", x.fxRateToTrip.map { String($0) } ?? "",
                extras.fxDate ?? "", x.paidByID.map { name(MoneyLedger.key($0)) } ?? "", x.splitMode, split,
                x.isSettlement ? "yes" : "no", extras.notes ?? "",
            ])
        }
        return MoneyMath.csv(rows: rows)
    }
}

enum MoneyFormat {
    static func plain(_ d: Decimal) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.numberStyle = .decimal
        f.usesGroupingSeparator = false
        return f.string(from: NSDecimalNumber(decimal: d)) ?? "\(d)"
    }

    static func string(_ d: Decimal, _ currency: String, cents: Bool? = nil) -> String {
        let value = MoneyMath.double(d)
        let showCents = cents ?? (value.rounded() != value)
        return value.formatted(.currency(code: currency).precision(.fractionLength(showCents ? 2 : 0)))
    }

    static func string(_ v: Double, _ currency: String) -> String { string(MoneyMath.dec(v), currency) }
}

/// Fields the shared `Expense` model doesn't have yet (notes, the ECB rate date). Kept on this device only.
@Observable
final class ExpenseExtrasStore {
    static let shared = ExpenseExtrasStore()

    nonisolated struct Extras: Codable, Hashable, Sendable {
        var notes: String?
        var fxDate: String?
    }

    private(set) var all: [String: Extras] = [:]

    private var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("expense-extras.json")
    }

    init() {
        if let data = try? Data(contentsOf: url), let stored = try? JSONDecoder().decode([String: Extras].self, from: data) {
            all = stored
        }
    }

    func extras(for id: UUID) -> Extras { all[id.uuidString] ?? Extras() }

    func set(_ extras: Extras, for id: UUID) {
        if extras.notes?.isEmpty ?? true, extras.fxDate == nil { all[id.uuidString] = nil } else { all[id.uuidString] = extras }
        persist()
    }

    func removeAll() {
        all = [:]
        persist()
    }

    private func persist() {
        try? JSONEncoder().encode(all).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}
