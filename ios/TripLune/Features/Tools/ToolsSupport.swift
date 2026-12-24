import Foundation
import SwiftUI

// MARK: - Emergency numbers

nonisolated struct EmergencyNumbers: Codable, Hashable, Sendable {
    var name: String
    var general: String?
    var police: String?
    var ambulance: String?
    var fire: String?
    var touristPolice: String?
    var notes: String?

    enum CodingKeys: String, CodingKey {
        case name, general, police, ambulance, fire, notes
        case touristPolice = "tourist_police"
    }

    /// True when one number reaches every service.
    var isSingleNumber: Bool {
        guard let general else { return false }
        return [police, ambulance, fire].allSatisfy { $0 == nil || $0 == general }
    }
}

/// Bundled emergency numbers (Resources/emergency_numbers.json), with 112 for any EU country not listed.
nonisolated enum EmergencyDirectory {
    static let euMembers: Set<String> = ["AT", "BE", "BG", "HR", "CY", "CZ", "DK", "EE", "FI", "FR", "DE", "GR", "HU", "IE", "IT", "LV",
                                         "LT", "LU", "MT", "NL", "PL", "PT", "RO", "SK", "SI", "ES", "SE"]

    static let table: [String: EmergencyNumbers] = {
        guard let url = Bundle.main.url(forResource: "emergency_numbers", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return decode(data)
    }()

    static func decode(_ data: Data) -> [String: EmergencyNumbers] {
        struct File: Decodable { let countries: [String: EmergencyNumbers] }
        return (try? JSONDecoder().decode(File.self, from: data))?.countries ?? [:]
    }

    static func isEU(_ code: String?) -> Bool { code.map { euMembers.contains($0.uppercased()) } ?? false }

    static func numbers(for code: String?, in table: [String: EmergencyNumbers] = table) -> EmergencyNumbers? {
        guard let cc = code?.uppercased(), cc.count == 2 else { return nil }
        if let hit = table[cc] { return hit }
        if euMembers.contains(cc) {
            let name = Locale(identifier: "en_US").localizedString(forRegionCode: cc) ?? cc
            return EmergencyNumbers(name: name, general: "112", police: "112", ambulance: "112", fire: "112")
        }
        return nil
    }
}

// MARK: - Countries & languages

enum ToolsCountry {
    static func name(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }

    static func englishName(_ code: String) -> String {
        Locale(identifier: "en_US").localizedString(forRegionCode: code) ?? code
    }

    static func flag(_ code: String) -> String {
        code.uppercased().unicodeScalars.compactMap { UnicodeScalar(127_397 + $0.value) }.map(String.init).joined()
    }

    /// All ISO country codes, sorted by localized name.
    static var all: [String] {
        Locale.Region.isoRegions
            .map(\.identifier)
            .filter { $0.count == 2 && $0.allSatisfy(\.isLetter) }
            .sorted { name($0).localizedStandardCompare(name($1)) == .orderedAscending }
    }

    static func currency(_ code: String) -> String? {
        Locale(identifier: "en_\(code.uppercased())").currency?.identifier
    }

    /// The trip's countries in stop order (deduplicated).
    static func codes(in trip: Trip?) -> [String] {
        var seen = Set<String>()
        return (trip?.liveStops ?? []).compactMap { $0.countryCode?.uppercased() }.filter { seen.insert($0).inserted }
    }
}

nonisolated enum PhraseLanguage {
    /// The most likely language for a country, from CLDR likely-subtags ("und-PT" → "pt").
    static func language(forCountry code: String) -> Locale.Language? {
        let maximal = Locale.Language(identifier: "und-\(code.uppercased())").maximalIdentifier
        guard let lang = Locale.Language(identifier: maximal).languageCode?.identifier, lang != "und" else { return nil }
        return Locale.Language(identifier: lang)
    }

    static func displayName(_ language: Locale.Language) -> String {
        Locale.current.localizedString(forIdentifier: language.minimalIdentifier) ?? language.minimalIdentifier
    }
}

// MARK: - Official travel advice (UK FCDO via the TripLune server)

nonisolated struct TravelAdvice: Codable, Sendable {
    struct Part: Codable, Hashable, Sendable, Identifiable {
        var slug: String
        var title: String
        var text: String
        var url: String
        var id: String { slug }
    }

    var country: String
    var countrySlug: String?
    var source: String?
    var audience: String?
    var url: String
    var updatedAt: String?
    var changeDescription: String?
    var alertStatus: [String]?
    var parts: [Part]
    var licence: String?
    var savedAt: Date?

    enum CodingKeys: String, CodingKey {
        case country, source, audience, url, parts, licence, savedAt
        case countrySlug = "country_slug"
        case updatedAt = "updated_at"
        case changeDescription = "change_description"
        case alertStatus = "alert_status"
    }

    var updated: Date? { updatedAt.flatMap(ISO8601.parse) }
    var entryRequirements: Part? { parts.first { $0.slug == "entry-requirements" } }
}

enum TravelAdviceStore {
    private static func url(_ code: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("advice-\(code.uppercased()).json")
    }

    static func cached(_ code: String) -> TravelAdvice? {
        guard let data = try? Data(contentsOf: url(code)) else { return nil }
        return try? JSONDecoder.api.decode(TravelAdvice.self, from: data)
    }

    /// GET /v1/advice/{country} (server resolves the GOV.UK page by English country name). Saved for offline reading.
    static func fetch(_ code: String) async throws -> TravelAdvice {
        let name = ToolsCountry.englishName(code)
        var advice: TravelAdvice = try await APIClient.shared.send("GET", "/v1/advice/\(name)")
        advice.savedAt = .now
        if let data = try? JSONEncoder.api.encode(advice) { try? data.write(to: url(code)) }
        return advice
    }

    static func readableAlert(_ raw: String) -> String {
        let text = raw.replacingOccurrences(of: "_", with: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}

// MARK: - Small shared views

/// A tappable phone number (tel: link) with a role label.
struct ToolsCallButton: View {
    let label: LocalizedStringKey
    let number: String
    let symbol: String
    var tint: Color = Lune.danger
    var prominent = false

    var body: some View {
        let digits = number.filter { $0.isNumber || $0 == "+" }
        Group {
            if let url = URL(string: "tel:\(digits)") {
                Link(destination: url) { content }
            } else {
                content
            }
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(Text("Call \(Text(label)), \(number.map(String.init).joined(separator: " "))"))
    }

    private var content: some View {
        HStack(spacing: Lune.Space.m) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(prominent ? .white : tint)
                .frame(width: 36, height: 36)
                .background(prominent ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(tint.opacity(0.14)), in: .circle)
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(number).font(prominent ? .display(28) : .title3.weight(.bold)).monospacedDigit().foregroundStyle(.primary)
            }
            Spacer(minLength: 0)
            Image(systemName: "phone.fill").foregroundStyle(tint)
        }
        .padding(Lune.Space.m)
        .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.m, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
    }
}

/// Searchable country list.
struct ToolsCountryPicker: View {
    @Binding var selection: String?
    var suggested: [String] = []
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if query.isEmpty, !suggested.isEmpty {
                    Section("This trip") { ForEach(suggested, id: \.self) { row($0) } }
                }
                Section(query.isEmpty ? "All countries" : "Results") {
                    ForEach(ToolsCountry.all.filter { query.isEmpty || ToolsCountry.name($0).localizedCaseInsensitiveContains(query) }, id: \.self) { row($0) }
                }
            }
            .searchable(text: $query, prompt: "Country")
            .navigationTitle("Country")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func row(_ code: String) -> some View {
        Button {
            selection = code
            dismiss()
        } label: {
            HStack {
                Text(ToolsCountry.flag(code)).accessibilityHidden(true)
                Text(ToolsCountry.name(code)).foregroundStyle(.primary)
                Spacer()
                if selection == code { Image(systemName: "checkmark").foregroundStyle(Lune.accent) }
            }
        }
        .accessibilityAddTraits(selection == code ? .isSelected : [])
    }
}
