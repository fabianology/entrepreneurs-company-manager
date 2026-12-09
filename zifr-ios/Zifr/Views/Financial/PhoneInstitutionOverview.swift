import SwiftUI
import Charts

struct PhoneInstitutionOverview<CardStack: View>: View {
    let institution: Institution
    let cards: [FinancialCard]
    let loans: [Loan]
    let canAccessCredentials: Bool
    let onBack: () -> Void
    let onOpenCash: (InstitutionAccount) -> Void
    let onOpenDetails: () -> Void
    @ViewBuilder let cardStack: () -> CardStack

    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    @State private var selectedAccountID: String?

    private enum BalanceTile: String { case cash = "Cash", debt = "Debt", investments = "Investments" }
    @State private var selectedTile: BalanceTile = .cash

    private var name: String {
        let name = institution.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Institution" : name
    }

    private var cash: [FinancialReportInstitutionAccount] {
        FinancialReportInstitutionAccount.cash(in: [institution])
    }

    private var investments: [FinancialReportInstitutionAccount] {
        FinancialReportInstitutionAccount.investments(in: [institution])
    }

    private var credit: FinancialCreditMetrics {
        FinancialCreditMetrics(cards: cards)
    }

    private var unrepresentedCreditAccounts: [InstitutionAccount] {
        institution.accounts.filter { account in
            guard account.type.caseInsensitiveCompare("Credit Card") == .orderedSame,
                  ExecutiveBriefingSnapshot.isActive(account.status) else { return false }
            return !credit.cards.contains { card in
                account.linkedCardId.flatMap(UUID.init(uuidString:)) == card.id
                    || (account.plaidAccountId.map { !$0.isEmpty && $0 == card.plaidAccountId } ?? false)
                    || (!account.last4.isEmpty && account.last4 == card.last4)
            }
        }
    }

    private struct DebtLine: Identifiable {
        let id: String
        let name: String
        let subtitle: String
        let amount: CurrencyAmount
    }

    private var debtLines: [DebtLine] {
        let cardLines = credit.cards.map { card in
            DebtLine(id: "card-\(card.id)", name: card.name, subtitle: subtitle("Credit card", card.last4),
                     amount: CurrencyAmount(currency: "USD", value: card.balance))
        }
        let accountLines = unrepresentedCreditAccounts.map { account in
            DebtLine(id: "account-\(account.id)", name: account.name.cleanAccountName, subtitle: subtitle(account.type, account.last4),
                     amount: CurrencyAmount(currency: DuoGlassReportStyle.currency(account.currency), value: account.balance))
        }
        let loanLines = loans.filter { $0.isLender && $0.status != "Paid Off" }.map { loan in
            DebtLine(id: "loan-\(loan.id)", name: loan.name, subtitle: "Loan",
                     amount: CurrencyAmount(currency: "USD", value: loan.remainingBalance))
        }
        return cardLines + accountLines + loanLines
    }

    private func subtitle(_ type: String, _ last4: String?) -> String {
        guard let last4, !last4.isEmpty else { return type }
        return "\(type) · ••\(last4)"
    }

    var body: some View {
        if let account = investments.first(where: { $0.account.id == selectedAccountID })?.account {
            PhoneInvestmentAccountView(institution: institution, account: account, onBack: { selectedAccountID = nil },
                                       onOpenDetails: onOpenDetails)
                .id(account.id)
        } else {
            institutionPage
        }
    }

    private var institutionPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                header
                balances
                if canAccessCredentials { credentials }
                if !cards.isEmpty { cardsPanel }
                accountsPanel
            }
            .modifier(PhoneCommandCenterContentWidth())
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.top, PhoneBentoSpacing.item)
            .padding(.bottom, 96)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .background { PhoneReportLightLeak().ignoresSafeArea() }
        .foregroundStyle(.white)
        .accessibilityIdentifier("finance.institution.overview")
    }

    private var header: some View {
        VStack(spacing: PhoneBentoSpacing.label) {
            HStack(spacing: PhoneBentoSpacing.label) {
                headerButton("Back", symbol: "arrow.backward", id: "back", action: onBack)
                HStack(spacing: PhoneBentoSpacing.item) {
                    FaviconImage(website: institution.loginUrl ?? "", size: 20, fallbackInitial: String(name.prefix(1)))
                        .accessibilityHidden(true)
                    Text(name)
                        .font(PhoneBentoStyle.detailTitle)
                        .accessibilityAddTraits(.isHeader)
                }
                .frame(maxWidth: .infinity)
                headerButton("Institution details", symbol: "ellipsis", id: "details", action: onOpenDetails)
            }
            let accountCount = institution.nonCardAccounts.count
            let cardCount = credit.cards.count + unrepresentedCreditAccounts.count
            let loanCount = loans.count
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: PhoneBentoSpacing.label))
                : AnyLayout(HStackLayout(spacing: PhoneBentoSpacing.item))
            layout {
                Text(accountCount == 1 ? "1 Account" : "\(accountCount) Accounts")
                if !dynamicTypeSize.isAccessibilitySize { countSeparator }
                Text(cardCount == 1 ? "1 Credit Card" : "\(cardCount) Credit Cards")
                if !dynamicTypeSize.isAccessibilitySize { countSeparator }
                Text(loanCount == 1 ? "1 Loan" : "\(loanCount) Loans")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.78))
            .multilineTextAlignment(.center)
            .padding(.horizontal, PhoneBentoSpacing.tileInset)
        }
    }

    private var countSeparator: some View {
        Rectangle().fill(Color.zifrGold.opacity(0.7))
            .frame(width: 1, height: 10)
            .accessibilityHidden(true)
    }

    private func headerButton(_ title: String, symbol: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.80))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("finance.institution.\(id)")
    }

    private var balances: some View {
        VStack(spacing: PhoneBentoSpacing.item) {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: PhoneBentoSpacing.item))
                : AnyLayout(HStackLayout(alignment: .top, spacing: PhoneBentoSpacing.item))
            let lines = debtLines
            layout {
                tile(.cash) { metric(.cash, amounts: totals(cash)) }
                tile(.debt) {
                    metric(.debt, amounts: totals(lines.map(\.amount) + [CurrencyAmount(currency: "USD", value: 0)]))
                }
            }
            tile(.investments) { investmentMetric }
            switch selectedTile {
            case .cash, .investments:
                let items = selectedTile == .cash ? cash : investments
                if items.isEmpty { emptyLine(selectedTile == .cash ? "No cash accounts" : "No investment accounts") }
                ForEach(items) { item in
                    Button {
                        if selectedTile == .cash { onOpenCash(item.account) }
                        else { selectedAccountID = item.account.id }
                    } label: {
                        balanceLine(item.account.name.cleanAccountName, subtitle: subtitle(item.account.type, item.account.last4),
                                    amount: CurrencyAmount(currency: item.currency, value: item.account.balance))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("finance.institution.breakdown.\(item.account.id)")
                    if item.id != items.last?.id { Divider() }
                }
            case .debt:
                let outstanding = lines.filter { $0.amount.value != 0 }
                if outstanding.isEmpty { emptyLine("No outstanding balances") }
                ForEach(outstanding) { line in
                    balanceLine(line.name, subtitle: line.subtitle, amount: line.amount)
                    if line.id != outstanding.last?.id { Divider() }
                }
            }
        }
        .padding(PhoneBentoSpacing.panelInset)
        .background { PhoneReportSectionGlass() }
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
    }

    private func balanceLine(_ title: String, subtitle: String, amount: CurrencyAmount) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: PhoneBentoSpacing.label))
            : AnyLayout(HStackLayout(spacing: PhoneBentoSpacing.item))
        return layout {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(PhoneBentoStyle.rowTitle)
                Text(subtitle).font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(DuoGlassReportStyle.amount(amount.value, currency: amount.currency))
                .font(PhoneBentoStyle.rowTitle).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func tile<Content: View>(_ kind: BalanceTile, @ViewBuilder content: () -> Content) -> some View {
        let active = selectedTile == kind
        return Button { selectedTile = kind } label: {
            content()
                .foregroundStyle(active ? Color.white : PhoneBentoStyle.inactiveReportAmount)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(PhoneBentoSpacing.tileInset)
                .modifier(PhoneReportTileSurface(selected: active, cornerRadius: 13))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
        .accessibilityIdentifier("finance.institution.tile.\(kind.rawValue)")
    }

    private func metric(_ kind: BalanceTile, amounts: [CurrencyAmount]) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            Text(kind.rawValue).font(PhoneBentoStyle.metricCaption)
                .foregroundStyle(.white.opacity(selectedTile == kind ? 1 : 0.88))
            if amounts.isEmpty { Text("—").font(PhoneBentoStyle.tileAmount) }
            ForEach(amounts, id: \.currency) { amount in
                Text(DuoGlassReportStyle.amount(amount.value, currency: amount.currency))
                    .font(PhoneBentoStyle.tileAmount).monospacedDigit()
            }
        }
    }

    private var investmentMetric: some View {
        let balances = totals(investments)
        return VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            Text("Investments")
                .font(PhoneBentoStyle.investmentCaption)
                .foregroundStyle(.white.opacity(selectedTile == .investments ? 1 : 0.88))
            if balances.isEmpty {
                Text("—").font(PhoneBentoStyle.tileAmount)
            }
            ForEach(balances, id: \.currency) { amount in
                PhoneInvestmentTrend(
                    institutionID: institution.id, ownerID: institution.userId, viewerID: appState.portfolioUserID,
                    currency: amount.currency, balance: amount.value,
                    isFresh: appState.hasLoadedCompanyContent && !appState.isShowingSavedPortfolio,
                    isSample: investments.contains { $0.account.id == "sample-studio-investment" && $0.currency == amount.currency },
                    onInspect: { selectedTile = .investments }
                )
                .id("\(institution.id)|\(appState.portfolioUserID?.uuidString ?? "")|\(amount.currency)")
            }
        }
    }

    private var cardsPanel: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Text("Cards").phoneSectionHeading()
            cardStack()
                .padding(.top, PhoneBentoSpacing.panelInset)
                .background { PhoneReportSectionGlass() }
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: PhoneBentoStyle.panelRadius,
                                                  topTrailingRadius: PhoneBentoStyle.panelRadius))
        }
        .accessibilityIdentifier("finance.institution.cards")
    }

    private var credentials: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: PhoneBentoSpacing.item))
            : AnyLayout(HStackLayout(alignment: .top, spacing: PhoneBentoSpacing.item))
        let login = institution.username.flatMap { $0.isEmpty ? nil : $0 } ?? institution.email
        return layout {
            credential("Login ID", value: login)
            credential("Password", value: institution.password)
        }
        .padding(PhoneBentoSpacing.panelInset)
        .background { PhoneReportSectionGlass() }
    }

    private func credential(_ label: String, value: String?) -> some View {
        let locked = SecurityService.isLockedValue(value)
        let available = scenePhase == .active && canAccessCredentials && !locked
        let copyValue = available ? value.flatMap { $0.isEmpty ? nil : $0 } : nil
        return PhoneCredentialCopyField(label: label, value: copyValue,
                                    placeholder: scenePhase == .active && locked ? SecurityService.lockedValueLabel : "—",
                                    identifier: "finance.institution.copy.\(label)")
    }

    private var accountsPanel: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Text("Accounts").phoneSectionHeading()
            VStack(spacing: PhoneBentoSpacing.item) {
                if institution.nonCardAccounts.isEmpty {
                    Text("No accounts")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.69))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(institution.nonCardAccounts) { account in
                    let isCash = account.hasPhoneCashDetail
                    if isCash || investments.contains(where: { $0.account.id == account.id }) {
                        Button {
                            if isCash { onOpenCash(account) }
                            else { selectedAccountID = account.id }
                        } label: {
                            HStack(spacing: PhoneBentoSpacing.item) {
                                accountRow(account)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.trailing, PhoneBentoSpacing.tileInset)
                            .background(PhoneBentoStyle.tile, in: RoundedRectangle(cornerRadius: 11))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("finance.institution.account.\(account.id)")
                    } else {
                        accountRow(account)
                    }
                }
            }
            .padding(PhoneBentoSpacing.panelInset)
            .background { PhoneReportSectionGlass() }
        }
    }

    private func accountRow(_ account: InstitutionAccount) -> some View {
        let amount = DuoGlassReportStyle.amount(account.balance, currency: DuoGlassReportStyle.currency(account.currency))
        return ViewThatFits(in: .horizontal) {
            HStack {
                accountName(account)
                Spacer(minLength: 8)
                Text(amount).monospacedDigit()
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                accountName(account)
                Text(amount).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(PhoneBentoStyle.rowTitle)
        .padding(.horizontal, PhoneBentoSpacing.tileInset)
        .padding(.vertical, PhoneBentoSpacing.item)
        .frame(minHeight: 44)
        .background(PhoneBentoStyle.tile, in: RoundedRectangle(cornerRadius: 11))
        .accessibilityElement(children: .combine)
    }

    private func accountName(_ account: InstitutionAccount) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            Text(account.name.cleanAccountName)
            if !account.last4.isEmpty {
                Text("••\(account.last4)")
                    .font(PhoneBentoStyle.rowSubtitle)
                    .foregroundStyle(PhoneBentoStyle.secondaryInk)
            }
        }
    }

    private struct CurrencyAmount {
        let currency: String
        let value: Double
    }

    private func totals(_ accounts: [FinancialReportInstitutionAccount]) -> [CurrencyAmount] {
        totals(accounts.map { CurrencyAmount(currency: $0.currency, value: $0.account.balance) })
    }

    private func totals(_ amounts: [CurrencyAmount]) -> [CurrencyAmount] {
        Dictionary(grouping: amounts, by: \.currency)
            .sorted { $0.key < $1.key }
            .map { CurrencyAmount(currency: $0.key, value: $0.value.reduce(0) { $0 + $1.value }) }
    }
}

struct PhoneInvestmentTrend: View {
    let institutionID: UUID
    let ownerID: UUID
    let viewerID: UUID?
    let currency: String
    let balance: Double
    let isFresh: Bool
    let isSample: Bool
    var accountID: String? = nil
    var onInspect: (() -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var history: [InvestmentBalancePoint] = []
    @State private var period = Period.week
    @State private var asOf = Date()

    private enum Period: String, CaseIterable {
        case day = "1D", week = "1W", month = "1M", quarter = "3M", year = "1Y", all = "All"

        func start(before end: Date) -> Date? {
            let calendar = Calendar.current
            switch self {
            case .day: return calendar.date(byAdding: .day, value: -1, to: end)
            case .week: return calendar.date(byAdding: .day, value: -7, to: end)
            case .month: return calendar.date(byAdding: .month, value: -1, to: end)
            case .quarter: return calendar.date(byAdding: .month, value: -3, to: end)
            case .year: return calendar.date(byAdding: .year, value: -1, to: end)
            case .all: return nil
            }
        }
    }

    private var points: [InvestmentBalancePoint] {
        guard accountID != nil, let start = period.start(before: asOf) else { return history }
        return history.filter { $0.date >= start }
    }
    @State private var selectedDate: Date?

    private struct Reading: Equatable {
        let value: Double
        let fresh: Bool
    }

    private var selected: InvestmentBalancePoint? {
        guard let selectedDate else { return nil }
        return points.min { abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate)) }
    }

    var body: some View {
        Group {
            if accountID != nil {
                accountChart
            } else {
                compactTrend
            }
        }
        .task(id: Reading(value: balance, fresh: isFresh)) { await update() }
    }

    private var accountChart: some View {
        let series = points
        let focus = selected ?? series.last
        return VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            Text(DuoGlassReportStyle.amount(selected?.value ?? balance, currency: currency))
                .font(PhoneBentoStyle.primaryAmount)
                .monospacedDigit()
                .accessibilityIdentifier("investment.account.balance")
            if let focus, let first = series.first, series.count > 1 {
                let delta = focus.value - first.value
                let percent = first.value == 0 ? "" : " (" + (abs(delta / first.value)).formatted(.percent.precision(.fractionLength(2))) + ")"
                let direction = delta > 0 ? "↑ " : delta < 0 ? "↓ " : ""
                Text(direction + DuoGlassReportStyle.amount(abs(delta), currency: currency) + percent)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(delta > 0 ? Color(hex: "#00CC52") : delta < 0 ? Color(hex: "#E4A09A") : .secondary)
                    .accessibilityLabel("Observed balance change, " + DuoGlassReportStyle.amount(delta, currency: currency) + percent)
            } else {
                Text("More balance history is needed for this period.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if let focus {
                chart(latest: focus).frame(height: 48)
            }
            if let selected {
                Text(selected.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) { periodButtons }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 0) { periodButtons }
            }
            .padding(2)
            .background(PhoneBentoStyle.canvas, in: RoundedRectangle(cornerRadius: 7))
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    @ViewBuilder private var periodButtons: some View {
        ForEach(Period.allCases, id: \.self) { option in
            Button {
                period = option
                selectedDate = nil
            } label: {
                Text(option.rawValue)
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 7)
                    .frame(minWidth: 30, minHeight: 30)
                    .background(period == option ? Color(hex: "#284233") : .clear, in: RoundedRectangle(cornerRadius: 5))
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(period == option ? .isSelected : [])
        }
    }

    private var compactTrend: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: PhoneBentoSpacing.item))
            : AnyLayout(HStackLayout(spacing: PhoneBentoSpacing.item))
        return layout {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text(DuoGlassReportStyle.amount(selected?.value ?? balance, currency: currency))
                    .font(.title2.weight(.semibold))
                    .monospacedDigit()
                    .accessibilityIdentifier("finance.investment.amount")
                if let date = (selected ?? points.last)?.date {
                    Text(date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let last = points.last {
                chart(latest: last)
                    .frame(maxWidth: dynamicTypeSize.isAccessibilitySize ? .infinity : 126)
                    .frame(height: 48)
            }
        }
    }

    private func chart(latest: InvestmentBalancePoint) -> some View {
        let focus = selected ?? latest
        let low = points.map(\.value).min() ?? balance
        let high = points.map(\.value).max() ?? balance
        let margin = max((high - low) * 0.12, 0.01)
        return Chart {
            ForEach(points, id: \.date) { point in
                LineMark(x: .value("Observed", point.date), y: .value("Balance", point.value))
                    .lineStyle(StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round))
            }
            if selected != nil {
                RuleMark(x: .value("Selected", focus.date))
                    .foregroundStyle(.white.opacity(0.28))
            }
            PointMark(x: .value("Observed", focus.date), y: .value("Balance", focus.value))
                .symbolSize(30)
        }
        .foregroundStyle(Color.zifrGold)
        .chartYScale(domain: (low - margin)...(high + margin))
        .chartXScale(range: .plotDimension(startPadding: 4, endPadding: 4))
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let plot = proxy.plotFrame {
                    let frame = geometry[plot]
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onTapGesture { location in
                            onInspect?()
                            selectedDate = proxy.value(atX: location.x - frame.minX, as: Date.self)
                        }
                        .simultaneousGesture(DragGesture(minimumDistance: 6)
                            .onChanged { drag in
                                guard abs(drag.translation.width) >= abs(drag.translation.height) else { return }
                                let x = min(max(drag.location.x - frame.minX, 0), frame.width)
                                selectedDate = proxy.value(atX: x, as: Date.self)
                            }
                            .onEnded { _ in selectedDate = nil })
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Investment balance history")
        .accessibilityValue("\(DuoGlassReportStyle.amount(focus.value, currency: currency)), \(focus.date.formatted())")
        .accessibilityIdentifier("finance.investment.chart")
        .accessibilityAdjustableAction { direction in
            guard let index = points.firstIndex(of: focus) else { return }
            switch direction {
            case .increment: selectedDate = points[min(index + 1, points.count - 1)].date
            case .decrement: selectedDate = points[max(index - 1, 0)].date
            @unknown default: break
            }
        }
    }

    private func update() async {
        guard balance.isFinite else { return }
        let now = Date()
        asOf = now
        let observation = InvestmentBalancePoint(date: now, value: balance)
        #if DEBUG && targetEnvironment(simulator) && MILOOM_LAYOUT_PREVIEW
        if isSample {
            if accountID != nil {
                func shape(_ t: Double) -> Double {
                    62000*t + 2200*sin(t*27) + 1050*sin(t*210) + 420*cos(t*890) + 125*sin(t*3820)
                }
                let days = (0...460).map(Double.init) + (1..<168).filter { !$0.isMultiple(of: 24) }.map { Double($0) / 24 }
                history = days.sorted(by: >).map { daysAgo in
                    InvestmentBalancePoint(date: now.addingTimeInterval(-daysAgo * 86400),
                                           value: balance + shape(1 - daysAgo/460) - shape(1))
                }
                return
            }
            // A dated sample series for the layout-preview institution only.
            let offsets: [Double] = [-7600, -7050, -7220, -5800, -6370, -4060, -4570, -3550,
                                     -4120, -2060, -2510, -1680, -2440, -680, -1070, 0]
            history = offsets.enumerated().map { index, offset in
                InvestmentBalancePoint(date: now.addingTimeInterval(Double(index + 1 - offsets.count) * 86400),
                                       value: balance + offset)
            }
            return
        }
        #endif
        if viewerID == ownerID {
            do {
                let saved = try await PortfolioCache.shared.investmentHistory(ownerID: ownerID,
                    institutionID: institutionID, currency: currency, accountID: accountID, observation: isFresh ? observation : nil)
                guard !Task.isCancelled else { return }
                history = saved
                return
            } catch {
                guard !Task.isCancelled else { return }
            }
        }
        // Shared records stay in this view. A saved offline balance is never dated as a new observation.
        if isFresh && history.last?.value != balance { history.append(observation) }
    }
}


struct PhoneInstitutionCardSection<Content: View>: View {
    var title: LocalizedStringKey? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            if let title { Text(title).phoneSectionHeading() }
            content()
        }
        .padding(.top, PhoneBentoSpacing.panelInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            PhoneBentoStyle.panel,
            in: UnevenRoundedRectangle(topLeadingRadius: PhoneBentoStyle.panelRadius, topTrailingRadius: PhoneBentoStyle.panelRadius)
        )
    }
}
