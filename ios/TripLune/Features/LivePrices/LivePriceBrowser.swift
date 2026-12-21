import SwiftUI
import WebKit

// "Check live prices": the provider's own search page opens inside TripLune. When the results appear (or when the user
// taps "Read prices"), the prices on screen are read into comparable, time-stamped offers that can be added to a trip.
//
// What this is not: no background or server-side fetching, no automated clicking or form filling, no hidden pages,
// nothing done about CAPTCHAs or sign-in walls (the user handles those like in Safari). Only the result cards that
// contain a price are read — never headers, account menus or form fields — and only while the user has the page open.

/// What to open and the search it represents.
nonisolated struct LivePriceRequest: Identifiable, Hashable, Sendable {
    let url: URL
    /// flight · stay · experience · transport
    let category: String
    let siteName: String
    var query: [String: JSON] = [:]
    var tripID: UUID?
    /// DEBUG fixtures only: page content loaded with `url` as its base URL instead of fetching `url`.
    var html: String?
    var id: String { url.absoluteString }

    init(url: URL, category: String, siteName: String, query: [String: JSON] = [:], tripID: UUID? = nil) {
        self.url = url
        self.category = category
        self.siteName = siteName
        self.query = query
        self.tripID = tripID
    }

    /// From a search link or priced offer: same dates and party as the TripLune search.
    init(url: URL, category: String? = nil, siteName: String? = nil, offer: AIOffer, tripID: UUID? = nil) {
        var query = offer.searchQuery
        if query["checkin"] == nil, let a = offer.checkIn { query["checkin"] = .string(a) }
        if query["checkout"] == nil, let b = offer.checkOut { query["checkout"] = .string(b) }
        if query["adults"] == nil, let n = offer.json["party_size"]?.int { query["adults"] = .number(Double(n)) }
        if query["city"] == nil, let city = offer.data["city"]?.string { query["city"] = .string(city) }
        self.init(url: url, category: category ?? offer.category ?? "stay",
                  siteName: siteName ?? offer.providerName ?? url.host() ?? "", query: query, tripID: tripID)
    }

    static func supports(_ offer: AIOffer) -> Bool {
        guard let url = offer.url, url.scheme == "https" else { return false }
        return ["flight", "stay", "experience", "transport"].contains(offer.category ?? "")
    }
}

@Observable
final class LivePriceReader: NSObject, WKNavigationDelegate {
    enum Phase: Equatable {
        case loading, waiting, reading, found, nothing
        case failed(String)
    }

    let request: LivePriceRequest
    let webView: WKWebView
    var phase: Phase = .loading
    var offers: [AIOffer] = []
    var notes: [String] = []
    var checkedAt: Date?
    var host: String
    var canGoBack = false
    private var autoTask: Task<Void, Never>?
    private var autoReadDone = false

    init(request: LivePriceRequest) {
        self.request = request
        host = request.url.host() ?? request.siteName
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()  // the user's cookie choices and sign-ins on these sites persist, like a browser
        webView = WKWebView(frame: .zero, configuration: config)
        webView.allowsBackForwardNavigationGestures = true
        super.init()
        webView.navigationDelegate = self
        if let html = request.html {
            webView.loadHTMLString(html, baseURL: request.url)
        } else {
            webView.load(URLRequest(url: request.url))
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        if phase != .found { phase = .loading }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        canGoBack = webView.canGoBack
        host = webView.url?.host() ?? host
        if !autoReadDone { scheduleAutoRead() } else if phase == .loading { phase = .found }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        if (error as NSError).code != NSURLErrorCancelled { phase = .failed(error.localizedDescription) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        if (error as NSError).code != NSURLErrorCancelled { phase = .failed(error.localizedDescription) }
    }

    /// Many result pages fill in after the page "finishes" loading: look a few times, then wait for the user.
    private func scheduleAutoRead() {
        autoTask?.cancel()
        phase = .waiting
        autoTask = Task { [weak self] in
            for delay in [2.5, 3.5, 5.0] {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled else { return }
                if await self.read(auto: true) > 0 {
                    self.autoReadDone = true
                    return
                }
            }
            if let self, self.phase == .waiting { self.phase = .nothing }
        }
    }

    func stopAutoRead() { autoTask?.cancel() }

    /// Reads the visible result cards and turns them into offers. Returns how many were found.
    @discardableResult
    func read(auto: Bool = false) async -> Int {
        if !auto { autoTask?.cancel() }
        phase = .reading
        do {
            let raw = try await webView.callAsyncJavaScript(LivePriceScript.source, arguments: [:], in: nil,
                                                            contentWorld: .defaultClient)
            guard let text = raw as? String, let page = try? JSONDecoder().decode(JSON.self, from: Data(text.utf8)) else {
                phase = auto ? .waiting : .nothing
                return 0
            }
            let items = page["items"]?.array ?? []
            guard !items.isEmpty else {
                phase = auto ? .waiting : .nothing
                return 0
            }
            let result = try await AssistantAPI.capturePrices(
                url: page["url"]?.string ?? request.url.absoluteString, category: request.category, query: request.query,
                tripID: request.tripID, pageTitle: page["title"]?.string, items: items)
            let artifacts = result["artifacts"]?.object ?? [:]
            let found = (result["refs"]?.array ?? []).compactMap { $0.string.flatMap { artifacts[$0] } }.map(AIOffer.init)
            notes = result["notes"]?.strings ?? []
            if !found.isEmpty {
                offers = found
                checkedAt = result["checked_at"]?.date ?? .now
                phase = .found
            } else {
                phase = auto ? .waiting : .nothing
            }
            return found.count
        } catch {
            phase = .failed(error.localizedDescription)
            return 0
        }
    }
}

/// Hosts the reader's web view.
private struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct LivePriceBrowser: View {
    let request: LivePriceRequest
    @State private var reader: LivePriceReader?
    @State private var showResults = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        NavigationStack {
            Group {
                if let reader {
                    WebViewHost(webView: reader.webView).ignoresSafeArea(edges: .bottom)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(request.siteName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        if reader?.canGoBack == true {
                            Button("Back", systemImage: "chevron.backward") { reader?.webView.goBack() }
                        }
                        Button("Reload", systemImage: "arrow.clockwise") { reader?.webView.reload() }
                        Button("Open in Safari", systemImage: "safari") {
                            openURL(reader?.webView.url ?? request.url)
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let reader { statusBar(reader) }
            }
        }
        .onAppear {
            if reader == nil { reader = LivePriceReader(request: request) }
        }
        .onDisappear { reader?.stopAutoRead() }
        .onChange(of: reader?.checkedAt) { _, new in
            if new != nil { showResults = true }
        }
        .sheet(isPresented: $showResults) {
            if let reader {
                LivePriceResults(reader: reader)
                    .presentationDetents([.fraction(0.45), .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.45)))
            }
        }
    }

    private func statusBar(_ reader: LivePriceReader) -> some View {
        HStack(spacing: 12) {
            Group {
                switch reader.phase {
                case .loading, .waiting, .reading: ProgressView().controlSize(.small)
                case .found: Image(systemName: "eye.fill").foregroundStyle(Lune.lagoon)
                case .nothing: Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Lune.warning)
                }
            }
            .frame(width: 22)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(statusTitle(reader)).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(statusDetail(reader)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if reader.phase == .found {
                Button("Show") { showResults = true }
                    .buttonStyle(.glass)
            }
            Button {
                Task { await reader.read() }
            } label: {
                Label("Read prices", systemImage: "text.viewfinder")
            }
            .buttonStyle(.glassProminent)
            .disabled(reader.phase == .reading)
            .accessibilityHint(Text("Reads the prices shown on this page into TripLune"))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .luneGlass(radius: 26)
        .padding(.horizontal, 12).padding(.bottom, 6)
        .animation(.snappy, value: reader.phase)
    }

    private func statusTitle(_ reader: LivePriceReader) -> String {
        switch reader.phase {
        case .loading: String(localized: "Opening \(request.siteName)…")
        case .waiting: String(localized: "Waiting for results…")
        case .reading: String(localized: "Reading prices…")
        case .found: Plural.pricesFound(reader.offers.count)
        case .nothing: String(localized: "No prices read yet")
        case .failed: String(localized: "Couldn't read this page")
        }
    }

    private func statusDetail(_ reader: LivePriceReader) -> String {
        switch reader.phase {
        case .found:
            reader.checkedAt.map { String(localized: "As shown at \($0.formatted(date: .omitted, time: .shortened))") } ?? ""
        case .nothing:
            String(localized: "When results appear, tap Read prices. Scroll to read more.")
        case .failed(let message):
            message
        default:
            String(localized: "Only the prices on this page are read, and only while it's open.")
        }
    }
}

/// The prices read from the page, as TripLune cards (add to trip / continue on the site).
struct LivePriceResults: View {
    let reader: LivePriceReader
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(reader.notes, id: \.self) { note in
                        Label(note, systemImage: "eye").font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(reader.offers) { offer in
                        switch offer.category {
                        case "flight": FlightOfferCard(offer: offer)
                        case "stay": StayOfferCard(offer: offer)
                        case "experience": ExperienceCard(offer: offer)
                        default: CapturedOfferRow(offer: offer)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle(String(localized: "\(reader.offers.count) on \(reader.request.siteName)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

/// Trains, buses and anything without a dedicated card.
struct CapturedOfferRow: View {
    let offer: AIOffer

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(offer.title).font(.headline).lineLimit(2)
                    if let m = offer.durationMinutes {
                        Label(AIFormat.duration(m), systemImage: "clock").font(.caption).foregroundStyle(.secondary)
                    }
                    if let changes = offer.data["changes"]?.int {
                        Text(changes == 0 ? String(localized: "Direct") : String(localized: "\(changes) changes"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                AIPrice(amount: offer.priceTotal, currency: offer.currency,
                        basis: offer.priceBasis == "as_shown" ? String(localized: "as shown on site") : nil, font: .headline)
            }
            AIProvenance(provider: offer.providerName, verification: offer.verification, freshness: offer.freshness,
                         checkedAt: offer.checkedAt)
            OfferActionButtons(offer: offer)
        }
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground).opacity(0.6), in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
    }
}
