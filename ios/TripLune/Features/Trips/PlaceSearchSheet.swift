import MapKit
import SwiftUI

/// A place picked from Apple Maps search, with the extra details MapKit knows about it.
struct PickedPlace: Hashable {
    var place: PlaceRef
    var countryCode: String?
    var timeZone: String?
}

/// Search for cities, addresses and points of interest (Apple Maps). Returns a `PlaceRef` with `source:
/// "apple_maps"` plus the ISO country code; `onPickPlace` also receives the time zone.
struct PlaceSearchSheet: View {
    var near: PlaceRef?
    var prompt: LocalizedStringKey
    private let onPickPlace: (PickedPlace) -> Void

    init(near: PlaceRef? = nil, onPick: @escaping (PlaceRef, String?) -> Void) {
        self.near = near
        self.prompt = "Cities, places, addresses"
        self.onPickPlace = { onPick($0.place, $0.countryCode) }
    }

    init(near: PlaceRef? = nil, prompt: LocalizedStringKey = "Cities, places, addresses",
         onPickPlace: @escaping (PickedPlace) -> Void) {
        self.near = near
        self.prompt = prompt
        self.onPickPlace = onPickPlace
    }

    @Environment(\.dismiss) private var dismiss
    @State private var completer = PlaceCompleter()
    @State private var query = ""
    @State private var resolving: String?
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Lune.warning)
                        .font(.subheadline)
                }
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section {
                        Label("Type a city, a neighbourhood, a museum, a restaurant or an address.", systemImage: "magnifyingglass")
                            .foregroundStyle(.secondary)
                            .font(.subheadline)
                    }
                } else if completer.results.isEmpty, !completer.isSearching {
                    ContentUnavailableView.search(text: query)
                }
                ForEach(completer.results) { result in
                    Button {
                        Task { await pick(result) }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: result.symbol)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(Lune.accent.gradient, in: .rect(cornerRadius: 10, style: .continuous))
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(result.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                                if !result.subtitle.isEmpty {
                                    Text(result.subtitle).font(.subheadline).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                            if resolving == result.id { ProgressView() }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(resolving != nil)
                    .accessibilityElement(children: .combine)
                }
                if !completer.results.isEmpty {
                    Text("Search by Apple Maps").font(.caption2).foregroundStyle(.tertiary)
                        .listRowBackground(Color.clear)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text(prompt))
            .onChange(of: query) { _, q in
                errorText = nil
                completer.update(query: q)
            }
            .navigationTitle("Find a place")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
            }
            .onAppear { completer.configure(near: near) }
        }
    }

    private func pick(_ result: PlaceCompleter.Result) async {
        resolving = result.id
        defer { resolving = nil }
        if !Connectivity.shared.isOnline {
            errorText = String(localized: "Place search needs a connection.")
            return
        }
        do {
            let picked = try await completer.resolve(result)
            UISelectionFeedbackGenerator().selectionChanged()
            onPickPlace(picked)
            dismiss()
        } catch {
            errorText = String(localized: "Couldn't load that place. Try again.")
        }
    }
}

/// Wraps `MKLocalSearchCompleter` for SwiftUI.
@Observable
final class PlaceCompleter: NSObject, MKLocalSearchCompleterDelegate {
    struct Result: Identifiable, Hashable {
        let id: String
        let title: String
        let subtitle: String
        let symbol: String
        let completion: MKLocalSearchCompletion
    }

    private(set) var results: [Result] = []
    private(set) var isSearching = false
    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest, .physicalFeature]
    }

    func configure(near: PlaceRef?) {
        if let c = TripsUI.coordinate(near) {
            completer.region = MKCoordinateRegion(center: c, latitudinalMeters: 60_000, longitudinalMeters: 60_000)
        }
    }

    func update(query: String) {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            completer.cancel()
            results = []
            isSearching = false
        } else {
            isSearching = true
            completer.queryFragment = q
        }
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        nonisolated(unsafe) let completions = completer.results
        if Thread.isMainThread {
            MainActor.assumeIsolated { apply(completions) }
        } else {
            Task { @MainActor in self.apply(completions) }
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in
            self.results = []
            self.isSearching = false
        }
    }

    private func apply(_ completions: [MKLocalSearchCompletion]) {
        results = completions.prefix(25).enumerated().map { i, c in
            Result(id: "\(i)|\(c.title)|\(c.subtitle)", title: c.title, subtitle: c.subtitle,
                   symbol: c.subtitle.isEmpty ? "globe.europe.africa.fill" : "mappin.and.ellipse", completion: c)
        }
        isSearching = false
    }

    func resolve(_ result: Result) async throws -> PickedPlace {
        let response = try await MKLocalSearch(request: MKLocalSearch.Request(completion: result.completion)).start()
        guard let item = response.mapItems.first else { throw APIError.notFound }
        return PlaceSearchMapping.picked(from: item, fallbackName: result.title, fallbackAddress: result.subtitle)
    }
}

enum PlaceSearchMapping {
    static func picked(from item: MKMapItem, fallbackName: String, fallbackAddress: String?) -> PickedPlace {
        let coordinate = item.location.coordinate
        let address = item.address?.shortAddress ?? item.address?.fullAddress ?? fallbackAddress
        let place = PlaceRef(name: item.name ?? fallbackName, address: address?.isEmpty == true ? nil : address,
                             lat: coordinate.latitude, lon: coordinate.longitude, source: "apple_maps",
                             sourceID: item.identifier?.rawValue, website: item.url?.absoluteString)
        return PickedPlace(place: place, countryCode: item.addressRepresentations?.region?.identifier,
                           timeZone: item.timeZone?.identifier)
    }

    /// Time zone and country for a coordinate (used when a place came without them, e.g. from a prefill).
    static func details(lat: Double, lon: Double) async -> (timeZone: String?, countryCode: String?) {
        guard let request = MKReverseGeocodingRequest(location: CLLocation(latitude: lat, longitude: lon)),
              let item = try? await request.mapItems.first else { return (nil, nil) }
        return (item.timeZone?.identifier, item.addressRepresentations?.region?.identifier)
    }
}
