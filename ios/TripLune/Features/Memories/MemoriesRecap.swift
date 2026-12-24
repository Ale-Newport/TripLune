import AVKit
import SwiftData
import SwiftUI

/// Recap: trip stats, "Write my story" (assistant), a photo collage and a vertical recap video — all real files.
struct MemoryRecapSection: View {
    let trip: Trip
    let editEntry: (JournalEntry) -> Void
    @Environment(AppState.self) private var appState
    @Environment(\.modelContext) private var context
    @State private var showCollage = false
    @State private var showVideo = false

    var body: some View {
        let stats = MemoryModelBridge.stats(trip)
        let stories = trip.journal.filter { $0.kindRaw == "story" }.sorted { $0.date > $1.date }
        VStack(alignment: .leading, spacing: Lune.Space.xl) {
            VStack(alignment: .leading, spacing: Lune.Space.m) {
                SectionHeader(title: "Trip in numbers")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    StatTile(value: "\(stats.days)", label: "Days", symbol: "sun.max.fill", tint: Lune.gold)
                    StatTile(value: "\(stats.cities)", label: "Cities", symbol: "building.2.fill", tint: Lune.accent)
                    StatTile(value: "\(stats.photos)", label: "Photos", symbol: "camera.fill", tint: Lune.coral)
                    StatTile(value: Int(stats.kmBetweenStops.rounded()).formatted(), label: "km between stops",
                             symbol: "point.topleft.down.to.point.bottomright.curvepath.fill", tint: Lune.lagoon)
                    StatTile(value: Int(stats.kmBetweenEvents.rounded()).formatted(), label: "km between plans",
                             symbol: "figure.walk", tint: Lune.lagoon)
                    StatTile(value: "\(stats.flights) · \(stats.trains)", label: "Flights · trains", symbol: "airplane", tint: EventKind.flight.color)
                }
                Text("Distances are straight lines between your stops (from home when set) and between plans with a place.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: Lune.Space.m) {
                SectionHeader(title: "Your story", subtitle: "A written story from your plans, notes and photos")
                VStack(alignment: .leading, spacing: Lune.Space.m) {
                    Text("TripLune's assistant drafts a story using only what you recorded. Edit it freely afterwards — paste it here to keep it with your memories.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button {
                        appState.ask(MemoryModelBridge.storyPrompt(trip), tripID: trip.id)
                    } label: {
                        Label("Write my story", systemImage: "sparkles")
                    }
                    .buttonStyle(.lunePrimary)
                    PasteButton(payloadType: String.self) { strings in
                        guard let text = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return }
                        let entry = JournalEntry(kind: "story", date: trip.endDate ?? .now, title: String(localized: "The story of \(trip.title)"),
                                                 text: text)
                        entry.aiGenerated = true
                        entry.trip = trip
                        context.insert(entry)
                        context.saveQuietly()
                        editEntry(entry)
                    }
                    .labelStyle(.titleAndIcon)
                    .buttonBorderShape(.capsule)
                    .frame(maxWidth: .infinity)
                }
                .luneCard()
                ForEach(stories) { story in
                    Button { editEntry(story) } label: { MemoryJournalCard(entry: story, trip: trip) }.buttonStyle(.pressable)
                }
            }

            VStack(alignment: .leading, spacing: Lune.Space.m) {
                SectionHeader(title: "Keepsakes", subtitle: "Made on your device · private until you share")
                recapButton(title: "Recap video", subtitle: "A vertical video with your route, photos and stats",
                            symbol: "play.rectangle.fill", tint: Lune.coral) { showVideo = true }
                recapButton(title: "Photo collage", subtitle: "Your favourite shots on one card",
                            symbol: "square.grid.3x3.fill", tint: Lune.accent) { showCollage = true }
            }
        }
        .sheet(isPresented: $showCollage) { NavigationStack { MemoryCollageSheet(trip: trip) } }
        .sheet(isPresented: $showVideo) { NavigationStack { MemoryRecapVideoSheet(trip: trip) } }
    }

    private func recapButton(title: LocalizedStringKey, subtitle: LocalizedStringKey, symbol: String, tint: Color,
                             run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: Lune.Space.m) {
                Image(systemName: symbol).font(.title2).foregroundStyle(.white)
                    .frame(width: 52, height: 52).background(tint.gradient, in: .rect(cornerRadius: 15, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .luneCard(padding: Lune.Space.m, radius: Lune.Radius.m)
        }
        .buttonStyle(.pressable)
    }
}

// MARK: - Collage

struct MemoryCollageSheet: View {
    let trip: Trip
    @Environment(\.dismiss) private var dismiss
    @State private var rendered: KeepsakeRenderer.Rendered?
    @State private var working = false
    @State private var showDates = true
    @State private var saveState: MemorySaveState = .idle

    var body: some View {
        ScrollView {
            VStack(spacing: Lune.Space.l) {
                Group {
                    if let rendered {
                        Image(uiImage: rendered.image).resizable().scaledToFit()
                            .clipShape(.rect(cornerRadius: Lune.Radius.m))
                            .shadow(color: .black.opacity(0.2), radius: 16, y: 8)
                            .accessibilityLabel(Text("Collage preview"))
                    } else {
                        RoundedRectangle(cornerRadius: Lune.Radius.m).fill(.quaternary).aspectRatio(4 / 5, contentMode: .fit)
                            .overlay { if working { ProgressView("Arranging your photos…") } }
                    }
                }
                .padding(.horizontal, Lune.Space.xl)
                Toggle("Show dates", isOn: $showDates).padding(.horizontal)
                if trip.photos.filter({ !$0.isHidden }).isEmpty {
                    Text("Add photos to your memories first.").foregroundStyle(.secondary)
                }
                if let rendered {
                    HStack(spacing: Lune.Space.m) {
                        ShareLink(item: rendered.url, preview: SharePreview(Text(trip.title), image: Image(uiImage: rendered.image))) {
                            Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                        MemorySaveButton(state: $saveState) { try await MemoryLibrarySaver.saveImage(rendered.png) }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.vertical)
        }
        .navigationTitle("Collage")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .task(id: showDates) { await render() }
    }

    private func render() async {
        working = true
        defer { working = false }
        let photos = trip.photos.filter { !$0.isHidden }.sorted { ($0.takenAt ?? .distantPast) < ($1.takenAt ?? .distantPast) }
        let chosen = MemoryOrganizer.pick(photos, limit: 9) { $0.isFavorite }
        var images: [UIImage] = []
        for p in chosen { if let img = await MemoryImageLoader.image(for: p, pixel: 700) { images.append(img) } }
        let stats = MemoryModelBridge.stats(trip, includeOrigin: false)
        let card = MemoryCollageCard(title: trip.title, dates: showDates ? RecapText.dateRange(trip) : nil, images: images,
                                     stats: stats, hue: trip.themeHue)
        saveState = .idle
        rendered = KeepsakeRenderer.render(card, size: CGSize(width: 360, height: 450),
                                           filename: "\(KeepsakeRenderer.safeName(trip.title))-collage.png")
    }
}

struct MemoryCollageCard: View {
    let title: String
    let dates: String?
    let images: [UIImage]
    let stats: MemoryTripStats
    let hue: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 24, weight: .heavy, design: .rounded)).foregroundStyle(.white).lineLimit(2)
                    .minimumScaleFactor(0.7)
                if let dates { Text(dates).font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(.white.opacity(0.75)) }
            }
            grid.frame(maxHeight: .infinity)
            HStack(spacing: 14) {
                badge("\(stats.days)", "days")
                badge("\(stats.cities)", "cities")
                badge(Int(stats.kmBetweenStops.rounded()).formatted(), "km")
                Spacer()
                Label("TripLune", systemImage: "moon.stars.fill").font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(18)
        .frame(width: 360, height: 450)
        .background(LinearGradient(colors: [Color(red: 0.09, green: 0.08, blue: 0.22), Lune.tripColor(hue: hue).opacity(0.85)],
                                   startPoint: .top, endPoint: .bottom))
    }

    @ViewBuilder
    private var grid: some View {
        let cols = images.count <= 1 ? 1 : images.count <= 4 ? 2 : 3
        let rows = max(1, Int(ceil(Double(max(images.count, 1)) / Double(cols))))
        GeometryReader { geo in
            let spacing: CGFloat = 4
            let w = (geo.size.width - spacing * CGFloat(cols - 1)) / CGFloat(cols)
            let h = (geo.size.height - spacing * CGFloat(rows - 1)) / CGFloat(rows)
            VStack(spacing: spacing) {
                ForEach(0..<rows, id: \.self) { r in
                    HStack(spacing: spacing) {
                        ForEach(0..<cols, id: \.self) { c in
                            let i = r * cols + c
                            if i < images.count {
                                Image(uiImage: images[i]).resizable().scaledToFill().frame(width: w, height: h).clipped()
                            } else {
                                Color.white.opacity(0.06).frame(width: w, height: h)
                            }
                        }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
        }
    }

    private func badge(_ value: String, _ label: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(value).font(.system(size: 16, weight: .heavy, design: .rounded))
            Text(label).font(.system(size: 11, weight: .semibold, design: .rounded)).opacity(0.75)
        }
        .foregroundStyle(.white)
    }
}

// MARK: - Recap video

struct MemoryRecapVideoSheet: View {
    let trip: Trip
    @Environment(\.dismiss) private var dismiss
    @State private var options = RecapPlanner.Options()
    @State private var phase: Phase = .setup
    @State private var tracker = RecapProgressTracker()
    @State private var url: URL?
    @State private var player: AVPlayer?
    @State private var renderTask: Task<Void, Never>?
    @State private var saveState: MemorySaveState = .idle
    @State private var done = 0

    enum Phase: Equatable { case setup, preparing, rendering, finished, failed(String) }

    var body: some View {
        ScrollView {
            VStack(spacing: Lune.Space.l) {
                switch phase {
                case .setup: setup
                case .preparing, .rendering: renderingView
                case .finished: finishedView
                case .failed(let message):
                    EmptyStateView(symbol: "exclamationmark.triangle", title: "Couldn't create the video", message: LocalizedStringKey(message),
                                   actionTitle: "Try again") { phase = .setup }
                }
            }
            .padding()
        }
        .navigationTitle("Recap video")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(phase == .finished ? "Done" : "Cancel") {
                    renderTask?.cancel()
                    player?.pause()
                    dismiss()
                }
            }
        }
        .interactiveDismissDisabled(phase == .rendering || phase == .preparing)
        .sensoryFeedback(.success, trigger: done)
        .onDisappear { renderTask?.cancel(); player?.pause() }
    }

    private var photoCount: Int { min(trip.photos.filter { !$0.isHidden }.count, options.maxPhotos) }

    private var setup: some View {
        VStack(alignment: .leading, spacing: Lune.Space.l) {
            HStack(spacing: Lune.Space.m) {
                RoundedRectangle(cornerRadius: 10).fill(Lune.dusk).frame(width: 54, height: 96)
                    .overlay(Image(systemName: "play.fill").foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 4) {
                    Text("1080 × 1920 · MP4").font(.headline)
                    Text("Title, your route drawn on the map, \(photoCount) photos with day and place captions, your stats and an outro.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .luneCard()
            VStack(spacing: 0) {
                Toggle("Show dates", isOn: $options.showDates).padding(.vertical, 8)
                Divider()
                Toggle("Start the route from home", isOn: $options.includeHome).padding(.vertical, 8)
                    .disabled(trip.originLat == nil)
                Divider()
                Stepper(value: $options.maxPhotos, in: 5...40, step: 5) {
                    Text("Up to \(options.maxPhotos) photos")
                }
                .padding(.vertical, 8)
            }
            .luneCard(padding: Lune.Space.m)
            Text("Favourites are included first; the rest are spread across the trip. Hidden photos are left out. Your home city is off by default so the video is safe to share.")
                .font(.caption).foregroundStyle(.secondary)
            Button { start() } label: { Label("Create video", systemImage: "wand.and.stars") }
                .buttonStyle(.lunePrimary)
        }
    }

    private var renderingView: some View {
        VStack(spacing: Lune.Space.l) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.1), lineWidth: 10)
                Circle().trim(from: 0, to: tracker.value).stroke(Lune.coral, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.2), value: tracker.value)
                Text(tracker.value, format: .percent.precision(.fractionLength(0))).font(.display(28)).monospacedDigit()
            }
            .frame(width: 160, height: 160)
            .padding(.top, Lune.Space.xxl)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text("Rendering video"))
            .accessibilityValue(Text(tracker.value, format: .percent.precision(.fractionLength(0))))
            Text(phase == .preparing ? "Drawing your route and cards…" : "Rendering frames on your iPhone…")
                .font(.headline)
            Text("Keep TripLune open. Nothing is uploaded.").font(.subheadline).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var finishedView: some View {
        if let url {
            VideoPlayer(player: player)
                .aspectRatio(9 / 16, contentMode: .fit)
                .frame(maxHeight: 520)
                .clipShape(.rect(cornerRadius: Lune.Radius.m))
                .accessibilityLabel(Text("Recap video preview"))
            HStack(spacing: Lune.Space.m) {
                ShareLink(item: url, preview: SharePreview(Text(trip.title))) {
                    Label("Share", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                MemorySaveButton(state: $saveState) { try await MemoryLibrarySaver.saveVideo(url) }
            }
            Button("Change options") { player?.pause(); phase = .setup }.font(.subheadline)
        }
    }

    private func start() {
        phase = .preparing
        tracker.value = 0
        let tracker = tracker
        saveState = .idle
        let opts = options
        renderTask = Task {
            guard let plan = await RecapPlanner.make(trip: trip, options: opts) else {
                phase = .failed(String(localized: "The cards couldn't be drawn."))
                return
            }
            phase = .rendering
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let out = dir.appendingPathComponent("\(KeepsakeRenderer.safeName(trip.title))-recap.mp4")
            do {
                try await RecapVideoRenderer.render(plan: plan, to: out) { value in
                    Task { @MainActor in tracker.value = value }
                }
                guard !Task.isCancelled else { return }
                url = out
                player = AVPlayer(url: out)
                phase = .finished
                done += 1
                player?.play()
            } catch is CancellationError {
                return
            } catch {
                phase = .failed(error.localizedDescription)
            }
        }
    }
}

@Observable
final class RecapProgressTracker {
    var value: Double = 0
}

enum MemorySaveState: Equatable { case idle, saving, saved, failed(String) }

struct MemorySaveButton: View {
    @Binding var state: MemorySaveState
    let save: () async throws -> Void
    @State private var showDenied = false

    var body: some View {
        Button {
            Task {
                state = .saving
                do {
                    try await save()
                    state = .saved
                } catch {
                    state = .failed(error.localizedDescription)
                    if error is MemoryLibrarySaver.SaveError { showDenied = true }
                }
            }
        } label: {
            Group {
                switch state {
                case .idle, .failed: Label("Save to Photos", systemImage: "square.and.arrow.down")
                case .saving: ProgressView()
                case .saved: Label("Saved", systemImage: "checkmark")
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .disabled(state == .saving || state == .saved)
        .sensoryFeedback(.success, trigger: state == .saved)
        .alert("Can't save to Photos", isPresented: $showDenied) {
            Button("Open Settings") { AppSettingsOpener.open() }
            Button("OK", role: .cancel) {}
        } message: {
            Text("Allow TripLune to add photos in Settings. It can only add, never read your library this way.")
        }
    }
}
