import SwiftUI

/// Currency converter on ECB reference rates (CurrencyService), saved for offline use with the date they're from.
struct CurrencyConverterView: View {
    @State var from: String
    @State var to: String

    @State private var amount: Double? = 100
    @State private var loadError: String?
    @State private var loading = false
    @State private var swapPulse = 0
    @FocusState private var amountFocused: Bool

    private let common = ["EUR", "USD", "GBP", "JPY", "CHF", "AUD", "CAD", "CNY", "SEK", "NOK", "DKK", "PLN", "CZK", "HUF", "RON", "BGN",
                          "TRY", "ISK", "MXN", "BRL", "INR", "IDR", "THB", "SGD", "HKD", "KRW", "MYR", "PHP", "NZD", "ZAR", "ILS"]

    private var service: CurrencyService { CurrencyService.shared }

    private var rate: Double? { service.convertCached(1, from: from, to: to) }
    private var rateDate: String? {
        let date = service.tables[from]?.date ?? service.tables[to]?.date
        return date?.isEmpty == false ? date : nil
    }
    private var currencies: [String] {
        var set = Set(common)
        for t in service.tables.values { set.formUnion(t.rates.keys) }
        set.insert(from)
        set.insert(to)
        return set.sorted()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Lune.Space.xl) {
                converterCard
                rateInfo
                if let rate, rate > 0 { quickTable(rate) }
            }
            .padding(Lune.Space.l)
        }
        .scrollDismissesKeyboard(.interactively)
        .luneScreenBackground()
        .navigationTitle("Currency")
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { amountFocused = false }
            }
        }
        .task(id: from + to) { await load() }
        .sensoryFeedback(.impact(weight: .light), trigger: swapPulse)
    }

    private var converterCard: some View {
        VStack(spacing: Lune.Space.m) {
            HStack(alignment: .center) {
                currencyMenu($from)
                TextField("Amount", value: $amount, format: .number.precision(.fractionLength(0...2)))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .font(.display(34))
                    .focused($amountFocused)
                    .accessibilityLabel(Text("Amount in \(from)"))
            }
            HStack {
                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
                Button {
                    withAnimation(.spring(duration: 0.35)) {
                        let previous = from
                        from = to
                        to = previous
                    }
                    swapPulse += 1
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .frame(width: 40, height: 40)
                        .background(Lune.accent.gradient, in: .circle)
                        .rotationEffect(.degrees(Double(swapPulse) * 180))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Swap currencies"))
                Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
            }
            HStack(alignment: .center) {
                currencyMenu($to)
                Spacer()
                Group {
                    if let amount, let rate {
                        Text(amount * rate, format: .number.precision(.fractionLength(rate * amount >= 100 ? 0 : 2)))
                            .contentTransition(.numericText())
                    } else {
                        Text("—")
                    }
                }
                .font(.display(34))
                .monospacedDigit()
                .foregroundStyle(Lune.accent)
                .accessibilityLabel(Text("Result in \(to)"))
            }
        }
        .luneCard()
        .animation(.spring(duration: 0.3), value: amount)
    }

    private func currencyMenu(_ binding: Binding<String>) -> some View {
        Menu {
            Picker("Currency", selection: binding) {
                ForEach(currencies, id: \.self) { code in
                    Text("\(code) — \(Locale.current.localizedString(forCurrencyCode: code) ?? code)").tag(code)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(binding.wrappedValue).font(.luneTitle3)
                Image(systemName: "chevron.up.chevron.down").font(.caption)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.primary.opacity(0.06), in: .capsule)
        }
        .accessibilityLabel(Text("Currency"))
        .accessibilityValue(Text(Locale.current.localizedString(forCurrencyCode: binding.wrappedValue) ?? binding.wrappedValue))
    }

    @ViewBuilder private var rateInfo: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let rate {
                Text("1 \(from) = \(rate.formatted(.number.precision(.significantDigits(4...6)))) \(to)").font(.headline)
                HStack(spacing: 6) {
                    Text("ECB reference rate")
                    if let rateDate, let d = ISO8601.parse(rateDate) { Text("· \(d.formatted(date: .abbreviated, time: .omitted))") }
                    if !Connectivity.shared.isOnline { Pill(text: "Offline", systemImage: "wifi.slash", tint: Lune.warning) }
                }
                .font(.caption).foregroundStyle(.secondary)
                Text("Reference rates are mid-market; banks and exchange offices add their own margin.").font(.caption).foregroundStyle(.secondary)
            } else if loading {
                ProgressView()
            } else {
                Label(loadError ?? String(localized: "No ECB reference rate between \(from) and \(to)."), systemImage: "exclamationmark.triangle")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("The European Central Bank publishes rates for about 30 major currencies.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func quickTable(_ rate: Double) -> some View {
        VStack(alignment: .leading, spacing: Lune.Space.s) {
            SectionHeader(title: "Quick reference")
            ForEach([1.0, 5, 10, 20, 50, 100, 500], id: \.self) { value in
                HStack {
                    Text("\(value.formatted()) \(from)").monospacedDigit()
                    Spacer()
                    Text("\((value * rate).formatted(.number.precision(.fractionLength(2)))) \(to)").monospacedDigit().foregroundStyle(.secondary)
                }
                .font(.subheadline)
                .accessibilityElement(children: .combine)
            }
        }
        .luneCard()
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            _ = try await service.rates(base: from)
            loadError = nil
        } catch {
            if rate == nil {
                loadError = Connectivity.shared.isOnline
                    ? String(localized: "Couldn't load exchange rates.")
                    : String(localized: "You're offline and there are no saved rates for \(from) yet.")
            }
        }
    }
}
