import Foundation
import Observation

/// Real destination photos and summaries from Wikipedia (lead image of the article *about that place*, with its
/// Commons author/licence). Via the TripLune backend when connected, otherwise straight from Wikipedia's REST API.
/// Results are cached in memory and on disk so covers keep showing offline.
@Observable
final class DestinationInfoService {
    static let shared = DestinationInfoService()

    nonisolated struct Info: Codable, Hashable, Sendable {
        var title: String
        var summary: String?
        var url: String?
        var image: ImageInfo?
        var lat: Double?
        var lon: Double?
    }

    private(set) var cache: [String: Info] = [:]
    private var inFlight: [String: Task<Info?, Never>] = [:]
    private var misses: Set<String> = []

    private var fileURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("destinations.json")
    }

    init() {
        if let data = try? Data(contentsOf: fileURL), let stored = try? JSONDecoder().decode([String: Info].self, from: data) {
            cache = stored
        }
    }

    func cached(_ name: String) -> Info? { cache[name.lowercased()] }

    func info(for name: String) async -> Info? {
        let key = name.lowercased()
        if let hit = cache[key] { return hit }
        if misses.contains(key) || !Connectivity.shared.isOnline { return nil }
        if let task = inFlight[key] { return await task.value }
        let task = Task<Info?, Never> { await fetch(name) }
        inFlight[key] = task
        let result = await task.value
        inFlight[key] = nil
        if let result {
            cache[key] = result
            if let data = try? JSONEncoder().encode(cache) { try? data.write(to: fileURL) }
        } else {
            misses.insert(key)
        }
        return result
    }

    private func fetch(_ name: String) async -> Info? {
        let lang = Locale.current.language.languageCode?.identifier ?? "en"
        if APIClient.shared.baseURL != nil, APIClient.shared.isSignedIn,
           let json: JSON = try? await APIClient.shared.send("GET", "/v1/places/guide", query: ["name": name, "lang": lang]) {
            return Info(title: json["title"]?.string ?? name, summary: json["extract"]?.string, url: json["url"]?.string,
                        image: json["image"]?.decode(ImageInfo.self), lat: json["lat"]?.double, lon: json["lon"]?.double)
        }
        for l in Set([lang, "en"]) {
            if let info = await wikipediaSummary(name, lang: l) { return info }
            // Ambiguous names (e.g. "Banff") → best non-disambiguation match from Wikipedia search.
            if let key = await searchTitle(name, lang: l), key.replacingOccurrences(of: "_", with: " ") != name,
               let info = await wikipediaSummary(key.replacingOccurrences(of: "_", with: " "), lang: l) {
                return info
            }
        }
        return nil
    }

    private func searchTitle(_ query: String, lang: String) async -> String? {
        var c = URLComponents(string: "https://\(lang).wikipedia.org/w/rest.php/v1/search/page")!
        c.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "limit", value: "3")]
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url)
        req.setValue("TripLune-iOS/1.0 (+https://github.com/triplune)", forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONDecoder().decode(JSON.self, from: data) else { return nil }
        return json["pages"]?.array.first { !($0["description"]?.string ?? "").lowercased().contains("disambiguation") }?["key"]?.string
    }

    private func wikipediaSummary(_ name: String, lang l: String) async -> Info? {
        do {
            let title = name.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? name
            guard let url = URL(string: "https://\(l).wikipedia.org/api/rest_v1/page/summary/\(title)") else { return nil }
            var req = URLRequest(url: url)
            req.setValue("TripLune-iOS/1.0 (+https://github.com/triplune)", forHTTPHeaderField: "User-Agent")
            guard let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
                  let json = try? JSONDecoder().decode(JSON.self, from: data), json["type"]?.string != "disambiguation",
                  json["extract"]?.string != nil else { return nil }
            var image: ImageInfo?
            if let src = (json["originalimage"]?["source"] ?? json["thumbnail"]?["source"])?.string {
                let thumb = json["thumbnail"]?["source"]?.string
                image = ImageInfo(url: thumb?.replacingOccurrences(of: "/320px-", with: "/1280px-") ?? src, thumbURL: thumb,
                                  kind: "photo", subject: json["title"]?.string, attribution: "Wikimedia Commons",
                                  sourceURL: json["content_urls"]?["desktop"]?["page"]?.string)
            }
            return Info(title: json["title"]?.string ?? name, summary: json["extract"]?.string,
                        url: json["content_urls"]?["desktop"]?["page"]?.string, image: image,
                        lat: json["coordinates"]?["lat"]?.double, lon: json["coordinates"]?["lon"]?.double)
        }
    }
}
