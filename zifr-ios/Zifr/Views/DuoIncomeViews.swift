import SwiftUI
import Charts

private let incomeMint = DuoBriefingTrend.mint

private func incomeMoney(_ amount: Double, _ currency: String) -> String {
    currency == "Unknown currency" ? amount.formatted()
        : amount.formatted(.currency(code: currency).precision(.fractionLength(0...2)))
}

private extension DuoBriefingReport {
    func projection(_ currency: String, rules: Data) -> DuoIncomeProjection {
        DuoIncomeProjection(sources: incomeSources[currency] ?? [], rules: DuoIncomeRule.read(rules),
                            month: key.month, now: generatedAt, comparison: incomeComparisons[currency])
    }
}

private struct IncomeSourceLabel: View {
    let source: DuoIncomeSource
    let detail: String
    let amount: String
    var tint = Color.white

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let logo = source.logo, let url = URL(string: logo), url.scheme == "https" {
                    AsyncImage(url: url) { image in image.resizable().scaledToFit() } placeholder: { fallback }
                } else { fallback }
            }
            .frame(width: 34, height: 34)
            .background(incomeMint.opacity(0.14), in: Circle())
            .clipShape(Circle())
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(source.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(amount).font(.headline).monospacedDigit().foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.65).layoutPriority(1)
            Image(systemName: "chevron.forward").font(.caption2.bold())
                .foregroundStyle(PhoneBentoStyle.secondaryInk)
        }
        .frame(minHeight: 46)
        .contentShape(Rectangle())
    }

    private var fallback: some View {
        Text(String(source.name.prefix(1)).uppercased()).foregroundStyle(incomeMint).font(.headline)
    }
}

struct DuoIncomeOverview: View {
    let report: DuoBriefingReport
    let currency: String
    let days: [DuoCashFlowDay]
    let open: (String?) -> Void
    @AppStorage(DuoIncomeRule.storageKey) private var rules = Data()
    @State private var showNet: Bool?

    var body: some View {
        let projection = report.projection(currency, rules: rules)
        let hasIncome = !projection.posted.isEmpty || !projection.expected.isEmpty
        let net = showNet ?? (projection.expected.isEmpty && projection.comparison?.average == nil)
        if hasIncome && days.count > 1 {
            PhoneReportPillPicker(options: [false, true], selection: Binding(get: { net }, set: { showNet = $0 })) {
                $0 ? Text("Net cash flow") : Text("Income")
            }
        }
        if days.count > 1 && (net || !hasIncome) {
            DuoBriefingTrend(days: days, month: report.key.month, currency: currency)
        } else if hasIncome {
            IncomeChart(projection: projection, currency: currency)
        }
        if let paycheck = projection.nextPaycheck {
            let count = Calendar.current.dateComponents([.day], from: projection.today, to: paycheck.date).day ?? 0
            let date = paycheck.date.formatted(.dateTime.month(.abbreviated).day())
            let when = count == 0 ? "Today" : count == 1 ? "Tomorrow" : "In \(count) days"
            Button { open(paycheck.source.id) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Next expected paycheck", systemImage: "calendar.badge.clock")
                        .font(.caption.weight(.semibold)).foregroundStyle(incomeMint)
                    IncomeSourceLabel(source: paycheck.source, detail: "\(date) · \(when)",
                                      amount: incomeMoney(paycheck.amount, currency))
                }
                .padding(12)
                .background(PhoneBentoStyle.inactiveReportTile, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(incomeMint.opacity(0.35)))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("duo.income.next")
        }
        if !projection.sources.isEmpty {
            HStack {
                Text("Top income sources").font(.subheadline.weight(.semibold))
                Spacer()
                Button { open(nil) } label: {
                    HStack(spacing: 4) {
                        Text("View all")
                        Image(systemName: "chevron.forward").font(.caption2.bold())
                    }.font(.subheadline.weight(.medium)).foregroundStyle(incomeMint)
                }.accessibilityLabel("View all income").accessibilityIdentifier("duo.income.all")
            }
            VStack(spacing: 5) {
                ForEach(projection.sources.filter { $0.total > 0 }.prefix(3)) { source in
                    let count = source.received.count
                    let noun = source.kind == .paycheck ? "paycheck" : "deposit"
                    Button { open(source.id) } label: {
                        IncomeSourceLabel(source: source, detail: "\(count) \(noun)\(count == 1 ? "" : "s")",
                                          amount: incomeMoney(source.total, currency))
                    }.buttonStyle(.plain)
                }
                if projection.posted.isEmpty {
                    Text("No income posted this month").font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
            }
        }
    }
}

private struct IncomeChart: View {
    typealias Event = DuoIncomeProjection.Event
    let projection: DuoIncomeProjection
    let currency: String
    @State private var selected: Int?
    private let calendar = Calendar(identifier: .gregorian)
    private var today: Int { projection.isCurrent ? calendar.component(.day, from: projection.today) : projection.days }
    private var forecasting: Bool { !projection.expected.isEmpty }
    private var benchmark: Double? { projection.comparison?.average }

    private func comparisonLabel(_ average: Double) -> String? {
        guard average > 0, forecasting || !projection.isCurrent else { return nil }
        let change = (projection.projected - average) / average
        guard abs(change) >= 0.0005 else { return "On average" }
        let percent = abs(change).formatted(.percent.precision(.fractionLength(0...1)))
        return percent + (change > 0 ? " above" : " below")
    }
    private var end: Int { forecasting ? projection.days : today }
    private func money(_ value: Double) -> String { incomeMoney(value, currency) }
    private func day(_ event: Event) -> Int { calendar.component(.day, from: event.date) }

    private struct Point: Identifiable {
        let id: Int
        let total: Double
        let events: [Event]
    }

    private func points(_ events: [Event], from: Int, to: Int, base: Double) -> [Point] {
        let groups = Dictionary(grouping: events, by: day)
        var sum = base
        return (from...to).map { d in
            let items = groups[d] ?? []
            sum += items.reduce(0) { $0 + $1.amount }
            return Point(id: d, total: sum, events: items)
        }
    }

    var body: some View {
        let actual = points(projection.posted, from: 1, to: today, base: 0)
        let future = points(projection.expected, from: today, to: end, base: projection.received)
        let label = projection.month.start(in: calendar)?.formatted(.dateTime.month(.abbreviated)) ?? ""
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(forecasting ? "Projected income" : "Income received").font(.subheadline.weight(.medium))
                Spacer()
                Text(money(projection.projected)).font(.title3.bold()).monospacedDigit().minimumScaleFactor(0.65)
                    .accessibilityIdentifier("duo.income.total")
            }
            if forecasting {
                HStack {
                    Text("\(money(projection.received)) received").foregroundStyle(incomeMint)
                    Spacer()
                    Text("+\(money(projection.remaining)) expected").foregroundStyle(Color.miloomGold)
                }.font(.caption.weight(.medium))
            }
            plot(actual, future)
            HStack {
                Text("\(label) 1")
                Spacer()
                Text(forecasting ? "Today · \(label) \(today)" : "Tap or drag a day")
                Spacer()
                Text("\(label) \(end)")
            }.font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
            if let average = benchmark {
                HStack(spacing: 6) {
                    Rectangle().stroke(style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1, 4]))
                        .frame(width: 17, height: 0.5).accessibilityHidden(true)
                    Text("6-month avg. \(money(average))")
                        .accessibilityIdentifier("duo.income.average")
                    Spacer(minLength: 0)
                    if let delta = comparisonLabel(average) {
                        Text(delta).foregroundStyle(projection.projected >= average ? incomeMint : Color.miloomGold)
                            .accessibilityIdentifier("duo.income.delta")
                    }
                }
                .font(.caption.weight(.medium)).monospacedDigit()
                .foregroundStyle(.white.opacity(0.85))
                .accessibilityElement(children: .combine)
            }
            if let selected {
                let events = (actual + (forecasting ? future : [])).filter { $0.id == selected }.flatMap(\.events)
                if events.isEmpty {
                    Text("\(label) \(selected) · No deposits").font(.caption)
                }
                ForEach(events) { event in
                    HStack {
                        Text("\(label) \(selected) · \(event.source.name)")
                        Spacer()
                        Text(money(event.amount))
                    }
                    .accessibilityIdentifier("duo.income.point")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(projection.expected.contains { $0.id == event.id } ? Color.miloomGold : incomeMint)
                }
            }
        }
    }

    private func plot(_ actual: [Point], _ future: [Point]) -> some View {
        Chart {
            ForEach(actual) { point in
                AreaMark(x: .value("Day", point.id), y: .value("Income", point.total))
                    .interpolationMethod(.stepEnd)
                    .foregroundStyle(LinearGradient(colors: [incomeMint.opacity(0.26), .clear], startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Day", point.id), y: .value("Income", point.total), series: .value("Series", "Received"))
                    .interpolationMethod(.stepEnd).foregroundStyle(incomeMint)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round))
                if !point.events.isEmpty || point.id == today {
                    PointMark(x: .value("Day", point.id), y: .value("Income", point.total))
                        .foregroundStyle(incomeMint).symbolSize(36)
                }
            }
            if forecasting {
                RuleMark(x: .value("Today", today)).foregroundStyle(.white.opacity(0.45))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                ForEach(future) { point in
                    LineMark(x: .value("Day", point.id), y: .value("Income", point.total), series: .value("Series", "Expected"))
                        .interpolationMethod(.stepEnd).foregroundStyle(Color.miloomGold)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, dash: [5, 4]))
                    if !point.events.isEmpty {
                        PointMark(x: .value("Day", point.id), y: .value("Income", point.total))
                            .foregroundStyle(Color.miloomGold).symbolSize(45)
                    }
                }
            }
            if let average = benchmark {
                RuleMark(y: .value("Six-month average", average))
                    .lineStyle(StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [1, 4]))
                    .foregroundStyle(.white.opacity(0.82))
            }
            if let selected {
                RuleMark(x: .value("Selected", selected)).foregroundStyle(.white.opacity(0.65))
            }
        }
        .chartXScale(domain: 1...max(2, end), range: .plotDimension(startPadding: 5, endPadding: 5))
        .chartYScale(domain: 0...max(1, projection.projected, benchmark ?? 0), range: .plotDimension(startPadding: 5, endPadding: 5))
        .chartXAxis(.hidden).chartYAxis(.hidden).frame(height: 78)
        .chartOverlay { proxy in
            DuoDayScrubber(proxy: proxy, bounds: 1...end) { day, tapped in
                selected = tapped && selected == day ? nil : day
            } isLandmark: { day in
                actual.contains { $0.id == day && !$0.events.isEmpty }
                    || future.contains { $0.id == day && !$0.events.isEmpty }
            }
        }
        .accessibilityIdentifier("duo.income.chart")
    }
}

struct DuoIncomeDetails: View {
    let report: DuoBriefingReport
    let currency: String
    @State private var selection: String?
    @State private var highlightedDate: Date?
    @AppStorage(DuoIncomeRule.storageKey) private var rules = Data()

    init(report: DuoBriefingReport, currency: String, initialSource: String?) {
        self.report = report
        self.currency = currency
        _selection = State(initialValue: initialSource)
    }

    private func money(_ value: Double) -> String { incomeMoney(value, currency) }

    var body: some View {
        let projection = report.projection(currency, rules: rules)
        let selected = projection.sources.first { $0.id == selection }
        DuoBriefingReportPage(title: "INCOME", subtitle: "\(report.key.scope.rawValue) · \(report.key.month.title()) · \(currency)") {
            Menu {
                Button("All income") { selection = nil }
                ForEach(projection.sources) { item in
                    Button("\(item.name) · \(item.account)") { selection = item.id }
                }
            } label: {
                HStack {
                    Text(selected?.name ?? "All income").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                }
                .padding(14)
                .background(PhoneBentoStyle.inactiveReportTile, in: RoundedRectangle(cornerRadius: 14))
            }
            .accessibilityIdentifier("duo.income.source")
            if let selected {
                sourceDetails(selected, projection: projection)
            } else {
                DuoBriefingList {
                    IncomeChart(projection: projection, currency: currency).padding(.vertical, 12)
                }
                if let comparison = projection.comparison {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            PhoneFinanceMetricTile(projection.isCurrent ? "Last month" : "Previous month",
                                                   value: comparison.previous.map(money) ?? "—")
                            PhoneFinanceMetricTile("6-month avg.", value: comparison.average.map(money) ?? "—")
                            PhoneFinanceMetricTile("Annual estimate", value: comparison.annualized.map(money) ?? "—")
                        }
                        .environment(\.phoneMetricFill, PhoneBentoStyle.inactiveReportTile)
                        Text(comparison.average == nil
                             ? "The average and annual estimate need activity in all six previous months."
                             : "Annual estimate uses the average of the previous six months × 12.")
                            .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                            .padding(.horizontal, 4)
                    }
                }
                upcoming(projection.expected)
                heading("Income sources")
                DuoBriefingList {
                    ForEach(projection.sources) { source in
                        Button { selection = source.id } label: {
                            IncomeSourceLabel(source: source, detail: "\(source.kind.rawValue) · \(source.account)",
                                              amount: money(source.total)).padding(.vertical, 7)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .id(selection)
        .onChange(of: selection) { _, _ in highlightedDate = nil }
    }

    @ViewBuilder
    private func sourceDetails(_ source: DuoIncomeSource, projection: DuoIncomeProjection) -> some View {
        let average = source.history.reduce(0) { $0 + $1.amount } / Double(source.history.count)
        let future = projection.isCurrent ? source.upcoming(today: projection.today, through: projection.today) : []
        HStack(spacing: 8) {
            PhoneFinanceMetricTile("Received", value: money(source.total))
            PhoneFinanceMetricTile("Avg. deposit", value: money(average))
        }
        .environment(\.phoneMetricFill, PhoneBentoStyle.inactiveReportTile)
        DuoBriefingList {
            HStack {
                Text("Deposit trend").font(.headline)
                Spacer()
                if let date = highlightedDate {
                    let amount = source.history.filter { $0.date == date }.reduce(0) { $0 + $1.amount }
                    Text(date.formatted(.dateTime.month(.abbreviated).day()) + " · " + money(amount))
                        .font(.subheadline.bold()).foregroundStyle(incomeMint)
                } else {
                    Text("Up to 6 months").foregroundStyle(PhoneBentoStyle.secondaryInk).font(.caption)
                }
            }.padding(.top, 10)
            let dates = Array(Set(source.history.map(\.date))).sorted()
            let interval = max(1, Int(ceil(Double(dates.count) / 6)))
            let ticks = dates.enumerated().compactMap { $0.offset % interval == 0 ? $0.element : nil }
            Chart(source.history) { item in
                BarMark(x: .value("Date", item.date), y: .value("Deposit", item.amount), width: .fixed(12))
                    .cornerRadius(4).foregroundStyle(item.date == highlightedDate ? Color.miloomGold : incomeMint)
            }
            .chartXScale(range: .plotDimension(startPadding: 22, endPadding: 22))
            .chartXAxis {
                AxisMarks(values: ticks) { tick in
                    AxisValueLabel(anchor: .top) {
                        if let date = tick.as(Date.self) {
                            Text(date.formatted(.dateTime.month(.abbreviated).day()))
                        }
                    }
                }
            }
            .chartYAxis(.hidden).frame(height: 100)
            .chartOverlay { proxy in
                GeometryReader { geometry in
                    if let frame = proxy.plotFrame {
                        let origin = geometry[frame].minX
                        Rectangle().fill(.clear).contentShape(Rectangle())
                            .duoChartScrub { point in
                                let x = point.x - origin
                                let distance: (Int) -> CGFloat = { abs((proxy.position(forX: dates[$0]) ?? 0) - x) }
                                guard let nearest = dates.indices.min(by: { distance($0) < distance($1) }) else { return nil }
                                highlightedDate = dates[nearest]
                                return distance(nearest) <= 10 ? nearest : nil
                            }
                    }
                }
            }
            .padding(.vertical, 10)
        }
        if projection.isCurrent {
            heading("Income settings")
            DuoBriefingList {
                Menu {
                    Button("Automatic") { update(source) { $0.kind = nil } }
                    ForEach(DuoIncomeRule.Kind.allCases, id: \.self) { kind in
                        Button(kind.rawValue) { update(source) {
                            $0.kind = kind
                            if kind == .once { $0.frequency = nil }
                        } }
                    }
                } label: {
                    setting("Income type", value: source.kind.rawValue, automatic: source.rule.kind == nil)
                }.accessibilityIdentifier("duo.income.kind")
                Divider()
                Menu {
                    Button("Automatic") { update(source) { $0.frequency = nil } }
                    ForEach(DuoIncomeRule.Frequency.allCases, id: \.self) { frequency in
                        Button(frequency.rawValue) { update(source) {
                            $0.frequency = frequency
                            if $0.kind == .once { $0.kind = nil }
                        } }
                    }
                } label: {
                    setting("Schedule", value: source.kind == .once ? "None" : source.frequency?.rawValue ?? "Unknown",
                            automatic: source.rule.frequency == nil)
                }.accessibilityIdentifier("duo.income.schedule")
                Text(future.isEmpty
                     ? "No upcoming estimate. Automatic forecasts need regular deposits and pause after a missed payment."
                     : "Estimates use typical recent deposits and your pay schedule. Changes apply to this source on this device.")
                    .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
            }
            let expected = projection.expected.filter { $0.source.id == source.id }
            if expected.isEmpty, let next = future.first {
                upcoming([.init(source: source, date: next, amount: source.typical)])
            } else { upcoming(expected) }
        }
        heading("Deposit history · \(source.account)")
        DuoBriefingList {
            ForEach(source.history.reversed()) { deposit in
                HStack {
                    Text(deposit.date.formatted(date: .abbreviated, time: .omitted))
                    Spacer()
                    Text(money(deposit.amount)).monospacedDigit().foregroundStyle(incomeMint)
                }.frame(minHeight: 46)
            }
        }
    }

    private func update(_ source: DuoIncomeSource, edit: (inout DuoIncomeRule) -> Void) {
        var values = DuoIncomeRule.read(rules)
        var rule = source.rule
        edit(&rule)
        for id in source.legacyIDs { values[id] = nil }
        values[source.id] = rule == DuoIncomeRule() ? nil : rule
        if let data = try? JSONEncoder().encode(values) { rules = data }
    }

    private func setting(_ label: String, value: String, automatic: Bool) -> some View {
        HStack {
            Text(label).font(.subheadline)
            Spacer()
            Text(automatic ? "\(value) · Auto" : value).foregroundStyle(incomeMint).font(.subheadline.weight(.medium))
            Image(systemName: "chevron.up.chevron.down").font(.caption)
        }.frame(minHeight: 50).contentShape(Rectangle())
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.headline).padding(.horizontal, PhoneBentoSpacing.panelInset)
    }

    @ViewBuilder
    private func upcoming(_ events: [DuoIncomeProjection.Event]) -> some View {
        if !events.isEmpty {
            heading("Expected deposits")
            DuoBriefingList {
                ForEach(events) { event in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(event.source.name).font(.subheadline.weight(.semibold))
                            Text(event.date.formatted(date: .abbreviated, time: .omitted))
                                .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        }
                        Spacer()
                        Text(money(event.amount)).foregroundStyle(Color.miloomGold).monospacedDigit()
                    }.frame(minHeight: 58)
                }
            }
        }
    }
}
