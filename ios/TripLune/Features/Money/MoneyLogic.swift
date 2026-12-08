import Foundation

/// Exact port of the backend's `app/services/money.py` (shares, balances, settle-up and the budget roll-up).
///
/// Decimal arithmetic with ROUND_HALF_UP to cents, and the same ordering rules as Python (the first equal-split member
/// absorbs the rounding difference, the last "shares" member takes the remainder, settle-up sorts by amount then key,
/// descending). TripLune never moves money: settle-up only *suggests* transfers.
nonisolated enum MoneyMath {
    static let cent = Decimal(string: "0.01")!
    static let halfCent = Decimal(string: "0.005")!

    /// `_q`: quantize to cents, ties away from zero (Python's ROUND_HALF_UP).
    static func q(_ x: Decimal) -> Decimal {
        var value = x
        var out = Decimal()
        NSDecimalRound(&out, &value, 2, .plain)
        return out
    }

    /// `Decimal(str(float))`: Swift's `description` is the shortest round-tripping representation, like Python's `repr`.
    static func dec(_ d: Double) -> Decimal {
        guard d.isFinite else { return 0 }
        return Decimal(string: "\(d)", locale: Locale(identifier: "en_US_POSIX")) ?? Decimal(d)
    }

    static func double(_ d: Decimal) -> Double { NSDecimalNumber(decimal: d).doubleValue }

    // MARK: Inputs

    nonisolated struct Part: Hashable, Sendable {
        var key: String
        var value: Decimal
        init(_ key: String, _ value: Decimal) { self.key = key; self.value = value }
    }

    nonisolated struct Split: Hashable, Sendable {
        var mode: String = "equal"  // equal | exact | shares | percent
        /// Ordered like the JSON object the backend stores (order matters for the "shares" remainder).
        var parts: [Part] = []
        var participants: [String] = []
    }

    nonisolated struct Entry: Hashable, Sendable {
        var amountTrip: Decimal
        var paidBy: String?
        var split: Split = Split()
        var category: String = "other"
        var spentOn: String?
        var isSettlement = false
    }

    nonisolated struct Transfer: Hashable, Sendable {
        var from: String
        var to: String
        var amount: Decimal
    }

    // MARK: shares / balances / settle

    /// How much of an expense (in trip currency) each traveller owes.
    static func shares(_ e: Entry, travelers: [String]) -> [String: Decimal] {
        let amount = e.amountTrip
        var out: [String: Decimal] = [:]
        switch e.split.mode {
        case "equal":
            let source = e.split.participants.isEmpty ? travelers : e.split.participants
            var members = source.filter { travelers.contains($0) }
            if members.isEmpty { members = travelers }
            guard !members.isEmpty else { return [:] }
            let each = q(amount / Decimal(members.count))
            for t in members { out[t] = each }
            let diff = amount - each * Decimal(members.count)
            out[members[0], default: 0] += diff
        case "exact":
            for p in e.split.parts { out[p.key] = q(p.value) }
        case "shares", "percent":
            var total = e.split.parts.reduce(Decimal(0)) { $0 + $1.value }
            if total == 0 { total = 1 }
            var running = Decimal(0)
            for (i, p) in e.split.parts.enumerated() {
                if i == e.split.parts.count - 1 {
                    out[p.key] = amount - running
                } else {
                    let v = q(amount * p.value / total)
                    out[p.key] = v
                    running += v
                }
            }
        default:
            break
        }
        return out
    }

    /// Positive = is owed money; negative = owes money. Settlement expenses move money between two people.
    static func balances(_ expenses: [Entry], travelers: [String]) -> [String: Decimal] {
        var bal: [String: Decimal] = [:]
        for t in travelers { bal[t] = 0 }
        for e in expenses {
            guard let payer = e.paidBy, !payer.isEmpty else { continue }
            bal[payer, default: 0] += e.amountTrip
            for (t, owed) in shares(e, travelers: travelers) { bal[t, default: 0] -= owed }
        }
        return bal.mapValues(q)
    }

    /// Greedy largest-debtor ↔ largest-creditor matching (minimises the number of transfers).
    static func settle(_ bal: [String: Decimal]) -> [Transfer] {
        func desc(_ a: (Decimal, String), _ b: (Decimal, String)) -> Bool { a.0 != b.0 ? a.0 > b.0 : a.1 > b.1 }
        var creditors = bal.filter { $0.value > halfCent }.map { ($0.value, $0.key) }.sorted(by: desc)
        var debtors = bal.filter { $0.value < -halfCent }.map { (-$0.value, $0.key) }.sorted(by: desc)
        var transfers: [Transfer] = []
        var i = 0, j = 0
        while i < debtors.count, j < creditors.count {
            let pay = min(debtors[i].0, creditors[j].0)
            transfers.append(Transfer(from: debtors[i].1, to: creditors[j].1, amount: q(pay)))
            debtors[i].0 -= pay
            creditors[j].0 -= pay
            if debtors[i].0 <= halfCent { i += 1 }
            if creditors[j].0 <= halfCent { j += 1 }
        }
        return transfers
    }

    // MARK: Budget roll-up

    static let categories = ["transport", "accommodation", "food", "activities", "shopping", "other"]
    static let eventCategory: [String: String] = [
        "flight": "transport", "train": "transport", "bus": "transport", "ferry": "transport", "cruise": "transport",
        "car_rental": "transport", "transfer": "transport", "drive": "transport", "stay": "accommodation",
        "restaurant": "food", "activity": "activities", "tour": "activities", "nightlife": "activities",
        "shopping": "shopping", "insurance": "other",
    ]

    nonisolated struct PricedEvent: Hashable, Sendable {
        var kind: String
        var priceAmount: Decimal?
        var priceCurrency: String?
        /// Price converted to the trip currency (nil when no rate is available).
        var priceTrip: Decimal?
        var status: String
        var deleted = false
    }

    nonisolated struct CategoryRow: Hashable, Sendable, Identifiable {
        var category: String
        var planned: Decimal = 0
        var booked: Decimal = 0
        var spent: Decimal = 0
        var budget: Decimal?
        var overBudget = false
        var id: String { category }
        var committed: Decimal { planned + booked + spent }
    }

    nonisolated struct BudgetSummary: Hashable, Sendable {
        var currency: String
        var budgetTotal: Decimal?
        var planned: Decimal
        var booked: Decimal
        var spent: Decimal
        var remaining: Decimal?
        var overBudget: Bool
        var categories: [CategoryRow]
        /// Sorted by ISO day.
        var spentByDay: [(day: String, amount: Decimal)]
        var unconvertedItems: Int

        var committed: Decimal { planned + booked + spent }

        static func == (a: BudgetSummary, b: BudgetSummary) -> Bool {
            a.currency == b.currency && a.budgetTotal == b.budgetTotal && a.planned == b.planned && a.booked == b.booked
                && a.spent == b.spent && a.remaining == b.remaining && a.categories == b.categories
                && a.spentByDay.map(\.day) == b.spentByDay.map(\.day) && a.spentByDay.map(\.amount) == b.spentByDay.map(\.amount)
                && a.unconvertedItems == b.unconvertedItems
        }
        func hash(into h: inout Hasher) { h.combine(currency); h.combine(planned); h.combine(booked); h.combine(spent) }
    }

    /// Planned (itinerary prices not yet booked), booked (confirmed), spent (expenses), remaining.
    static func budgetSummary(budgetTotal: Decimal?, budgetByCategory: [String: Decimal], events: [PricedEvent],
                              expenses: [Entry], currency: String) -> BudgetSummary {
        var cats: [String: CategoryRow] = Dictionary(uniqueKeysWithValues: categories.map { ($0, CategoryRow(category: $0)) })
        var byDay: [String: Decimal] = [:]
        var unconverted = 0
        for e in events {
            guard !e.deleted, let price = e.priceAmount, e.status != "cancelled" else { continue }
            if (e.priceCurrency ?? currency) != currency, e.priceTrip == nil {
                unconverted += 1
                continue
            }
            let amount = e.priceTrip ?? price
            let cat = eventCategory[e.kind] ?? "other"
            if e.status == "confirmed" { cats[cat]!.booked += amount } else { cats[cat]!.planned += amount }
        }
        for x in expenses where !x.isSettlement {
            let cat = categories.contains(x.category) ? x.category : "other"
            cats[cat]!.spent += x.amountTrip
            if let day = x.spentOn, !day.isEmpty { byDay[day, default: 0] += x.amountTrip }
        }
        var rows: [CategoryRow] = []
        var planned = Decimal(0), booked = Decimal(0), spent = Decimal(0)
        for c in categories {
            let raw = cats[c]!
            var row = CategoryRow(category: c, planned: q(raw.planned), booked: q(raw.booked), spent: q(raw.spent))
            let limit = budgetByCategory[c]
            row.budget = limit
            row.overBudget = limit.map { raw.booked + raw.spent + raw.planned > $0 } ?? false
            rows.append(row)
            planned += raw.planned
            booked += raw.booked
            spent += raw.spent
        }
        let committed = booked + spent + planned
        let remaining = budgetTotal.map { q($0 - committed) }
        return BudgetSummary(
            currency: currency, budgetTotal: budgetTotal, planned: q(planned), booked: q(booked), spent: q(spent),
            remaining: remaining, overBudget: remaining.map { $0 < 0 } ?? false, categories: rows,
            spentByDay: byDay.sorted { $0.key < $1.key }.map { (day: $0.key, amount: q($0.value)) },
            unconvertedItems: unconverted)
    }

    // MARK: Per-traveller totals (UI helper, settlements excluded)

    nonisolated struct TravelerTotal: Hashable, Sendable {
        var paid: Decimal = 0
        var share: Decimal = 0
    }

    static func travelerTotals(_ expenses: [Entry], travelers: [String]) -> [String: TravelerTotal] {
        var out: [String: TravelerTotal] = [:]
        for t in travelers { out[t] = TravelerTotal() }
        for e in expenses where !e.isSettlement {
            if let p = e.paidBy, !p.isEmpty { out[p, default: TravelerTotal()].paid += e.amountTrip }
            for (t, s) in shares(e, travelers: travelers) { out[t, default: TravelerTotal()].share += s }
        }
        return out.mapValues { TravelerTotal(paid: q($0.paid), share: q($0.share)) }
    }

    // MARK: CSV

    /// RFC 4180 field escaping.
    static func csvField(_ s: String) -> String {
        if s.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }

    static func csv(rows: [[String]]) -> String {
        rows.map { $0.map(csvField).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }
}
