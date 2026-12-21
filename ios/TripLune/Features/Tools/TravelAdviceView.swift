import SwiftUI

/// Official foreign travel advice from GOV.UK (UK FCDO), fetched through the TripLune server and saved for offline
/// reading. Always labelled as written for British nationals, with its updated date and a link to the source.
struct TravelAdviceView: View {
    let countryCode: String

    @Environment(AppState.self) private var appState
    @State private var advice: TravelAdvice?
    @State private var loading = false
    @State private var errorText: String?
    @State private var expanded: Set<String> = ["entry-requirements"]

    private var serverReady: Bool { APIClient.shared.baseURL != nil && APIClient.shared.isSignedIn }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Lune.Space.xl) {
                if !serverReady && advice == nil {
                    serverNeeded
                } else if let advice {
                    header(advice)
                    if let entry = advice.entryRequirements { part(entry, highlighted: true) }
                    ForEach(advice.parts.filter { $0.slug != "entry-requirements" }) { p in part(p, highlighted: false) }
                    footer(advice)
                } else if loading {
                    ProgressView("Loading official advice…").frame(maxWidth: .infinity).padding(.top, 60)
                } else if let errorText {
                    EmptyStateView(symbol: "exclamationmark.shield", title: "Advice unavailable", message: LocalizedStringKey(errorText),
                                   actionTitle: "Try again") { Task { await load() } }
                }
            }
            .padding(Lune.Space.l)
        }
        .luneScreenBackground()
        .navigationTitle("Travel advice")
        .refreshable { await load() }
        .task {
            advice = TravelAdviceStore.cached(countryCode)
            await load()
        }
    }

    private var serverNeeded: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            Label("Official advice needs your TripLune server", systemImage: "server.rack").font(.luneHeadline)
            Text("TripLune fetches official travel advice through your server and saves it for offline reading. Connect and sign in from Profile.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button { appState.tab = .profile } label: { Label("Connect in Profile", systemImage: "person.crop.circle") }
                .buttonStyle(.lunePrimary)
            Text("Meanwhile, check your own government's travel advice for \(ToolsCountry.name(countryCode)).")
                .font(.caption).foregroundStyle(.secondary)
        }
        .luneCard()
    }

    private func header(_ a: TravelAdvice) -> some View {
        VStack(alignment: .leading, spacing: Lune.Space.s) {
            Pill(text: "Official — UK FCDO, written for British nationals", systemImage: "checkmark.shield.fill", tint: Lune.lagoon)
            Text("\(ToolsCountry.flag(countryCode)) \(a.country)").font(.luneTitle2)
            if let updated = a.updated {
                Text("Updated \(updated.formatted(date: .long, time: .omitted))").font(.subheadline).foregroundStyle(.secondary)
            }
            if let change = a.changeDescription?.nonBlankOrNil {
                Text(change).font(.subheadline)
            }
            ForEach(a.alertStatus ?? [], id: \.self) { status in
                Label(TravelAdviceStore.readableAlert(status), systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Lune.warning)
            }
            if let saved = a.savedAt, !Connectivity.shared.isOnline || errorText != nil {
                Label("Saved copy from \(saved.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock.arrow.circlepath")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let url = URL(string: a.url) {
                Link(destination: url) { Label("Read on GOV.UK", systemImage: "arrow.up.right.square") }
                    .font(.subheadline.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .luneCard()
    }

    private func part(_ p: TravelAdvice.Part, highlighted: Bool) -> some View {
        DisclosureGroup(isExpanded: Binding(get: { expanded.contains(p.slug) },
                                            set: { if $0 { expanded.insert(p.slug) } else { expanded.remove(p.slug) } })) {
            VStack(alignment: .leading, spacing: Lune.Space.s) {
                Text(p.text).font(.subheadline).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                if let url = URL(string: p.url) {
                    Link(destination: url) { Label("Open this section on GOV.UK", systemImage: "arrow.up.right.square") }.font(.caption.weight(.semibold))
                }
            }
            .padding(.top, Lune.Space.s)
        } label: {
            Label(p.title, systemImage: highlighted ? "person.text.rectangle.fill" : "doc.text")
                .font(.headline)
                .foregroundStyle(highlighted ? Lune.accent : .primary)
        }
        .tint(.secondary)
        .luneCard()
    }

    private func footer(_ a: TravelAdvice) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("This advice is written for British nationals. Entry rules, visas and risks can differ for your nationality — verify with the official source for your nationality before you travel.",
                  systemImage: "info.circle")
                .font(.footnote)
            if let licence = a.licence { Text(licence).font(.caption2).foregroundStyle(.secondary) }
        }
        .foregroundStyle(.secondary)
    }

    private func load() async {
        guard serverReady, Connectivity.shared.isOnline else {
            if advice == nil, serverReady { errorText = String(localized: "You're offline and there's no saved copy yet.") }
            return
        }
        loading = true
        defer { loading = false }
        do {
            advice = try await TravelAdviceStore.fetch(countryCode)
            errorText = nil
        } catch APIError.notFound {
            errorText = String(localized: "GOV.UK has no travel advice page for \(ToolsCountry.name(countryCode)).")
        } catch {
            errorText = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
