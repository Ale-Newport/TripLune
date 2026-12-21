import SwiftUI

/// Developer Studio: provider tiers, health, quotas and recent agent runs from the backend (`/v1/studio/*`).
/// Shows no keys, tokens, passenger or payment data — the server never sends them.
struct DeveloperStudioView: View {
    @State private var providers: [JSON] = []
    @State private var tiers: [String: String] = [:]
    @State private var runs: JSON?
    @State private var error: String?
    @State private var loading = false

    var body: some View {
        List {
            if let error {
                Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Lune.warning) }
            }
            ForEach(groupedTiers, id: \.self) { tier in
                Section {
                    ForEach(providers.filter { ($0["tier"]?.int ?? 9) == tier }, id: \.self) { ProviderRow(p: $0) }
                } header: {
                    Text(tier == 9 ? String(localized: "Other") : "\(tier) · \(tiers[String(tier)] ?? "")")
                }
            }
            if let runs {
                Section("Agent runs · last 7 days") {
                    let counts = runs["status_counts"]?.object ?? [:]
                    LabeledContent("Finished", value: "\((counts["succeeded"]?.int ?? 0) + (counts["partial"]?.int ?? 0))")
                    LabeledContent("Failed", value: "\(counts["failed"]?.int ?? 0)")
                    let attempts = runs["booking_attempts"]?.object ?? [:]
                    LabeledContent("Bookings uncertain", value: "\(attempts["uncertain"]?.int ?? 0)")
                    ForEach(runs["runs"]?.array ?? [], id: \.self) { run in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(run["kind"]?.string ?? "run").font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(run["status"]?.string ?? "").font(.caption.weight(.semibold))
                                    .foregroundStyle(run["status"]?.string == "failed" ? Lune.danger : Lune.success)
                            }
                            if let d = run["duration_s"]?.number { Text("\(d, format: .number.precision(.fractionLength(1))) s").font(.caption).foregroundStyle(.secondary) }
                            let errors = (run["errors"]?.array ?? []).compactMap { $0["provider"]?.string }
                            if !errors.isEmpty { Text("Provider errors: \(errors.joined(separator: ", "))").font(.caption).foregroundStyle(Lune.warning) }
                        }
                    }
                }
            }
        }
        .overlay { if loading && providers.isEmpty { ProgressView() } }
        .navigationTitle("Developer Studio")
        .refreshable { await load() }
        .task { await load() }
    }

    private var groupedTiers: [Int] { Array(Set(providers.map { $0["tier"]?.int ?? 9 })).sorted() }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let p: JSON = try await APIClient.shared.send("GET", "/v1/studio/providers")
            providers = p["providers"]?.array ?? []
            tiers = (p["tiers"]?.object ?? [:]).compactMapValues(\.string)
            runs = try await APIClient.shared.send("GET", "/v1/studio/runs")
            error = nil
        } catch {
            self.error = error.localizedDescription
        }
    }
}

private struct ProviderRow: View {
    let p: JSON
    var body: some View {
        let health = p["health"] ?? .null
        let state = health["state"]?.string ?? "unknown"
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Circle().fill(color(state)).frame(width: 9, height: 9)
                Text(p["label"]?.string ?? p["name"]?.string ?? "").font(.subheadline.weight(.semibold))
                Spacer()
                Text(p["configured"]?.bool == true ? "Configured" : "Not configured").font(.caption2.weight(.semibold))
                    .foregroundStyle(p["configured"]?.bool == true ? Lune.success : .secondary)
            }
            Text("\(state.replacingOccurrences(of: "_", with: " ")) · \(health["calls"]?.int ?? 0) calls · \(health["failures"]?.int ?? 0) failures")
                .font(.caption).foregroundStyle(.secondary)
            if let quota = health["quota"], let limit = quota["limit"]?.int {
                let used = quota["used"]?.int ?? 0
                ProgressView(value: Double(min(used, limit)), total: Double(limit)) {
                    Text("Quota \(used) of \(limit) (\(quota["period"]?.string ?? ""))").font(.caption2)
                }
                .tint(used > limit * 8 / 10 ? Lune.warning : Lune.accent)
            }
            if let err = health["last_error"]?.string, !err.isEmpty {
                Text(err).font(.caption2).foregroundStyle(Lune.danger).lineLimit(2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func color(_ state: String) -> Color {
        switch state {
        case "healthy": Lune.success
        case "degraded", "rate_limited": Lune.warning
        case "down", "blocked", "access_denied": Lune.danger
        default: Lune.hairline
        }
    }
}
