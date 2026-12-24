"""Configurable multi-criteria ranking that explains its trade-offs.

Each offer gets 0–1 scores on named criteria (computed relative to the other candidates), a weighted total for the
chosen profile, badges ("Cheapest", "Fastest"…) and plain-language pros/cons. Missing data is never treated as good:
an unknown rating scores neutral (0.5) and is called out.
"""

from __future__ import annotations

from collections.abc import Callable
from datetime import datetime
from decimal import Decimal
from typing import Any

from app.providers.base import OfferData

PROFILES: dict[str, dict[str, dict[str, float]]] = {
    "flight": {
        "best_value": {"price": 0.45, "duration": 0.15, "stops": 0.15, "schedule": 0.1, "access": 0.05, "flexibility": 0.05,
                       "baggage": 0.05},
        "cheapest": {"price": 0.85, "duration": 0.05, "stops": 0.05, "schedule": 0.05},
        "fastest": {"duration": 0.5, "access": 0.1, "stops": 0.25, "price": 0.15},
        "comfort": {"stops": 0.3, "schedule": 0.25, "duration": 0.15, "access": 0.05, "baggage": 0.1, "flexibility": 0.05,
                    "price": 0.1},
    },
    "stay": {
        "best_value": {"price": 0.4, "rating": 0.3, "location": 0.2, "flexibility": 0.1},
        "cheapest": {"price": 0.8, "rating": 0.1, "location": 0.1},
        "best_location": {"location": 0.55, "rating": 0.25, "price": 0.2},
        "comfort": {"rating": 0.45, "stars": 0.25, "location": 0.15, "price": 0.15},
    },
    "experience": {
        "best_value": {"rating": 0.4, "price": 0.3, "popularity": 0.2, "flexibility": 0.1},
        "top_rated": {"rating": 0.6, "popularity": 0.3, "price": 0.1},
        "cheapest": {"price": 0.8, "rating": 0.2},
    },
}

BADGES = {
    "price": "Cheapest",
    "duration": "Fastest",
    "stops": "Fewest stops",
    "rating": "Top rated",
    "location": "Best location",
    "schedule": "Best times",
}


def _minmax(values: list[float | None], *, lower_is_better: bool) -> list[float]:
    known = [v for v in values if v is not None]
    if not known:
        return [0.5 for _ in values]
    lo, hi = min(known), max(known)
    out = []
    for v in values:
        if v is None:
            out.append(0.5)
        elif hi == lo:
            out.append(1.0)
        else:
            x = (v - lo) / (hi - lo)
            out.append(1 - x if lower_is_better else x)
    return out


def _schedule_score(offer: OfferData) -> float | None:
    """Penalise red-eyes and very early departures (before 07:00) or very late arrivals (after 23:00)."""
    slices = offer.data.get("slices") or []
    if not slices:
        return None
    score = 1.0
    for sl in slices:
        for key, bad in (("departing_at", lambda h: h < 7), ("arriving_at", lambda h: h >= 23 or h < 5)):
            raw = sl.get(key)
            if not raw:
                continue
            hour = datetime.fromisoformat(raw).hour
            if bad(hour):
                score -= 0.35
    return max(0.0, score)


def _flight_features(o: OfferData, access_minutes: float | None) -> dict[str, float | None]:
    """Price is the ticket price only; airport access is a separate (time) criterion, never added to the price."""
    slices = o.data.get("slices") or []
    bags = (o.inclusions or {}).get("baggage") or {}
    return {
        "price": float(o.price_total) if o.price_total is not None else None,
        "access": access_minutes,
        "duration": float(sum(s.get("duration_minutes") or 0 for s in slices)) if slices else None,
        "stops": float(sum(s.get("stops", 0) for s in slices)) if slices else None,
        "schedule": _schedule_score(o),
        "baggage": 1.0 if bags.get("checked") else (0.5 if bags.get("carry_on") else 0.0) if bags else None,
        "flexibility": 1.0 if (o.cancellation or {}).get("refundable") else (0.5 if (o.cancellation or {}).get("changeable") else 0.0)
        if o.cancellation else None,
    }


def _stay_features(o: OfferData) -> dict[str, float | None]:
    rating = o.data.get("rating")
    return {
        "price": float(o.price_total) if o.price_total is not None else None,
        "rating": float(rating) if rating is not None else None,
        "stars": float(o.data["stars"]) if o.data.get("stars") else None,
        "location": float(o.data["distance_to_center_km"]) if o.data.get("distance_to_center_km") is not None else None,
        "flexibility": 1.0 if (o.cancellation or {}).get("refundable") else 0.0 if o.cancellation else None,
    }


def _experience_features(o: OfferData) -> dict[str, float | None]:
    return {
        "price": float(o.price_total) if o.price_total is not None else None,
        "rating": float(o.data["rating"]) if o.data.get("rating") is not None else None,
        "popularity": float(o.data["review_count"]) if o.data.get("review_count") is not None else None,
        "flexibility": 1.0 if (o.cancellation or {}).get("free_cancellation") else 0.0 if o.cancellation else None,
    }


LOWER_IS_BETTER = {"price", "duration", "stops", "location", "access"}


def rank(
    offers: list[OfferData],
    category: str,
    profile: str = "best_value",
    *,
    weights: dict[str, float] | None = None,
    access_minutes: dict[str, float] | None = None,
) -> list[dict[str, Any]]:
    """Return offers (priced ones first) with scores, badges and pros/cons. Link-only results are appended unscored."""
    priced = [o for o in offers if o.verification != "unverified"]
    unpriced = [o for o in offers if o.verification == "unverified"]
    weights = weights or PROFILES.get(category, {}).get(profile) or PROFILES.get(category, {}).get("best_value", {})
    extract: Callable[[OfferData], dict[str, float | None]]
    if category == "flight":
        extract = lambda o: _flight_features(o, (access_minutes or {}).get(o.external_id or ""))  # noqa: E731
    elif category == "stay":
        extract = _stay_features
    else:
        extract = _experience_features
    features = [extract(o) for o in priced]
    criteria = sorted({k for f in features for k in f} | set(weights))
    columns: dict[str, list[float]] = {}
    for c in criteria:
        raw = [f.get(c) for f in features]
        if c in {"schedule", "baggage", "flexibility"}:
            columns[c] = [0.5 if v is None else float(v) for v in raw]
        else:
            columns[c] = _minmax(raw, lower_is_better=c in LOWER_IS_BETTER)
    results = []
    for i, offer in enumerate(priced):
        scores = {c: round(columns[c][i], 3) for c in criteria}
        total = sum(weights.get(c, 0) * scores[c] for c in criteria)
        norm = sum(weights.values()) or 1
        results.append(
            {
                "offer": offer,
                "score": round(total / norm, 3),
                "criteria": scores,
                "features": features[i],
                "badges": [],
                "pros": [],
                "cons": [],
            }
        )
    for c, label in BADGES.items():
        if c not in columns or not results:
            continue
        values = [r["features"].get(c) for r in results]
        if all(v is None for v in values):
            continue
        best = max(range(len(results)), key=lambda i: columns[c][i])
        if results[best]["features"].get(c) is not None:
            results[best]["badges"].append(label)
    if results:
        top = max(results, key=lambda r: r["score"])
        top["badges"].insert(0, "Best match" if profile == "best_value" else f"Best for {profile.replace('_', ' ')}")
    for r in results:
        _explain(r, category)
    results.sort(key=lambda r: -r["score"])
    for o in unpriced:
        results.append({"offer": o, "score": None, "criteria": {}, "features": {}, "badges": ["Check price"],
                        "pros": [], "cons": ["Price and availability not verified — opens the provider's site"]})
    return results


def _explain(r: dict[str, Any], category: str) -> None:
    f, c, o = r["features"], r["criteria"], r["offer"]
    if category == "flight":
        stops = f.get("stops")
        if stops == 0:
            r["pros"].append("Direct")
        elif stops is not None:
            r["cons"].append(f"{int(stops)} stop{'s' if stops != 1 else ''}")
        if c.get("schedule", 1) < 0.7:
            r["cons"].append("Early departure or late arrival")
        bags = (o.inclusions or {}).get("baggage") or {}
        if bags.get("checked"):
            r["pros"].append("Checked bag included")
        elif bags:
            r["cons"].append("No checked bag")
        cancel = o.cancellation or {}
        if cancel.get("refundable"):
            r["pros"].append("Refundable")
        elif cancel.get("refundable") is False:
            r["cons"].append("Non-refundable")
    elif category == "stay":
        if f.get("rating") is None:
            r["cons"].append("No guest rating available")
        elif c.get("rating", 0) >= 0.8:
            r["pros"].append(f"Guest rating {f['rating']:g}")
        if f.get("location") is not None:
            km = f["location"]
            (r["pros"] if km <= 1.5 else r["cons"]).append(f"{km:.1f} km from centre")
        if (o.cancellation or {}).get("refundable"):
            r["pros"].append("Free cancellation")
    else:
        if f.get("rating") is not None and f["rating"] >= 4.5:
            r["pros"].append(f"Rated {f['rating']:.1f}/5")
        if (o.cancellation or {}).get("free_cancellation"):
            r["pros"].append("Free cancellation")
        if o.data.get("price_basis"):
            r["cons"].append("Price shown is a 'from' price; checked live before booking")
    if c.get("price", 0) >= 0.9 and o.price_total is not None:
        r["pros"].append("Among the cheapest")
    elif c.get("price", 1) <= 0.2 and o.price_total is not None:
        r["cons"].append("Among the most expensive")


def serialize_ranked(items: list[dict[str, Any]]) -> list[dict[str, Any]]:
    out = []
    for r in items:
        offer: OfferData = r["offer"]
        out.append(
            {
                **offer.model_dump(mode="json"),
                "dedupe_key": offer.dedupe_key(),
                "score": r["score"],
                "criteria": r["criteria"],
                "badges": r["badges"],
                "pros": r["pros"],
                "cons": r["cons"],
            }
        )
    return out


def cheapest(offers: list[OfferData]) -> Decimal | None:
    prices = [o.price_total for o in offers if o.price_total is not None]
    return min(prices) if prices else None
