"""Trip money: budget roll-up (planned / booked / spent / pending / remaining) and group expense balances.

Settlement suggestions minimise the number of transfers (greedy largest-debtor ↔ largest-creditor). TripLune never
moves money; it only suggests who should pay whom.
"""

from __future__ import annotations

from collections import defaultdict
from decimal import ROUND_HALF_UP, Decimal
from typing import Any

CENT = Decimal("0.01")


def _q(x: Decimal) -> Decimal:
    return x.quantize(CENT, rounding=ROUND_HALF_UP)


def _norm(value: Any) -> str:
    """Traveller ids arrive as UUID strings in any case (iOS uses uppercase); compare them lowercased."""
    return str(value).lower()


def shares(expense: dict[str, Any], travelers: list[str]) -> dict[str, Decimal]:
    """How much of an expense (in trip currency) each traveller owes."""
    travelers = [_norm(t) for t in travelers]
    amount = Decimal(str(expense["amount_trip"]))
    split = expense.get("split") or {}
    mode = split.get("mode", "equal")
    parts: dict[str, Any] = {_norm(k): v for k, v in (split.get("parts") or {}).items()}
    out: dict[str, Decimal] = {}
    if mode == "equal":
        members = [t for t in (_norm(p) for p in (split.get("participants") or travelers)) if t in travelers] or travelers
        if not members:
            return {}
        each = _q(amount / len(members))
        for t in members:
            out[t] = each
        diff = amount - each * len(members)
        out[members[0]] += diff
    elif mode == "exact":
        for t, v in parts.items():
            out[t] = _q(Decimal(str(v)))
    elif mode in {"shares", "percent"}:
        total = sum(Decimal(str(v)) for v in parts.values()) or Decimal(1)
        running = Decimal(0)
        keys = list(parts)
        for i, t in enumerate(keys):
            if i == len(keys) - 1:
                out[t] = amount - running
            else:
                out[t] = _q(amount * Decimal(str(parts[t])) / total)
                running += out[t]
    return out


def balances(expenses: list[dict[str, Any]], travelers: list[str]) -> dict[str, Decimal]:
    """Positive = is owed money; negative = owes money. Settlement expenses move money between two people."""
    bal: dict[str, Decimal] = defaultdict(Decimal)
    travelers = [_norm(t) for t in travelers]
    for t in travelers:
        bal[t] = Decimal(0)
    for e in expenses:
        payer = _norm(e["paid_by"]) if e.get("paid_by") else None
        if not payer:
            continue
        amount = Decimal(str(e["amount_trip"]))
        bal[payer] += amount
        for t, owed in shares(e, travelers).items():
            bal[t] -= owed
    return {k: _q(v) for k, v in bal.items()}


def settle(bal: dict[str, Decimal]) -> list[dict[str, Any]]:
    creditors = sorted(((v, k) for k, v in bal.items() if v > CENT / 2), reverse=True)
    debtors = sorted(((-v, k) for k, v in bal.items() if v < -CENT / 2), reverse=True)
    creditors = [[v, k] for v, k in creditors]
    debtors = [[v, k] for v, k in debtors]
    transfers = []
    i = j = 0
    while i < len(debtors) and j < len(creditors):
        pay = min(debtors[i][0], creditors[j][0])
        transfers.append({"from": debtors[i][1], "to": creditors[j][1], "amount": float(_q(pay))})
        debtors[i][0] -= pay
        creditors[j][0] -= pay
        if debtors[i][0] <= CENT / 2:
            i += 1
        if creditors[j][0] <= CENT / 2:
            j += 1
    return transfers


CATEGORIES = ["transport", "accommodation", "food", "activities", "shopping", "other"]
EVENT_CATEGORY = {
    "flight": "transport", "train": "transport", "bus": "transport", "ferry": "transport", "cruise": "transport",
    "car_rental": "transport", "transfer": "transport", "drive": "transport", "stay": "accommodation",
    "restaurant": "food", "activity": "activities", "tour": "activities", "nightlife": "activities",
    "shopping": "shopping", "insurance": "other",
}


def budget_summary(
    *, budget_total: Decimal | None, budget_by_category: dict[str, Any] | None, events: list[dict[str, Any]],
    expenses: list[dict[str, Any]], currency: str,
) -> dict[str, Any]:
    """Planned (itinerary prices not yet booked), booked (confirmed), spent (expenses), remaining."""
    cats: dict[str, dict[str, Decimal]] = {c: defaultdict(Decimal) for c in CATEGORIES}
    by_day: dict[str, Decimal] = defaultdict(Decimal)
    unconverted = 0
    for e in events:
        if e.get("deleted") or e.get("price_amount") is None or e.get("status") == "cancelled":
            continue
        if (e.get("price_currency") or currency) != currency and e.get("price_trip") is None:
            unconverted += 1
            continue
        amount = Decimal(str(e.get("price_trip", e["price_amount"])))
        cat = EVENT_CATEGORY.get(e.get("kind", ""), "other")
        key = "booked" if e.get("status") == "confirmed" else "planned"
        cats[cat][key] += amount
    for x in expenses:
        if x.get("is_settlement"):
            continue
        amount = Decimal(str(x["amount_trip"]))
        cat = x.get("category") if x.get("category") in CATEGORIES else "other"
        cats[cat]["spent"] += amount
        if x.get("spent_on"):
            by_day[str(x["spent_on"])] += amount
    rows = []
    totals: dict[str, Decimal] = defaultdict(Decimal)
    for c in CATEGORIES:
        row = {"category": c, **{k: float(_q(cats[c][k])) for k in ("planned", "booked", "spent")}}
        limit = (budget_by_category or {}).get(c)
        row["budget"] = float(limit) if limit is not None else None
        committed = cats[c]["booked"] + cats[c]["spent"] + cats[c]["planned"]
        row["over_budget"] = bool(limit is not None and committed > Decimal(str(limit)))
        rows.append(row)
        for k in ("planned", "booked", "spent"):
            totals[k] += cats[c][k]
    committed = totals["booked"] + totals["spent"] + totals["planned"]
    remaining = _q(Decimal(str(budget_total)) - committed) if budget_total is not None else None
    return {
        "currency": currency,
        "budget_total": float(budget_total) if budget_total is not None else None,
        "planned": float(_q(totals["planned"])),
        "booked": float(_q(totals["booked"])),
        "spent": float(_q(totals["spent"])),
        "remaining": float(remaining) if remaining is not None else None,
        "over_budget": bool(remaining is not None and remaining < 0),
        "categories": rows,
        "spent_by_day": {k: float(_q(v)) for k, v in sorted(by_day.items())},
        "unconverted_items": unconverted,
    }
