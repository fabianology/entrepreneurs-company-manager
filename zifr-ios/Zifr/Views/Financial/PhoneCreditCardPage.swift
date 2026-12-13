import SwiftUI
import Charts

struct CardFundedService {
    let name: String
    let cost: Double
    let currency: String
    let cycle: String
    let type: String
    let website: String?
    let billingNote: String?

    var period: String {
        let label = cycle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return label.isEmpty ? "Unspecified" : label.capitalized
    }

    var currencyCode: String { DuoGlassReportStyle.currency(currency) }
}

struct CardSpendingEntry {
    let date: Date
    let amount: Double
    let currency: String

    static func activity(for card: FinancialCard, institutions: [Institution], transactions: [Transaction],
                       overrides: [TransactionOverride]) -> [ResolvedTransaction] {
        func normalized(_ id: String) -> String { UUID(uuidString: id)?.uuidString ?? id }
        var ids = Set([card.id.uuidString, card.plaidAccountId].compactMap { $0 }.filter { !$0.isEmpty }.map(normalized))
        for bank in institutions where bank.companyId == card.companyId && bank.userId == card.userId {
            for account in bank.accounts where account.linkedCardId.flatMap(UUID.init(uuidString:)) == card.id ||
                (account.plaidAccountId?.isEmpty == false && account.plaidAccountId == card.plaidAccountId) {
                ids.formUnion([account.id, account.plaidAccountId].compactMap { $0 }.filter { !$0.isEmpty }.map(normalized))
            }
        }
        let scoped = transactions.filter { transaction in
            transaction.userId == card.userId && (transaction.companyId == nil || transaction.companyId == card.companyId)
                && [transaction.accountId, transaction.sourceAccountId, transaction.canonicalAccountId]
                    .compactMap { $0 }.contains { ids.contains(normalized($0)) }
        }
        return TransactionIntelligence.resolveAll(scoped, companies: [], institutions: institutions,
                                                         cards: [card], overrides: overrides)
            .filter { $0.override?.flowOverride != .ignored }
    }

    static func posted(for card: FinancialCard, institutions: [Institution], transactions: [Transaction],
                       overrides: [TransactionOverride]) -> [Self] {
        posted(activity(for: card, institutions: institutions, transactions: transactions, overrides: overrides))
    }

    static func lastPayment(in records: [ResolvedTransaction]) -> Transaction? {
        records.first { record in
            let tx = record.transaction
            guard tx.pending != true, let amount = tx.amount, amount.isFinite, amount < 0 else { return false }
            return TransactionIntelligence.isStatementPayment(record)
                || [tx.name, tx.merchantName].compactMap { $0 }.contains {
                    $0.range(of: #"(?i)^\s*card payment(?:\s|$)"#, options: .regularExpression) != nil
                }
        }?.transaction
    }

    static func posted(_ records: [ResolvedTransaction]) -> [Self] {
        records.compactMap { record in
            guard record.transaction.pending != true, TransactionIntelligence.effectiveFlow(for: record) == .expense,
                  !TransactionIntelligence.isStatementPayment(record),
                  let amount = record.transaction.amount, amount.isFinite, abs(amount) > 0,
                  let date = SearchText.date(record.transaction.date) else { return nil }
            return Self(date: date, amount: abs(amount), currency: DuoGlassReportStyle.currency(record.transaction.currency))
        }
    }
}

enum CardSpendingPeriod: String, CaseIterable {
    case day = "1D", week = "1W", month = "1M", quarter = "3M", year = "1Y", all = "All"

    private var length: DateComponents {
        switch self {
        case .day: DateComponents(day: -1)
        case .week: DateComponents(day: -7)
        case .month: DateComponents(month: -1)
        case .quarter: DateComponents(month: -3)
        case .year: DateComponents(year: -1)
        case .all: DateComponents()
        }
    }

    var comparison: String {
        switch self {
        case .day: "prior day"
        case .week: "prior week"
        case .month: "prior month"
        case .quarter: "prior 3 months"
        case .year: "prior year"
        case .all: "all recorded spending"
        }
    }

    struct Point: Identifiable {
        var id: Date { date }
        let date: Date
        let amount: Double
    }

    struct Summary {
        let points: [Point]
        let total: Double
        let previous: Double?
        let hasActivity: Bool
    }

    func summarize(_ entries: [CardSpendingEntry], now: Date, calendar: Calendar = .current) -> Summary {
        let today = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? now
        let start = self == .all ? entries.map(\.date).min() ?? today : calendar.date(byAdding: length, to: end) ?? today
        let priorStart = calendar.date(byAdding: length, to: start) ?? start
        let prior = entries.filter { $0.date >= priorStart && $0.date < start }
        let current = entries.filter { $0.date >= start && $0.date < end }
        let unit: Calendar.Component
        switch self {
        case .quarter: unit = .weekOfYear
        case .year, .all: unit = .month
        default: unit = .day
        }
        func bucket(_ date: Date) -> Date { calendar.dateInterval(of: unit, for: date)?.start ?? date }
        let sums = Dictionary(grouping: current) { bucket($0.date) }.mapValues { $0.reduce(0) { $0 + $1.amount } }
        var points: [Point] = []
        var cursor = bucket(start)
        while !current.isEmpty && cursor < end {
            points.append(Point(date: cursor, amount: sums[cursor] ?? 0))
            guard let next = calendar.date(byAdding: unit, value: 1, to: cursor), next > cursor else { break }
            cursor = next
        }
        return Summary(points: points, total: current.reduce(0) { $0 + $1.amount },
                       previous: self == .all || prior.isEmpty ? nil : prior.reduce(0) { $0 + $1.amount },
                       hasActivity: !current.isEmpty)
    }
}

struct PhoneFinancialCardPage: View {
    let card: FinancialCard
    let isCredit: Bool
    let canAccessCredentials: Bool
    let services: [CardFundedService]
    let paidFrom: String
    let cardInFlight: Bool
    let onEdit: (() -> Void)?
    var isInLandscapePane = false
    let dismiss: () -> Void

    @Environment(AppState.self) private var appState
    @Environment(MiloomDuoLayoutState.self) private var duoLayout
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var period = CardSpendingPeriod.week
    @State private var selectedCurrency: String?
    private var bank: Institution? {
        let institutions = appState.institutions.filter { $0.userId == card.userId }
        let links = InstitutionRelationships(institutions: institutions, cards: [card], loans: [],
                                            connections: appState.resourceConnections, companyOverrides: appState.localCompanyOverrides)
        let ids = links.banks(for: .card, id: card.id)
        return institutions.first { ids.contains($0.id) }
    }

    private func spending(_ activity: [ResolvedTransaction]) -> [CardSpendingEntry] {
        #if DEBUG && targetEnvironment(simulator) && MILOOM_LAYOUT_PREVIEW
        if card.id == MiloomLayoutPreviewData.studioCreditID {
            let amounts = [68.07, 122.30, 145, 74.32, 19.60, 83, 46.04, 200, 46.23, 84, 98, 120, 86, 150]
            let sample = amounts.enumerated().map { ($0.offset, $0.element) } + [(22, 390), (36, 190), (102, 280), (390, 441)]
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: Date())
            return sample.compactMap { days, amount in
                calendar.date(byAdding: .day, value: -days, to: today).map { CardSpendingEntry(date: $0, amount: amount, currency: "USD") }
            }
        }
        #endif
        return CardSpendingEntry.posted(activity)
    }

    var body: some View {
        let activity = CardSpendingEntry.activity(for: card, institutions: appState.institutions,
                                                  transactions: appState.transactions, overrides: appState.transactionOverrides)
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                header
                VStack(spacing: PhoneBentoSpacing.item) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: PhoneBentoSpacing.item),
                                             count: typeSize.isAccessibilitySize ? 1 : 2), spacing: PhoneBentoSpacing.item) {
                        metric("Balance", card.balance.currencyString)
                        if isCredit {
                            metric("Minimum payment", card.moPayment > 0 ? card.moPayment.currencyString : "—")
                            metric("Credit limit", card.limit > 0 ? card.limit.currencyString : "—")
                            metric("Available credit", card.limit > 0 ? max(0, card.limit - card.balance).currencyString : "—")
                        } else {
                            metric("Status", card.status)
                            if card.moPayment > 0 { metric("Monthly payment", card.moPayment.currencyString) }
                        }
                    }
                    if isCredit { lastPayment(CardSpendingEntry.lastPayment(in: activity)) }
                }
                VStack(spacing: PhoneBentoSpacing.item) {
                    spendingChart(spending(activity))
                    Color.clear.aspectRatio(85.60 / 53.98, contentMode: .fit)
                        .overlay {
                            FinancialCardVisual(card: card, isPopped: true, canAccessCredentials: canAccessCredentials,
                                                showsNumberOnFace: isCredit, showsAPR: isCredit)
                                .opacity(cardInFlight ? 0 : 1)
                        }
                        .anchorPreference(key: StackCardLanding.self, value: .bounds) { $0 }
                        .padding(.vertical, PhoneBentoSpacing.tileInset)
                    payment
                }
                .padding(PhoneBentoSpacing.panelInset)
                .background { PhoneReportSectionGlass() }

                if isCredit && (card.promoApr > 0 || card.promoEnds != nil) { rates }
                if !services.isEmpty { servicesList }
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    Text("Recent activity").phoneSectionHeading()
                    VStack(alignment: .leading, spacing: 0) {
                        PhoneAccountActivityRows(transactions: activity.map(\.transaction), hasLoaded: appState.hasLoadedCompanyContent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(PhoneBentoSpacing.panelInset)
                    .background { PhoneReportSectionGlass() }
                }
            }
            .modifier(PhoneCommandCenterContentWidth())
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.top, PhoneBentoSpacing.item)
            .padding(.bottom, 104)
        }
        .ignoresSafeArea(.container, edges: isInLandscapePane && duoLayout.extendsContentToBottomEdge ? .bottom : [])
        .frame(maxWidth: .infinity)
        .scrollIndicators(.hidden)
        .background {
            if !isInLandscapePane { PhoneReportLightLeak().ignoresSafeArea() }
        }
        .foregroundStyle(.white)
    }

    private var header: some View {
        let institution = bank
        let name = institution?.name ?? card.institutionName ?? ""
        return PhoneDetailHeader(backLabel: "Close card detail", editLabel: "Edit card details",
                                 onBack: dismiss, onEdit: onEdit,
                                 logoWebsite: name.isEmpty ? nil : institution?.loginUrl ?? "",
                                 logoInitial: String(name.prefix(1)), showsBackButton: !isInLandscapePane) {
            if name.isEmpty { cardTitle } else { Text(name) }
        } subtitle: {
            if !name.isEmpty { cardTitle }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
            if drag.translation.height > 60 && drag.translation.height > abs(drag.translation.width) { dismiss() }
        })
    }

    private var cardTitle: some View {
        let name = card.name.isEmpty ? "Card" : card.name
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(name)
            if !card.type.isEmpty {
                Text("· " + card.type)
                    .layoutPriority(1)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityRepresentation {
            Text([name, card.type].filter { !$0.isEmpty }.joined(separator: " · "))
        }
    }

    private func metric(_ title: String, _ amount: String) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            caption(title)
            Text(amount).font(PhoneBentoStyle.tileAmount).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PhoneBentoSpacing.tileInset)
        .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 13))
        .accessibilityElement(children: .combine)
    }

    private func lastPayment(_ transaction: Transaction?) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                caption("Last payment")
                if let transaction {
                    Text(SearchText.date(transaction.date)?.formatted(date: .abbreviated, time: .omitted) ?? transaction.date)
                        .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
            }
            Spacer()
            Text(transaction.flatMap { tx in tx.amount.map { DuoGlassReportStyle.amount(abs($0), currency: DuoGlassReportStyle.currency(tx.currency)) } } ?? "—")
                .font(PhoneBentoStyle.tileAmount).monospacedDigit()
        }
        .padding(PhoneBentoSpacing.tileInset)
        .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 13))
        .accessibilityElement(children: .combine)
    }

    private func caption(_ label: String) -> some View {
        Text(label).font(PhoneBentoStyle.metricCaption).foregroundStyle(.white.opacity(0.75))
    }

    private func spendingChart(_ entries: [CardSpendingEntry]) -> some View {
        let currencies = Set(entries.map(\.currency)).sorted()
        let currency = selectedCurrency.flatMap { currencies.contains($0) ? $0 : nil }
            ?? (currencies.contains("USD") ? "USD" : currencies.first ?? "USD")
        let summary = period.summarize(entries.filter { $0.currency == currency }, now: Date())
        return VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 4))
            layout {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    caption("Spending")
                    Text(DuoGlassReportStyle.amount(summary.total, currency: currency))
                        .font(.title2.weight(.semibold)).monospacedDigit()
                        .accessibilityIdentifier("credit.spending.total")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) { periodButtons }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 0) { periodButtons }
                }
                .padding(2)
                .background(PhoneBentoStyle.canvas, in: RoundedRectangle(cornerRadius: 7))
            }
            if currencies.count > 1 {
                Menu(currency) {
                    ForEach(currencies, id: \.self) { code in Button(code) { selectedCurrency = code } }
                }.font(.caption)
            }
            if let previous = summary.previous {
                let delta = summary.total - previous
                Text((delta == 0 ? "" : delta < 0 ? "↓ " : "↑ ") + DuoGlassReportStyle.amount(abs(delta), currency: currency)
                     + " vs. " + period.comparison)
                    .foregroundStyle(delta < 0 ? Color(hex: "#BCC9BD") : .secondary)
                    .font(.caption)
            } else {
                Text(summary.hasActivity ? (period == .all ? "All recorded spending" : "No prior spending to compare") : "No posted spending for this period")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if summary.hasActivity {
                Chart(summary.points) { point in
                    if summary.points.count == 1 {
                        PointMark(x: .value("Date", point.date), y: .value("Spending", point.amount))
                    } else {
                        LineMark(x: .value("Date", point.date), y: .value("Spending", point.amount))
                            .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                    }
                }
                .foregroundStyle(Color.zifrGold)
                .chartXAxis(.hidden).chartYAxis(.hidden)
                .frame(height: 34)
                .accessibilityLabel("Posted card spending for \(period.rawValue)")
            }
        }
    }

    private var periodButtons: some View {
        ForEach(CardSpendingPeriod.allCases, id: \.self) { item in
            Button { period = item } label: {
                Text(item.rawValue).font(.caption2.weight(.semibold)).padding(.horizontal, 4)
                    .frame(minWidth: 21, minHeight: 24)
                    .background(period == item ? Color.black : .clear, in: RoundedRectangle(cornerRadius: 4))
                    .padding(.vertical, 3).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(period == item ? .isSelected : [])
        }
    }

    private var payment: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return layout {
            if isCredit || !paidFrom.isEmpty { paymentField("Paid from", paidFrom) }
            if isCredit { paymentField("Due on", card.paidOn ?? "") }
            if isCredit || (!card.autopay.isEmpty && card.autopay != "N/A") {
                paymentField("Autopay", card.autopay)
            }
        }
    }

    private func paymentField(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            caption(title)
            Text(value.isEmpty ? "—" : value).font(.footnote.weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var servicesList: some View {
        let grouped = Dictionary(grouping: services, by: \.period)
        let standardPeriods = ["Monthly", "Yearly"]
        let periods = standardPeriods.filter { grouped[$0] != nil }
            + grouped.keys.filter { !standardPeriods.contains($0) }.sorted()
        return VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Text("Recurring payments").phoneSectionHeading()
            ForEach(periods, id: \.self) { period in
                if let items = grouped[period] {
                    servicePanel(items, period: period, showsPeriod: periods.count > 1)
                }
            }
        }
    }

    private func servicePanel(_ items: [CardFundedService], period: String, showsPeriod: Bool) -> some View {
        let currencies = Dictionary(grouping: items, by: \.currencyCode)
        return VStack(alignment: .leading, spacing: 0) {
            if showsPeriod {
                Text(period)
                    .font(.subheadline.weight(.semibold))
                    .padding(.top, PhoneBentoSpacing.panelInset)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { index, service in
                if index > 0 { Divider() }
                serviceRow(service)
            }
            Divider().overlay(.white.opacity(0.15))
            ForEach(currencies.keys.sorted(), id: \.self) { code in
                let total = currencies[code, default: []].reduce(0) { sum, item in
                    sum + (item.billingNote == nil && item.cost.isFinite ? item.cost : 0)
                }
                HStack(alignment: .firstTextBaseline) {
                    caption("\(period) total")
                    Spacer()
                    Text(DuoGlassReportStyle.amount(total, currency: code))
                        .font(PhoneBentoStyle.detailTitle).monospacedDigit()
                }
                .padding(.vertical, PhoneBentoSpacing.tileInset)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, PhoneBentoSpacing.panelInset)
        .background { PhoneReportSectionGlass() }
    }

    private func serviceRow(_ service: CardFundedService) -> some View {
        let suffix = service.period == "Monthly" ? "/mo" : service.period == "Yearly" ? "/yr" : ""
        return HStack(spacing: PhoneBentoSpacing.item) {
            if let website = service.website, !website.isEmpty {
                FaviconImage(website: website, size: 24, fallbackInitial: String(service.name.prefix(1)))
            } else {
                Image(systemName: "calendar").font(.footnote).foregroundStyle(.secondary).frame(width: 24)
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text(service.name).font(PhoneBentoStyle.rowTitle)
                Text([service.type, service.billingNote].compactMap { $0 }.joined(separator: " · "))
                    .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
            }
            Spacer(minLength: 4)
            Text(DuoGlassReportStyle.amount(service.cost, currency: service.currencyCode) + suffix)
                .font(PhoneBentoStyle.rowTitle).monospacedDigit()
        }
        .padding(.vertical, PhoneBentoSpacing.item)
        .accessibilityElement(children: .combine)
    }

    private var rates: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            if card.promoApr > 0 || card.promoEnds != nil {
                LabeledContent("Promotional APR", value: (card.promoApr / 100).formatted(.percent.precision(.fractionLength(0...2))))
            }
            if let end = card.promoEnds { LabeledContent("Promotion ends", value: end.formatted(date: .abbreviated, time: .omitted)) }
        }
        .font(.subheadline)
        .padding(PhoneBentoSpacing.panelInset)
        .background { PhoneReportSectionGlass() }
    }
}

struct PhoneStackCardTransition<Content: View>: View {
    let card: FinancialCard
    let canAccessCredentials: Bool
    let showsNumberOnFace: Bool
    let stackOrigin: WalletCardOrigin?
    var closeRequest = 0
    let dismiss: () -> Void
    @ViewBuilder let content: (Bool, @escaping () -> Void) -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private enum CardPhase { case opening, detail, returning }
    @State private var cardPhase: CardPhase = .opening
    @State private var cardProgress: CGFloat = 0

    private var cardInFlight: Bool { stackOrigin != nil && !reduceMotion && cardPhase != .detail }

    var body: some View {
        content(cardInFlight, closeCard)
            .opacity(cardInFlight ? cardProgress : 1)
            .overlayPreferenceValue(StackCardLanding.self) { anchor in
                if cardInFlight, let origin = stackOrigin, let anchor {
                    GeometryReader { proxy in
                        let destination = proxy[anchor]
                        let viewport = proxy.frame(in: .global)
                        StackCardLift(card: card, canAccessCredentials: canAccessCredentials,
                                      showsNumberOnFace: showsNumberOnFace, origin: origin,
                                      destination: destination.offsetBy(dx: viewport.minX, dy: viewport.minY),
                                      viewport: viewport, progress: cardProgress)
                    }
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
                    .transition(.identity)
                    .onAppear(perform: animateCard)
                }
            }
            .allowsHitTesting(!cardInFlight)
            .accessibilityHidden(cardInFlight)
            .accessibilityAction(.escape, closeCard)
            .onChange(of: closeRequest) { closeCard() }
    }

    private func closeCard() {
        guard stackOrigin != nil, !reduceMotion else { return dismiss() }
        guard cardPhase == .detail else { return }
        cardPhase = .returning
    }

    private func animateCard() {
        let returning = cardPhase == .returning
        withAnimation(.easeInOut(duration: WalletCardOrigin.openingDuration), completionCriteria: .removed) {
            cardProgress = returning ? 0 : 1
        } completion: {
            if returning { dismiss() } else { cardPhase = .detail }
        }
    }
}

struct StackCardLanding: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// Draw above both pages so the stack's clip and the destination scroll view never cut off the flight.
private struct StackCardLift: View, Animatable {
    let card: FinancialCard
    let canAccessCredentials: Bool
    let showsNumberOnFace: Bool
    let origin: WalletCardOrigin
    let destination: CGRect
    let viewport: CGRect
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let top = origin.openingTop(landingY: destination.minY, progress: progress)
        let width = origin.frame.width + (destination.width - origin.frame.width) * progress
        let center = origin.frame.midX + (destination.midX - origin.frame.midX) * progress
        let height = destination.height * width / max(1, destination.width)
        let reveal = min(1, progress / 0.62)
        let exposed = min(height, origin.exposedHeight + (height - origin.exposedHeight) * reveal)
        ZStack(alignment: .top) {
            FinancialCardVisual(card: card, isPopped: true, canAccessCredentials: canAccessCredentials,
                                showsNumberOnFace: showsNumberOnFace, showsAPR: showsNumberOnFace, reflectionProgress: progress)
            FinancialCardVisual(card: card, isPopped: false, canAccessCredentials: false, surfaceShade: origin.surfaceShade)
                .opacity(1 - reveal)
        }
        .frame(width: width, height: height)
        .mask(alignment: .top) { Rectangle().frame(height: exposed) }
        .position(x: center - viewport.minX, y: top - viewport.minY + height / 2)
    }
}
