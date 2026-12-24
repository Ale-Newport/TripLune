# Travel-data providers: flights, stays, cars and transfers, flight status

> Research date: **2026-12-21**. Scope: which providers TripLune can legitimately use to search real prices and availability and, where possible, book; what each costs and requires.
> Method: public docs and pricing pages only. No account was created, no form was submitted, no provider API was called. This updates and extends `docs/INTEGRATIONS_RESEARCH.md` (2026-11-29).

**How sure each claim is**

- **[O]** I read it today on the provider's own page (docs, pricing, terms, OpenAPI spec, official GitHub org).
- **[O-s]** It is on an official page, but the page blocked automated fetching (Cloudflare or HTTP 403), so I saw it only through a search-engine summary. Re-check before relying on it.
- **[3P]** Third party: press, blog or directory. Treat as a lead.
- **[Prior]** From `docs/INTEGRATIONS_RESEARCH.md` (2026-11-29) and not re-checked today.
- "Unclear" means no primary source answered the question.

---

## 0. What changed since the November research

1. **Duffel has closed two products we planned around.**
   - The Payment Intents API (Duffel Payments: you take the customer's card and add markup) says "We are currently not accepting new customers" **[O]**.
   - The Duffel Links hosted checkout is marked "Legacy", "not available to new customers" **[O]**. The marketing page duffel.com/links still offers sign-up, so the two pages disagree.
   - What a new Duffel account can still use:
     - **Duffel Balance**, pre-funded by bank transfer. TripLune would then charge the traveller itself and be the merchant.
     - **Duffel Cards**, where the airline or hotel is merchant of record. This needs approval, and the charge must be exactly the supplier's price, so no markup.
2. **Ignav is stronger than we assumed.**
   - It has multi-city and open-jaw search (1–4 legs), a cheapest-dates endpoint (31 dates per request, billed as 1 request) and per-seller booking links.
   - There are no per-account rate limits.
   - Its terms let us store returned data indefinitely and redistribute it **[O]**.
3. **LiteAPI publishes a shared sandbox key** for sample requests, in its official GitHub org (details in §2).
4. **Expedia Group is consolidating the market.**
   - It agreed to buy **Kiwi.com** (announced 2026-11-25, closing expected in H1 2027) **[3P: Business Wire release via Morningstar, Skift]**.
   - It has completed its purchase of **CarTrawler** (B2B car rental) **[3P: Expedia partner blog, CarTrawler site]**.
   - Kiwi's Tequila platform has been invitation-only since 2024 **[O]**.
5. **Amadeus Self-Service is confirmed dead.** The GitHub org `amadeus4dev` has been "archived by an administrator on Jul 17, 2026" and is marked "[DEPRECATED]" **[O]**. Only Enterprise APIs, under contract, remain **[O-s]**.
6. **Google is suing SerpApi over search scraping** (filed Dec 2025; second amended complaint reported 2026-12-10) **[3P]**. Any "Google Flights API" built on SerpApi is a legal risk.

---

## 1. Flights

| Provider | Access | Sandbox | Booking via API | Cost | Key terms | Source URL |
|---|---|---|---|---|---|---|
| **Ignav** (in use) | Self-serve key. 1,000 free requests, one-time, no card, "do not reset monthly" **[O]** | None. Live data only; the free allowance is the trial | **No.** Search only, plus `POST /api/fares/booking-links`, which returns seller URLs: airline-direct by default, OTAs with `allow_third_party: true`. Each link can carry its own price (`verified`/`unverified`). The traveller pays the seller; no affiliate commission is mentioned | $2.00 per 1k requests up to 100k; $1.50 per 1k from 100,001 to 1M; $1.00 per 1k above. "$0 minimum", no contract. Only successful responses are billed **[O]** | No per-account rate limits. Results "may be reused for up to 30 minutes", with the fetch time in `observed_at`. Terms (effective 2026-10-01): we may keep returned data "indefinitely" and redistribute or sell it; no attribution required; we may not resell raw API access; data is "as-is" **[O]** | https://ignav.com/docs · https://ignav.com/pricing · https://ignav.com/terms · https://ignav.com/docs/faq · https://ignav.com/api/openapi.json |
| **Duffel Flights** (code exists) | Self-serve sign-up. A test token (`duffel_test_…`) is instant in "Developer test mode". Live mode needs account activation with business name, address and registration number **[O]/[O-s]** | **Yes**: Duffel Airways (`ZZ`, unrealistic prices), airline sandboxes (can be down), test cards **[O]** | **Yes.** Offer request → offers → order, plus holds, changes, cancellations, seats and bags. Payment options: **Balance** (pre-funded by bank transfer); **Card** via the Duffel Cards component and 3DS ("The Travel Supplier is the Merchant of Record"; needs approval; exact supplier amount); **ARC/BSP cash** (needs your own IATA/ARC accreditation). Payment Intents: closed to new customers. Links: legacy, closed to new customers **[O]** | $3 per order, plus 1% "managed content", plus $2 per paid ancillary. $0.005 per search beyond a 1,500:1 search-to-book ratio. 2% FX **[O]** | Rate-limit headers (docs example: 60 requests per 60 s) **[Prior]**. Claims 300+ airlines **[O]**. Card charges cannot carry a markup, and you are liable for chargebacks **[O]** | https://duffel.com/pricing · https://duffel.com/docs/api/overview/test-mode · https://duffel.com/docs/guides/choosing-a-payment-method · https://duffel.com/docs/guides/paying-with-customer-cards · https://duffel.com/docs/api/payment-intents · https://duffel.com/docs/guides/duffel-links |
| **LiteAPI Flights** (Nuitée) | Sandbox flights are on by default with the hotel key. Production "requires approval or self-serve activation" (Request Assistance → Flights access) **[O]** | Yes. The "E2E (Nuitee Air)" provider; sandbox data is not realistic **[O]** | Yes: search, seats, bags, booking. Booking is "more constrained" than hotels. Payment model unclear | Ticketing fee 1% of transaction value (min €2, max €10). €25 per voluntary change. €0.005 per search beyond 1,500:1 **[O]** | Production suppliers not named **[O]** | https://docs.nuitee.com/docs/getting-access-to-flights.md · https://docs.nuitee.com/reference/api-pricing-usage-costs |
| **Travelpayouts / Aviasales Data API** | Self-serve affiliate sign-up; token from the dashboard; Data API "without pre-moderation" **[O-s]** | No. Cached data | **No.** Affiliate deeplinks to Aviasales | Free; we earn affiliate commission | Prices are cached searches by Aviasales users ("data is transferred from the cache"); best for "from €X" hints **[O]**. Endpoints include `/v1/prices/calendar`, `/v2/prices/month-matrix`, `/v2/prices/nearest-places-matrix` and `/aviasales/v3/prices_for_dates` **[O]** | https://travelpayouts.github.io/slate/ (may be dated) · https://support.travelpayouts.com/hc/en-us/articles/203956163 **[O-s]** |
| **Travelpayouts / Aviasales Flight Search API** (real-time) | Approval. **≥50,000 confirmed MAU** required, a "mandatory condition"; projections don't count **[O-s]** | No | No. Redirect to agencies | Free (affiliate) | 100 requests per hour per user IP; searches must be user-initiated; no scraping; may not be combined with other metasearch APIs **[O-s]**. Older docs add conversion targets (≥9% search-to-buy-click) **[O]** | https://support.travelpayouts.com/hc/en-us/articles/30565016140434 **[O-s]** |
| **Kiwi.com via Travelpayouts** | Join Travelpayouts and the Kiwi.com programme, then ask support for API access. Brand approval needed for the Locations, Search and Nomad APIs **[O-s]** | Unclear | No. Affiliate redirect | Free (affiliate) | Future uncertain: Expedia is acquiring Kiwi.com **[3P]** | https://support.travelpayouts.com/hc/en-us/articles/360019237899 **[O-s]** |
| **Kiwi.com Tequila** (direct) | **Invitation only** since 2024-05-30: "Any new partnerships on the Tequila platform will be on an invitation only basis" **[O]** | — | — | — | — | https://media.kiwi.com/articles-and-interviews/better-for-business-kiwi-com-takes-a-new-approach-to-partnerships/ |
| **Amadeus Self-Service** | **Closed.** Portal decommissioned 2026-07-17; GitHub org archived the same day **[O]**. Enterprise APIs by contract only **[O-s]** | — | — | — | — | https://github.com/amadeus4dev |
| **Skyscanner Travel API** | Commercial agreement only. ">100k monthly traffic" plus brand fit. Excludes individuals, start-ups without "a robust business plan and pre-developed product", low-traffic sites and agencies **[O]** | Partners only | No (metasearch redirect) | Not published | Default limits: create search 100/min, poll 500/min, indicative 500/min. No caching, resale or redistribution **[O]** | https://skyscannerpartnersupport.zendesk.com/hc/en-us/articles/10881149122717 · …/4687312848797 |
| **KAYAK Affiliate APIs** (flights, hotels, cars) | Apply through a form or partnerships@kayak.com. Production keys only once approved as a "full affiliate integration" **[O]** | **Yes.** Free sandbox keys with "test-style data" **[O]** | No (referral model) | Commission not published | Unclear | https://affiliates.kayak.com/apis |
| **Expedia Travel Redirect API** | New applications **paused** according to the developer hub (search index) **[O-s]**. Today's fetch of the landing page showed no notice, so status is unclear | Partners only **[Prior]** | No. Booking happens on Expedia **[Prior]** | — | Use only "for the sole purpose of procuring a booking" on Expedia **[Prior]** | https://developers.expediagroup.com/travel-redirect-api |
| **Airline NDC (direct)** | Per-airline approval. For example, Finnair evaluates every direct NDC integration and sets minimum functional requirements **[O-s]**. Ticketing and settlement usually need IATA/ARC accreditation or an aggregator | Per airline | Yes, for approved sellers | Per airline | Duffel is our practical NDC aggregator | https://ndc.finnair.com/en/onboarding **[O-s]** |
| **FlightAPI.io** | Self-serve paid plans; 20 free calls at sign-up **[O]** | No | No | $49/mo for 30k credits, $99/mo for 100k, $199/mo for 500k. 2 credits per one-way or round-trip call **[O]** | **Data source not disclosed**, so provenance is a risk | https://www.flightapi.io/pricing |
| **SerpApi "Google Flights API"** | Self-serve paid | — | No | — | Says it scrapes Google Flights **[O]**. Google's ToS and robots.txt forbid automated flight search **[Prior]**. Google is suing SerpApi **[3P]** | https://serpapi.com/google-flights-api · https://blog.google/technology/safety-security/serpapi-lawsuit/ |

**Ignav endpoint details [O]**

| Endpoint | What it does |
|---|---|
| `POST /api/fares/one-way` | One-way fares |
| `POST /api/fares/round-trip` | Round-trip fares |
| `POST /api/fares/search` | 1–4 ordered `legs`, for multi-city and open-jaw trips |
| `POST /api/fares/cheapest-dates` | 1–31 departure dates, up to 329 days ahead. Optional `stay_days` for round trips. Prices are always "unverified" date-level estimates; no `ignav_id` is returned |
| `POST /api/fares/booking-links` | Seller URLs for an itinerary, by `ignav_id` or by manual flight details |
| `GET /api/airports` | Airport code lookup |
| `GET /api/health` | Health check |

- **Filters:** `max_stops`, time ranges, cabin, bags, `max_price`, airline include/exclude, `allow_mixed_carriers`, `allow_third_party`, and `market` (98 markets; ES/EUR included).
- **Nearby airports:** not supported directly. Metro codes such as `NYC` and `LON` are accepted, so to cover nearby airports TripLune must send one request per candidate airport.
- **MCP:** an MCP server is offered, sharing the same request pool.

---

## 2. Stays

| Provider | Access | Sandbox | Booking via API | Cost | Key terms | Source URL |
|---|---|---|---|---|---|---|
| **LiteAPI / Nuitée Connect** (code exists) | **Self-serve.** Free account at connect.nuitee.com; the sandbox key is under Developer tools → API Keys, with no card. The **production key unlocks once you add a credit card** **[O]** | **Yes.** Own sandbox key. The vendor also publishes a **shared sandbox key** "for sample requests": "That key only hits sandbox", and it "must not ship in the client bundle". See `liteapi-travel/mcp-server` (README, `src/utils/sandbox-key.ts`) and `liteapi-travel/liteapi-travel-skill/references/security.md` **[O, GitHub]**. Not tested | **Yes**: `hotels/rates` → `rates/prebook` → `rates/book`. Payment options: **User Payment SDK**, a browser JS form where Nuitée is merchant of record (sandbox card 4242 4242 4242 4242); **Account Credit Card**; **Credit Line** (by contract); direct `CREDIT_CARD` (when enabled) **[O]** | Core booking flow and content are free within a **5,000:1** look-to-book ratio. Price-index endpoints $0.05 per request; Places endpoints $0.01 per request; extra seats and add-ons $1.99–4.99/mo **[O]**. We earn via the `margin` % (0 = net rate), paid weekly after the guest checks out **[O]** | Rate limits: sandbox 5 req/s, production 250 req/s **[O]**. "SSP is the floor for public selling"; below-SSP rates only inside a closed user group, e.g. logged-in app users **[O]**. The payment SDK is JavaScript, so on iOS it needs a web view or a hosted page | https://docs.nuitee.com/docs/faq.md · https://docs.nuitee.com/reference/api-pricing-usage-costs · https://docs.nuitee.com/reference/rate-limiting.md · https://docs.nuitee.com/docs/revenue-management-and-commission.md · https://docs.nuitee.com/docs/user-payment.md · https://github.com/liteapi-travel/mcp-server |
| **Duffel Stays** | Not self-serve: "Request access to Duffel Stays" through the contact page after sign-up **[O]** | Test Hotels in test mode, found by searching coordinates -24.38, -128.32. Whether they work before approval is unclear **[O]** | Yes: search → rates → quote → booking. Pays with Balance (only rates "paid at time of checkout") or Cards (approval needed) **[O]** | Profit share of the supplier's commission on completed stays; percentage not published **[O]** | Required details must be shown at checkout and confirmation, and key-collection instructions must be forwarded to the guest **[O]**. Claims "millions of properties" | https://duffel.com/docs/guides/getting-started-with-stays · https://duffel.com/docs/guides/test-hotels · https://duffel.com/stays |
| **Booking.com Demand API** | Approval: "Managed Affiliate Partner", a signed contract, and Partner Centre access from your Account Manager, which issues the API key and `X-Affiliate-Id` **[O]** | Yes, with the same credentials. Seven mock properties and five mock attractions; 50 req/min; **real card needed** for payment tests (charges auto-cancelled on Mondays); cars not in the sandbox **[O]** | Yes, for accommodation (`/orders/preview`, `/orders/create`). Payment timings: `pay_online_now`, `pay_online_later`, `pay_at_the_property` **[O-s]** | Commission per the contract; not published | v3.1 is in maintenance mode; use 3.2/3.3 **[O]**. Booking.com ToS A15 bans scraping, explicitly including "AI-powered assistants" **[Prior]** | https://developers.booking.com/demand/docs/getting-started/prerequisites · …/getting-started/sandbox · https://developers.booking.com/demand/docs/payments/payments-timings |
| **Expedia Rapid** (Lodging; also Cars, Flights, Activities) | Approval: "you need to be an Expedia partner". The key stays in "restricted development mode" until a site review **[O]** | Yes. `test.ean.com`: no real reservations, no charges **[O]** | Yes. **Expedia Collect**: Expedia charges at booking and is the merchant. **Property Collect**: the hotel charges at check-in; Rapid is merchant of record only in SCA cases **[O-s]** | Per contract | Launch requirements per API; some need specific front-end UI **[O]**. Auth signature is SHA-512 of key, secret and timestamp **[O]** | https://developers.expediagroup.com/rapid/setup · https://developers.expediagroup.com/rapid/lodging/booking/property-collect **[O-s]** |
| **Hotelbeds APItude** (Hotels, Activities, Transfers) | **Self-registration gives evaluation keys** at once, one per suite **[O]** | Yes. `api.test.hotelbeds.com`; 50 requests per day per evaluation key (HTTP 403 beyond); the certification environment, reached from the dashboard, raises quotas **[O]** | Yes in test. Test bookings make no real reservation or charge. Production contract and payment model unclear **[O]** | Evaluation free; production unclear | Auth: `Api-key` header plus `X-Signature` = sha256(key + secret + timestamp) **[O]** | https://developer.hotelbeds.com/documentation/getting-started/ |
| **Xotelo** (in use) | Keyless; no auth shown **[O]** | — | **No.** Shows rates per OTA (Booking.com, Expedia, Hotels.com, Agoda) for TripAdvisor-keyed hotels | Free (donations) | `/rates`, `/heatmap`, `/list`, `/search`. Rate limits, caching and commercial-use terms **not published (unclear)**. Run by one developer, so reliability and continuity are a risk | https://xotelo.com/ |
| **Travelpayouts Hotels (Hotellook)** | **Closed.** API disabled after 2025-10-20; "no other hotel brand offers API to Travelpayouts partners" **[O-s]** | — | — | — | — | https://support.travelpayouts.com/hc/en-us/articles/29534131568530 **[O-s]** |
| **Airbnb** | No public API; "not accepting new access requests" **[Prior]** | — | — | — | ToS §11.1 bans bots and scraping **[Prior]** | — |
| **Vrbo** | Only through Expedia Rapid, and "only available to a limited number of partners" **[O-s]** | Rapid test | Yes, for approved partners: single-payment properties with no damage deposit, paid by partner virtual card | Per contract | Many display rules (fees, house rules, registry number); stays under 72 h away are restricted; card country must match point of sale **[O-s]** | https://developers.expediagroup.com/rapid/setup/launch-requirements/vrbo-launch-requirements **[O-s]** |
| **HomeToGo** | Partnership only ("Doppelgänger" suite: white label, API, Travel Agency Hub); no public self-serve spec **[O-s]/[3P]** | Unclear | Unclear | Unclear | — | https://www.hometogo.com/doppelgaenger/ **[O-s]** |

**Vacation rentals, the legitimate routes**

- Booking.com Demand API (it carries apartments and homes) and Expedia Rapid with Vrbo. Both need approval.
- HomeToGo partnership.
- LiteAPI: check in the sandbox whether apartments appear (unverified).
- Rentals United is a supply-side channel manager for property owners, not a source we can search.

### Discovering and pricing hotels in small towns

**1. Discover the places**

- **OpenStreetMap** via Overpass. Accommodation `tourism=` values: `hotel`, `guest_house` (B&B), `hostel`, `motel`, `apartment`, `chalet`, `camp_site`, `caravan_site`, `alpine_hut`, `wilderness_hut` **[O wiki]**.
  - Read `website` and `contact:*` tags where present.
  - The public Overpass instance is meant for under 10k requests per day and is discouraged as an app backend **[Prior]**. Run batch jobs with a cache, or self-host.
  - Licence is ODbL, so attribution is required.
  - Source: https://wiki.openstreetmap.org/wiki/Key:tourism
- **Wikidata** SPARQL.
  - Data is CC0 (public domain) **[O]**.
  - The public endpoint has a 60 s query timeout, 60 s of processing per 60 s per user agent and IP, at most 5 parallel queries per IP, and HTTP 429 when exceeded. It requires a descriptive User-Agent **[O]**.
  - Coverage of small B&Bs is likely thin; this is my expectation, not tested.
  - Sources: https://www.mediawiki.org/wiki/Wikidata_Query_Service/User_Manual · https://www.wikidata.org/wiki/Wikidata:Licensing
- **Apple MapKit** point-of-interest search on the device (hotel category), and the Apple Maps Server API (25,000 calls per day) **[Prior]**.

**2. Price them, in this order**

1. LiteAPI search by latitude, longitude and radius. Production coverage of small towns is unverified.
2. Xotelo, when the property has a TripAdvisor key.
3. Booking.com or Expedia, once approved.
4. Otherwise show "price not verified" and link to the property's own website from OSM.

Never scrape Booking.com or Airbnb.

---

## 3. Car rental, transfers and taxis

| Provider | Access | Sandbox | Booking via API | Cost | Key terms | Source URL |
|---|---|---|---|---|---|---|
| **Booking.com Demand API – Car rentals** | Managed Demand API affiliate; "Contact your Account Manager for access" **[O]** | **No.** Cars are not in the sandbox; production only **[O]** | Search and details in all versions. **Booking only in v3.2/3.3** (`/orders/preview`, `/orders/create`); v3.1 redirects to cars.booking.com **[O]** | Per contract | 45,000 locations, 200+ suppliers, 150 countries. Car payment timings: `pay_at_pickup`, `pay_partially_online` **[O]/[O-s]** | https://developers.booking.com/demand/docs/cars/overview |
| **Expedia Rapid Cars** | Expedia partner. API in "early access phase" **[O]** | `test.ean.com` (general Rapid test environment) | Yes: search (by radius or airport, max 200 cars), details, book, retrieve, cancel. Card goes to a separate `POST /payments` endpoint, which returns a token **[O]** | Per contract | Claims 47,000 vendors in 190+ countries; OAuth 2.0 **[O]** | https://developers.expediagroup.com/rapid/cars |
| **KAYAK Cars Search API** | Apply through the form; production after approval **[O]** | **Yes, free** **[O]** | Referral. Options include pay upfront, deposit, or pay at pickup **[O]** | Commission not published | 190+ countries, 100+ rental agencies **[O]** | https://affiliates.kayak.com/apis/cars |
| **Discover Cars** | Partnership. B4B "Search API" and "Full API" (booking and payment), plus white label and widget, via the contact form **[O]**. Or via Travelpayouts: API "upon request" to support; username, password and token; docs at api-partner.discovercars.com **[O-s]** | Unclear | Full API: yes **[O]** | Commission not published (a third party cites 70% of Discover Cars' margin **[3P]**) | Unclear | https://pages.discovercars.com/b4b · https://support.travelpayouts.com/hc/en-us/articles/360012655219 **[O-s]** |
| **CarTrawler** | B2B enterprise; now owned by Expedia Group (deal closed around Sep 2026) **[3P]** | — | Yes, for enterprise clients | Contract | 550+ rental suppliers **[3P]** | https://partner.expediagroup.com/en-us/resources/blog/expedia-group-completes-cartrawler-acquisition **[3P]** |
| **Skyscanner Car Hire API** | Commercial agreement only (same criteria as flights) **[O]** | — | No | — | — | https://developers.skyscanner.net/ |
| **Hotelbeds Transfers** | **Self-registered evaluation key** **[O]** | Yes. `api.test.hotelbeds.com`, 50 requests per day **[O]** | Yes: availability (simple or multi), booking, detail, cancel, amend. A Cache API returns the route list; no shopping cart **[O]** | Evaluation free; production unclear | Geographic coverage not listed **[O]** | https://developer.hotelbeds.com/documentation/transfers/ |
| **Transferz Partner API** | Sign up to get sandbox credentials; production "after integration review" **[O]** | **Yes** **[O]** | Yes: live quotes, booking "in a single API call", amend and cancel, webhooks **[O]** | Net rates, commission or transaction fee; rates not published **[O]** | 150+ countries; 1,200+ airports, ports and stations **[O]** | https://www.transferz.com/solutions/api |
| **GetTransfer** (via Travelpayouts) | Travelpayouts affiliate; API documented on Travelpayouts support **[O-s]** | Unclear | Partners can create transfer requests. Prices come from carrier offers, auction-style, with no fixed price **[O-s]** | About 10% commission **[O-s]** | `GET /api/route_info` returns prices per vehicle type **[O-s]** | https://support.travelpayouts.com/hc/en-us/articles/360016375920 **[O-s]** |
| **Kiwitaxi** | Partner (webmaster) account **[O-s]** | Unclear | Partial. The API returns a pre-filled booking URL to redirect the traveller to; route lists come as CSV **[O-s]** | Affiliates earn 50% of Kiwitaxi's commission (average about €6 per booking) **[O-s]** | Partner page rate-limited our fetch (HTTP 429) | https://kiwitaxi.com/en/partner/webmaster/instructions/api **[O-s]** |
| **Welcome Pickups** | Affiliate links and branded widget; API for hotel groups and platforms; no public API docs found **[O-s]** | Unclear | Via partner API (unclear) | 8–9% commission, 45-day cookie (Travelpayouts offer page) **[O-s]** | — | https://www.travelpayouts.com/en/offers/welcome-pickups-partner-program **[O-s]** |
| **Mozio** | Partnership only (widget, white label, full API); no public docs **[3P]** | Unclear | Yes, for partners | Contract | — | — |
| **Uber** | Deep links need no approval. The price-estimates endpoint "requires approval from Uber" **[O-s]** | Uber sandbox exists **[O]** | Ride Requests API, for approved apps | — | API terms bar using the API for price comparison with competing services **[O-s]**. Deep links carry no price data **[O-s]** | https://developer.uber.com/docs/riders/ride-requests/introduction · https://developer.uber.com/docs/riders/references/api/v1.2/estimates-price-get **[O-s]** |

---

## 4. Flight status and tracking

| Provider | Access | Sandbox | Booking via API | Cost | Key terms | Source URL |
|---|---|---|---|---|---|---|
| **AeroDataBox** | Self-serve through RapidAPI or API.Market, or direct **[O]** | Free plans: RapidAPI Basic, 400 units per month; API.Market Basic, a 7-day trial with 400 units. **Neither allows commercial use** **[O]** | n/a | RapidAPI: Pro $8/mo (5k units), Ultra $40 (50k), Mega $200 (500k). Direct: Starter $19 (40k, 5 req/s), Growth $99 (400k), Scale $499 (4M, with B2B sublicensing). Endpoints cost 1, 2 or 6 units by tier **[O]** | Status values (from the OpenAPI spec): Expected, CheckIn, Boarding, GateClosed, Departed, Delayed, EnRoute, Approaching, Arrived, Canceled, Diverted. Per departure or arrival: scheduled, revised and predicted times, `terminal`, `checkInDesk`, `gate`, `baggageBelt`. Also airport departure/arrival boards (FIDS), delay statistics, and a Flight Alert API with separate credits **[O]** | https://aerodatabox.com/pricing/ · https://doc.aerodatabox.com/docs/openapi-direct-v1.json |
| **FlightAware AeroAPI** | Self-serve **[O]** | Personal tier: no monthly minimum, 10 result sets per minute, **personal or academic use only**, no alerts **[O]** | n/a | All tiers get $5 of free usage per month. **Standard**: $100/mo minimum, 5 result sets/s, allows B2C use, alerts. **Premium**: $1,000/mo minimum, allows B2B. Per result set of 15 records: flight info $0.005, airport delays $0.01–0.05, alert push $0.02 **[O]** | Fields (OpenAPI 4.17.1): `gate_origin/destination`, `terminal_origin/destination`, `baggage_claim`, `departure_delay`, `arrival_delay`, `cancelled`, `diverted`, `status`, estimated and actual times. Alerts are pushed to a callback URL **[O]** | https://www.flightaware.com/commercial/aeroapi/ · https://www.flightaware.com/commercial/aeroapi/resources/aeroapi-openapi.yml |
| **Aviationstack** | Self-serve **[O]** | Free: 100 requests per month, non-commercial **[O]** | n/a | Basic $49.99/mo (10k), Professional $149.99 (50k), Business $499.99 (250k); overage per request **[O]** | Real-time data lags about 30–60 s. FAQ mentions terminals and gates. Rate limits not stated **[O]** | https://aviationstack.com/pricing |
| **OpenSky Network** | Free account with OAuth2 client credentials **[O]** | Anonymous: 400 credits per day. Registered: 4,000 per day (8,000 for ADS-B feeders) **[O]** | n/a | Free for research. Commercial use needs a licence: the API is "for research and non-commercial purposes" **[O-s]** | Aircraft positions only. Airport arrivals and departures come from a nightly batch, so previous day at best. **No schedules, gates or delays** **[O]** | https://openskynetwork.github.io/opensky-api/rest.html |
| **Cirium** (FlightStats, moving to Sky API) | Free trial through Cirium Developer Studio; commercial terms by sales **[O]** | Legacy evaluation: 20,000 transactions over the account's lifetime, 1,000 each for Alerts, Airport and FIDS **[O]** | n/a | Usage-based; prices not published **[O]** | Flight status by flight, airport, route; Alerts and Airport APIs "by contract only" **[O]** | https://developer.flightstats.com/getting-started/ |

---

## Usable now without approval

What we can build against today. "Account" means a sign-up only the user can do.

| Provider | What it gives us today | Account needed? |
|---|---|---|
| **Ignav** | Live fares, multi-city, cheapest-date calendar, booking links | Already have a key. The 1,000 free requests are one-time, so check what's left; after that, pay-as-you-go |
| **Xotelo** | Hotel rates per OTA, where TripAdvisor covers the property | No. Terms unclear, so cache lightly and show where prices came from |
| **LiteAPI sandbox** | Full hotel search → prebook → book in the sandbox, using the vendor's published shared sandbox key (server-side only) | No for the shared key. TripLune's own sandbox key needs a free account. Not tested |
| **OSM / Overpass, Wikidata, Apple MapKit** | Find accommodation in small towns | No. OSM needs attribution; Wikidata needs a User-Agent |
| **Uber deep links** | Hand-off to the Uber app with pickup and drop-off pre-filled; no prices | No |
| **Free tiers for development only** | AeroDataBox RapidAPI Basic, FlightAware Personal, Aviationstack Free, OpenSky. Fine for prototyping, **not allowed in a commercial app** | Yes, a free account each |

## Needs the user to apply/sign up (with exact steps)

Every step below means creating an account, accepting terms or adding a payment method, so the user must do it. No form was submitted during this research.

| # | Provider | What it needs | Exact steps | Cost / decision for the user |
|---|---|---|---|---|
| 1 | **Duffel test** | Self-serve, instant | 1. Sign up at https://dashboard.duffel.com/join. 2. Stay in "Developer test mode". 3. Create an access token (`duffel_test_…`). 4. Put it in the backend env as the Duffel token (see `docs/PROVIDERS_SETUP.md`) | Free |
| 1 | **Duffel live** | Business details | Activate the account with business name, address and registration number. Fund the Balance by bank transfer, or request Card payments approval in the dashboard | Is an individual without a company accepted? Unclear. Live booking also means TripLune collects money as merchant (Balance) or charges exact supplier prices (Cards) |
| 1 | **Duffel Stays** | Approval | Request access at https://duffel.com/contact-us | — |
| 2 | **LiteAPI own key** | Self-serve | 1. Create a free account at https://connect.nuitee.com. 2. Open Developer tools → API Keys. 3. Copy the sandbox key | Free |
| 2 | **LiteAPI production** | Credit card | Add a credit card under Payment Methods. For flights: Request Assistance → Flights access | Card on file; usage billed monthly |
| 3 | **Hotelbeds APItude** (Hotels, Transfers, Activities) | Self-serve, evaluation keys | Register at https://developer.hotelbeds.com; the dashboard shows one key and secret per suite | Free evaluation, 50 requests per day; production by contract |
| 4 | **Travelpayouts** | Affiliate sign-up, plus support requests for some APIs | 1. Register at travelpayouts.com. 2. Join the Aviasales programme. 3. Copy the API token from the dashboard. 4. For Kiwi.com, Discover Cars or GetTransfer APIs, join that programme and ask support for access | Free; we earn commission |
| 5 | **KAYAK Affiliate APIs** | Form | Fill in the form at https://affiliates.kayak.com/apis (ask for sandbox access) or email partnerships@kayak.com | Free sandbox; production after approval |
| 6 | **Transferz** | Sign-up | Sign up at https://www.transferz.com/solutions/api for sandbox credentials; production after integration review | Commission model to be agreed |
| 7 | **Flight status for production** | Paid plan | Choose one: AeroDataBox (RapidAPI Pro $8/mo, or direct Starter $19/mo; both allow commercial use) or FlightAware AeroAPI Standard ($100/mo minimum) | Monthly fee |
| 8 | **Booking.com Demand API** | Commercial | Apply to become a Managed Affiliate Partner and sign the contract. The Account Manager grants Partner Centre access, where we generate the API key and Affiliate ID | Long lead time |
| 8 | **Expedia Rapid** (incl. Cars, Vrbo) | Commercial | Apply as an Expedia partner at https://developers.expediagroup.com/rapid/setup. Get the key and secret in the Partner Portal (restricted mode). Pass the site review | Long lead time; Vrbo for few partners |
| 8 | **Discover Cars B4B** | Commercial | "Connect with us" form at https://pages.discovercars.com/b4b | Long lead time |
| 8 | **Uber price estimates** | Commercial | Request approval from Uber | Approval |
| 8 | **Cirium** | Commercial | Free trial via Developer Studio, then sales | Long lead time |

## Not viable

| Provider | Why |
|---|---|
| **Amadeus Self-Service** | Shut down 2026-07-17; Enterprise only |
| **Kiwi.com Tequila (direct)** | Invitation only; ownership changing to Expedia |
| **Skyscanner APIs** (flights, hotels, car hire) | Over 100k monthly traffic plus a commercial agreement; start-ups without a product excluded; no caching |
| **Travelpayouts Flight Search API** | Needs 50k confirmed MAU |
| **Travelpayouts Hotellook** | Closed October 2025 |
| **Duffel Payments (Payment Intents) and legacy Duffel Links** | Closed to new customers per Duffel docs. Ask Duffel if the marketing page's Links offer still applies |
| **Expedia Travel Redirect** | Applications paused (unclear) |
| **Airbnb** | No API; ToS bans scraping |
| **Vrbo through Rapid** | Only for a limited set of partners; realistic only later |
| **Google Flights, via SerpApi or our own scraper** | ToS and robots.txt forbid it; active litigation |
| **FlightAPI.io** | Paid, and its data source is not disclosed |
| **Free flight-status tiers in production** (OpenSky, FlightAware Personal, Aviationstack Free, AeroDataBox Basic) | Non-commercial licences |
| **Rentals United** | Supply-side tool, not a search source |
| **GDS** (Sabre, Travelport, Travelfusion) | Not researched in depth; enterprise contracts. Duffel already covers aggregated NDC and GDS content for us |

---

## Recommendations by category

- **Flights**
  - **Search:** Ignav first. It covers search, multi-city, the calendar and booking links, and its terms allow caching.
  - **Booking:** Duffel test mode now, for a demo of the full booking flow. For live, decide between Duffel Balance (TripLune is merchant) and an approved Duffel Cards setup (no markup).
  - **Indicative prices:** Travelpayouts Data API only as a cached "from €X" hint.
- **Stays**
  - **Bookable:** LiteAPI (sandbox today; production with a card).
  - **Price comparison:** Xotelo.
  - **Small towns:** OSM, Wikidata and MapKit to find places.
  - **Later:** Hotelbeds evaluation as a second wholesale source. Booking.com and Expedia only once the business can sign contracts.
- **Cars and transfers**
  - **Transfers:** Hotelbeds Transfers evaluation (bookable in test) and the Transferz sandbox.
  - **Cars:** KAYAK Cars sandbox for real-looking quotes. Discover Cars or Booking.com Cars for bookable inventory need approval.
  - **Taxis:** Uber deep links only.
- **Flight status:** AeroDataBox (RapidAPI Pro, $8/mo, commercial use; has gates, terminals, belts, delays and cancellations), with FlightAware AeroAPI Standard if push alerts at scale are needed.
