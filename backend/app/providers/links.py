"""Link-out searches for providers we cannot query programmatically (no API access, or their terms forbid automated
access). The server never fetches these pages; it only builds a URL. Results are ``unverified`` (no price, no
availability). The app opens them in its in-app browser ("Check live prices"), where the prices the user sees can be
read into comparable offers (``POST /v1/captures``); ``data.query`` carries the search context for that.
"""

from __future__ import annotations

from datetime import date
from urllib.parse import quote, urlencode

from app.providers.base import OfferData


def google_flights(origin: str, destination: str, depart: date, return_date: date | None, adults: int) -> str:
    q = f"Flights from {origin} to {destination} on {depart.isoformat()}"
    if return_date:
        q += f" through {return_date.isoformat()}"
    if adults > 1:
        q += f" for {adults} adults"
    return "https://www.google.com/travel/flights?" + urlencode({"q": q})


def skyscanner(origin: str, destination: str, depart: date, return_date: date | None, adults: int) -> str:
    path = f"{origin.lower()}/{destination.lower()}/{depart.strftime('%y%m%d')}/"
    if return_date:
        path += f"{return_date.strftime('%y%m%d')}/"
    return f"https://www.skyscanner.net/transport/flights/{path}?" + urlencode({"adultsv2": adults})


def booking_com(city: str, checkin: date, checkout: date, adults: int, rooms: int = 1) -> str:
    return "https://www.booking.com/searchresults.html?" + urlencode(
        {"ss": city, "checkin": checkin.isoformat(), "checkout": checkout.isoformat(), "group_adults": adults,
         "no_rooms": rooms, "group_children": 0}
    )


def agoda(query: str, checkin: date, checkout: date, adults: int, rooms: int = 1) -> str:
    return "https://www.agoda.com/search?" + urlencode(
        {"textToSearch": query, "checkIn": checkin.isoformat(), "checkOut": checkout.isoformat(), "adults": adults,
         "rooms": rooms}
    )


def expedia_hotels(query: str, checkin: date, checkout: date, adults: int, rooms: int = 1) -> str:
    return "https://www.expedia.com/Hotel-Search?" + urlencode(
        {"destination": query, "startDate": checkin.isoformat(), "endDate": checkout.isoformat(), "adults": adults,
         "rooms": rooms}
    )


def trip_com_hotels(query: str, checkin: date, checkout: date, adults: int, rooms: int = 1) -> str:
    return "https://www.trip.com/hotels/list?" + urlencode(
        {"keyword": query, "checkin": checkin.strftime("%Y/%m/%d"), "checkout": checkout.strftime("%Y/%m/%d"),
         "adult": adults, "crn": rooms}
    )


def airbnb(city: str, checkin: date, checkout: date, adults: int) -> str:
    return f"https://www.airbnb.com/s/{quote(city)}/homes?" + urlencode(
        {"checkin": checkin.isoformat(), "checkout": checkout.isoformat(), "adults": adults}
    )


def getyourguide(city: str, start: date | None = None) -> str:
    params = {"q": city}
    if start:
        params["date_from"] = start.isoformat()
    return "https://www.getyourguide.com/s/?" + urlencode(params)


def viator(city: str) -> str:
    return "https://www.viator.com/searchResults/all?" + urlencode({"text": city})


def rome2rio(origin: str, destination: str) -> str:
    return f"https://www.rome2rio.com/map/{quote(origin)}/{quote(destination)}"


def trainline(origin: str, destination: str) -> str:
    return "https://www.thetrainline.com/" + "?" + urlencode({"origin": origin, "destination": destination})


def google_maps_directions(origin: str, destination: str, mode: str = "transit") -> str:
    return "https://www.google.com/maps/dir/?" + urlencode(
        {"api": 1, "origin": origin, "destination": destination, "travelmode": mode}
    )


def flight_link_offers(origin: str, destination: str, depart: date, return_date: date | None, adults: int) -> list[OfferData]:
    title = f"{origin} → {destination}"
    return [
        OfferData(
            category="flight", provider=name, title=f"{title} on {label}", url=url, verification="unverified",
            party_size=adults, data={"link_only": True, "label": label, "query": {
                "origin": origin, "destination": destination, "depart": depart.isoformat(),
                "return_date": return_date.isoformat() if return_date else None, "adults": adults}},
        )
        for name, label, url in [
            ("google_flights", "Google Flights", google_flights(origin, destination, depart, return_date, adults)),
            ("skyscanner", "Skyscanner", skyscanner(origin, destination, depart, return_date, adults)),
        ]
    ]


def stay_link_offers(city: str, checkin: date, checkout: date, adults: int) -> list[OfferData]:
    return [
        OfferData(
            category="stay", provider=name, title=f"Stays in {city} on {label}", url=url, verification="unverified",
            party_size=adults, data={"link_only": True, "label": label, "check_in": checkin.isoformat(),
                                     "check_out": checkout.isoformat(), "query": {
                                         "city": city, "checkin": checkin.isoformat(), "checkout": checkout.isoformat(),
                                         "adults": adults}},
        )
        for name, label, url in [
            ("booking_com", "Booking.com", booking_com(city, checkin, checkout, adults)),
            ("airbnb", "Airbnb", airbnb(city, checkin, checkout, adults)),
        ]
    ]


def experience_link_offers(city: str, start: date | None) -> list[OfferData]:
    return [
        OfferData(
            category="experience", provider=name, title=f"Things to do in {city} on {label}", url=url,
            verification="unverified", data={"link_only": True, "label": label, "query": {
                "city": city, "depart": start.isoformat() if start else None}},
        )
        for name, label, url in [
            ("getyourguide", "GetYourGuide", getyourguide(city, start)),
            ("viator_web", "Viator", viator(city)),
        ]
    ]
