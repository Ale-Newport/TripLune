#if DEBUG
import Foundation

/// Synthetic result pages (invented names, generic layout) for testing "Check live prices" without automating any real
/// booking site. Loaded with a `.test` base URL, so nothing leaves the device except the read cards sent to the
/// TripLune server. Launch with `-livePriceFixture stay` or `-livePriceFixture flight`.
enum LivePriceFixtures {
    static func request(_ kind: String) -> LivePriceRequest {
        if kind == "flight" {
            var r = LivePriceRequest(
                url: URL(string: "https://fixtures.triplune.test/flights?from=LON&to=LIS&date=2027-03-12")!,
                category: "flight", siteName: "Fixture Flights",
                query: ["origin": .string("LON"), "destination": .string("LIS"), "depart": .string("2027-03-12"),
                        "adults": .number(2)])
            r.html = flights
            return r
        }
        var r = LivePriceRequest(
            url: URL(string: "https://fixtures.triplune.test/stays?city=Lisbon&checkin=2027-03-12&checkout=2027-03-15&adults=2")!,
            category: "stay", siteName: "Fixture Stays",
            query: ["city": .string("Lisbon"), "checkin": .string("2027-03-12"), "checkout": .string("2027-03-15"),
                    "adults": .number(2)])
        r.html = stays
        return r
    }

    private static let style = """
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>
    body{font-family:-apple-system,system-ui;margin:0;background:#eef1f5;color:#1b1f24}
    header{background:#20364f;color:#fff;padding:14px 16px;font-weight:600}
    .card{background:#fff;margin:10px 12px;padding:14px;border-radius:14px;box-shadow:0 1px 3px #0002}
    h3{margin:0 0 4px;font-size:17px} .muted{color:#5d6670;font-size:13px;margin:2px 0}
    .price{font-weight:700;font-size:21px} .was{text-decoration:line-through;color:#a33;margin-right:6px}
    .row{display:flex;justify-content:space-between;align-items:flex-end}
    [role=dialog]{background:#fff8e1;margin:10px 12px;padding:10px;border-radius:10px;font-size:13px}
    form{margin:10px 12px;font-size:13px}
    </style>
    """

    static let stays = """
    <!doctype html><html><head><title>Stays in Lisbon · fixture</title>\(style)</head><body>
    <header>Fixture Stays · Signed in as Ana Example · Wallet €25.00</header>
    <div role="dialog" aria-label="Cookies">We use cookies. Members save €10 on their first stay. <button>OK</button></div>
    <form><label>Max price <input value="€300"></label></form>
    <main id="results">
      <div class="card"><a href="/hotel/rio-azul?aid=123&amp;checkin=2027-03-12"><h3>Hotel Rio Azul</h3></a>
        <div class="muted">Old Town · 0.6 km from centre</div>
        <div class="muted">Scored 8.6 · Fabulous · 1,234 reviews</div>
        <div class="muted">Free cancellation · Breakfast included</div>
        <div class="row"><div class="muted">3 nights, 2 adults</div>
          <div><span class="was">€ 620</span><span class="price">€ 540</span><div class="muted">+€ 12 taxes and charges</div></div></div></div>
      <div class="card"><a href="/hotel/casa-do-mar"><h3>Casa do Mar Guesthouse</h3></a>
        <div class="muted">Riverside · 1.9 km from centre</div>
        <div class="muted">Scored 9.1 · Superb · 402 reviews</div>
        <div class="muted">Non-refundable</div>
        <div class="row"><div class="muted">3 nights, 2 adults</div><div class="price">€ 465</div></div></div>
      <div class="card"><a href="/hotel/alfama-loft"><h3>Alfama Rooftop Loft</h3></a>
        <div class="muted">Entire apartment · 1.1 km from centre</div>
        <div class="muted">Scored 8.9 · Fabulous · 87 reviews</div>
        <div class="row"><div class="muted">€130 per night</div><div class="price">€ 390 total</div></div></div>
    </main>
    <script>
      setTimeout(function () {
        var c = document.createElement('div'); c.className = 'card';
        c.innerHTML = '<a href="/hotel/colina"><h3>Hotel Colina Verde</h3></a><div class="muted">Graça · 2.4 km from centre</div>'
          + '<div class="muted">Scored 7.9 · Good · 3,410 reviews</div><div class="muted">Free cancellation</div>'
          + '<div class="row"><div class="muted">3 nights, 2 adults</div><div class="price">€ 318</div></div>';
        document.getElementById('results').appendChild(c);
      }, 1500);
    </script>
    </body></html>
    """

    static let flights = """
    <!doctype html><html><head><title>Flights London → Lisbon · fixture</title>\(style)</head><body>
    <header>Fixture Flights · Signed in as Ana Example</header>
    <main>
      <div class="card" aria-label="From 182 euros total. Nonstop flight with Atlantic Air. Leaves London Heathrow at 7:10 AM and arrives at Lisbon at 9:55 AM. Total duration 2 hr 45 min.">
        <div class="row"><div><h3>7:10 AM – 9:55 AM</h3><div class="muted">Atlantic Air · LHR–LIS</div><div class="muted">2 hr 45 min · Nonstop</div></div>
        <div class="price">€182</div></div></div>
      <div class="card" aria-label="From 254 euros total. 1 stop flight with Iberia Express. Leaves London Gatwick at 12:40 PM and arrives at Lisbon at 6:05 PM. Total duration 5 hr 25 min.">
        <div class="row"><div><h3>12:40 PM – 6:05 PM</h3><div class="muted">Iberia Express · LGW–LIS</div><div class="muted">5 hr 25 min · 1 stop</div></div>
        <div class="price">€254</div></div></div>
    </main></body></html>
    """
}
#endif
