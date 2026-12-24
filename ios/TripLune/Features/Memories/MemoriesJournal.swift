import AVFoundation
import SwiftData
import SwiftUI

/// Journal entry editor: kind, words, rating, mood, place, favourite, photos and a voice note.
struct MemoryJournalEditor: View {
    let trip: Trip
    let target: MemoryJournalTarget
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var kind: MemoryJournalKind = .note
    @State private var title = ""
    @State private var text = ""
    @State private var date = Date.now
    @State private var rating: Int?
    @State private var mood: String?
    @State private var isFavorite = false
    @State private var placeName = ""
    @State private var lat: Double?
    @State private var lon: Double?
    @State private var voice: Data?
    @State private var photoIDs: [String] = []
    @State private var loaded = false
    @State private var confirmDelete = false
    @State private var recorder = MemoryVoiceRecorder()
    @State private var saved = 0

    private static let moods = ["🤩", "😍", "😊", "😌", "🥳", "😋", "🤯", "😴", "😅", "🥲", "😢", "😤"]

    private var existing: JournalEntry? { if case .edit(let e) = target { return e }; return nil }

    var body: some View {
        Form {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(existing?.kindRaw == "story" ? [MemoryJournalKind.story] : MemoryJournalKind.editable) { k in
                            ChoiceChip(title: LocalizedStringKey(String(localized: k.label)), symbol: k.symbol, isOn: kind == k) { kind = k }
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                TextField(titlePrompt, text: $title).font(.headline)
                TextField(textPrompt, text: $text, axis: .vertical).lineLimit(kind == .story ? 8...40 : 3...14)
            }
            if kind == .voice || voice != nil || recorder.isRecording {
                Section("Voice note") { voiceSection }
            } else {
                Section {
                    Button { Task { await recorder.start() } } label: { Label("Record a voice note", systemImage: "mic.fill") }
                }
            }
            Section {
                DatePicker("When", selection: $date)
                HStack {
                    Text("Rating")
                    Spacer()
                    HStack(spacing: 6) {
                        ForEach(1...5, id: \.self) { i in
                            Button {
                                rating = rating == i ? nil : i
                            } label: {
                                Image(systemName: i <= (rating ?? 0) ? "star.fill" : "star")
                                    .foregroundStyle(i <= (rating ?? 0) ? Lune.gold : .secondary).font(.title3)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("\(i) stars"))
                            .accessibilityAddTraits(rating == i ? .isSelected : [])
                        }
                    }
                    .sensoryFeedback(.selection, trigger: rating)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Mood")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Self.moods, id: \.self) { m in
                                Button { mood = mood == m ? nil : m } label: {
                                    Text(m).font(.title2).frame(width: 44, height: 44)
                                        .background(mood == m ? Lune.accent.opacity(0.22) : Color.primary.opacity(0.04), in: .circle)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text("Mood \(m)"))
                                .accessibilityAddTraits(mood == m ? .isSelected : [])
                            }
                        }
                    }
                }
                Toggle(isOn: $isFavorite) { Label("Favourite", systemImage: "heart") }
            }
            Section {
                TextField("Place", text: $placeName)
                let places = placeSuggestions
                if !places.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(places, id: \.name) { p in
                                ChoiceChip(title: "\(p.name)", symbol: "mappin", isOn: placeName == p.name) {
                                    placeName = p.name; lat = p.lat; lon = p.lon
                                }
                            }
                        }
                    }
                }
            } header: {
                Text("Place")
            } footer: {
                Text("Pick one of your trip's places or type your own.")
            }
            let photos = trip.photos.filter { !$0.isHidden }.sorted { ($0.takenAt ?? .distantPast) < ($1.takenAt ?? .distantPast) }
            if !photos.isEmpty {
                Section("Photos") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 6) {
                            ForEach(photos) { p in
                                let on = photoIDs.contains(p.id.uuidString)
                                Button {
                                    if on { photoIDs.removeAll { $0 == p.id.uuidString } } else { photoIDs.append(p.id.uuidString) }
                                } label: {
                                    MemoryPhotoImage(photo: p, pixel: 200).frame(width: 72, height: 72)
                                        .clipShape(.rect(cornerRadius: 10, style: .continuous))
                                        .overlay(alignment: .topTrailing) {
                                            Image(systemName: on ? "checkmark.circle.fill" : "circle").foregroundStyle(on ? Lune.accent : .white)
                                                .background(on ? Color.white : .clear, in: .circle).padding(4)
                                        }
                                        .opacity(on ? 1 : 0.7)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                    }
                    .frame(height: 76)
                }
            }
            if existing != nil {
                Section { Button("Delete entry", role: .destructive) { confirmDelete = true } }
            }
        }
        .navigationTitle(existing == nil ? "New entry" : "Edit entry")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { recorder.discard(); dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!canSave) }
        }
        .onAppear(perform: load)
        .onDisappear { recorder.discard() }
        .alert("Microphone access is off", isPresented: $recorder.permissionDenied) {
            Button("Open Settings") { AppSettingsOpener.open() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Allow microphone access in Settings to record voice notes. You can still write your entry.")
        }
        .confirmationDialog("Delete this entry?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let existing { context.delete(existing); context.saveQuietly() }
                dismiss()
            }
        }
        .sensoryFeedback(.success, trigger: saved)
    }

    @ViewBuilder
    private var voiceSection: some View {
        if recorder.isRecording {
            HStack(spacing: Lune.Space.m) {
                Circle().fill(Lune.danger).frame(width: 10, height: 10)
                    .opacity(recorder.elapsed.truncatingRemainder(dividingBy: 1) < 0.5 ? 1 : 0.3)
                Text(Duration.seconds(recorder.elapsed), format: .time(pattern: .minuteSecond)).monospacedDigit()
                MemoryLevelMeter(levels: recorder.levels).frame(height: 28)
                Button { voice = recorder.stop() } label: {
                    Image(systemName: "stop.circle.fill").font(.system(size: 34)).foregroundStyle(Lune.danger)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Stop recording"))
            }
        } else if let voice {
            HStack {
                MemoryVoicePlayButton(data: voice, large: true)
                Spacer()
                Button(role: .destructive) { self.voice = nil } label: { Label("Delete recording", systemImage: "trash") }
                    .labelStyle(.iconOnly)
                    .accessibilityLabel(Text("Delete recording"))
                Button { Task { await recorder.start() } } label: { Label("Record again", systemImage: "arrow.counterclockwise") }
                    .labelStyle(.iconOnly)
                    .accessibilityLabel(Text("Record again"))
            }
            .buttonStyle(.borderless)
        } else {
            Button { Task { await recorder.start() } } label: {
                Label("Start recording", systemImage: "mic.circle.fill").font(.headline)
            }
            Text("Up to 5 minutes. Recordings stay on this device.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var titlePrompt: String {
        switch kind {
        case .restaurant: String(localized: "Restaurant name")
        case .return_to: String(localized: "Place you'd return to")
        case .moment: String(localized: "The moment")
        case .story: String(localized: "Story title")
        default: String(localized: "Title")
        }
    }

    private var textPrompt: String {
        switch kind {
        case .restaurant: String(localized: "What to order, price, booking tips…")
        case .return_to: String(localized: "Why you'd come back")
        case .anecdote: String(localized: "What happened?")
        case .voice: String(localized: "Optional transcript or note")
        case .story: String(localized: "Your story")
        default: String(localized: "Write something…")
        }
    }

    private var canSave: Bool {
        !recorder.isRecording && (!title.trimmingCharacters(in: .whitespaces).isEmpty || !text.trimmingCharacters(in: .whitespaces).isEmpty
            || voice != nil || rating != nil || !photoIDs.isEmpty)
    }

    private struct PlaceChoice { let name: String; let lat: Double?; let lon: Double? }

    private var placeSuggestions: [PlaceChoice] {
        var out: [PlaceChoice] = trip.liveStops.map { PlaceChoice(name: $0.name, lat: $0.lat, lon: $0.lon) }
        let cal = Calendar.current
        let sameDay = trip.liveEvents.filter { e in e.startAt.map { cal.isDate($0, inSameDayAs: date) } ?? false }
        for e in sameDay {
            if let loc = e.location, !loc.name.isEmpty { out.append(PlaceChoice(name: loc.name, lat: loc.lat, lon: loc.lon)) }
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.name).inserted }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        switch target {
        case .new(let k, let d):
            kind = k
            date = d
            if k == .voice { Task { await recorder.start() } }
        case .edit(let e):
            kind = MemoryJournalKind(raw: e.kindRaw)
            title = e.title
            text = e.text
            date = e.date
            rating = e.rating
            mood = e.mood
            isFavorite = e.isFavorite
            placeName = e.placeName ?? ""
            lat = e.lat
            lon = e.lon
            voice = e.voiceNote
            photoIDs = e.photoIDs
        }
    }

    private func save() {
        let entry: JournalEntry
        if let existing { entry = existing } else {
            entry = JournalEntry(kind: kind.rawValue, date: date)
            entry.trip = trip
            context.insert(entry)
        }
        if entry.kindRaw != kind.rawValue || existing == nil { entry.kindRaw = kind.rawValue }
        entry.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if entry.text != text { entry.text = text; if entry.aiGenerated { entry.aiGenerated = false } }
        entry.date = date
        entry.rating = rating
        entry.mood = mood
        entry.isFavorite = isFavorite
        let place = placeName.trimmingCharacters(in: .whitespaces)
        entry.placeName = place.isEmpty ? nil : place
        let matched = placeSuggestions.first { $0.name == place }
        entry.lat = matched?.lat ?? (place == existing?.placeName ? lat : nil)
        entry.lon = matched?.lon ?? (place == existing?.placeName ? lon : nil)
        entry.voiceNote = voice
        entry.photoIDs = photoIDs
        context.saveQuietly()
        saved += 1
        dismiss()
    }
}

// MARK: - Voice recording & playback

@Observable
final class MemoryVoiceRecorder {
    private(set) var isRecording = false
    private(set) var elapsed: TimeInterval = 0
    private(set) var levels: [Float] = []
    var permissionDenied = false
    private var recorder: AVAudioRecorder?
    private var meterTask: Task<Void, Never>?
    private let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).m4a")
    static let maxDuration: TimeInterval = 300

    func start() async {
        guard !isRecording else { return }
        let granted: Bool
        switch AVAudioApplication.shared.recordPermission {
        case .granted: granted = true
        case .denied: granted = false
        default: granted = await AVAudioApplication.requestRecordPermission()
        }
        guard granted else { permissionDenied = true; return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC), AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
            ]
            let r = try AVAudioRecorder(url: url, settings: settings)
            r.isMeteringEnabled = true
            guard r.record(forDuration: Self.maxDuration) else { return }
            recorder = r
            isRecording = true
            elapsed = 0
            levels = []
            meterTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, let r = self.recorder else { return }
                    if !r.isRecording { _ = self.stop(); return }
                    r.updateMeters()
                    let db = r.averagePower(forChannel: 0)
                    self.levels.append(max(0, min(1, (db + 50) / 50)))
                    if self.levels.count > 40 { self.levels.removeFirst(self.levels.count - 40) }
                    self.elapsed = r.currentTime
                    try? await Task.sleep(for: .milliseconds(80))
                }
            }
        } catch {
            isRecording = false
        }
    }

    /// Stops and returns the recorded audio (AAC in an .m4a container).
    @discardableResult
    func stop() -> Data? {
        meterTask?.cancel()
        meterTask = nil
        recorder?.stop()
        recorder = nil
        isRecording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let data = try? Data(contentsOf: url)
        try? FileManager.default.removeItem(at: url)
        return data
    }

    func discard() {
        if isRecording { _ = stop() }
    }
}

struct MemoryLevelMeter: View {
    let levels: [Float]
    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule().fill(Lune.coral).frame(width: 3, height: max(3, CGFloat(level) * 28))
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .animation(.linear(duration: 0.08), value: levels.count)
        .accessibilityHidden(true)
    }
}

@Observable
final class MemoryVoicePlayer {
    static let shared = MemoryVoicePlayer()
    private(set) var playingID: Int?
    private(set) var progress: Double = 0
    private var player: AVAudioPlayer?
    private var tick: Task<Void, Never>?

    func toggle(_ data: Data) {
        let id = data.hashValue
        if playingID == id { stop(); return }
        stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(data: data)
            p.prepareToPlay()
            p.play()
            player = p
            playingID = id
            tick = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self, let p = self.player else { return }
                    if !p.isPlaying { self.stop(); return }
                    self.progress = p.duration > 0 ? p.currentTime / p.duration : 0
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
        } catch {
            stop()
        }
    }

    func stop() {
        tick?.cancel()
        tick = nil
        player?.stop()
        player = nil
        playingID = nil
        progress = 0
    }

    static func duration(of data: Data) -> TimeInterval? { (try? AVAudioPlayer(data: data))?.duration }
}

struct MemoryVoicePlayButton: View {
    let data: Data
    var large = false
    @State private var duration: TimeInterval?
    private var player: MemoryVoicePlayer { .shared }

    var body: some View {
        let playing = player.playingID == data.hashValue
        Button { player.toggle(data) } label: {
            HStack(spacing: 6) {
                ZStack {
                    Circle().stroke(Lune.accent.opacity(0.25), lineWidth: 3)
                    Circle().trim(from: 0, to: playing ? player.progress : 0).stroke(Lune.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: large ? 14 : 10, weight: .bold))
                        .foregroundStyle(Lune.accent)
                }
                .frame(width: large ? 40 : 28, height: large ? 40 : 28)
                if let duration {
                    Text(Duration.seconds(duration), format: .time(pattern: .minuteSecond)).font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .task { duration = MemoryVoicePlayer.duration(of: data) }
        .accessibilityLabel(Text(playing ? "Pause voice note" : "Play voice note"))
    }
}
