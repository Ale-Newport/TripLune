import SwiftUI

// MARK: - Images

/// Remote photo with shimmer placeholder. Real photos show their attribution; illustrations are labelled as such so
/// they are never mistaken for real photographs.
extension View {
    /// Fill this view's frame with a remote image without letting the image affect layout.
    func imageFill(_ url: URL?, fallback: some View = Lune.dusk.opacity(0.35)) -> some View {
        self.overlay {
            if let url { RemoteImage(url: url) } else { fallback }
        }
        .clipped()
    }
}

struct RemoteImage: View {
    let url: URL?
    var contentMode: ContentMode = .fill
    var fallbackSymbol: String = "photo"

    var body: some View {
        // Layout-neutral: takes exactly the space it's offered (an aspect-fill photo must never widen its parent).
        Color.clear.overlay { image }.clipped()
    }

    private var image: some View {
        AsyncImage(url: url, transaction: Transaction(animation: .easeOut(duration: 0.3))) { phase in
            switch phase {
            case .success(let image):
                image.resizable().aspectRatio(contentMode: contentMode)
            case .failure:
                ZStack {
                    Lune.dusk.opacity(0.35)
                    Image(systemName: fallbackSymbol).font(.title).foregroundStyle(.white.opacity(0.8))
                }
            default:
                Rectangle().fill(.quaternary).shimmering()
            }
        }
        .accessibilityHidden(true)
    }
}

/// Local photo that fills its frame without affecting layout.
struct FillImage: View {
    let image: UIImage
    var body: some View {
        Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped().accessibilityHidden(true)
    }
}

struct ImageCredit: View {
    let image: ImageInfo?
    var body: some View {
        if let image, let label = image.creditLine {
            Group {
                if let link = image.sourceURL.flatMap(URL.init(string:)) {
                    Link(destination: link) { Text(label) }
                } else {
                    Text(label)
                }
            }
            .font(.caption2)
            .foregroundStyle(.white.opacity(0.85))
            .lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(.black.opacity(0.35), in: .capsule)
            .accessibilityLabel(Text("Image credit: \(label)"))
        }
    }
}

/// Large immersive header used by destinations, trips and stops.
struct HeroHeader<Overlay: View>: View {
    let image: ImageInfo?
    var height: CGFloat = 320
    var fallbackGradient: LinearGradient = Lune.dusk
    @ViewBuilder var overlay: Overlay

    var body: some View {
        // The image lives in an overlay of a fixed-size container so an aspect-fill photo can never widen the layout.
        Color.clear
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .overlay {
                if let url = image?.url.flatMap(URL.init(string:)) {
                    RemoteImage(url: url)
                } else {
                    fallbackGradient
                }
            }
            .clipped()
            .overlay { Lune.imageScrim }
            .overlay(alignment: .bottomLeading) { overlay.padding(Lune.Space.l) }
        .overlay(alignment: .topTrailing) { ImageCredit(image: image).padding(8).padding(.top, 50) }
    }
}

// MARK: - Badges

struct VerificationBadge: View {
    let verification: Verification
    var freshness: String? = nil
    var checkedAt: Date? = nil

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: verification.symbol)
        }
        .font(.caption2.weight(.semibold))
        .padding(.horizontal, 8).padding(.vertical, 4)
        .foregroundStyle(color)
        .background(color.opacity(0.14), in: .capsule)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(text))
        .accessibilityValue(checkedAt.map { Text("checked \($0.formatted(.relative(presentation: .named)))") } ?? Text(""))
    }

    private var stale: Bool { freshness == "stale" || freshness == "expired" }
    private var color: Color { stale ? Lune.warning : verification.color }
    private var text: LocalizedStringKey {
        if freshness == "expired" { return "Expired" }
        if stale { return "Needs re-check" }
        return verification.label
    }
}

/// Badge for a server-built evidence level ("Price checked", "Reported price", "Seen on site", "Expired"…).
struct EvidenceBadge: View {
    let level: EvidenceLevel

    var body: some View {
        Label { Text(level.label) } icon: { Image(systemName: level.symbol) }
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .foregroundStyle(level.color)
            .background(level.color.opacity(0.14), in: .capsule)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(level.label))
    }
}

struct Pill: View {
    let text: LocalizedStringKey
    var systemImage: String? = nil
    var tint: Color = .secondary
    var filled = false

    var body: some View {
        HStack(spacing: 4) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text).lineLimit(1)
        }
        .fixedSize()
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 10).padding(.vertical, 5)
        .foregroundStyle(filled ? .white : tint)
        .background(filled ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(0.13)), in: .capsule)
    }
}

struct CategoryIcon: View {
    let kind: EventKind
    var size: CGFloat = 36
    var body: some View {
        Image(systemName: kind.symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(kind.color, in: .rect(cornerRadius: size * 0.32, style: .continuous))  // solid: a gradient would drop contrast at the top
            .accessibilityHidden(true)
    }
}

struct StatusBadge: View {
    let status: BookingStatus
    var body: some View {
        Pill(text: status.label, systemImage: status.symbol, tint: status.color)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Status"))
            .accessibilityValue(Text(status.label))
    }
}

struct PriceText: View {
    let amount: Double?
    let currency: String?
    var basis: LocalizedStringKey? = nil
    var font: Font = .headline

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if let amount, let currency {
                Text(amount, format: .currency(code: currency).precision(.fractionLength(amount.rounded() == amount ? 0 : 2)))
                    .font(font).monospacedDigit()
            } else {
                Text("Price unknown").font(.subheadline).foregroundStyle(.secondary)
            }
            if let basis { Text(basis).font(.caption2).foregroundStyle(.secondary) }
        }
    }
}

// MARK: - Layout helpers

struct SectionHeader: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey? = nil
    var action: (title: LocalizedStringKey, run: () -> Void)? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.luneTitle3)
                if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer()
            if let action {
                Button(action: action.run) { Text(action.title).font(.subheadline.weight(.semibold)) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    var actionTitle: LocalizedStringKey? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.luneProminent)
            }
        }
    }
}

/// Wrapping layout for chips/tags.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                x = 0; y += rowHeight + spacing; rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(maxX, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX; y += rowHeight + spacing; rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Selectable chip used across onboarding, filters and preferences.
struct ChoiceChip: View {
    let title: LocalizedStringKey
    var symbol: String? = nil
    let isOn: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 6) {
                if let symbol { Image(systemName: symbol) }
                Text(title)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 14).padding(.vertical, 9)
            .foregroundStyle(isOn ? .white : .primary)
            .background(isOn ? AnyShapeStyle(Lune.accent.gradient) : AnyShapeStyle(.thinMaterial), in: .capsule)
            .overlay(Capsule().strokeBorder(isOn ? .clear : Color.primary.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: isOn)
        .accessibilityAddTraits(isOn ? [.isSelected, .isButton] : .isButton)
    }
}

struct StatTile: View {
    let value: String
    let label: LocalizedStringKey
    var symbol: String
    var tint: Color = Lune.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).font(.title3).foregroundStyle(tint)
            Text(value).font(.display(26)).monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Loading

struct Shimmer: ViewModifier {
    @State private var phase: CGFloat = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            if !reduceMotion {
                GeometryReader { geo in
                    LinearGradient(colors: [.clear, .white.opacity(0.35), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: geo.size.width * 0.6)
                        .offset(x: phase * geo.size.width * 1.6)
                }
                .mask(content)
                .onAppear {
                    withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1 }
                }
            }
        }
    }
}

extension View {
    func shimmering() -> some View { modifier(Shimmer()) }
}

/// Live list of research steps streamed from the backend (or the on-device orchestrator).
struct ResearchProgressView: View {
    let steps: [ProgressStep]
    var progress: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let progress {
                ProgressView(value: progress).tint(Lune.accent)
            }
            ForEach(steps.suffix(6)) { step in
                HStack(spacing: 10) {
                    Group {
                        switch step.state {
                        case .running: ProgressView().controlSize(.small)
                        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(Lune.lagoon)
                        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Lune.warning)
                        }
                    }
                    .frame(width: 20)
                    Text(step.label).font(.subheadline)
                        .foregroundStyle(step.state == .running ? .primary : .secondary)
                    Spacer()
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: steps)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text("Research progress"))
    }
}

struct ProgressStep: Identifiable, Equatable, Sendable {
    enum State: Sendable { case running, done, failed }
    let id: String
    var label: String
    var state: State
}

// MARK: - Weather

enum WeatherSymbol {
    /// WMO weather code → SF Symbol.
    static func name(for code: Int?, isDay: Bool = true) -> String {
        switch code ?? -1 {
        case 0: return isDay ? "sun.max.fill" : "moon.stars.fill"
        case 1, 2: return isDay ? "cloud.sun.fill" : "cloud.moon.fill"
        case 3: return "cloud.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51, 53, 55, 56, 57: return "cloud.drizzle.fill"
        case 61, 63, 80, 81: return "cloud.rain.fill"
        case 65, 82, 66, 67: return "cloud.heavyrain.fill"
        case 71, 73, 75, 77, 85, 86: return "cloud.snow.fill"
        case 95, 96, 99: return "cloud.bolt.rain.fill"
        default: return "thermometer.medium"
        }
    }
}

struct CountdownView: View {
    let target: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: context.date),
                                                       to: Calendar.current.startOfDay(for: target)).day ?? 0
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(max(days, 0))").font(.display(44)).monospacedDigit().contentTransition(.numericText())
                Text(days == 1 ? "day to go" : "days to go").font(.subheadline.weight(.semibold))
            }
            .accessibilityElement(children: .combine)
        }
    }
}
