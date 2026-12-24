#!/usr/bin/env python3
"""Download OurAirports (public domain) and keep airports with scheduled service and an IATA code.

Writes backend/app/data/airports.csv and ios/TripLune/Resources/airports.csv (same content) so nearest-airport lookups
work on the server and offline on the phone. Source: https://ourairports.com/data/ (public domain).
"""
import csv
import io
import pathlib
import urllib.request

URL = "https://davidmegginson.github.io/ourairports-data/airports.csv"
ROOT = pathlib.Path(__file__).resolve().parents[1]
FIELDS = ["iata", "name", "city", "country", "lat", "lon", "type"]

def main() -> None:
    req = urllib.request.Request(URL, headers={"User-Agent": "TripLune-build/0.1"})
    raw = urllib.request.urlopen(req, timeout=60).read().decode("utf-8")  # noqa: S310 - fixed https URL
    rows = []
    for r in csv.DictReader(io.StringIO(raw)):
        if r["type"] not in ("large_airport", "medium_airport") or r["scheduled_service"] != "yes":
            continue
        if not r["iata_code"] or len(r["iata_code"]) != 3:
            continue
        rows.append({
            "iata": r["iata_code"], "name": r["name"], "city": r["municipality"], "country": r["iso_country"],
            "lat": f'{float(r["latitude_deg"]):.4f}', "lon": f'{float(r["longitude_deg"]):.4f}',
            "type": "L" if r["type"] == "large_airport" else "M",
        })
    rows.sort(key=lambda r: r["iata"])
    for dest in (ROOT / "backend/app/data/airports.csv", ROOT / "ios/TripLune/Resources/airports.csv"):
        dest.parent.mkdir(parents=True, exist_ok=True)
        with dest.open("w", newline="", encoding="utf-8") as fh:
            w = csv.DictWriter(fh, fieldnames=FIELDS)
            w.writeheader()
            w.writerows(rows)
        print(f"wrote {len(rows)} airports to {dest.relative_to(ROOT)}")

if __name__ == "__main__":
    main()
