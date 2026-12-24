import SwiftData
import SwiftUI

struct CollabPollsSection: View {
    let trip: Trip
    let model: CollabModel
    @State private var showEditor = false
    @State private var voting: String?
    @State private var votes = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Lune.Space.l) {
            if model.canEdit {
                Button { showEditor = true } label: { Label("New poll", systemImage: "plus.bubble.fill") }
                    .buttonStyle(.lunePrimary)
            }
            if model.polls.isEmpty {
                Text("Can't decide between two stays or where to eat? Start a poll — everyone on the trip can vote.")
                    .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, Lune.Space.m)
            }
            ForEach(model.polls) { poll in
                pollCard(poll)
            }
        }
        .sheet(isPresented: $showEditor) {
            NavigationStack { CollabPollEditor(trip: trip) { model.replace($0) } }
        }
        .sensoryFeedback(.selection, trigger: votes)
    }

    private func pollCard(_ poll: CollabPoll) -> some View {
        VStack(alignment: .leading, spacing: Lune.Space.m) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: poll.kindSymbol).foregroundStyle(Lune.accent)
                Text(poll.question).font(.headline)
                Spacer()
                if poll.closed { Pill(text: "Closed", systemImage: "lock.fill") }
            }
            ForEach(poll.options) { option in
                optionRow(poll, option)
            }
            HStack {
                Text(poll.totalVotes == 1 ? "1 vote" : "\(poll.totalVotes) votes")
                if poll.multiple { Text(verbatim: "·"); Text("Pick any") }
                if let closes = poll.closesAt, !poll.closed {
                    Text(verbatim: "·"); Text("Closes \(closes.formatted(.relative(presentation: .named)))")
                }
                Spacer()
                if model.canEdit && !poll.closed {
                    Button("Close poll") { Task { await close(poll) } }.font(.caption.weight(.semibold))
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .luneCard()
    }

    private func optionRow(_ poll: CollabPoll, _ option: CollabPoll.Option) -> some View {
        let count = poll.counts[option.id] ?? 0
        let fraction = poll.totalVotes > 0 ? Double(count) / Double(poll.totalVotes) : 0
        let mine = poll.myVote.contains(option.id)
        let leading = poll.closed && poll.leader == option.id && count > 0
        return Button {
            Task { await vote(poll, option) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Image(systemName: mine ? (poll.multiple ? "checkmark.square.fill" : "checkmark.circle.fill") : (poll.multiple ? "square" : "circle"))
                        .foregroundStyle(mine ? Lune.accent : .secondary)
                    Text(option.label).font(.subheadline.weight(mine || leading ? .semibold : .regular)).foregroundStyle(.primary)
                        .multilineTextAlignment(.leading)
                    if leading { Image(systemName: "crown.fill").foregroundStyle(Lune.gold).font(.caption) }
                    Spacer()
                    if voting == option.id { ProgressView().controlSize(.small) } else {
                        Text("\(count)").font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.07))
                        Capsule().fill(mine ? Lune.accent : Lune.accent.opacity(0.45)).frame(width: geo.size.width * fraction)
                    }
                }
                .frame(height: 6)
                .animation(.spring(duration: 0.4), value: fraction)
                if let detail = option.detail, !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                if let names = poll.voters[option.id], !names.isEmpty {
                    Text(names.joined(separator: ", ")).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(poll.closed || voting != nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(mine ? .isSelected : [])
        .accessibilityValue(Text("\(count) votes"))
        .accessibilityHint(Text(poll.closed ? "Poll closed" : "Votes for this option"))
    }

    private func vote(_ poll: CollabPoll, _ option: CollabPoll.Option) async {
        var ids = poll.myVote
        if poll.multiple {
            if ids.contains(option.id) { ids.removeAll { $0 == option.id } } else { ids.append(option.id) }
        } else {
            ids = ids == [option.id] ? [] : [option.id]
        }
        voting = option.id
        defer { voting = nil }
        do {
            model.replace(try await CollabAPI.vote(trip.id, pollID: poll.id, optionIDs: ids))
            votes += 1
        } catch { model.error = error.localizedDescription }
    }

    private func close(_ poll: CollabPoll) async {
        do { model.replace(try await CollabAPI.close(trip.id, pollID: poll.id)) } catch { model.error = error.localizedDescription }
    }
}

struct CollabPollEditor: View {
    let trip: Trip
    let onCreated: (CollabPoll) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var kind = "generic"
    @State private var options: [Draft] = [Draft(), Draft()]
    @State private var multiple = false
    @State private var hasDeadline = false
    @State private var deadline = Calendar.current.date(byAdding: .day, value: 3, to: .now) ?? .now
    @State private var saving = false
    @State private var error: String?

    struct Draft: Identifiable, Hashable {
        let id = UUID()
        var label = ""
        var detail: String?
        var eventID: UUID?
    }

    var body: some View {
        Form {
            Section {
                TextField("Question", text: $question, axis: .vertical)
                Picker("Type", selection: $kind) {
                    Text("General").tag("generic")
                    Text("Destination").tag("destination")
                    Text("Stay").tag("stay")
                    Text("Activity").tag("activity")
                    Text("Date").tag("date")
                }
            }
            Section {
                ForEach($options) { $o in
                    HStack {
                        if o.eventID != nil { Image(systemName: "link").foregroundStyle(Lune.accent).accessibilityLabel(Text("From the trip")) }
                        TextField("Option", text: $o.label)
                    }
                }
                .onDelete { options.remove(atOffsets: $0) }
                Button { options.append(Draft()) } label: { Label("Add option", systemImage: "plus") }
                    .disabled(options.count >= 12)
                Menu {
                    let stays = trip.liveEvents.filter { $0.kind == .stay }
                    if !stays.isEmpty {
                        Section("Stays") { ForEach(stays) { e in Button(e.title) { add(e) } } }
                    }
                    let others = trip.liveEvents.filter { $0.kind != .stay && $0.kind != .note }
                    if !others.isEmpty {
                        Section("Plans") { ForEach(others.prefix(40)) { e in Button(e.title) { add(e) } } }
                    }
                    if !trip.liveStops.isEmpty {
                        Section("Stops") {
                            ForEach(trip.liveStops) { s in Button(s.name) { addText(s.name) } }
                        }
                    }
                } label: {
                    Label("Add from this trip", systemImage: "list.bullet.rectangle")
                }
                .disabled(options.count >= 12)
            } header: {
                Text("Options")
            } footer: {
                Text("2–12 options.")
            }
            Section {
                Toggle("Allow several choices", isOn: $multiple)
                Toggle("Close automatically", isOn: $hasDeadline)
                if hasDeadline { DatePicker("Closes", selection: $deadline, in: Date.now...) }
            }
            if let error { Section { Text(error).foregroundStyle(Lune.warning) } }
        }
        .navigationTitle("New poll")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if saving { ProgressView() } else { Button("Create") { Task { await create() } }.disabled(!valid) }
            }
        }
    }

    private var cleanOptions: [Draft] { options.filter { !$0.label.trimmingCharacters(in: .whitespaces).isEmpty } }
    private var valid: Bool { !question.trimmingCharacters(in: .whitespaces).isEmpty && cleanOptions.count >= 2 && cleanOptions.count <= 12 }

    private func add(_ e: TripEvent) {
        var detail: [String] = []
        if let s = e.startAt { detail.append(s.formatted(.dateTime.weekday(.abbreviated).day().month().hour().minute())) }
        if let place = e.location?.name, place != e.title { detail.append(place) }
        if let price = e.priceAmount, let ccy = e.priceCurrency { detail.append(MoneyFormat.string(price, ccy)) }
        let draft = Draft(label: String(e.title.prefix(200)), detail: detail.joined(separator: " · "), eventID: e.id)
        place(draft)
        if kind == "generic" { kind = e.kind == .stay ? "stay" : "activity" }
    }

    private func addText(_ text: String) {
        place(Draft(label: text))
        if kind == "generic" { kind = "destination" }
    }

    private func place(_ draft: Draft) {
        if let i = options.firstIndex(where: { $0.label.trimmingCharacters(in: .whitespaces).isEmpty }) { options[i] = draft }
        else if options.count < 12 { options.append(draft) }
    }

    private func create() async {
        saving = true
        defer { saving = false }
        do {
            let poll = try await CollabAPI.createPoll(
                trip.id, question: question.trimmingCharacters(in: .whitespacesAndNewlines), kind: kind,
                options: cleanOptions.map { CollabAPI.NewOption(label: $0.label.trimmingCharacters(in: .whitespaces), detail: $0.detail, eventID: $0.eventID) },
                multiple: multiple, closesAt: hasDeadline ? deadline : nil)
            onCreated(poll)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }
}
