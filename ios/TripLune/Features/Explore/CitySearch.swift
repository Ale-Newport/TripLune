import MapKit
import Observation
import SwiftUI

/// City/region autocomplete backed by MapKit (works without the TripLune server).
@Observable
final class CitySearchModel: NSObject, MKLocalSearchCompleterDelegate {
    var query = "" {
        didSet { query.count >= 2 ? (completer.queryFragment = query) : (results = []) }
    }
    private(set) var results: [MKLocalSearchCompletion] = []
    private(set) var error: String?
    private let completer = MKLocalSearchCompleter()

    nonisolated struct Resolved: Sendable {
        let name: String
        let countryCode: String?
        let lat: Double
        let lon: Double
        let timezone: String?
        let subtitle: String?
    }

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address]
        completer.addressFilter = MKAddressFilter(including: [.locality, .administrativeArea, .country])
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        // MKLocalSearchCompleter calls its delegate on the main thread it was created on.
        MainActor.assumeIsolated {
            self.results = Array(self.completer.results.prefix(8))
            self.error = nil
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        let message = error.localizedDescription
        Task { @MainActor in self.error = message }
    }

    func resolve(_ completion: MKLocalSearchCompletion) async -> Resolved? {
        let request = MKLocalSearch.Request(completion: completion)
        request.resultTypes = .address
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else { return nil }
        let coordinate = item.location.coordinate
        return Resolved(name: completion.title.components(separatedBy: ",").first ?? completion.title,
                        countryCode: item.addressRepresentations?.region?.identifier ?? item.placemark.countryCode,
                        lat: coordinate.latitude, lon: coordinate.longitude, timezone: item.timeZone?.identifier,
                        subtitle: completion.subtitle)
    }
}

struct CitySearchField: View {
    @Binding var model: CitySearchModel
    var prompt: LocalizedStringKey = "Search a city"
    var onPick: (CitySearchModel.Resolved) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(prompt, text: $model.query)
                    .focused($focused)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !model.query.isEmpty {
                    Button { model.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .accessibilityLabel("Clear search")
                }
            }
            .padding(14)
            .background(.thinMaterial, in: .rect(cornerRadius: Lune.Radius.m))
            if focused && !model.results.isEmpty {
                VStack(spacing: 0) {
                    ForEach(model.results, id: \.self) { result in
                        Button {
                            Task {
                                if let resolved = await model.resolve(result) {
                                    focused = false
                                    model.query = ""
                                    onPick(resolved)
                                }
                            }
                        } label: {
                            HStack {
                                Image(systemName: "mappin.circle.fill").foregroundStyle(Lune.coral)
                                VStack(alignment: .leading) {
                                    Text(result.title).foregroundStyle(.primary)
                                    if !result.subtitle.isEmpty { Text(result.subtitle).font(.caption).foregroundStyle(.secondary) }
                                }
                                Spacer()
                            }
                            .padding(.vertical, 10).padding(.horizontal, 14)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.leading, 44)
                    }
                }
                .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.m))
                .padding(.top, 6)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .animation(.snappy, value: model.results.count)
    }
}
