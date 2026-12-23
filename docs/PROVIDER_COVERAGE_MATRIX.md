# Provider coverage matrix

What TripLune can actually find, price and book today, per category, and how each source has been verified.
Research behind it: [research/PROVIDERS_FLIGHTS_STAYS_CARS.md](research/PROVIDERS_FLIGHTS_STAYS_CARS.md) and
[research/PROVIDERS_ACTIVITIES_TRANSPORT_FOOD.md](research/PROVIDERS_ACTIVITIES_TRANSPORT_FOOD.md). Live results:
[LIVE_TEST_RESULTS.md](LIVE_TEST_RESULTS.md).

**Verification:** **R** real service (live test or real run) · **S** provider sandbox · **M** simulated responses
only · **P** partial · **B** blocked on an account, key or agreement.

**Tiers** (see [TRAVEL_AGENT_ARCHITECTURE.md](TRAVEL_AGENT_ARCHITECTURE.md)): 1 official API with booking · 2 official
or authorised search API · 3 authorised autonomous browsing · 4 assisted checkout or a page the user opened ·
5 manual import.

## Flights

| Source | Tier | What it gives | Price evidence | Verified |
|---|---|---|---|---|
| Ignav | 2 | One-way, round trip, multi-city, cabins, nearby airports (agent picks ≤ 3 pairs), cheapest-date calendar (≤ 31-day windows), sellers with booking links, re-check | `price_reported` (group total for all passengers); re-check before checkout | **R** (live test + real plans; quota tracked: 1,000 lifetime, 50 kept for re-checks, ≤ 12 per job) |
| Duffel | 1 | Search, offer refresh, test-mode orders | `sandbox` in test mode (prices not real); `quote_confirmed` after refresh with a live token | **S** — test order through the API (23 Dec) |
| Search links (Google Flights, Skyscanner, airline sites) | 4 | Exact search opened in the in-app browser | `observed` when the user reads prices from the page they opened | **P** — parser tested on synthetic pages only |
| Bags | — | Included bags from Ignav/Duffel when the provider sends them; otherwise "unknown", never assumed | — | **R** for Ignav fields present |

## Stays

| Source | Tier | What it gives | Price evidence | Verified |
|---|---|---|---|---|
| Xotelo (Tripadvisor rates) | 2 | Per-site rates (Booking.com, Expedia, Agoda…) for properties Tripadvisor covers; taxes shown when listed | `price_reported`; per-night × nights × rooms computed and labelled; cached prices keep their real fetch time | **R** (live test); coverage gaps in small towns |
| OSM / Overpass | 2 | Finds hotels, guesthouses, huts in small towns where Xotelo has nothing | `no_price` (link to the property or a search) | **R** |
| LiteAPI | 1 | Hotel search → prebook → book → cancel | `sandbox` with a sandbox key (prices not real); `quote_confirmed` after prebook with a production key | **S** — simulated booking and cancellation (23 Dec); real prices need a production key |
| Booking.com search link | 4 | Exact search in the in-app browser | `observed` from the page | **P** |

## Ground transport

| Source | Tier | What it gives | Price evidence | Verified |
|---|---|---|---|---|
| Transitous (MOTIS) | 2 | Real rail/bus/ferry timetables and transfers, incl. airport → resort | Times only: fares `no_price` | **R** (London–Paris, Japan, airport transfers) — development use only; production needs self-hosted MOTIS |
| Airport access | — | Time from each candidate airport to the destination, used to rank airports | Never added to price | **R** |
| Distance estimates | — | Car/taxi time and an *orientative* cost when the user asks | `planning_estimate`, listed apart, never in verified totals | **R** (computed) |
| Rail/bus/ferry booking sites | 4 | Deep links with dates and passengers | `observed` if read from the page | **P** |

## Activities, food, destination

| Source | Tier | What it gives | Verified |
|---|---|---|---|
| Viator Basic | 2 | Products, from-prices, schedules, deep links | **M** — key missing (**B**) |
| Overpass + Wikipedia | 2 | Sights, museums, restaurants (hours, cuisine), short guides with Commons credits | **R** |
| Open-Meteo | 2 | Forecast and climate outlook | **R** |
| Frankfurter | 2 | Currency rates | **R** |
| GOV.UK FCDO | 2 | Travel advice (labelled as UK advice) | **R** |
| Ski specifics (lift passes, schools, rental) | 4 | Resort pages via links; no public price API exists | **P** — link-out only |

## Booking

| Path | Verified |
|---|---|
| Duffel test orders and LiteAPI sandbox bookings, retry with the same key = one booking | **S** — see [LIVE_TEST_RESULTS.md](LIVE_TEST_RESULTS.md) |
| Uncertain/rejected handling, multi-item checkout, partial failure | **M** (simulated) — see [BOOKING_ENGINE.md](BOOKING_ENGINE.md) |
| Assisted checkout (provider page, item `in_progress`) | **R** (link flow, no purchase made) |
| Manual import of confirmations (email, PDF, screenshot) | **R** (parser on real-format samples) |

## Known gaps (not hidden by estimates)

- Rail and bus **fares** in Europe need commercial agreements; TripLune shows real timetables and links to the seller.
- Lift passes, ski school and rental have no public price APIs; TripLune links to the resort's shop.
- Restaurant table booking has no open API; TripLune shows hours and links.
- Activities booking needs Viator/Headout/Tiqets approval.
- Flight status (gates, delays) needs a paid AeroDataBox plan.
