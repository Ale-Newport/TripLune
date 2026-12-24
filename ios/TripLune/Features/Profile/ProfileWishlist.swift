import SwiftData
import SwiftUI

enum WishlistKind: String, CaseIterable, Identifiable {
    case country, city, stay, experience, restaurant
    var id: String { rawValue }
    var label: LocalizedStringResource {
        switch self { case .country: "Country"; case .city: "City"; case .stay: "Stay"; case .experience: "Experience"; case .restaurant: "Restaurant" }
    }
    var symbol: String {
        switch self {
        case .country: "globe.europe.africa.fill"; case .city: "building.2.fill"; case .stay: "bed.double.fill"
        case .experience: "star.fill"; case .restaurant: "fork.knife"
        }
    }
    var color: Color {
        switch self {
        case .country: Lune.lagoon; case .city: Lune.accent; case .stay: EventKind.stay.color
        case .experience: EventKind.activity.color; case .restaurant: EventKind.restaurant.color
        }
    }
    init(raw: String) { self = WishlistKind(rawValue: raw) ?? .experience }
}

struct ProfileWishlistRow: View {
    let item: WishlistItem
    var body: some View {
        let kind = WishlistKind(raw: item.kindRaw)
        HStack(spacing: Lune.Space.m) {
            Group {
                if let code = item.countryCode, kind == .country {
                    Text(ProfileCountryCentroids.flag(code)).font(.title3)
                } else {
                    Image(systemName: kind.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                }
            }
            .frame(width: 36, height: 36)
            .background(kind == .country ? AnyShapeStyle(Color.primary.opacity(0.06)) : AnyShapeStyle(kind.color.gradient), in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text(item.subtitle?.isEmpty == false ? item.subtitle! : String(localized: kind.label))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct ProfileWishlistView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WishlistItem.createdAt, order: .reverse) private var items: [WishlistItem]
    @State private var filter: WishlistKind?
    @State private var showNew = false

    var body: some View {
        List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ChoiceChip(title: "All", isOn: filter == nil) { filter = nil }
                        ForEach(WishlistKind.allCases) { k in
                            ChoiceChip(title: LocalizedStringKey(String(localized: k.label)), symbol: k.symbol, isOn: filter == k) {
                                filter = filter == k ? nil : k
                            }
                        }
                    }
                }
                .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                .listRowBackground(Color.clear)
            }
            let shown = items.filter { filter == nil || $0.kindRaw == filter!.rawValue }
            if shown.isEmpty {
                ContentUnavailableView("Nothing here yet", systemImage: "heart.text.square",
                                       description: Text("Save the places and experiences you dream about."))
            }
            ForEach(shown) { item in
                NavigationLink { ProfileWishlistEditor(item: item) } label: { ProfileWishlistRow(item: item) }
            }
            .onDelete { offsets in
                for i in offsets { context.delete(shown[i]) }
                context.saveQuietly()
            }
        }
        .navigationTitle("Wishlist")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { Button { showNew = true } label: { Label("Add", systemImage: "plus") } }
        }
        .sheet(isPresented: $showNew) { NavigationStack { ProfileWishlistEditor(item: nil) } }
    }
}

struct ProfileWishlistEditor: View {
    let item: WishlistItem?
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @State private var kind: WishlistKind = .city
    @State private var title = ""
    @State private var subtitle = ""
    @State private var countryCode: String?
    @State private var url = ""
    @State private var notes = ""
    @State private var loaded = false
    @State private var confirmDelete = false

    var body: some View {
        Form {
            Section {
                Picker("Kind", selection: $kind) {
                    ForEach(WishlistKind.allCases) { k in Label { Text(k.label) } icon: { Image(systemName: k.symbol) }.tag(k) }
                }
                if kind == .country {
                    Picker("Country", selection: Binding(get: { countryCode ?? "" }, set: { code in
                        countryCode = code.isEmpty ? nil : code
                        if !code.isEmpty { title = ProfileCountryCentroids.name(code) }
                    })) {
                        Text("Choose…").tag("")
                        ForEach(ProfileCountryCentroids.codes, id: \.self) { code in
                            Text("\(ProfileCountryCentroids.flag(code)) \(ProfileCountryCentroids.name(code))").tag(code)
                        }
                    }
                } else {
                    TextField(titlePrompt, text: $title)
                    TextField("Where? (city, country)", text: $subtitle)
                }
            }
            Section {
                TextField("Link (optional)", text: $url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Notes", text: $notes, axis: .vertical).lineLimit(2...6)
            }
            if item != nil {
                Section {
                    Button {
                        let place = [title, subtitle].filter { !$0.isEmpty }.joined(separator: ", ")
                        appState.ask(String(localized: "Help me plan a trip to \(place). Use my travel preferences."))
                    } label: {
                        Label("Plan a trip with the assistant", systemImage: "sparkles")
                    }
                    if let link = URL(string: url), link.scheme?.hasPrefix("http") == true {
                        Link(destination: link) { Label("Open link", systemImage: "safari") }
                    }
                    Button("Delete", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .navigationTitle(item == nil ? "Add to wishlist" : "Wishlist")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if item == nil { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save", action: save).disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .confirmationDialog("Delete from wishlist?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let item { context.delete(item); context.saveQuietly() }
                dismiss()
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let item {
                kind = WishlistKind(raw: item.kindRaw)
                title = item.title
                subtitle = item.subtitle ?? ""
                countryCode = item.countryCode
                url = item.url ?? ""
                notes = item.notes
            }
        }
    }

    private var titlePrompt: String {
        switch kind {
        case .city: String(localized: "City")
        case .stay: String(localized: "Hotel, cabin, ryokan…")
        case .experience: String(localized: "Northern lights, a cooking class…")
        case .restaurant: String(localized: "Restaurant")
        case .country: String(localized: "Country")
        }
    }

    private func save() {
        let target: WishlistItem
        if let item { target = item } else {
            target = WishlistItem(kind: kind.rawValue, title: title)
            context.insert(target)
        }
        target.kindRaw = kind.rawValue
        target.title = title.trimmingCharacters(in: .whitespaces)
        target.subtitle = kind == .country ? nil : (subtitle.isEmpty ? nil : subtitle)
        target.countryCode = kind == .country ? countryCode : target.countryCode
        if kind == .country, let code = countryCode, let c = ProfileCountryCentroids.centroid(code) {
            target.lat = c.lat
            target.lon = c.lon
        }
        target.url = url.trimmingCharacters(in: .whitespaces).isEmpty ? nil : url.trimmingCharacters(in: .whitespaces)
        target.notes = notes
        context.saveQuietly()
        dismiss()
    }
}
