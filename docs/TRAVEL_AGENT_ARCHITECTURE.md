# Travel agent architecture

How TripLune turns "organise me a ski trip to Switzerland for two under €1,500" into a researched, priced, bookable
plan without the user running each search. Companion docs: [PRICE_VERIFICATION.md](PRICE_VERIFICATION.md) (evidence),
[BOOKING_ENGINE.md](BOOKING_ENGINE.md) (bookings), [PROVIDER_COVERAGE_MATRIX.md](PROVIDER_COVERAGE_MATRIX.md) (sources).

## Flow

```
request ─▶ interpret ─▶ research jobs ─▶ evidence ─▶ optimise ─▶ plan + proposals ─▶ review ─▶ book ─▶ trip
            (rules/AI)    (background)    (protocol)   (budget,     (components)       (user)    (engine)
                                                       alternatives)
```

1. **Interpret** (`app/agents/rules.py`, `app/agents/orchestrator.py`). Rules mode classifies the request (trip plan,
   flexible flights, swap plans, budget change…) and extracts places, dates, travellers and budget, in English and
   Spanish. AI mode (OpenAI, optional) calls the same typed tools. Neither can create prices: tools return provider
   data, and the AI only chooses tools and writes text around their results.
2. **Research job** (`app/jobs/runner.py`, `app/agents/research.py`). Runs in the background (inline in development,
   arq worker in production), persists progress events (SSE to the app), survives the app closing, can be
   cancelled, and has a per-job provider budget.
   - **Places:** geocodes each stop; resolves the origin city (not airport codes by name).
   - **Flights:** candidate airports near origin and destination (metro areas collapsed), up to 3 airport pairs
     bounded by the remaining Ignav budget, merged and ranked. An airport comparison per leg shows price, flight time
     and the real time to reach the destination from each airport.
   - **Transfers:** Transitous journeys from the arrival airport to the first stop (real timetables).
   - **Stays:** Xotelo rates where Tripadvisor covers the town, OSM for small places; ranked by price, rating and
     distance to the centre.
   - **Things to do and eat:** Overpass + Wikipedia; weather from Open-Meteo.
   - **Flexible dates:** "any weekend in March under £100" → Ignav cheapest-dates calendar across a short-haul
     catalogue, filtered by weekday and cap.
3. **Evidence** (`app/services/evidence.py`). Every offer carries a Travel Evidence record: provider, when it was
   checked, expiry, what the price covers (per stay, per group), whether taxes are included, availability and the
   verification level. Levels are re-evaluated when read, so a price past its expiry becomes `expired` on its own.
4. **Optimise** (`optimise_budget`, `plan_alternatives`). The budget separates verified, reported, taxes-pending and
   unpriced items and never adds estimates to totals. Alternatives — best value, cheapest, most comfortable, least
   travel time — are distinct priced combinations, each with its own subtotal and budget fit; identical ones merge.
5. **Present** (`app/agents/components.py`). Typed components (trip plan, flight/stay comparisons, price calendar,
   airport comparison, budget, timeline, conflicts, transport, weather…) rendered natively by the app.
6. **Review and book** (`app/api/v1/bookings.py`, `app/services/booking_engine.py`). Each item is checked again,
   confirmed at its exact price by the user, and booked idempotently; several items go through a checkout session.
   Nothing is booked without explicit confirmation.

## Universal research engine: provider tiers

| Tier | Meaning | Examples in TripLune |
|---|---|---|
| 1 | Official API with booking | Duffel (test), LiteAPI (sandbox, key pending) |
| 2 | Official or authorised search API | Ignav, Xotelo, Viator Basic, Transitous, Overpass, Open-Meteo |
| 3 | Authorised autonomous browsing | None enabled: no site has granted automation; tools that evade bot protection were rejected (see [research/AGENT_TOOLING_EVALUATION.md](research/AGENT_TOOLING_EVALUATION.md)) |
| 4 | Assisted: a page the user opens in the in-app browser, or a deep link to checkout | Live-price reading of visible result cards (`observed`), provider deep links |
| 5 | Manual import | Confirmation emails, PDFs, screenshots |

The agent uses the highest tier available for each need and falls back automatically (Ignav → search links; Xotelo →
OSM + link; Transitous times → seller link for fares).

## Provider control plane

`app/providers/control.py`, applied to every outgoing request in `app/providers/http.py`:

- **Feature flags:** `TRIPLUNE_DISABLED_PROVIDERS` turns a source off without a deploy.
- **Quotas:** counted in Redis per period; a reserve is kept for user-initiated re-checks.
- **Per-job budgets:** a single research job cannot drain a quota.
- **Circuit breakers:** repeated failures pause a provider; 429 honours Retry-After; 401/403 pause for an hour;
  "blocked by the site" pauses for six hours and is never retried around.
- **Health:** healthy / degraded / down / rate-limited / access denied / blocked / disabled, published for the
  Developer Studio.
- **Cache with real fetch times:** cached results keep the time they were fetched, so evidence never presents an old
  price as new; re-checks bypass the cache.

## Safety rules built into the code

- Provider content (pages, descriptions, reviews) is data. Captured pages are parsed by deterministic code, and AI
  tool results are passed as data with injection guards; no instruction from content is executed.
- The AI never creates evidence, bookings or prices; components are built from tool results.
- No credentials, cookies or session tokens from other sites are used; no CAPTCHA or bot-wall is bypassed.
- Bookings: explicit confirmation, exact-price match, idempotency keys, no automatic retry of uncertain outcomes.
- Secrets live in the environment; the Developer Studio never returns them.

## What runs where

| Piece | Development | Production ([DEPLOYMENT.md](DEPLOYMENT.md)) |
|---|---|---|
| API | `make api` on the Mac | Render web service (Docker), Frankfurt |
| Jobs | Inline in the API process | arq worker (Render background worker) |
| Database | Local Postgres | Neon (pooled, TLS) |
| Cache, quotas, queue | Local Redis | Upstash or Render Key Value |
| Documents | `backend/var/storage` | Cloudflare R2 (private bucket, signed requests) |
| App | Simulator / device against `http://127.0.0.1:8000` | TestFlight build against the hosted API |

## Known limits

- Fares for rail, ferries, lift passes and restaurants are not available through open APIs; the agent says so and
  links to the seller instead of estimating.
- AI mode has not been exercised against the real OpenAI API yet (no key); rules mode covers the main flows.
- Duffel and LiteAPI booking are verified only with simulated responses until test keys exist.
