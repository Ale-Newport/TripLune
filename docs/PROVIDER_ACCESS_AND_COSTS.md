# Provider access and costs

Everything that needs **you** (an account, a key, a card or a contract), grouped so it can be done in one sitting.
TripLune never creates accounts, accepts terms or adds payment methods on your behalf. Keys go in `backend/.env`
locally (git-ignored) or in the hosting provider's secret settings — never in Git.

## Already working

| Provider | Status | Cost |
|---|---|---|
| Ignav | Key configured locally; live fares verified | 1,000 free requests in total, then pay-as-you-go. TripLune counts requests and keeps 50 for price re-checks |
| Xotelo, Overpass, Wikipedia, Open-Meteo, Frankfurter, GOV.UK, Transitous | No key | Free; Open-Meteo and Transitous are non-commercial (see "Before launch") |

## Do these first (free, self-serve, ~30 minutes in total)

| # | What | Steps | Unlocks |
|---|---|---|---|
| 1 | **OpenAI API key** | platform.openai.com → API keys → create a project key with a monthly budget limit. Set `TRIPLUNE_OPENAI_API_KEY` | AI mode for free-form requests (rules mode works without it). Pay per use; the app records token cost per request |
| 2 | **Duffel test token** | dashboard.duffel.com/join → stay in test mode → Developers → Access tokens → create `duffel_test_…`. Set `TRIPLUNE_DUFFEL_ACCESS_TOKEN` | Real sandbox flight bookings end to end (no money moves) |
| 3 | **LiteAPI sandbox key** | connect.nuitee.com → sign up → Developer tools → API keys → copy the sandbox key. Set `TRIPLUNE_LITEAPI_KEY`. *Alternative:* allow TripLune to use the vendor's published shared sandbox key | Hotel search → prebook → book in sandbox |
| 4 | **Viator Basic** | partnerresources.viator.com → affiliate sign-up → Tools → Affiliate API → generate key. Set `TRIPLUNE_VIATOR_API_KEY` | Tours and activities with from-prices and schedules (8 % commission on link-outs) |
| 5 | **Headout sandbox** (optional) | partner.headout.com → create account → sandbox key | A second activities source |
| 6 | **opentransportdata.swiss** (optional) | Register via the API-Manager → request OJP 2.0 and OJPFare keys | Swiss journeys with indicative fares (labelled as estimates) |

## Costs to decide on

| Item | Cost | Why |
|---|---|---|
| Hosting (Render API + worker, Frankfurt) | ~$14–25 / month (2 × Starter) | Runs without your Mac; see [DEPLOYMENT.md](DEPLOYMENT.md) |
| Neon Postgres | Free tier to start; Launch ~$19 / month | Database |
| Upstash Redis or Render Key Value | Free tier to start | Cache, quotas, job queue |
| Cloudflare R2 | Free up to 10 GB | Documents (tickets, receipts) |
| Sentry / PostHog (EU) | Free tiers | Errors and product metrics |
| AeroDataBox (RapidAPI Pro) | $8 / month | Flight status (gates, delays) — free tiers are non-commercial |
| Ignav after the free 1,000 | Pay-as-you-go | Flight fares |
| OpenAI | Pay per use | AI mode |
| **Typical total** | **~$55–95 / month** | Before significant traffic |

## Apple

| Item | Steps |
|---|---|
| Apple Developer Program | Needed for TestFlight, push notifications, App Groups and Wallet. Enrol at developer.apple.com/programs ($99/year) |
| App IDs and capabilities | After enrolment: register `com.alejandronewport.triplune` and the widget extension; enable App Groups, Push Notifications, Sign in with Apple, Associated Domains. Exact list in [TESTFLIGHT.md](TESTFLIGHT.md) |
| APNs key | Certificates, IDs & Profiles → Keys → create an APNs key; give the backend the `.p8` file, key ID and team ID |

## Before a public launch (contracts or reviews)

- **Live flight sales:** Duffel live activation (business details; is an individual accepted? unclear) — Duffel Payments
  is closed to new customers, so live card payments need a Duffel conversation or another seller.
- **Hotels at scale:** LiteAPI production (card on file), later Hotelbeds, Booking.com Demand or Expedia Rapid.
- **Activities booking:** Viator Full + Booking (certification), GetYourGuide, Tiqets, Headout production.
- **Rail tickets:** Trainline Partner Solutions, Omio B2B, SBB affiliate, Distribusion — all commercial.
- **Commercial-use replacements:** Open-Meteo paid key; self-hosted MOTIS or OpenTripPlanner instead of Transitous.
- **Legal:** reading prices from pages the user opens in the in-app browser needs a per-site review of terms before
  launch; TripLune never bypasses logins, CAPTCHAs or bot protection.
- **Licence:** the repository has no LICENSE file; decide one before sharing code publicly.

## Not available

Amadeus Self-Service (closed July 2026), Kiwi Tequila (invitation only), Skyscanner APIs (traffic thresholds),
Airbnb (no API), restaurant booking APIs (partner-only), public lift-pass price APIs (none exist).
