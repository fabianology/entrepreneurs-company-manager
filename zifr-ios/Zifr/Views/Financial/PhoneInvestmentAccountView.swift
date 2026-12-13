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

                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    Text("Holdings").phoneSectionHeading()
                    holdingsPanel
                }
                activitySection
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
