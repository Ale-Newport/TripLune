import SwiftData
import SwiftUI

/// Renders one hydrated assistant component. Only the types the backend defines are known; anything else is skipped,
/// so the model can never make the app show arbitrary UI.
struct AIComponentView: View {
    let component: AIComponent
    @Environment(\.aiContext) private var ctx

    var body: some View {
        Group {
            if component.isPartial && component.items.isEmpty {
                AIPartialPlaceholder(component: component)
            } else {
                switch component.kind {
                case .destinationCards: DestinationCardsComponent(component: component)
                case .tripPlan: TripPlanComponent(component: component)
                case .flightComparison: FlightComparisonComponent(component: component)
                case .stayComparison: StayComparisonComponent(component: component)
                case .experienceCarousel: ExperienceCarouselComponent(component: component)
                case .placeList: PlaceListComponent(component: component)
                case .tripMap: TripMapComponent(component: component)
                case .transportOptions: TransportOptionsComponent(component: component)
                case .weather: WeatherComponent(component: component)
                case .travelAdvice: TravelAdviceComponent(component: component)
                case .changeProposal: ChangeProposalComponent(component: component)
                case .conflicts: ConflictsComponent(component: component)
                case .budgetChart: BudgetChartComponent(component: component)
                case .dayTimeline: DayTimelineComponent(component: component)
                case .priceCalendar: PriceCalendarComponent(component: component)
                case .airportComparison: AirportComparisonComponent(component: component)
                case nil: EmptyView()
                }
            }
        }
        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
    }
}

// MARK: - destination_cards

struct DestinationCardsComponent: View {
    let component: AIComponent
    @Environment(\.assistantSend) private var send
    @Environment(\.modelContext) private var context
    @Environment(AppState.self) private var appState
    @State private var saved: Set<String> = []

    private var destinations: [AIDestination] { component.items.map(AIDestination.init) }

    var body: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            if let title = component.title {
                Text(title).font(.luneTitle3).accessibilityAddTraits(.isHeader)
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 14) {
                    ForEach(destinations) { d in card(d).containerRelativeFrame(.horizontal) { w, _ in min(w * 0.86, 360) } }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .contentMargins(.horizontal, 0)
        }
    }

    private func card(_ d: AIDestination) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if let url = d.image?.url.flatMap(URL.init(string:)) { RemoteImage(url: url) } else { Lune.dusk }
                }
                .frame(height: 210)
                .frame(maxWidth: .infinity)
                .clipped()
                Lune.imageScrim
                VStack(alignment: .leading, spacing: 4) {
                    Text(d.name).font(.display(28)).foregroundStyle(.white)
                    if let country = d.country ?? d.region { Text(country).font(.subheadline.weight(.medium)).foregroundStyle(.white.opacity(0.9)) }
                }
                .padding(14)
            }
            .frame(height: 210)
            .overlay(alignment: .topTrailing) { ImageCredit(image: d.image).padding(8) }
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: Lune.Radius.l, topTrailingRadius: Lune.Radius.l, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text([d.name, d.country].compactMap { $0 }.joined(separator: ", ")))
            .accessibilityAddTraits(.isImage)

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if let km = d.distanceKm {
                        Pill(text: "\(AIFormat.distance(km: km)) away", systemImage: "location.north.line.fill", tint: Lune.lagoon)
                    }
                    if let fit = d.seasonFit {
                        Pill(text: fit ? "Good season" : "Off season", systemImage: fit ? "sun.max.fill" : "cloud.sun",
                             tint: fit ? Lune.gold : .secondary)
                    }
                }
                if let summary = d.summary {
                    Text(summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(4)
                }
                let tags = d.matchedTags.isEmpty ? d.tags : d.matchedTags
                if !tags.isEmpty { AITags(tags: tags.prefix(5).map { $0.capitalized }, tint: Lune.accent) }
                if let url = d.articleURL {
                    Link(destination: url) { Label("Wikipedia", systemImage: "book.closed").font(.caption.weight(.semibold)) }
                }
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    Button {
                        send(String(localized: "Plan a trip to \(d.name)"))
                    } label: {
                        Label("Plan this", systemImage: "sparkles").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.luneProminent)
                    Button {
                        save(d)
                    } label: {
                        Label(saved.contains(d.id) ? "Saved" : "Save", systemImage: saved.contains(d.id) ? "heart.fill" : "heart")
                    }
                    .buttonStyle(.luneQuiet)
                    .disabled(saved.contains(d.id))
                    .accessibilityLabel(saved.contains(d.id) ? Text("Saved to wishlist") : Text("Save \(d.name) to wishlist"))
                }
                .sensoryFeedback(.success, trigger: saved.count)
            }
            .padding(14)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.l, style: .continuous))
        .shadow(color: .black.opacity(0.08), radius: 14, y: 6)
    }

    private func save(_ d: AIDestination) {
        let item = WishlistItem(kind: "city", title: d.name, subtitle: d.country)
        item.countryCode = d.countryCode
        item.lat = d.lat
        item.lon = d.lon
        item.image = d.image
        item.url = d.articleURL?.absoluteString
        if let s = d.summary { item.notes = String(s.prefix(400)) }
        context.insert(item)
        context.saveQuietly()
        saved.insert(d.id)
        appState.show(String(localized: "Saved \(d.name) to your wishlist"), symbol: "heart.fill")
    }
}
