# Live test results

Results against **real services** (no fakes). Run with `cd backend && uv run pytest -m live -q -rs` locally (reads
`backend/.env`) or from GitHub → Actions → "Live provider tests". Simulated and sandbox results are listed separately
at the end so they are never mistaken for live coverage.

## 21 December 2026 — local Mac, phase-2 branch

`uv run pytest -m live -q -rs` → **10 passed** in 31 s (9 call real services; the airports test reads a bundled dataset).

| Test | Service | Result |
|---|---|---|
| `test_open_meteo_forecast_and_climate` | Open-Meteo | Passed |
| `test_frankfurter_rates` | Frankfurter (ECB rates) | Passed |
| `test_geocoding_cities_and_places` | Open-Meteo geocoding (cities) + Photon/OpenStreetMap (places) | Passed |
| `test_overpass_sights_and_indoor` | Overpass (OpenStreetMap), Wikipedia geosearch if Overpass is down | Passed |
| `test_wikipedia_summary_with_commons_attribution` | Wikipedia / Wikimedia Commons | Passed |
| `test_govuk_travel_advice` | GOV.UK FCDO | Passed |
| `test_transitous_london_paris_and_japan` | Transitous (MOTIS) | Passed |
| `test_airports_dataset` | OurAirports dataset (bundled file, no network call) | Passed |
| `test_xotelo_live_hotel_rates` | Xotelo (Tripadvisor rates) | Passed |
| `test_ignav_live_fares_and_sellers` | Ignav (fares + sellers) | Passed |

## 23 December 2026 — with your Duffel, LiteAPI and OpenAI keys

`uv run pytest -m live -q` → **13 passed** in 36 s (the 10 above plus three new tests). Sandbox prices are not real
(Duffel's test-mode docs: "you won't see realistic flight schedules or prices"), so the sandbox tests check
**bookings**, never prices.

| Test | Service | Result |
|---|---|---|
| `test_duffel_test_booking_end_to_end` | Duffel **test mode** through TripLune's API | Passed: search BCN → ZRH → fare labelled `sandbox` (no price in its evidence) → re-check → confirm with the offer's passenger id → **test order** (`ord_…`, booking reference) → same request again returns the same booking |
| `test_liteapi_sandbox_booking_end_to_end` | LiteAPI **sandbox** through TripLune's API | Passed: Zürich rooms labelled `sandbox` → prebook (held price) → confirm with the lead guest's name and contact → **simulated booking**, found again by `clientReference` = attempt id → same request again returns the same booking → **cancelled** |
| `test_openai_responses_structured_answer` | OpenAI Responses API, fast model, strict JSON schema | Passed |

**Your Switzerland example in AI mode** (managed key, API on the Mac, 18–21 Feb 2027, 2 people, < €1,500): answer
in **20 s**, AI cost **$0.0006** (6,766 input / 386 output tokens). Flights and two nights at Hotel Alexander in
Zürich: **€563 checked**. It listed what is still unverified (hotel near the slopes, transport to Laax, ski passes)
and flagged a real problem: the return flight leaves Zürich on the morning of the 21st while the last night is in
Laax. The 13 sandbox results (5 Duffel fares, 8 LiteAPI Laax rooms) were shown as "Test price" and **none entered the
plan or the budget**. The job ended `partial` only because Xotelo has no Tripadvisor entry for Laax.

**Bugs the real keys exposed (all fixed and covered by offline tests in `tests/test_sandbox_booking.py`):**

1. Duffel test-mode fares were marked `live` and would have been mixed with Ignav's real fares in plans and
   budgets. Now: evidence level `sandbox`, never priced, kept out of proposals, budgets and the AI's list of known
   amounts; the AI is told they are not real.
2. Duffel offers didn't keep their passenger ids, so every in-app order would have been refused. The simulated
   tests had hard-coded the id.
3. LiteAPI rate ids are over 1,000 characters; `offers.external_id` was 255, so any search with LiteAPI on failed
   to save. Migration `f3a9c1e5b7d2` makes it `text`.
4. LiteAPI rooms had no re-check and no checkout path (the "book" link was empty). Added prebook, sandbox booking,
   cancellation and a guest-only form in the app (name and contact; no passport fields).
5. Hotel bookings were saved without a time zone. They are now stored as the start of each day in the stop's time
   zone, with `dates_only` set: no check-in hour is invented.
6. The provider's reference is now saved the moment it answers, so a booking is never lost if storing it fails.
   Two LiteAPI sandbox bookings from failed runs before this fix were left uncancelled (simulated, nothing charged);
   LiteAPI can only list bookings by guest or `clientReference`, which TripLune now always sends.

Ignav: the AI run used 6 of its 12 per-job requests; estimated lifetime use now about **35 of 1,000**.

## Real end-to-end runs through the app

| Run | What happened | Evidence |
|---|---|---|
| iPhone simulator → local API → real providers: "3 days in Rome from London in March for two under 900 euros" | Research job ran in the background; plan arrived with an airport comparison (Luton → Fiumicino €165, cheapest; Stansted → Ciampino €173, 32 min to Rome), hotels, transfers and proposals; "Create this trip" worked | `docs/screenshots/after/13-research-active.png`, `14-plan-end.png`, `15-plan-01…08.png` |
| API → real providers, the brief's own example (Spanish, manual mode, no AI): Barcelona → Zürich + 2 ski days in Laax, 18–21 Feb 2027, 2 people, < €1,500 | **First run (before the fix): wrong plan** — the parser read one night on 21 Feb and lost Laax. Fixed in `fa5413a`. **Second run:** Zürich 18–19 Feb (1 night) and Laax 19–21 Feb (2 nights); Vueling BCN→ZRH **€84 for two** and Swiss ZRH→BCN **€137 for two** (Ignav, price checked); Fred Hotel Zürich **€129** (Xotelo, taxes may be extra); real Zürich → Laax bus timetable (Transitous, fare not available). Verified subtotal **€350 of €1,500**; four proposals (cheapest €304 … least travel time €637). **Not priced:** Laax accommodation (Xotelo has no Tripadvisor entry for Laax; only Booking.com/Airbnb links), ski passes, lessons and rental (no authorised source), airport transfers | Job JSON not committed (contains live prices only); see `docs/PHASE_2_FINAL_REPORT.md` |
| Earlier phase: London → Lisbon for two, €600 | Flight TAP €313 + hotel €230 = **€543 verified/reported**; transfer listed apart as an estimate (previous report summed it to €559; the budget no longer adds estimates) | `docs/PRICE_VERIFICATION.md` |

## Ignav quota

TripLune has counted **12** requests since the counter was added this phase (Rome screenshot run, two
Switzerland runs); it does not include earlier requests or the live tests, which use an in-memory counter. Estimated
total use so far: **about 25–30 of the 1,000 free requests**. Identical searches within 15 minutes reuse the cached result; 50 requests are kept for price
re-checks; one research job may spend at most 12.

## Not live (for transparency)

| Area | How it is tested | Why not live |
|---|---|---|
| Duffel and LiteAPI **real** bookings | Sandbox only (see above); timeouts, refusals and uncertain outcomes are simulated | Real orders need payment setup and commercial agreements |
| Real hotel prices from LiteAPI | Sandbox prices are not real | Needs a production key |
| Viator activities | Simulated responses | No key yet (affiliate approval) |
| Push notifications (APNs) | Apple's sandbox accepts the saved key (made-up device: `BadDeviceToken`); production rejects it (`BadEnvironmentKeyInToken`) | TestFlight needs a "Sandbox & Production" key; no push has been received on a device yet |
| Live-price reading in the in-app browser | Synthetic fixture page in a UI test | Real sites need a per-site terms review before automated reading |
| R2 storage | SigV4 checked against AWS's published example; request flow simulated | No bucket yet |
| Push, Wallet, Siri, widgets, Live Activities on a device | Built; not run on a physical iPhone | Needs the Apple Developer account and a device |
| Checkout review screen with a real re-checked offer | The screenshot test tries to open "Book…" after creating the trip; the button was not reached in this run, so there is no capture | Retry with `scripts/export_screenshots.sh` |
