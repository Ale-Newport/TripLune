import AVFoundation
import SwiftUI
@preconcurrency import Translation

/// Common phrases (including the traveller's dietary needs) and a free-text translator, translated on device by
/// Apple's Translation framework. Downloaded languages work offline.
struct PhrasebookView: View {
    let countryCode: String?
    var dietary: [String] = []

    struct Phrase: Identifiable, Hashable {
        let id: String
        let section: String
        let english: String
    }

    enum Job: Equatable { case phrases, text(String), prepare }

    @State private var target: Locale.Language?
    @State private var languages: [Locale.Language] = []
    @State private var status: LanguageAvailability.Status?
    @State private var config: TranslationSession.Configuration?
    @State private var job: Job = .phrases
    @State private var translations: [String: String] = [:]
    @State private var working = false
    @State private var errorText: String?
    @State private var input = ""
    @State private var output: String?
    @State private var showing: ShownPhrase?
    @State private var speaker = AVSpeechSynthesizer()
    @FocusState private var inputFocused: Bool

    struct ShownPhrase: Identifiable { let id = UUID(); let english: String; let translated: String }

    private let english = Locale.Language(identifier: "en")

    private var phrases: [Phrase] {
        var out: [Phrase] = []
        func add(_ section: String, _ items: [String]) {
            for (i, text) in items.enumerated() { out.append(Phrase(id: "\(section)-\(i)", section: section, english: text)) }
        }
        add(String(localized: "Basics"), [
            String(localized: "Hello"), String(localized: "Thank you"), String(localized: "Please"), String(localized: "Excuse me"),
            String(localized: "Sorry, I don't understand"), String(localized: "Do you speak English?"),
            String(localized: "Could you write it down, please?"),
        ])
        add(String(localized: "Getting around"), [
            String(localized: "Where is the train station?"), String(localized: "How do I get to this address?"),
            String(localized: "A ticket to the city centre, please"), String(localized: "Where is the toilet?"),
        ])
        var food = [
            String(localized: "A table for two, please"), String(localized: "The bill, please"), String(localized: "Can I pay by card?"),
            String(localized: "Tap water, please"),
        ]
        food.insert(contentsOf: Self.dietaryPhrases(dietary), at: 0)
        add(String(localized: "Eating out"), food)
        add(String(localized: "Shopping"), [String(localized: "How much is this?"), String(localized: "Can I have a receipt?")])
        add(String(localized: "Help"), [
            String(localized: "Help!"), String(localized: "Please call an ambulance"), String(localized: "I need a doctor"),
            String(localized: "Where is the nearest pharmacy?"), String(localized: "I've lost my passport"), String(localized: "Call the police"),
        ])
        return out
    }

    private var sections: [String] {
        var seen = Set<String>()
        return phrases.map(\.section).filter { seen.insert($0).inserted }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Lune.Space.xl) {
                languageCard
                if let target, target.languageCode == english.languageCode {
                    Label("English is the main language here. Pick another language above if you need one.", systemImage: "info.circle")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else if status == .unsupported {
                    Label("Apple Translation doesn't support this language yet.", systemImage: "exclamationmark.triangle")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else if target != nil {
                    translatorCard
                    phrasesList
                }
                Text("Machine translation by Apple, on this iPhone — it may not be perfect. Downloaded languages work without a connection.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(Lune.Space.l)
        }
        .scrollDismissesKeyboard(.interactively)
        .luneScreenBackground()
        .navigationTitle("Phrasebook")
        .translationTask(config) { session in
            await run(session)
        }
        .sheet(item: $showing) { phrase in ShowPhraseSheet(english: phrase.english, translated: phrase.translated) { speak(phrase.translated) } }
        .task {
            if target == nil, let cc = countryCode { target = PhraseLanguage.language(forCountry: cc) }
            languages = await TranslationAvailability.supportedLanguages()
                .sorted { PhraseLanguage.displayName($0).localizedStandardCompare(PhraseLanguage.displayName($1)) == .orderedAscending }
        }
        .task(id: target?.minimalIdentifier) { await refreshStatus(autoTranslate: true) }
    }

    // MARK: Language

    private var languageCard: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            HStack {
                Image(systemName: "character.bubble.fill").font(.title2).foregroundStyle(Lune.accent).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(target.map(PhraseLanguage.displayName) ?? String(localized: "Choose a language")).font(.luneTitle3)
                    statusLine
                }
                Spacer()
                Menu {
                    Picker("Language", selection: Binding(get: { target?.minimalIdentifier ?? "" },
                                                           set: { id in target = Locale.Language(identifier: id); translations = [:]; output = nil })) {
                        ForEach(languages, id: \.minimalIdentifier) { l in Text(PhraseLanguage.displayName(l)).tag(l.minimalIdentifier) }
                    }
                } label: {
                    Text("Change").font(.subheadline.weight(.semibold))
                }
                .disabled(languages.isEmpty)
            }
            if status == .supported {
                Button {
                    trigger(.prepare)
                } label: { Label("Download for offline use", systemImage: "arrow.down.circle") }
                .buttonStyle(.bordered)
                .disabled(!Connectivity.shared.isOnline)
            }
            if let errorText { Text(errorText).font(.caption).foregroundStyle(Lune.warning) }
        }
        .luneCard()
    }

    @ViewBuilder private var statusLine: some View {
        switch status {
        case .installed: Label("Available offline", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(Lune.lagoon)
        case .supported: Label("Needs a one-time download", systemImage: "arrow.down.circle").font(.caption).foregroundStyle(.secondary)
        case .unsupported: Label("Not supported", systemImage: "xmark.circle").font(.caption).foregroundStyle(.secondary)
        default: EmptyView()
        }
    }

    private func refreshStatus(autoTranslate: Bool) async {
        guard let target else { status = nil; return }
        status = await TranslationAvailability.status(from: english, to: target)
        if autoTranslate, status == .installed, translations.isEmpty { trigger(.phrases) }
    }

    // MARK: Translator

    private var translatorCard: some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            TextField("Type something to translate", text: $input, axis: .vertical)
                .lineLimit(1...4)
                .focused($inputFocused)
                .submitLabel(.go)
                .onSubmit(translateInput)
            HStack {
                Button(action: translateInput) {
                    Label("Translate", systemImage: "arrow.right.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(Lune.accent)
                .disabled(input.nonBlankOrNil == nil || working)
                if working { ProgressView().padding(.leading, 6) }
                Spacer()
            }
            if let output {
                VStack(alignment: .leading, spacing: 8) {
                    Text(output).font(.title3.weight(.semibold)).textSelection(.enabled)
                    HStack(spacing: Lune.Space.m) {
                        Button { speak(output) } label: { Label("Listen", systemImage: "speaker.wave.2.fill") }
                        Button { UIPasteboard.general.string = output } label: { Label("Copy", systemImage: "doc.on.doc") }
                        Button { showing = ShownPhrase(english: input, translated: output) } label: { Label("Show", systemImage: "arrow.up.left.and.arrow.down.right") }
                    }
                    .font(.subheadline)
                    .buttonStyle(.borderless)
                }
                .padding(Lune.Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Lune.accent.opacity(0.08), in: .rect(cornerRadius: Lune.Radius.s, style: .continuous))
            }
        }
        .luneCard()
    }

    private func translateInput() {
        guard let text = input.nonBlankOrNil else { return }
        inputFocused = false
        trigger(.text(text))
    }

    // MARK: Phrases

    private var phrasesList: some View {
        VStack(alignment: .leading, spacing: Lune.Space.l) {
            if translations.isEmpty {
                Button {
                    trigger(.phrases)
                } label: { Label("Translate phrases", systemImage: "text.bubble") }
                .buttonStyle(.lunePrimary)
                .disabled(working)
            }
            ForEach(sections, id: \.self) { section in
                VStack(alignment: .leading, spacing: Lune.Space.s) {
                    SectionHeader(title: LocalizedStringKey(section))
                    ForEach(phrases.filter { $0.section == section }) { phrase in phraseRow(phrase) }
                }
            }
        }
    }

    private func phraseRow(_ phrase: Phrase) -> some View {
        let translated = translations[phrase.id]
        return HStack(alignment: .center, spacing: Lune.Space.m) {
            VStack(alignment: .leading, spacing: 3) {
                if let translated {
                    Text(translated).font(.headline).textSelection(.enabled)
                }
                Text(phrase.english).font(translated == nil ? .headline : .subheadline).foregroundStyle(translated == nil ? .primary : .secondary)
            }
            Spacer(minLength: 0)
            if let translated {
                Button { speak(translated) } label: { Image(systemName: "speaker.wave.2.fill") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(Text("Listen"))
            }
        }
        .padding(Lune.Space.m)
        .background(Lune.surface, in: .rect(cornerRadius: Lune.Radius.s, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { if let translated { showing = ShownPhrase(english: phrase.english, translated: translated) } }
        .accessibilityElement(children: .combine)
        .accessibilityHint(translated != nil ? Text("Double-tap to show it large") : Text(""))
        .accessibilityAction(named: Text("Listen")) { if let translated { speak(translated) } }
    }

    // MARK: Translation session

    private func trigger(_ newJob: Job) {
        guard let target else { return }
        errorText = nil
        job = newJob
        working = true
        if config == nil || config?.target != target {
            config = TranslationSession.Configuration(source: english, target: target)
        } else {
            config?.invalidate()
        }
    }

    private func run(_ session: TranslationSession) async {
        defer { working = false }
        do {
            switch job {
            case .prepare:
                try await session.prepareTranslation()
                await refreshStatus(autoTranslate: false)
                job = .phrases
                let responses = try await session.translations(from: TranslationAvailability.requests(phrases.map { [$0.id, $0.english] }))
                apply(responses)
            case .phrases:
                let responses = try await session.translations(from: TranslationAvailability.requests(phrases.map { [$0.id, $0.english] }))
                apply(responses)
                await refreshStatus(autoTranslate: false)
            case .text(let text):
                output = try await session.translate(text).targetText
                await refreshStatus(autoTranslate: false)
            }
        } catch {
            errorText = Connectivity.shared.isOnline
                ? String(localized: "Translation didn't finish. Try again, or download the language first.")
                : String(localized: "This language isn't downloaded yet. Connect once to download it for offline use.")
        }
    }

    private func apply(_ responses: [TranslationSession.Response]) {
        var map = translations
        for r in responses { if let id = r.clientIdentifier { map[id] = r.targetText } }
        withAnimation { translations = map }
    }

    private func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = target.flatMap { AVSpeechSynthesisVoice(language: $0.maximalIdentifier) ?? AVSpeechSynthesisVoice(language: $0.minimalIdentifier) }
        speaker.stopSpeaking(at: .immediate)
        speaker.speak(utterance)
    }

    // MARK: Dietary phrases

    /// Phrases for the profile's dietary needs (free-form values from onboarding/profile).
    static func dietaryPhrases(_ dietary: [String]) -> [String] {
        var out: [String] = []
        for raw in dietary {
            let d = raw.lowercased().replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
            let phrase: String
            if d.contains("vegan") { phrase = String(localized: "I'm vegan. I don't eat meat, fish, eggs, dairy or honey.") }
            else if d.contains("pescatarian") { phrase = String(localized: "I don't eat meat, but I do eat fish.") }
            else if d.contains("vegetarian") { phrase = String(localized: "I'm vegetarian. I don't eat meat or fish.") }
            else if d.contains("coeliac") || d.contains("celiac") { phrase = String(localized: "I have coeliac disease. I can't eat any gluten.") }
            else if d.contains("gluten") { phrase = String(localized: "I can't eat gluten (wheat, barley or rye).") }
            else if d.contains("lactose") || d.contains("dairy") { phrase = String(localized: "I can't have milk or dairy products.") }
            else if d.contains("peanut") { phrase = String(localized: "I'm allergic to peanuts. It's serious.") }
            else if d.contains("nut") { phrase = String(localized: "I'm allergic to nuts. It's serious.") }
            else if d.contains("shellfish") || d.contains("seafood") { phrase = String(localized: "I'm allergic to shellfish.") }
            else if d.contains("egg") { phrase = String(localized: "I can't eat eggs.") }
            else if d.contains("halal") { phrase = String(localized: "I only eat halal food.") }
            else if d.contains("kosher") { phrase = String(localized: "I only eat kosher food.") }
            else if d.contains("pork") { phrase = String(localized: "I don't eat pork.") }
            else if d.contains("alcohol") { phrase = String(localized: "I don't drink alcohol.") }
            else if d.contains("diabet") { phrase = String(localized: "I'm diabetic. Low sugar, please.") }
            else if d.contains("none") || d.isEmpty { continue }
            else { phrase = String(localized: "I have a dietary requirement: \(raw).") }
            if !out.contains(phrase) { out.append(phrase) }
        }
        return out
    }
}

/// LanguageAvailability isn't Sendable, so it's created and used off the main actor.
nonisolated enum TranslationAvailability {
    /// Builds requests from plain strings ([id, text]) outside the main actor's region.
    static func requests(_ items: [[String]]) -> [TranslationSession.Request] {
        items.compactMap { pair in pair.count == 2 ? TranslationSession.Request(sourceText: pair[1], clientIdentifier: pair[0]) : nil }
    }

    @concurrent static func supportedLanguages() async -> [Locale.Language] {
        await LanguageAvailability().supportedLanguages
    }

    @concurrent static func status(from source: Locale.Language, to target: Locale.Language) async -> LanguageAvailability.Status {
        await LanguageAvailability().status(from: source, to: target)
    }
}

/// Large, high-contrast card to show a phrase to someone.
struct ShowPhraseSheet: View {
    let english: String
    let translated: String
    let speak: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: Lune.Space.xl) {
            Spacer()
            Text(translated)
                .font(.display(44, weight: .bold))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.4)
                .textSelection(.enabled)
            Text(english).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Spacer()
            HStack(spacing: Lune.Space.m) {
                Button(action: speak) { Label("Listen", systemImage: "speaker.wave.2.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.lunePrimary)
                Button("Close") { dismiss() }
                    .buttonStyle(.bordered).controlSize(.large)
            }
        }
        .padding(Lune.Space.xl)
        .presentationDetents([.large])
    }
}
