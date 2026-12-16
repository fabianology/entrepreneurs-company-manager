import SwiftUI

struct PhoneInvestmentAccountView: View {
    let institution: Institution
    let account: InstitutionAccount
    let onBack: () -> Void
    let onOpenDetails: (() -> Void)?
    var backLabel = "Back to institution"
    var onOpenTransaction: ((Transaction) -> Void)?

    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var dynamicType
    @State private var allHoldings = false
    @State private var allActivity = false

    private struct Holding: Identifiable {
        let id: String
        let logo: String
        let value: Double
    }

    private struct Entry: Identifiable {
        let id: String
        let date: Date
        let title: String
        let subtitle: String
        let amount: Double?
        let currency: String
        var transaction: Transaction?
    }

    private var currency: String { DuoGlassReportStyle.currency(account.currency) }
    private var isSample: Bool {
        #if DEBUG && targetEnvironment(simulator) && MILOOM_LAYOUT_PREVIEW
        account.id == "sample-studio-investment"
        #else
        false
        #endif
    }

    private var holdings: [Holding] {
        #if DEBUG && targetEnvironment(simulator) && MILOOM_LAYOUT_PREVIEW
        if isSample {
            return [Holding(id: "Tesla", logo: "holding-tesla", value: 13943.48),
                    Holding(id: "ARKG", logo: "holding-ark", value: 12742.23),
                    Holding(id: "SPCX", logo: "holding-spacex", value: 4266.13),
                    Holding(id: "VIG", logo: "holding-vanguard", value: 194816.06)]
        }
        #endif
        return []
    }

    private var activity: [Entry] {
        #if DEBUG && targetEnvironment(simulator) && MILOOM_LAYOUT_PREVIEW
        if isSample {
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: Date())
            func entry(_ id: String, _ days: Int, _ title: String, _ subtitle: String, _ amount: Double) -> Entry {
                Entry(id: id, date: calendar.date(byAdding: .day, value: -days, to: today) ?? today,
                      title: title, subtitle: subtitle, amount: amount, currency: currency)
            }
            return [entry("buy-tesla", 0, "Tesla", "8 shares at $126.61", -1012.88),
                    entry("dividend-today", 0, "Dividend", "From VIG", 12.88),
                    entry("buy-spcx", 2, "SPCX", "4 shares at $253.22", -1012.88),
                    entry("dividend-earlier", 2, "Dividend", "From VIG", 12.88),
                    entry("deposit", 8, "Contribution", "Cash deposit", 250)]
        }
        #endif
        let identifiers = Set([account.id, account.plaidAccountId].compactMap { $0 }.filter { !$0.isEmpty })
        return appState.transactionsForAnalysis.compactMap { transaction -> Entry? in
            guard transaction.userId == institution.userId,
                  transaction.institutionId.map({ $0 == institution.id }) ?? true,
                  transaction.companyId.map({ $0 == institution.companyId }) ?? true,
                  [transaction.accountId, transaction.sourceAccountId, transaction.canonicalAccountId]
                    .contains(where: { $0.map(identifiers.contains) ?? false }),
                  let date = SearchText.date(transaction.date) else { return nil }
            return Entry(id: transaction.id.uuidString, date: date, title: transaction.merchantName ?? transaction.name ?? "Transaction",
                         subtitle: transaction.pending == true ? "Pending" : "",
                         amount: transaction.amount.map { -$0 }, currency: DuoGlassReportStyle.currency(transaction.currency),
                         transaction: transaction)
        }.sorted { $0.date == $1.date ? $0.id < $1.id : $0.date > $1.date }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                PhoneDetailHeader(backLabel: LocalizedStringKey(backLabel), editLabel: "Institution details",
                                  onBack: onBack, onEdit: onOpenDetails, logoWebsite: institution.loginUrl ?? "",
                                  logoInitial: String(institution.name.prefix(1))) {
                    Text(account.name.cleanAccountName.isEmpty ? account.type : account.name.cleanAccountName)
                        .multilineTextAlignment(.center)
                } subtitle: {
                    let company = appState.companies.first { $0.id == institution.companyId }
                    Text([institution.name, company?.name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                }

                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    let retirement = ["401", "ira", "retirement"].contains { account.type.localizedCaseInsensitiveContains($0) }
                    serifHeading(retirement ? "Retirement Investments" : "Investments")
                    PhoneInvestmentTrend(institutionID: institution.id, ownerID: institution.userId,
                                         viewerID: appState.portfolioUserID, currency: currency, balance: account.balance,
                                         isFresh: appState.hasLoadedCompanyContent && !appState.isShowingSavedPortfolio,
                                         isSample: isSample, accountID: account.id)
                        .id("\(appState.portfolioUserID?.uuidString ?? "")|\(currency)")
                }
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
                .padding(.vertical, PhoneBentoSpacing.tileInset)
                .background { PhoneReportSectionGlass() }

                if !isSample, appState.portfolioUserID == institution.userId,
                   !appState.isShowingSavedPortfolio,
                   let connection = appState.plaidItems.first(where: {
                       $0.institutionId == institution.id && $0.companyId == institution.companyId && $0.representsLinkedInstitution
                   }) {
                    if connection.status == "active", !institution.isDisconnected {
                        let accountID = account.plaidAccountId.flatMap { $0.isEmpty ? nil : $0 } ?? account.id
                        BrokeragePortfolio(institution: institution, accountID: accountID, currency: currency)
                            .id("\(institution.userId)|\(connection.id)|\(accountID)")
                    } else {
                        emptyMessage("Reconnect this institution to update holdings and trades.")
                    }
                } else {
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                        Text("Holdings").phoneSectionHeading()
                        holdingsPanel
                    }
                    activitySection
                }
            }
            .modifier(PhoneCommandCenterContentWidth())
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.top, PhoneBentoSpacing.item)
            .padding(.bottom, 104)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .foregroundStyle(.white)
        .preference(key: PhoneAccountDetailBackdropKey.self, value: true)
    }

    private func serifHeading(_ title: String) -> some View {
        Text(title).font(PhoneBentoStyle.investmentCaption).foregroundStyle(.secondary)
            .accessibilityAddTraits(.isHeader)
    }

    private var holdingsPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            if holdings.isEmpty {
                emptyMessage("Holdings are unavailable for this account.")
            } else {
                ForEach(holdings.prefix(allHoldings ? holdings.count : 3)) { holding in
                    HStack(spacing: PhoneBentoSpacing.item) {
                        Image(holding.logo).resizable().scaledToFit().frame(width: 24, height: 24)
                            .clipShape(RoundedRectangle(cornerRadius: 5)).accessibilityHidden(true)
                        Text(holding.id)
                        Spacer()
                        Text(DuoGlassReportStyle.amount(holding.value, currency: currency)).monospacedDigit()
                    }
                    .font(PhoneBentoStyle.rowTitle)
                    .frame(minHeight: 44)
                    .accessibilityElement(children: .combine)
                    Divider()
                }
                if holdings.count > 3 { disclosure(allHoldings ? "View less" : "View more") { allHoldings.toggle() } }
            }
        }
        .padding(.horizontal, PhoneBentoSpacing.panelInset)
        .padding(.top, PhoneBentoSpacing.tileInset)
        .background { PhoneReportSectionGlass() }
    }

    private var activitySection: some View {
        let groups = Dictionary(grouping: activity, by: \.date)
        let days = groups.keys.sorted(by: >)
        return VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Text("Recent activity").phoneSectionHeading()
            VStack(alignment: .leading, spacing: 0) {
                if days.isEmpty {
                    emptyMessage("No activity recorded for this account.")
                        .padding([.top, .horizontal], PhoneBentoSpacing.panelInset)
                }
                ForEach(days.prefix(allActivity ? days.count : 2), id: \.self) { day in
                    Text(Calendar.current.isDateInToday(day) ? "Today" : day.formatted(date: .long, time: .omitted))
                        .font(.caption2.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.horizontal, PhoneBentoSpacing.panelInset)
                        .padding(.vertical, PhoneBentoSpacing.item)
                        .frame(maxWidth: .infinity, alignment: .leading).background(PhoneBentoStyle.financialTile)
                        .padding(.top, day == days.first ? 0 : PhoneBentoSpacing.item)
                    let entries = groups[day] ?? []
                    ForEach(entries) { entry in
                        if let transaction = entry.transaction, let onOpenTransaction {
                            Button { onOpenTransaction(transaction) } label: {
                                activityRow(entry, opensDetails: true).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("finance.account.transaction.\(transaction.id)")
                        } else {
                            activityRow(entry)
                        }
                        if entry.id != entries.last?.id { Divider().padding(.horizontal, PhoneBentoSpacing.panelInset) }
                    }
                }
                if days.count > 2 {
                    Divider()
                    disclosure(allActivity ? "View less" : "View all") { allActivity.toggle() }
                }
            }
            .background { PhoneReportSectionGlass() }
            .clipShape(RoundedRectangle(cornerRadius: PhoneBentoStyle.panelRadius))
        }
    }

    private func emptyMessage(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, PhoneBentoSpacing.tileInset)
    }

    private func activityRow(_ entry: Entry, opensDetails: Bool = false) -> some View {
        let layout = dynamicType.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: PhoneBentoSpacing.tileInset))
        return layout {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text(entry.title).font(PhoneBentoStyle.rowTitle)
                if !entry.subtitle.isEmpty { Text(entry.subtitle).font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let amount = entry.amount {
                Text((amount > 0 ? "+" : "") + DuoGlassReportStyle.amount(amount, currency: entry.currency))
                    .font(PhoneBentoStyle.rowTitle).monospacedDigit()
            }
            if opensDetails {
                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                    .foregroundStyle(PhoneBentoStyle.secondaryInk).accessibilityHidden(true)
            }
        }
        .padding(.vertical, PhoneBentoSpacing.item)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .padding(.horizontal, PhoneBentoSpacing.panelInset)
        .accessibilityElement(children: .combine)
    }

    private func disclosure(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(PhoneBentoStyle.rowTitle)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The snapshot lives only while the owner's selected account is visible.
private struct BrokeragePortfolio: View {
    typealias Page = PlaidService.InvestmentPage
    let institution: Institution
    let accountID: String
    let currency: String
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var page: Page?
    @State private var loading = true
    @State private var failed = false
    @State private var expanded = false
    @State private var selected: Page.Trade?
    @State private var request = UUID()
    @State private var activate = false
    @State private var more = false

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
            if let page, page.status == .ready {
                positions(page)
                activity(page)
            } else if !loading && !failed {
                connection
            }
            if loading {
                ProgressView(page == nil ? "Loading investments…" : "Updating investments…")
                    .frame(maxWidth: .infinity).padding(.vertical)
            } else if failed {
                message("Couldn’t load investment data. Check your connection and try again.")
            }
            if !loading && (failed || page?.status == .ready || page?.status == .pending || page?.status == .unavailable) {
                Button { reload() } label: {
                    Label(failed ? "Try again" : "Check for updates", systemImage: "arrow.clockwise")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.plain)
            }
        }
        .task(id: request) { await fetch() }
        .sheet(item: $selected) { trade in
            NavigationStack {
                List {
                    Section {
                        detail("Activity", trade.action)
                        detail("Security", trade.name)
                        detail("Ticker", trade.ticker)
                        detail("Posted", SearchText.date(trade.date)?.formatted(date: .long, time: .omitted))
                        detail("Quantity", trade.quantity.map { units(abs($0)) })
                        detail("Price", trade.price.map { price($0, trade.currency) })
                        detail("Fees", trade.fees.map { money($0, trade.currency) })
                        detail("Cash change", trade.cashChange.map { money($0, trade.currency) })
                    }
                    if let note = trade.description, note != trade.name { Text(note).font(.subheadline) }
                }
                .scrollIndicators(.hidden)
                .navigationTitle("Investment activity").navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Done") { selected = nil } }
            }
            .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder private func detail(_ title: String, _ value: String?) -> some View {
        if let value { LabeledContent(title, value: value) }
    }

    @ViewBuilder private var connection: some View {
        switch page?.status {
        case .consent:
            message("Allow Plaid to share holdings and investment activity for this institution.")
            PlaidLinkButton(companyId: institution.companyId, institutionId: institution.id,
                            buttonText: "Connect investments", isReconnect: true,
                            investments: true, investmentAccountID: accountID, phoneRepairStyle: true) { _, _, _ in
                reload(activate: true)
            }
        case .optIn:
            message("Connect investments to see holdings, individual trades and dividends for this institution.")
            Button("Connect investments") { reload(activate: true) }
                .buttonStyle(.borderedProminent).tint(.zifrGreen)
        case .reconnect, .disconnected:
            message("Reconnect this account from the institution’s settings to see investment activity.")
        case .unsupported:
            message("This account doesn’t provide investment details through Plaid.")
        case .pending:
            message("Plaid is preparing your investment history. Check again shortly.")
        default:
            message("Investment data is temporarily unavailable.")
        }
    }

    private func positions(_ page: Page) -> some View {
        let positions = (page.holdings ?? []).sorted { ($0.value ?? -.infinity) > ($1.value ?? -.infinity) }
        return VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Text("Holdings").phoneSectionHeading()
            VStack(alignment: .leading, spacing: 0) {
                if positions.isEmpty {
                    message(empty(page.holdingsStatus, subject: "holdings"))
                }
                ForEach(positions.prefix(expanded ? positions.count : 3)) { holding in
                    DisclosureGroup {
                        VStack(spacing: 8) {
                            detail("Security", holding.name)
                            detail("Quantity", holding.quantity.map(units))
                            detail("Price", holding.price.map { price($0, holding.currency) })
                            detail("Price date", holding.asOf)
                            detail("Cost basis", holding.costBasis.map { money($0, holding.currency) })
                        }.font(.subheadline).padding(.bottom, 12)
                    } label: {
                        row(holding.ticker ?? holding.name ?? "Security",
                            subtitle: summary(holding.quantity, holding.price, holding.currency),
                            amount: holding.value.map { money($0, holding.currency) })
                    }.tint(.miloomGold)
                    if holding.id != positions.last?.id { Divider() }
                }
                if positions.count > 3 {
                    Button(expanded ? "View less" : "View all \(positions.count) holdings") { expanded.toggle() }
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .padding(.horizontal, PhoneBentoSpacing.panelInset)
            .background { PhoneReportSectionGlass() }
        }
    }

    private func activity(_ page: Page) -> some View {
        let trades = page.transactions ?? []
        let cancelled = Set(trades.compactMap(\.cancels))
        let groups = Dictionary(grouping: trades, by: \.date)
        return VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Text("Investment activity").phoneSectionHeading()
            LazyVStack(alignment: .leading, spacing: 0) {
                if trades.isEmpty {
                    message(empty(page.activityStatus, subject: "activity")).padding(.horizontal)
                }
                ForEach(groups.keys.sorted(by: >), id: \.self) { day in
                    Text(SearchText.date(day)?.formatted(date: .long, time: .omitted) ?? day)
                        .font(.caption2.weight(.semibold)).textCase(.uppercase).foregroundStyle(.secondary)
                        .padding(PhoneBentoSpacing.item)
                        .frame(maxWidth: .infinity, alignment: .leading).background(PhoneBentoStyle.financialTile)
                    ForEach(groups[day] ?? []) { trade in
                        Button { selected = trade } label: {
                            HStack {
                                let action = cancelled.contains(trade.id) ? "Cancelled · \(trade.action)" : trade.action
                                row([action, trade.ticker ?? trade.name].compactMap { $0 }.joined(separator: " · "),
                                    subtitle: summary(trade.quantity.map { abs($0) }, trade.price, trade.currency),
                                    amount: trade.cashChange.map { ($0 > 0 ? "+" : "") + money($0, trade.currency) })
                                Image(systemName: "chevron.forward").font(.caption).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).padding(.horizontal, PhoneBentoSpacing.panelInset)
                        Divider().padding(.horizontal, PhoneBentoSpacing.panelInset)
                    }
                }
                if page.nextOffset != nil {
                    Button("Load earlier activity") { reload(more: true) }
                        .disabled(loading).frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .background { PhoneReportSectionGlass() }
            .clipShape(RoundedRectangle(cornerRadius: PhoneBentoStyle.panelRadius))
            Text("Up to two years of activity. Recent trades may take time to appear.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func row(_ title: String, subtitle: String, amount: String?) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                if !subtitle.isEmpty { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(amount ?? "—").monospacedDigit().layoutPriority(1)
        }
        .font(PhoneBentoStyle.rowTitle).padding(.vertical, 10).frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12)
    }

    private func empty(_ status: Page.Status?, subject: String) -> String {
        switch status {
        case .pending: return "Plaid is preparing your \(subject). Check again shortly."
        case .ready: return "No \(subject) reported for this account."
        default: return "Couldn’t retrieve \(subject). Check again later."
        }
    }

    private func money(_ value: Double, _ code: String?) -> String {
        DuoGlassReportStyle.amount(value, currency: code ?? currency)
    }

    private func price(_ value: Double, _ code: String?) -> String {
        value.formatted(.currency(code: code ?? currency).precision(.fractionLength(2...8)))
    }

    private func units(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...10))) }

    private func summary(_ quantity: Double?, _ unitPrice: Double?, _ code: String?) -> String {
        guard let quantity, quantity != 0 else { return "" }
        return units(quantity) + (unitPrice.map { " × " + price($0, code) } ?? " units")
    }

    private func reload(activate: Bool = false, more: Bool = false) {
        guard !loading else { return }
        self.activate = activate
        self.more = more
        loading = true
        request = UUID()
    }

    @MainActor private func fetch() async {
        let current = request
        let append = more
        let activating = activate
        activate = false
        more = false
        loading = true
        failed = false
        defer { if current == request { loading = false } }
        do {
            let result = try await PlaidService.shared.investments(institution: institution, account: accountID,
                activate: activating, after: append ? page : nil)
            guard current == request, !Task.isCancelled else { return }
            if append && result.status == .ready {
                try page?.append(result)
            } else {
                page = result
                selected = nil
            }
        } catch {
            guard current == request, !Task.isCancelled else { return }
            failed = true
        }
    }
}
