"""respx routes with realistic payloads (shapes copied from the providers' real/documented responses)."""

from __future__ import annotations

import json
import re
from datetime import date, timedelta

import httpx
import respx

CITIES = {
    "london": {"id": 2643743, "name": "London", "latitude": 51.50853, "longitude": -0.12574, "country_code": "GB",
               "country": "United Kingdom", "timezone": "Europe/London", "population": 8961989, "admin1": "England"},
    "londres": {"id": 2643743, "name": "Londres", "latitude": 51.50853, "longitude": -0.12574, "country_code": "GB",
                "country": "Reino Unido", "timezone": "Europe/London", "population": 8961989},
    "rome": {"id": 3169070, "name": "Rome", "latitude": 41.89193, "longitude": 12.51133, "country_code": "IT",
             "country": "Italy", "timezone": "Europe/Rome", "population": 2318895},
    "lisbon": {"id": 2267057, "name": "Lisbon", "latitude": 38.71667, "longitude": -9.13333, "country_code": "PT",
               "country": "Portugal", "timezone": "Europe/Lisbon", "population": 517802},
}


def geocode(request: httpx.Request) -> httpx.Response:
    name = request.url.params.get("name", "").lower()
    hit = CITIES.get(name)
    return httpx.Response(200, json={"results": [hit]} if hit else {"generationtime_ms": 0.1})


def forecast(request: httpx.Request) -> httpx.Response:
    days = int(request.url.params.get("forecast_days", 7))
    start = date.today()
    times = [(start + timedelta(days=i)).isoformat() for i in range(days)]
    return httpx.Response(200, json={
        "timezone": "Europe/Rome",
        "current": {"time": f"{start}T10:00", "temperature_2m": 14.2, "weather_code": 61, "apparent_temperature": 12.0,
                    "precipitation": 0.4, "wind_speed_10m": 9.0, "is_day": 1},
        "daily": {
            "time": times,
            "weather_code": [63 if i in (1, 2) else 1 for i in range(days)],
            "temperature_2m_max": [16.0] * days, "temperature_2m_min": [8.0] * days,
            "precipitation_probability_max": [85 if i in (1, 2) else 10 for i in range(days)],
            "precipitation_sum": [12.5 if i in (1, 2) else 0.0 for i in range(days)],
            "wind_speed_10m_max": [12.0] * days, "uv_index_max": [3.0] * days,
            "sunrise": [f"{t}T07:05" for t in times], "sunset": [f"{t}T17:40" for t in times],
        },
    })


def archive(request: httpx.Request) -> httpx.Response:
    s = date.fromisoformat(request.url.params["start_date"])
    e = date.fromisoformat(request.url.params["end_date"])
    n = (e - s).days + 1
    return httpx.Response(200, json={"daily": {"time": [(s + timedelta(days=i)).isoformat() for i in range(n)],
                                               "temperature_2m_max": [15.0] * n, "temperature_2m_min": [7.0] * n,
                                               "precipitation_sum": [0.2] * n}})


def wiki_summary(request: httpx.Request) -> httpx.Response:
    title = request.url.path.rsplit("/", 1)[-1].replace("_", " ")
    return httpx.Response(200, json={
        "type": "standard", "title": title, "description": f"Capital city of {title}",
        "extract": f"{title} is a city with a long history and many sights.",
        "thumbnail": {"source": f"https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/{title}_view.jpg/320px-{title}_view.jpg", "width": 320, "height": 213},
        "originalimage": {"source": f"https://upload.wikimedia.org/wikipedia/commons/a/ab/{title}_view.jpg", "width": 4000, "height": 2667},
        "content_urls": {"desktop": {"page": f"https://en.wikipedia.org/wiki/{title}"}},
        "coordinates": {"lat": 41.9, "lon": 12.5},
        "wikibase_item": "Q220",
    })


def commons(request: httpx.Request) -> httpx.Response:
    return httpx.Response(200, json={"query": {"pages": [{"imageinfo": [{
        "url": "https://upload.wikimedia.org/x.jpg", "thumburl": "https://upload.wikimedia.org/x_1600.jpg",
        "thumbwidth": 1600, "thumbheight": 1067, "descriptionurl": "https://commons.wikimedia.org/wiki/File:x.jpg",
        "extmetadata": {"Artist": {"value": "<a href='//x'>Jane Photographer</a>"}, "LicenseShortName": {"value": "CC BY-SA 4.0"}},
    }]}]}})


GEOSEARCH_PAGES = [
    ("Colosseum", "Ancient amphitheatre in Rome, Italy", 41.8902, 12.4922, 90000),
    ("Vatican Museums", "Art museum in Vatican City", 41.9065, 12.4536, 60000),
    ("Pantheon, Rome", "Roman temple, later church, in Rome", 41.8986, 12.4769, 53000),
    ("Trevi Fountain", "Fountain in Rome, Italy", 41.9009, 12.4833, 40000),
    ("Galleria Borghese", "Art museum in Rome, Italy", 41.9142, 12.4921, 20000),
    ("Villa Borghese gardens", "Landscape garden in Rome", 41.9128, 12.4852, 15000),
    ("Palazzo Venezia", "Palace in Rome, Italy", 41.8961, 12.4821, 8000),
    ("Roma Termini railway station", "Railway station in Rome", 41.9009, 12.5016, 7000),
    ("Capitoline Museums", "Museum complex in Rome", 41.8930, 12.4828, 9000),
]


def wiki_api(request: httpx.Request) -> httpx.Response:
    params = request.url.params
    if params.get("generator") == "geosearch":
        pages = [{"pageid": i, "title": t, "description": d, "coordinates": [{"lat": la, "lon": lo}],
                  "thumbnail": {"source": f"https://upload.wikimedia.org/thumb/{i}.jpg", "width": 800, "height": 600},
                  "pageimage": f"{t.replace(' ', '_')}.jpg", "pageprops": {"wikibase_item": f"Q{i}"},
                  "pageviews": {"2026-11-01": pv}}
                 for i, (t, d, la, lo, pv) in enumerate(GEOSEARCH_PAGES, start=1)]
        return httpx.Response(200, json={"query": {"pages": pages}})
    return httpx.Response(200, json={"query": {"geosearch": []}})


def frankfurter(request: httpx.Request) -> httpx.Response:
    base = request.url.params.get("base", "EUR")
    rates = {"EUR": {"GBP": 0.85, "USD": 1.08, "JPY": 160.0}, "GBP": {"EUR": 1.18, "USD": 1.27},
             "USD": {"EUR": 0.93, "GBP": 0.79}}.get(base, {"EUR": 1.0})
    return httpx.Response(200, json={"amount": 1.0, "base": base, "date": "2026-11-27", "rates": rates})


def transitous(request: httpx.Request) -> httpx.Response:
    when = request.url.params["time"].replace("Z", "+00:00")[:10]
    return httpx.Response(200, json={"itineraries": [{
        "duration": 8880, "startTime": f"{when}T09:24:00Z", "endTime": f"{when}T11:52:00Z", "transfers": 0,
        "legs": [
            {"mode": "WALK", "duration": 420, "startTime": f"{when}T09:24:00Z", "endTime": f"{when}T09:31:00Z",
             "from": {"name": "START"}, "to": {"name": "Station A"}, "distance": 489.0, "realTime": False},
            {"mode": "HIGHSPEED_RAIL", "duration": 8400, "startTime": f"{when}T09:31:00Z", "endTime": f"{when}T11:51:00Z",
             "from": {"name": "Station A"}, "to": {"name": "Station B"}, "agencyName": "Rail Co",
             "agencyFareUrl": "https://rail.example/fares", "displayName": "HS 9014", "headsign": "B",
             "reservation": "COMPULSORY", "realTime": False},
        ],
    }]})


def duffel_offer(i: int, price: str, origin: str = "LHR", dest: str = "FCO", stops: int = 0, dep_hour: int = 9) -> dict:
    day = (date.today() + timedelta(days=40)).isoformat()
    segs = [{
        "departing_at": f"{day}T{dep_hour:02d}:00:00", "arriving_at": f"{day}T{dep_hour + 2:02d}:35:00",
        "origin": {"iata_code": origin, "time_zone": "Europe/London"},
        "destination": {"iata_code": dest if not stops else "MUC", "time_zone": "Europe/Rome" if not stops else "Europe/Berlin"},
        "marketing_carrier": {"iata_code": "ZZ", "name": "Duffel Airways"}, "marketing_carrier_flight_number": f"{100 + i}",
        "operating_carrier": {"name": "Duffel Airways"}, "duration": "PT2H35M", "aircraft": {"name": "Airbus A320"},
        "passengers": [{"cabin_class": "economy", "cabin_class_marketing_name": "Economy",
                        "baggages": [{"type": "checked", "quantity": 1 if i % 2 == 0 else 0}, {"type": "carry_on", "quantity": 1}]}],
    }]
    if stops:
        segs.append({**segs[0], "origin": {"iata_code": "MUC", "time_zone": "Europe/Berlin"},
                     "destination": {"iata_code": dest, "time_zone": "Europe/Rome"},
                     "departing_at": f"{day}T{dep_hour + 4:02d}:00:00", "arriving_at": f"{day}T{dep_hour + 5:02d}:30:00",
                     "marketing_carrier_flight_number": f"{200 + i}"})
    return {
        "id": f"off_{i:04d}", "total_amount": price, "total_currency": "EUR", "base_amount": str(round(float(price) * 0.8, 2)),
        "tax_amount": str(round(float(price) * 0.2, 2)), "expires_at": f"{day}T00:00:00Z", "live_mode": False,
        "owner": {"name": "Duffel Airways", "iata_code": "ZZ", "logo_symbol_url": "https://assets.duffel.com/zz.svg"},
        "slices": [{"origin": {"iata_code": origin, "name": "Heathrow"}, "destination": {"iata_code": dest, "name": "Fiumicino"},
                    "duration": "PT2H35M" if not stops else "PT6H30M", "fare_brand_name": "Basic", "segments": segs}],
        "conditions": {"refund_before_departure": {"allowed": i % 3 == 0, "penalty_amount": "50.00", "penalty_currency": "EUR"},
                       "change_before_departure": {"allowed": True, "penalty_amount": "30.00", "penalty_currency": "EUR"}},
        "passengers": [{"id": "pas_0001", "type": "adult"}], "total_emissions_kg": "120",
        "payment_requirements": {"requires_instant_payment": False},
    }


def wikidata(request: httpx.Request) -> httpx.Response:
    prop = request.url.params.get("property")
    claims = {"P3134": [{"mainsnak": {"snaktype": "value", "datavalue": {"value": "187791", "type": "string"}}}]}
    return httpx.Response(200, json={"claims": {prop: claims.get(prop, [])}})


# Shapes copied from real Xotelo responses (Dec 2026).
XOTELO_HOTELS = [
    {"name": "Hotel Artemide", "key": "g187791-d205044", "accommodation_type": "Hotel",
     "url": "https://www.tripadvisor.com/Hotel_Review-g187791-d205044-Reviews-Hotel_Artemide-Rome_Lazio.html",
     "review_summary": {"rating": 4.8, "count": 6012}, "geo": {"latitude": 41.9008, "longitude": 12.4936},
     "image": "https://dynamic-media-cdn.tripadvisor.com/media/photo-o/artemide.jpg", "mentions": [],
     "merchandising_labels": ["Breakfast included"]},
    {"name": "The Hive Hotel", "key": "g187791-d1028416", "accommodation_type": "Hotel",
     "url": "https://www.tripadvisor.com/Hotel_Review-g187791-d1028416-Reviews-The_Hive_Hotel-Rome_Lazio.html",
     "review_summary": {"rating": 4.5, "count": 3120}, "geo": {"latitude": 41.8995, "longitude": 12.4985},
     "image": "https://dynamic-media-cdn.tripadvisor.com/media/photo-o/hive.jpg", "mentions": [], "merchandising_labels": []},
    {"name": "Hotel Sold Out", "key": "g187791-d999", "accommodation_type": "Hotel",
     "url": "https://www.tripadvisor.com/Hotel_Review-g187791-d999-Reviews.html",
     "review_summary": {"rating": 4.0, "count": 100}, "geo": {"latitude": 41.90, "longitude": 12.50},
     "image": None, "mentions": [], "merchandising_labels": []},
]
XOTELO_RATES = {
    "g187791-d205044": [{"code": "BookingCom", "name": "Booking.com", "rate": 210, "tax": None},
                        {"code": "Agoda", "name": "Agoda.com", "rate": 198, "tax": None},
                        {"code": "HotelWebsite", "name": "Hotel Website", "rate": 205, "tax": None}],
    "g187791-d1028416": [{"code": "Expedia", "name": "Expedia", "rate": 140, "tax": None},
                         {"code": "CtripTA", "name": "Trip.com", "rate": 152, "tax": None}],
    "g187791-d999": [],
}


def xotelo(request: httpx.Request) -> httpx.Response:
    path = request.url.path.rsplit("/", 1)[-1]
    if path == "list":
        result = {"total_count": len(XOTELO_HOTELS), "limit": 40, "offset": 0, "list": XOTELO_HOTELS}
    else:
        params = request.url.params
        result = {"chk_in": params["chk_in"], "chk_out": params["chk_out"], "currency": params["currency"],
                  "rates": XOTELO_RATES.get(params["hotel_key"], [])}
    return httpx.Response(200, json={"error": None, "result": result, "timestamp": 1796723836305})


def ignav_segment(carrier: str, number: str, dep: str, arr: str, day: str, dep_t: str, arr_t: str, minutes: int) -> dict:
    tz = {"LHR": "Europe/London", "LON": "Europe/London", "FCO": "Europe/Rome", "ROM": "Europe/Rome"}
    return {"marketing_carrier_code": carrier, "flight_number": number, "operating_carrier_name": {"BA": "British Airways",
            "FR": "Ryanair", "AZ": "ITA Airways"}.get(carrier, carrier), "departure_airport": dep,
            "departure_time_local": f"{day}T{dep_t}:00", "departure_timezone": tz.get(dep), "departure_time_utc": None,
            "arrival_airport": arr, "arrival_time_local": f"{day}T{arr_t}:00", "arrival_timezone": tz.get(arr),
            "arrival_time_utc": None, "duration_minutes": minutes, "aircraft": "Airbus A320"}


def _recent() -> str:
    """Ignav reports when it observed each fare; fakes use 'two minutes ago' so evidence is still valid."""
    from datetime import UTC, datetime

    return (datetime.now(UTC) - timedelta(minutes=2)).isoformat().replace("+00:00", "Z")


def ignav(request: httpx.Request) -> httpx.Response:
    import json as _json

    body = _json.loads(request.content or b"{}")
    path = request.url.path
    if path.endswith("/booking-links"):
        return httpx.Response(200, json={
            "itinerary": {"price": {"amount": 96.0, "currency": "EUR", "status": "verified"},
                          "outbound": {"carrier": "FR", "duration_minutes": 150, "segments": []}},
            "booking_options": [{"legs": [0], "links": [
                {"provider_name": "Ryanair", "provider_type": "airline", "specificity": "itinerary", "fare_name": "Basic",
                 "price": {"amount": 96.0, "currency": "EUR", "status": "verified"}, "url": "https://www.ryanair.com/booking"},
                {"provider_name": "eDreams", "provider_type": "agency", "specificity": "itinerary", "fare_name": None,
                 "price": {"amount": 91.5, "currency": "EUR", "status": "verified"}, "url": "https://www.edreams.com/x"},
            ]}]})
    if path.endswith("/cheapest-dates"):
        from datetime import date as _date
        from datetime import timedelta as _td

        rng = body["departure_date_range"]
        start, end = _date.fromisoformat(rng["start"]), _date.fromisoformat(rng["end"])
        base = {"LIS": 70.0, "BCN": 55.0, "FCO": 120.0, "ROM": 110.0}.get(body["destination"], 150.0)
        dates = []
        d = start
        while d <= end:
            amount = base + (d.day % 7) * 9 + (25 if d.weekday() in (4, 5) else 0)
            dates.append({"departure_date": d.isoformat(), "return_date": (d + _td(days=body.get("stay_days") or 2)).isoformat(),
                          "price": {"amount": round(amount * body["adults"], 2), "currency": "GBP"},
                          "status": "verified" if d.day % 3 else "unverified"})
            d += _td(days=1)
        return httpx.Response(200, json={"origin": body["origin"], "destination": body["destination"], "dates": dates,
                                         "observed_at": _recent()})
    day = body["departure_date"]
    its = [
        {"price": {"amount": 182.4, "currency": "EUR", "status": "verified"},
         "outbound": {"carrier": "BA", "duration_minutes": 155,
                      "segments": [ignav_segment("BA", "548", "LHR", "FCO", day, "07:10", "10:45", 155)]},
         "cabin_class": "economy", "bags": {"carry_on": 1, "checked": 0}, "baggage_pricing": None,
         "has_mixed_carriers": False, "ignav_id": "ign_ba548"},
        {"price": {"amount": 94.0, "currency": "EUR", "status": "unverified"},
         "outbound": {"carrier": "FR", "duration_minutes": 150,
                      "segments": [ignav_segment("FR", "1234", "STN", "CIA", day, "06:00", "09:30", 150)]},
         "cabin_class": "economy", "bags": {"carry_on": 0, "checked": 0}, "baggage_pricing": None,
         "has_mixed_carriers": False, "ignav_id": "ign_fr1234"},
    ]
    return httpx.Response(200, json={"origin": body["origin"], "destination": body["destination"], "departure_date": day,
                                     "return_date": body.get("return_date"), "itineraries": its,
                                     "observed_at": _recent()})


# LiteAPI shapes as returned by the sandbox on 2026-12-23 (rate ids really are this long).
LITEAPI_OFFER_ID = "AwJ2MQAAAABr" + "x" * 1100
LITEAPI_BOOK_REQUESTS: list[dict] = []


def install_liteapi(mock: respx.MockRouter, *, prebook_price: float = 171.50, sandbox: bool = True) -> None:
    LITEAPI_BOOK_REQUESTS.clear()
    mock.get(url__regex=r"https://api\.liteapi\.travel/v3\.0/data/hotels.*").mock(return_value=httpx.Response(200, json={
        "data": [{"id": "lp8b986", "name": "Hotel Sandbox Roma", "latitude": 41.9, "longitude": 12.5, "stars": 3,
                  "rating": 8.1, "reviewCount": 120, "address": "Via di Prova 1"}]}))
    mock.post("https://api.liteapi.travel/v3.0/hotels/rates").mock(return_value=httpx.Response(200, json={
        "data": [{"hotelId": "lp8b986", "roomTypes": [{"offerId": LITEAPI_OFFER_ID, "rates": [{
            "name": "Twin Room", "boardName": "Room Only", "retailRate": {"total": [{"amount": 169.28, "currency": "EUR"}]},
            "cancellationPolicies": {"refundableTag": "NRFN", "cancelPolicyInfos": []}}]}]}],
        "sandbox": sandbox}))
    mock.post("https://book.liteapi.travel/v3.0/rates/prebook").mock(return_value=httpx.Response(200, json={
        "data": {"prebookId": "pb_1", "offerId": LITEAPI_OFFER_ID, "hotelId": "lp8b986", "currency": "EUR",
                 "price": prebook_price, "priceDifferencePercent": 1.3, "cancellationChanged": False, "boardChanged": False},
        "sandbox": sandbox}))

    def book(request: httpx.Request) -> httpx.Response:
        body = json.loads(request.content)
        LITEAPI_BOOK_REQUESTS.append(body)
        return httpx.Response(200, json={"data": {"bookingId": "bk_1", "status": "CONFIRMED", "hotelConfirmationCode": None,
                                                  "price": prebook_price, "currency": "EUR", "checkin": "2027-03-01",
                                                  "checkout": "2027-03-03"}})

    mock.post("https://book.liteapi.travel/v3.0/rates/book").mock(side_effect=book)


def install(mock: respx.MockRouter, *, overpass_ok: bool = False, duffel: bool = False) -> None:
    mock.get(url__regex=r"https://www\.wikidata\.org/w/api\.php.*").mock(side_effect=wikidata)
    mock.get(url__regex=r"https://data\.xotelo\.com/api/(list|rates).*").mock(side_effect=xotelo)
    mock.post(url__regex=r"https://ignav\.com/api/fares/.*").mock(side_effect=ignav)
    mock.get(url__regex=r"https://geocoding-api\.open-meteo\.com/v1/search.*").mock(side_effect=geocode)
    mock.get(url__regex=r"https://api\.open-meteo\.com/v1/forecast.*").mock(side_effect=forecast)
    mock.get(url__regex=r"https://archive-api\.open-meteo\.com/v1/archive.*").mock(side_effect=archive)
    mock.get(url__regex=r"https://\w+\.wikipedia\.org/api/rest_v1/page/summary/.*").mock(side_effect=wiki_summary)
    mock.get(url__regex=r"https://\w+\.wikipedia\.org/w/api\.php.*").mock(side_effect=wiki_api)
    mock.get(url__regex=r"https://commons\.wikimedia\.org/w/api\.php.*").mock(side_effect=commons)
    mock.get(url__regex=r"https://api\.frankfurter\.dev/v1/latest.*").mock(side_effect=frankfurter)
    mock.get(url__regex=r"https://api\.transitous\.org/api/v5/plan.*").mock(side_effect=transitous)
    if overpass_ok:
        mock.post(url__regex=r"https://overpass.*").mock(return_value=httpx.Response(200, json={"elements": [
            {"type": "node", "id": 1, "lat": 41.9065, "lon": 12.4536,
             "tags": {"name": "Vatican Museums", "tourism": "museum", "opening_hours": "Mo-Sa 08:00-19:00", "wikidata": "Q182955"}},
            {"type": "node", "id": 2, "lat": 41.9142, "lon": 12.4921, "tags": {"name": "Galleria Borghese", "tourism": "museum"}},
        ]}))
    else:
        mock.post(url__regex=r"https://overpass.*").mock(return_value=httpx.Response(502, text="at capacity"))
    if duffel:
        offers = [duffel_offer(1, "180.00"), duffel_offer(2, "95.00", stops=1, dep_hour=6), duffel_offer(3, "240.00", dep_hour=10)]
        mock.post(url__regex=r"https://api\.duffel\.com/air/offer_requests.*").mock(
            return_value=httpx.Response(201, json={"data": {"id": "orq_1", "offers": offers}}))

        def get_offer(request: httpx.Request) -> httpx.Response:
            oid = request.url.path.rsplit("/", 1)[-1]
            match = next(o for o in offers if o["id"] == oid)
            return httpx.Response(200, json={"data": {**match, "total_amount": "185.00" if oid == "off_0001" else match["total_amount"]}})

        mock.get(url__regex=r"https://api\.duffel\.com/air/offers/off_\d+").mock(side_effect=get_offer)
        mock.post("https://api.duffel.com/air/orders").mock(return_value=httpx.Response(201, json={"data": {
            "id": "ord_1", "booking_reference": "RZPNX8", "total_amount": "185.00", "total_currency": "EUR", "live_mode": False}}))


PATTERN = re.compile(".*")
