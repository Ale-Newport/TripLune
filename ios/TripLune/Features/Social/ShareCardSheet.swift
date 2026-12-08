import MapKit
import PhotosUI
import SwiftData
import SwiftUI

/// Shareable trip cards rendered to real PNGs (countdown poster, route card, 9:16 story, trip pass), plus private
/// web links with privacy filters. Nothing is shared until the user taps Share.
struct ShareCardSheet: View {
    let trip: Trip
    @Environment(\.dismiss) private var dismiss
    @State private var style: ShareCardStyle = .countdown
    @State private var hue: Double = 0.7
    @State private var background: ShareCardBackground = .color
    @State private var hideDates = false
    @State private var hideTravelers = true
    @State private var pickerItem: PhotosPickerItem?
    @State private var pickedImage: UIImage?
    @State private var coverImage: UIImage?
    @State private var coverCredit: String?
    @State private var map: ShareCardMap?
    @State private var rendered: KeepsakeRenderer.Rendered?
    @State private var saveState: MemorySaveState = .idle
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Lune.Space.xl) {
                    preview
                    stylePicker
                    customisation
                    exportButtons
                    Divider()
                    ShareLinksSection(trip: trip)
                }
                .padding(Lune.Space.l)
            }
            .luneScreenBackground()
            .navigationTitle("Share")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                guard !loaded else { return }
                loaded = true
                hue = trip.themeHue
                await loadCover()
                if coverImage != nil { background = .cover }
                map = await ShareCardMap.make(trip: trip)
            }
            .task(id: renderKey) {
                // Debounce while the hue slider moves; the live preview above updates instantly.
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                render()
            }
            .onChange(of: pickerItem) { _, item in
                Task {
                    guard let item, let data = try? await item.loadTransferable(type: Data.self),
                          let jpeg = MemoryPhotoSource.thumbnailJPEG(data, maxPixel: 2200), let img = UIImage(data: jpeg) else { return }
                    pickedImage = img
                    background = .photo
                }
            }
        }
    }

    // MARK: Sections

    private var preview: some View {
        let size = style.size
        return Color.clear
            .aspectRatio(size.width / size.height, contentMode: .fit)
            .frame(maxHeight: style == .story ? 520 : 440)
            .overlay {
                GeometryReader { geo in
                    ShareCardView(style: style, data: cardData)
                        .frame(width: size.width, height: size.height)
                        .scaleEffect(geo.size.width / size.width, anchor: .topLeading)
                }
            }
            .clipShape(.rect(cornerRadius: Lune.Radius.m, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 20, y: 10)
            .frame(maxWidth: .infinity)
            .animation(.spring(duration: 0.35), value: style)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("\(String(localized: style.label)) card preview for \(trip.title)"))
    }

    private var stylePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ShareCardStyle.allCases) { s in
                    ChoiceChip(title: LocalizedStringKey(String(localized: s.label)), symbol: s.symbol, isOn: style == s) { style = s }
                }
            }
        }
        .scrollClipDisabled()
    }

    private var customisation: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            Text("Colour").font(.subheadline.weight(.semibold))
            Slider(value: $hue, in: 0...1) { Text("Hue") }
                .tint(Lune.tripColor(hue: hue))
                .background(
                    LinearGradient(colors: stride(from: 0.0, through: 1.0, by: 0.1).map { Lune.tripColor(hue: $0) },
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(height: 6).clipShape(.capsule)
                )
                .accessibilityValue(Text("Hue \(Int(hue * 360)) degrees"))
            Text("Background").font(.subheadline.weight(.semibold))
            FlowLayout(spacing: 8) {
                ChoiceChip(title: "Colour", symbol: "paintpalette.fill", isOn: background == .color) { background = .color }
                if coverImage != nil {
                    ChoiceChip(title: "Trip photo", symbol: "photo.fill", isOn: background == .cover) { background = .cover }
                }
                if pickedImage != nil {
                    ChoiceChip(title: "My photo", symbol: "person.crop.square", isOn: background == .photo) { background = .photo }
                }
                let hasPicked = pickedImage != nil
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Label(hasPicked ? "Change" : "Choose photo…", systemImage: "photo.badge.plus")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(.thinMaterial, in: .capsule)
                }
                .buttonStyle(.plain)
            }
            Toggle("Hide dates", isOn: $hideDates)
            Toggle("Hide travellers", isOn: $hideTravelers)
            Text("Cards only show city names — never addresses or bookings.").font(.caption).foregroundStyle(.secondary)
        }
        .luneCard()
    }

    private var exportButtons: some View {
        HStack(spacing: Lune.Space.m) {
            if let rendered {
                ShareLink(item: rendered.url, preview: SharePreview(Text(trip.title), image: Image(uiImage: rendered.image))) {
                    Label("Share image", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                MemorySaveButton(state: $saveState) { try await MemoryLibrarySaver.saveImage(rendered.png) }
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 44)
            }
        }
    }

    // MARK: Data

    private var renderKey: String {
        "\(style.rawValue)-\(Int(hue * 100))-\(background.rawValue)-\(hideDates)-\(hideTravelers)-\(pickedImage?.hash ?? 0)-\(coverImage?.hash ?? 0)-\(map != nil)"
    }

    private var cardData: ShareCardData {
        let image: UIImage? = switch background {
        case .color: nil
        case .cover: coverImage
        case .photo: pickedImage ?? coverImage
        }
        return ShareCardData(
            title: trip.title, start: trip.startDate, end: trip.endDate, phase: trip.phase(), stops: trip.liveStops.map(\.name),
            countryCodes: trip.liveStops.compactMap(\.countryCode), origin: trip.originName,
            travelers: trip.liveTravelers.map { "\($0.emoji) \($0.name)" }, nights: trip.nights, hue: hue, image: image,
            credit: background == .cover && image != nil ? coverCredit : nil, map: map, hideDates: hideDates, hideTravelers: hideTravelers)
    }

    private func render() {
        saveState = .idle
        rendered = KeepsakeRenderer.render(ShareCardView(style: style, data: cardData), size: style.size,
                                           filename: "\(KeepsakeRenderer.safeName(trip.title))-\(style.rawValue).png")
    }

    private func loadCover() async {
        if let data = trip.coverImageData, let img = UIImage(data: data) {
            coverImage = img
            coverCredit = trip.cover?.creditLine
            return
        }
        let info = trip.cover ?? trip.liveStops.first?.image
        guard let info, info.kind != "illustration", let url = info.url.flatMap(URL.init(string:)) else { return }
        if let (data, _) = try? await URLSession.shared.data(from: url), let img = UIImage(data: data) {
            coverImage = img
            coverCredit = info.creditLine
        }
    }
}

enum ShareCardStyle: String, CaseIterable, Identifiable {
    case countdown, route, story, ticket
    var id: String { rawValue }
    var label: LocalizedStringResource {
        switch self { case .countdown: "Countdown"; case .route: "Route"; case .story: "Story"; case .ticket: "Trip pass" }
    }
    var symbol: String {
        switch self { case .countdown: "timer"; case .route: "map.fill"; case .story: "rectangle.portrait.fill"; case .ticket: "ticket.fill" }
    }
    var size: CGSize { self == .story ? CGSize(width: 360, height: 640) : CGSize(width: 360, height: 450) }
}

enum ShareCardBackground: String { case color, cover, photo }

struct ShareCardData {
    var title: String
    var start: Date?
    var end: Date?
    var phase: Trip.Phase
    var stops: [String]
    var countryCodes: [String]
    var origin: String?
    var travelers: [String]
    var nights: Int?
    var hue: Double
    var image: UIImage?
    var credit: String?
    var map: ShareCardMap?
    var hideDates: Bool
    var hideTravelers: Bool

    var color: Color { Lune.tripColor(hue: hue) }
    var deep: Color { Color(hue: hue, saturation: 0.75, brightness: 0.28) }

    var daysToGo: Int? {
        guard let start else { return nil }
        return Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: Calendar.current.startOfDay(for: start)).day
    }

    var dayOfTrip: (Int, Int)? {
        guard phase == .active, let start else { return nil }
        let n = (Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: start), to: Calendar.current.startOfDay(for: .now)).day ?? 0) + 1
        return (n, (nights ?? 0) + 1)
    }

    var dateText: String? {
        guard !hideDates, let start else { return nil }
        guard let end, end > start, !Calendar.current.isDate(start, inSameDayAs: end) else { return start.formatted(date: .long, time: .omitted) }
        return (start..<end).formatted(.interval.day().month(.abbreviated).year())
    }

    /// Flag emoji for each distinct two-letter country code. Kept as a plain loop: the chained version was too
    /// complex for older Swift compilers (Xcode 26) to type-check.
    var flags: String {
        var seen = Set<String>()
        var result: [String] = []
        for raw in countryCodes {
            let code = raw.uppercased()
            guard code.count == 2, seen.insert(code).inserted else { continue }
            var flag = ""
            for letter in code.unicodeScalars {
                let value: UInt32 = 127_397 + letter.value  // regional indicator symbol for the letter
                if let scalar = Unicode.Scalar(value) { flag.unicodeScalars.append(scalar) }
            }
            result.append(flag)
        }
        return result.joined(separator: " ")
    }
}

struct ShareCardMap {
    let image: UIImage
    let points: [CGPoint]
    static let size = CGSize(width: 324, height: 210)

    static func make(trip: Trip) async -> ShareCardMap? {
        let coords = trip.liveStops.compactMap { s in s.lat.flatMap { lat in s.lon.map { CLLocationCoordinate2D(latitude: lat, longitude: $0) } } }
        guard !coords.isEmpty else { return nil }
        var rect = coords.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: MKMapSize(width: 1, height: 1))) }
        let minSpan = MKMapPointsPerMeterAtLatitude(coords[0].latitude) * 30_000
        let w = max(rect.width, minSpan), h = max(rect.height, minSpan * size.height / size.width)
        rect = MKMapRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h).insetBy(dx: -w * 0.3, dy: -h * 0.35)
        let options = MKMapSnapshotter.Options()
        options.mapRect = rect
        options.size = size
        options.traitCollection = UITraitCollection { traits in
            traits.displayScale = 3
            traits.userInterfaceStyle = .dark
        }
        options.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        options.pointOfInterestFilter = .excludingAll
        guard let snapshot = try? await MKMapSnapshotter(options: options).start() else { return nil }
        return ShareCardMap(image: snapshot.image, points: coords.map { snapshot.point(for: $0) })
    }
}

// MARK: - Card views (design size 360 pt wide, exported at 3× = 1080 px)

struct ShareCardView: View {
    let style: ShareCardStyle
    let data: ShareCardData

    var body: some View {
        switch style {
        case .countdown: ShareCountdownCard(data: data)
        case .route: ShareRouteCard(data: data)
        case .story: ShareStoryCard(data: data)
        case .ticket: ShareTicketCard(data: data)
        }
    }
}

private struct ShareBackground: View {
    let data: ShareCardData
    var dim: Double = 0.55
    var body: some View {
        ZStack {
            LinearGradient(colors: [data.color, data.deep], startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image = data.image {
                FillImage(image: image)
                LinearGradient(colors: [.black.opacity(0.15), .black.opacity(dim * 0.6), .black.opacity(dim + 0.2)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                Circle().fill(.white.opacity(0.08)).frame(width: 420).offset(x: 150, y: -200)
                Circle().fill(.white.opacity(0.06)).frame(width: 300).offset(x: -160, y: 220)
            }
        }
        .clipped()
    }
}

private struct ShareWordmark: View {
    var body: some View {
        Label("TripLune", systemImage: "moon.stars.fill")
            .font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.85))
    }
}

private struct ShareCredit: View {
    let text: String?
    var body: some View {
        if let text {
            Text(text).font(.system(size: 7, weight: .medium)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
        }
    }
}

struct ShareCountdownCard: View {
    let data: ShareCardData
    var body: some View {
        ZStack(alignment: .topLeading) {
            ShareBackground(data: data)
            VStack(alignment: .leading, spacing: 0) {
                HStack { ShareWordmark(); Spacer(); Text(data.flags).font(.system(size: 18)) }
                Spacer()
                headline
                Text(data.title).font(.system(size: 30, weight: .heavy, design: .rounded)).foregroundStyle(.white)
                    .lineLimit(3).minimumScaleFactor(0.6).padding(.top, 6)
                if !data.stops.isEmpty {
                    Text(data.stops.prefix(5).joined(separator: " · ")).font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.85)).lineLimit(2).padding(.top, 4)
                }
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let d = data.dateText { Text(d).font(.system(size: 12, weight: .semibold, design: .rounded)) }
                        if !data.hideTravelers && !data.travelers.isEmpty {
                            Text(data.travelers.prefix(5).joined(separator: "  ")).font(.system(size: 11, weight: .medium, design: .rounded)).lineLimit(1)
                        }
                    }
                    .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                    ShareCredit(text: data.credit)
                }
                .padding(.top, 14)
            }
            .padding(24)
        }
        .frame(width: 360, height: 450)
    }

    @ViewBuilder
    private var headline: some View {
        if let (n, total) = data.dayOfTrip {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Day").font(.system(size: 26, weight: .bold, design: .rounded))
                Text("\(n)").font(.system(size: 96, weight: .black, design: .rounded)).monospacedDigit()
                Text("of \(total)").font(.system(size: 20, weight: .bold, design: .rounded)).opacity(0.8)
            }
            .foregroundStyle(.white)
        } else if let days = data.daysToGo, days >= 0, data.phase == .upcoming {
            VStack(alignment: .leading, spacing: -8) {
                Text("\(days)").font(.system(size: 120, weight: .black, design: .rounded)).monospacedDigit()
                    .minimumScaleFactor(0.5).lineLimit(1)
                Text(days == 1 ? "day to go" : "days to go").font(.system(size: 22, weight: .bold, design: .rounded)).opacity(0.9)
            }
            .foregroundStyle(.white)
        } else if data.phase == .past {
            Text("Memories from").font(.system(size: 22, weight: .bold, design: .rounded)).foregroundStyle(.white.opacity(0.9))
        } else {
            Text("Coming soon").font(.system(size: 34, weight: .heavy, design: .rounded)).foregroundStyle(.white)
        }
    }
}

struct ShareRouteCard: View {
    let data: ShareCardData
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(data.title).font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(.white).lineLimit(2)
                        .minimumScaleFactor(0.7)
                    if let d = data.dateText { Text(d).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.75)) }
                }
                Spacer()
                Text(data.flags).font(.system(size: 18))
            }
            ZStack {
                if let map = data.map {
                    Image(uiImage: map.image).resizable().frame(width: ShareCardMap.size.width, height: ShareCardMap.size.height)
                    Path { p in
                        guard let first = map.points.first else { return }
                        p.move(to: first)
                        for pt in map.points.dropFirst() { p.addLine(to: pt) }
                    }
                    .stroke(data.color, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    .shadow(color: .black.opacity(0.4), radius: 3)
                    ForEach(Array(map.points.enumerated()), id: \.offset) { i, pt in
                        Text("\(i + 1)").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(.white)
                            .frame(width: 20, height: 20).background(data.color, in: .circle).overlay(Circle().stroke(.white, lineWidth: 1.5))
                            .position(pt)
                    }
                } else {
                    LinearGradient(colors: [data.color.opacity(0.6), data.deep], startPoint: .top, endPoint: .bottom)
                    Image(systemName: "map").font(.system(size: 40)).foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(width: ShareCardMap.size.width, height: ShareCardMap.size.height)
            .clipShape(.rect(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(data.stops.prefix(6).enumerated()), id: \.offset) { i, name in
                    HStack(spacing: 8) {
                        Text("\(i + 1)").font(.system(size: 10, weight: .bold, design: .rounded)).foregroundStyle(data.deep)
                            .frame(width: 18, height: 18).background(.white, in: .circle)
                        Text(name).font(.system(size: 14, weight: .semibold, design: .rounded)).foregroundStyle(.white).lineLimit(1)
                    }
                }
                if data.stops.count > 6 {
                    Text("+ \(data.stops.count - 6) more").font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.7))
                }
            }
            Spacer(minLength: 0)
            HStack {
                if !data.hideTravelers && !data.travelers.isEmpty {
                    Text(data.travelers.prefix(4).joined(separator: "  ")).font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                }
                Spacer()
                ShareWordmark()
            }
        }
        .padding(18)
        .frame(width: 360, height: 450)
        .background(LinearGradient(colors: [data.deep, Color(hue: data.hue, saturation: 0.6, brightness: 0.45)], startPoint: .top, endPoint: .bottom))
    }
}

struct ShareStoryCard: View {
    let data: ShareCardData
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            ShareBackground(data: data, dim: 0.6)
            VStack(alignment: .leading, spacing: 10) {
                if let days = data.daysToGo, days > 0, data.phase == .upcoming {
                    Text(days == 1 ? "Tomorrow!" : "In \(days) days").font(.system(size: 14, weight: .bold, design: .rounded))
                        .padding(.horizontal, 12).padding(.vertical, 6).background(.white.opacity(0.2), in: .capsule)
                        .foregroundStyle(.white)
                } else if let (n, _) = data.dayOfTrip {
                    Text("Day \(n)").font(.system(size: 14, weight: .bold, design: .rounded))
                        .padding(.horizontal, 12).padding(.vertical, 6).background(.white.opacity(0.2), in: .capsule)
                        .foregroundStyle(.white)
                }
                Text(data.title).font(.system(size: 42, weight: .black, design: .rounded)).foregroundStyle(.white)
                    .lineLimit(4).minimumScaleFactor(0.5)
                if !data.stops.isEmpty {
                    Text(data.stops.prefix(6).joined(separator: " → ")).font(.system(size: 16, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.9)).lineLimit(3)
                }
                if let d = data.dateText { Text(d).font(.system(size: 14, weight: .medium, design: .rounded)).foregroundStyle(.white.opacity(0.8)) }
                if !data.hideTravelers && !data.travelers.isEmpty {
                    Text(data.travelers.prefix(5).joined(separator: "  ")).font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.8)).lineLimit(2)
                }
                HStack { ShareWordmark(); Spacer(); ShareCredit(text: data.credit) }.padding(.top, 18)
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 56)
        }
        .frame(width: 360, height: 640)
    }
}

struct ShareTicketCard: View {
    let data: ShareCardData
    var body: some View {
        ZStack {
            ShareBackground(data: data, dim: 0.4)
            VStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text("TRIP PASS").font(.system(size: 12, weight: .heavy, design: .rounded)).tracking(3)
                        Spacer()
                        ShareWordmark().foregroundStyle(data.deep)
                    }
                    .foregroundStyle(data.deep)
                    HStack(alignment: .center) {
                        endpoint(label: "FROM", value: data.origin ?? data.stops.first ?? "—")
                        Spacer()
                        Image(systemName: "arrow.right").font(.system(size: 20, weight: .bold)).foregroundStyle(data.color)
                        Spacer()
                        endpoint(label: "TO", value: (data.origin != nil ? data.stops.first : data.stops.dropFirst().first) ?? data.stops.last ?? "—",
                                 trailing: true)
                    }
                    Text(data.title).font(.system(size: 20, weight: .heavy, design: .rounded)).foregroundStyle(.black.opacity(0.85))
                        .lineLimit(2).minimumScaleFactor(0.7)
                }
                .padding(20)
                perforation
                HStack(alignment: .top) {
                    field("DEPART", data.hideDates ? "—" : data.start?.formatted(.dateTime.day().month(.abbreviated)) ?? "TBC")
                    Spacer()
                    field("RETURN", data.hideDates ? "—" : data.end?.formatted(.dateTime.day().month(.abbreviated)) ?? "TBC")
                    Spacer()
                    field("NIGHTS", data.nights.map(String.init) ?? "—")
                    Spacer()
                    field("STOPS", "\(data.stops.count)")
                }
                .padding(.horizontal, 20).padding(.vertical, 16)
                if !data.hideTravelers && !data.travelers.isEmpty {
                    HStack {
                        field("TRAVELLERS", data.travelers.prefix(4).joined(separator: ", "))
                        Spacer()
                    }
                    .padding(.horizontal, 20).padding(.bottom, 16)
                }
            }
            .background(.white, in: .rect(cornerRadius: 22, style: .continuous))
            .padding(22)
        }
        .frame(width: 360, height: 450)
    }

    private var perforation: some View {
        HStack(spacing: 6) {
            Circle().fill(Color.black.opacity(0.0001)).frame(width: 0)
            ForEach(0..<22, id: \.self) { _ in Capsule().fill(Color.black.opacity(0.12)).frame(width: 6, height: 2) }
        }
        .frame(maxWidth: .infinity)
        .overlay(alignment: .leading) { Circle().fill(data.deep.opacity(0.9)).frame(width: 22, height: 22).offset(x: -11) }
        .overlay(alignment: .trailing) { Circle().fill(data.deep.opacity(0.9)).frame(width: 22, height: 22).offset(x: 11) }
    }

    private func endpoint(label: String, value: String, trailing: Bool = false) -> some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 2) {
            Text(label).font(.system(size: 9, weight: .bold, design: .rounded)).tracking(1.5).foregroundStyle(.black.opacity(0.45))
            Text(value).font(.system(size: 22, weight: .black, design: .rounded)).foregroundStyle(.black.opacity(0.85))
                .lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: 130, alignment: trailing ? .trailing : .leading)
        }
    }

    private func field(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 8, weight: .bold, design: .rounded)).tracking(1.2).foregroundStyle(.black.opacity(0.45))
            Text(value).font(.system(size: 14, weight: .bold, design: .rounded)).foregroundStyle(.black.opacity(0.85)).lineLimit(1)
        }
    }
}

// MARK: - Private web links

struct ShareLinksSection: View {
    let trip: Trip
    @State private var options = CollabAPI.ShareOptions()
    @State private var links: [CollabShareLink] = []
    @State private var created: String?
    @State private var working = false
    @State private var error: String?
    @State private var revoking: CollabShareLink?
    @State private var reload = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            SectionHeader(title: "Private web link", subtitle: "A read-only page of your plan, with what you choose to hide")
            if !ServerGate.isReady {
                ServerRequiredCard(title: "Share a web link", message: "Web links are served by your TripLune server.")
            } else if trip.remoteVersion == 0 {
                EnableSharingCard(trip: trip) { reload += 1 }
            } else {
                form
                if !links.isEmpty { existing }
            }
        }
        .task(id: "\(ServerGate.isReady)-\(trip.remoteVersion > 0)-\(reload)") { await load() }
        .confirmationDialog("Revoke this link?", isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
                            titleVisibility: .visible, presenting: revoking) { link in
            Button("Revoke link", role: .destructive) { Task { await revoke(link) } }
        } message: { _ in
            Text("Anyone with the link will no longer be able to open it.")
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 0) {
            Toggle("Hide stays", isOn: $options.hideStays).padding(.vertical, 6)
            Toggle("Hide booked items", isOn: $options.hideBookings).padding(.vertical, 6)
            Toggle("Hide prices", isOn: $options.hidePrices).padding(.vertical, 6)
            Toggle("Hide travellers", isOn: $options.hideTravelers).padding(.vertical, 6)
            Picker("Locations", selection: $options.exactLocations) {
                Text("City only").tag(false)
                Text("Exact places").tag(true)
            }
            .padding(.vertical, 6)
            Picker("Expires", selection: $options.expiresInDays) {
                Text("In 7 days").tag(Int?.some(7))
                Text("In 30 days").tag(Int?.some(30))
                Text("In 90 days").tag(Int?.some(90))
                Text("In a year").tag(Int?.some(365))
                Text("Never").tag(Int?.none)
            }
            .padding(.vertical, 6)
            if options.exactLocations {
                Label("Exact places show where you'll be. Only share this with people you trust.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.orange).padding(.vertical, 6)
            }
            if let created, let url = URL(string: created) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(created).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    HStack {
                        ShareLink(item: url, subject: Text(trip.title)) { Label("Share link", systemImage: "square.and.arrow.up") }
                            .buttonStyle(.borderedProminent)
                        Button { UIPasteboard.general.string = created } label: { Label("Copy", systemImage: "doc.on.doc") }
                            .buttonStyle(.bordered)
                    }
                }
                .padding(.top, 8)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.orange).padding(.top, 6) }
            Button {
                Task { await create() }
            } label: {
                if working { ProgressView().tint(.white) } else { Text(created == nil ? "Create link" : "Create another link") }
            }
            .buttonStyle(.lunePrimary)
            .disabled(working)
            .padding(.top, 12)
        }
        .luneCard()
    }

    private var existing: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Active links").font(.subheadline.weight(.semibold)).padding(.bottom, 6)
            ForEach(links) { link in
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary(link)).font(.subheadline)
                        Group {
                            if let exp = link.expiresAt {
                                Text(link.isExpired ? "Expired \(exp.formatted(date: .abbreviated, time: .omitted))"
                                     : "Expires \(exp.formatted(date: .abbreviated, time: .omitted))")
                            } else {
                                Text("Never expires")
                            }
                        }
                        .font(.caption).foregroundStyle(link.isExpired ? .orange : .secondary)
                    }
                    Spacer()
                    if let saved = CollabLinkStore.url(for: link.id), let url = URL(string: saved) {
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel(Text("Share this link"))
                    }
                    Button(role: .destructive) { revoking = link } label: { Image(systemName: "xmark.circle.fill") }
                        .accessibilityLabel(Text("Revoke link"))
                }
                .padding(.vertical, 8)
                Divider()
            }
        }
        .buttonStyle(.borderless)
        .luneCard(padding: Lune.Space.m)
    }

    private func summary(_ link: CollabShareLink) -> String {
        var hidden: [String] = []
        if link.options["hide_stays"]?.bool == true { hidden.append(String(localized: "stays")) }
        if link.options["hide_prices"]?.bool == true { hidden.append(String(localized: "prices")) }
        if link.options["hide_travelers"]?.bool == true { hidden.append(String(localized: "travellers")) }
        let precision = link.options["location_precision"]?.string == "exact" ? String(localized: "Exact places") : String(localized: "City only")
        return hidden.isEmpty ? precision : String(localized: "\(precision) · hides \(hidden.joined(separator: ", "))")
    }

    private func load() async {
        guard ServerGate.isReady, trip.remoteVersion > 0 else { return }
        do { links = try await CollabAPI.shareLinks(trip.id); error = nil } catch { self.error = error.localizedDescription }
    }

    private func create() async {
        working = true
        defer { working = false }
        do {
            let result = try await CollabAPI.createShareLink(trip.id, options: options)
            created = result.url
            await load()
        } catch { self.error = error.localizedDescription }
    }

    private func revoke(_ link: CollabShareLink) async {
        do {
            try await CollabAPI.revokeShareLink(trip.id, id: link.id)
            links.removeAll { $0.id == link.id }
        } catch { self.error = error.localizedDescription }
    }
}
