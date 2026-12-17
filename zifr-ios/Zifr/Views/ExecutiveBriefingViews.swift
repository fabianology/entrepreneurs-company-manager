import SwiftUI
import Charts

struct OwnerHealthBriefingDashboard: View {
    @Environment(AppState.self) private var appState
    @Environment(MiloomDuoLayoutState.self) private var duoLayout
    @Bindable var vm: AppViewModel
    @State private var selectedScope: OwnerBriefingScope = .personal
    @State private var financialMonth: CashFlowMonth = .current
    @State private var activeHUD: BriefingReceiptHUD?
    @State private var showingReminders = false
    @State private var selectedRecurringReview: RecurringSuggestionReview?
    @State private var queuedRecurringReview: RecurringSuggestionReview?
    @State private var ignoredDataIssueIDs = OwnerHealthDataIssueStore.load()
    @State private var pendingNavigation: (() -> Void)?
    var onOpenResource: (PortfolioObligation) -> Void
    var onOpenHealthResource: (ResourceKind, UUID) -> Void
    var onExploreConnections: () -> Void

    private var visibleScopes: [OwnerBriefingScope] {
        let available = ExecutiveBriefingLayout.visibleScopes(companies: appState.companies)
        return [.personal, .business].filter(available.contains)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let snapshot = ExecutiveBriefingSnapshot(
                appState: appState,
                scope: selectedScope,
                now: context.date
            )
            let health = OwnerHealthEngine.snapshot(
                appState: appState,
                scope: selectedScope,
                now: context.date,
                ignoredDataIssueIDs: ignoredDataIssueIDs
            )
            let notices = ExecutiveUrgentNotice.cardNotices(
                in: appState,
                scope: selectedScope,
                now: context.date
            )

            ExecutiveBriefingReceipt(
                snapshot: snapshot,
                health: health,
                notices: notices,
                selectedScope: $selectedScope,
                financialMonth: $financialMonth,
                visibleScopes: visibleScopes,
                now: context.date,
                onShowTransactions: { activeHUD = .transactions },
                onShowCategories: { activeHUD = .categories },
                onShowAccounts: { activeHUD = .accounts },
                onShowReview: { activeHUD = .review },
                onShowReminders: { showingReminders = true },
                onExploreConnections: onExploreConnections,
                onOpenResource: onOpenHealthResource,
                onOpenUrgent: openUrgent,
                showsLoadingArtwork: (UIDevice.current.userInterfaceIdiom != .phone || duoLayout.isDuoDevice)
                    && appState.isLoading && !snapshot.isLoaded
            )
            .environment(\.dashboardBriefingAppearance, duoLayout.isDuoDevice ? .duo : .receipt)
        }
        .onAppear { keepScopeAvailable() }
        .onChange(of: appState.companies) { _, _ in keepScopeAvailable() }
        .sheet(item: $activeHUD, onDismiss: finishHUD) { hud in
            let snapshot = ExecutiveBriefingSnapshot(appState: appState, scope: selectedScope, now: Date())
            let health = OwnerHealthEngine.snapshot(
                appState: appState,
                scope: selectedScope,
                ignoredDataIssueIDs: ignoredDataIssueIDs
            )
            switch hud {
            case .transactions:
                BriefingTransactionsReceipt(
                    snapshot: snapshot,
                    month: financialMonth,
                    now: Date()
                )
            case .categories:
                BriefingSpendingCategoriesReceipt(
                    summaries: ExecutiveBriefingSnapshot.financials(
                        records: snapshot.records,
                        now: Date(),
                        month: financialMonth
                    ),
                    month: financialMonth
                )
            case .accounts:
                BriefingAccountsReceipt(snapshot: snapshot) { kind, id in
                    pendingNavigation = { onOpenHealthResource(kind, id) }
                    activeHUD = nil
                }
            case .review:
                BriefingReviewReceipt(
                    health: health,
                    onOpen: { issue in
                        pendingNavigation = { onOpenHealthResource(issue.resourceType, issue.resourceID) }
                        activeHUD = nil
                    },
                    onIgnore: { issue in
                        ignoredDataIssueIDs.insert(issue.id)
                        OwnerHealthDataIssueStore.save(ignoredDataIssueIDs)
                    },
                    onReviewRecurring: { suggestions in
                        queuedRecurringReview = RecurringSuggestionReview(suggestions: suggestions)
                        activeHUD = nil
                    }
                )
            }
        }
        .sheet(isPresented: $showingReminders, onDismiss: finishPendingNavigation) {
            OwnerBriefingView(scope: selectedScope) { obligation in
                pendingNavigation = { onOpenResource(obligation) }
                showingReminders = false
            }
        }
        .sheet(item: $selectedRecurringReview) { review in
            DetectedSubscriptionsSheet(
                detected: review.suggestions,
                cardId: nil,
                cardName: "\(selectedScope.rawValue.lowercased()) accounts",
                companyId: nil,
                vm: vm,
                onDismissAll: { selectedRecurringReview = nil }
            )
            .environment(appState)
        }
    }

    private func keepScopeAvailable() {
        if !visibleScopes.contains(selectedScope) {
            selectedScope = visibleScopes.first ?? .personal
        }
    }

    private func finishHUD() {
        if let review = queuedRecurringReview {
            queuedRecurringReview = nil
            selectedRecurringReview = review
            return
        }
        finishPendingNavigation()
    }

    private func finishPendingNavigation() {
        let action = pendingNavigation
        pendingNavigation = nil
        action?()
    }

    private func openUrgent(_ notice: ExecutiveUrgentNotice) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let obligation = notice.obligation { onOpenResource(obligation) }
        else { onOpenHealthResource(notice.sourceType, notice.sourceID) }
    }
}

private enum BriefingReceiptHUD: String, Identifiable {
    case transactions
    case categories
    case accounts
    case review

    var id: String { rawValue }
}

enum BriefingReceiptTheme {
    static let paper = Color.white
    static let ink = Color(hex: "#1A1A1A")
    static let fadedInk = Color(hex: "#1A1A1A").opacity(0.64)
    static let gold = Color(hex: "#918457")
}

enum DashboardBriefingAppearance {
    case receipt, duo

    var paper: Color { self == .duo ? Color(hex: "#101A21") : BriefingReceiptTheme.paper }
    var ink: Color { self == .duo ? .white : BriefingReceiptTheme.ink }
    var fadedInk: Color { self == .duo ? .white.opacity(0.68) : BriefingReceiptTheme.fadedInk }
    var gold: Color { self == .duo ? .miloomGold : BriefingReceiptTheme.gold }
    var headingFill: Color { self == .duo ? PhoneBentoStyle.inactiveReportTile : Color(hex: "#3A3A3C") }
    var fontDesign: Font.Design { self == .duo ? .default : .monospaced }
    var panelShape: AnyShape {
        self == .duo ? AnyShape(RoundedRectangle(cornerRadius: 24)) : AnyShape(ReceiptPaperShape())
    }
}

private extension EnvironmentValues {
    @Entry var dashboardBriefingAppearance: DashboardBriefingAppearance = .receipt
}

private struct ExecutiveBriefingReceipt: View {
    var fillsCompactPage = false
    @Environment(\.dashboardBriefingAppearance) private var appearance
    @Environment(\.dismiss) private var dismiss
    @Environment(MiloomDuoLayoutState.self) private var layoutState
    let snapshot: ExecutiveBriefingSnapshot
    let health: OwnerHealthSnapshot
    let notices: [ExecutiveUrgentNotice]
    @Binding var selectedScope: OwnerBriefingScope
    @Binding var financialMonth: CashFlowMonth
    let visibleScopes: [OwnerBriefingScope]
    let now: Date
    let onShowTransactions: () -> Void
    let onShowCategories: () -> Void
    let onShowAccounts: () -> Void
    var onShowIncome: ((String, String?) -> Void)? = nil
    var onShowDebt: (() -> Void)? = nil
    var onShowAsset: ((DuoAssetKind?, String) -> Void)? = nil
    let onShowReview: () -> Void
    let onShowReminders: () -> Void
    let onExploreConnections: () -> Void
    let onOpenResource: (ResourceKind, UUID) -> Void
    let onOpenUrgent: (ExecutiveUrgentNotice) -> Void
    @State private var billsExpanded = false
    @State private var subscriptionsExpanded = false

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsLargestExpenses = false
    @State private var showPayments = false
    @State private var vaultCategory: String?
    @State private var showAllNotices = false
    var preparedReport: DuoBriefingReport? = nil

    private var financials: [ExecutiveCurrencySummary] {
        preparedReport?.financials ?? ExecutiveBriefingSnapshot.financials(records: snapshot.records, now: now, month: financialMonth)
    }

    private var transactionCount: Int {
        financials.reduce(0) { $0 + $1.insight.records.count }
    }

    var expansion: Binding<Bool>? = nil
    var showsLoadingArtwork = false

    private var accountCount: Int {
        snapshot.institutions.reduce(0) { $0 + $1.accounts.count } + snapshot.cards.count + snapshot.loans.count
    }

    private var reviewCount: Int {
        health.categories.reduce(0) { $0 + $1.dataIssues.count + $1.recurringSuggestions.count }
    }

    var body: some View {
        if appearance == .duo, let preparedReport {
            duoOverview(preparedReport)
        } else {
            receipt
        }
    }

    private var receipt: some View {
        VStack(alignment: .leading, spacing: 16) {
            receiptHeader
            dashedDivider
            selectors
            if showsLoadingArtwork {
                ReportLoadingArtwork()
                    .frame(maxWidth: .infinity)
            }
            Text(snapshot.coverage)
                .font(.system(.caption, design: appearance.fontDesign))
                .foregroundStyle(appearance.fadedInk)
                .fixedSize(horizontal: false, vertical: true)

            receiptSection(title: "FINANCIAL", icon: "chart.bar.xaxis", highlighted: true) {
                financialContent
            }
            receiptSection(title: "SERVICES", icon: "square.stack.3d.up", highlighted: true) {
                servicesContent
            }
            receiptSection(title: "VAULT", icon: "lock.doc", highlighted: true) {
                vaultContent
            }
            receiptSection(title: "ATTENTION", icon: "exclamationmark.circle", highlighted: false) {
                attentionContent
            }

            dashedDivider
            ReceiptActionButton(
                title: reviewCount == 0 ? "DATA REVIEW COMPLETE" : "REVIEW DATA SUGGESTIONS",
                detail: reviewCount == 0 ? "No suggestions" : "\(reviewCount) to review",
                icon: reviewCount == 0 ? "checkmark.circle" : "text.badge.checkmark",
                enabled: reviewCount > 0,
                action: onShowReview
            )
            ReceiptActionButton(
                title: "REMINDERS & COMPLETE LATER",
                detail: "Open owner briefing tasks",
                icon: "checklist",
                action: onShowReminders
            )
            ReceiptActionButton(
                title: "EXPLORE CONNECTIONS",
                detail: "See how records are linked",
                icon: "point.3.connected.trianglepath.dotted",
                action: onExploreConnections
            )

            VStack(spacing: 4) {
                Text("BASED ON SAVED RECORDS")
                Text("BALANCES AND CONNECTIONS REMAIN UNCHANGED")
            }
            .font(.system(.caption2, design: appearance.fontDesign).weight(.medium))
            .foregroundStyle(appearance.fadedInk)
            .frame(maxWidth: .infinity)
            .padding(.top, 4)
        }
        .padding(fillsCompactPage ? PhoneBentoSpacing.tileInset : 22)
        .background(appearance.paper)
        .clipShape(fillsCompactPage ? AnyShape(Rectangle()) : appearance.panelShape)
        .overlay {
            if !fillsCompactPage {
                appearance.panelShape.stroke(appearance.ink.opacity(0.14), lineWidth: 1)
            }
        }
        .foregroundStyle(appearance.ink)
        .shadow(color: .black.opacity(fillsCompactPage ? 0 : 0.12), radius: 12, y: 6)
    }

    private var receiptHeader: some View {
        VStack(spacing: 5) {
            Text("EXECUTIVE BRIEFING")
                .font(.system(.headline, design: appearance.fontDesign).weight(.bold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, expansion == nil ? 10 : 44)
                .frame(maxWidth: .infinity, minHeight: expansion == nil ? 34 : 44)
                .background(appearance.headingFill)
            Text(now.formatted(date: .numeric, time: .shortened))
                .font(.system(.caption2, design: appearance.fontDesign))
                .foregroundStyle(appearance.fadedInk)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .overlay(alignment: .topTrailing) {
            if let expansion {
                DuoBriefingExpansionButton(expanded: expansion)
                    .foregroundStyle(.white)
            }
        }
    }

    private var selectors: some View {
        VStack(spacing: 10) {
            Menu {
                ForEach(visibleScopes) { scope in
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        selectedScope = scope
                    } label: {
                        if selectedScope == scope {
                            Label(scope.rawValue, systemImage: "checkmark")
                        } else {
                            Text(scope.rawValue)
                        }
                    }
                }
            } label: {
                ReceiptPickerLabel(label: "BRIEFING", value: selectedScope.rawValue)
            }
            .accessibilityLabel("Briefing profile")
            .accessibilityValue(selectedScope.rawValue)

            Menu {
                ForEach(CashFlowMonth.recent(count: 12, from: now)) { month in
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        financialMonth = month
                    } label: {
                        if financialMonth == month {
                            Label(month.title(), systemImage: "checkmark")
                        } else {
                            Text(month.title())
                        }
                    }
                }
            } label: {
                ReceiptPickerLabel(label: "MONTH", value: financialMonth.title())
            }
            .accessibilityLabel("Report month")
            .accessibilityValue(financialMonth.title())
        }
    }

    @ViewBuilder
    private var financialContent: some View {
        if transactionCount == 0 {
            receiptNote("No posted transactions in \(financialMonth.title()).")
        } else {
            ForEach(financials) { summary in
                if financials.count > 1 || summary.currency != "USD" {
                    receiptSubheading(summary.currency)
                }
                receiptRow("Income", receiptMoney(summary.income, summary.currency))
                receiptRow("Outflow", receiptMoney(summary.insight.current.moneyOut, summary.currency))
                receiptRow("Refunds", receiptMoney(summary.refunds, summary.currency))
                receiptTotal("NET CASH FLOW", receiptMoney(summary.insight.current.net, summary.currency))
                spendingComparison(summary)

                highlightedReceiptSubheading("3 LARGEST EXPENSES")
                let largestExpenses = summary.insight.expenseRecords.sorted {
                    abs($0.transaction.amount ?? 0) > abs($1.transaction.amount ?? 0)
                }.prefix(3)
                if largestExpenses.isEmpty {
                    receiptNote("No expenses recorded this month.")
                } else {
                    ForEach(Array(largestExpenses)) { record in
                        receiptRow(
                            TransactionIntelligence.displayName(for: record),
                            receiptMoney(abs(record.transaction.amount ?? 0), summary.currency),
                            detail: largestExpenseDetail(record)
                        )
                    }
                }

                if !summary.insight.expenseCategories.isEmpty {
                    highlightedReceiptSubheading("TOP SPENDING CATEGORIES")
                    ForEach(summary.insight.expenseCategories.prefix(3), id: \.key) { category in
                        receiptRow(category.label, receiptMoney(category.amount, summary.currency))
                    }
                }
            }
        }
        ReceiptActionButton(
            title: "SEE ALL SPENDING CATEGORIES",
            detail: nil,
            icon: "chart.pie",
            enabled: financials.contains { !$0.insight.expenseCategories.isEmpty },
            action: onShowCategories
        )
        ReceiptActionButton(
            title: "VIEW TRANSACTIONS",
            detail: "\(transactionCount) in \(financialMonth.title())",
            icon: "list.bullet.rectangle",
            action: onShowTransactions
        )

        highlightedReceiptSubheading("FINANCIAL POSITION")
        receiptRow("Cash", receiptAmounts(cashBalances, empty: "—"))
        receiptRow("Savings", receiptAmounts(savingsBalances, empty: "—"))
        receiptRow("Retirement", receiptAmounts(retirementBalances, empty: "—"))
        receiptRow("Debt", receiptMoney(totalDebt, "USD"))
        receiptRow(
            "Credit available",
            receiptMoney(availableCredit, "USD"),
            detail: "Debt-to-credit ratio · \(debtToCreditRatio)"
        )
        ReceiptActionButton(
            title: "ACCOUNTS, CARDS & LOANS",
            detail: "\(accountCount) financial records",
            icon: "wallet.bifold",
            action: onShowAccounts
        )
        if snapshot.unassignedTransactionCount > 0 {
            receiptNote("\(snapshot.unassignedTransactionCount) unassigned transactions are excluded from totals.")
        }
    }

    private var activeAccounts: [InstitutionAccount] {
        snapshot.institutions
            .flatMap(\.accounts)
            .filter { ExecutiveBriefingSnapshot.isActive($0.status) }
    }

    private var cashBalances: [String: Double] {
        accountBalances(matching: { type in
            ["checking", "cash management", "depository"].contains(type)
        })
    }

    private var savingsBalances: [String: Double] {
        accountBalances(matching: { type in
            ["savings", "cd", "money market"].contains(type)
        })
    }

    private var retirementBalances: [String: Double] {
        accountBalances(matching: { type in
            type.contains("401") || type.contains("ira") || type.contains("retirement") || type.contains("pension")
        })
    }

    private var activeCreditCards: [FinancialCard] {
        snapshot.cards.filter {
            ExecutiveBriefingSnapshot.isActive($0.status) && $0.type.lowercased().contains("credit")
        }
    }

    private var totalDebt: Double {
        activeCreditCards.reduce(0) { $0 + max(0, $1.balance) }
            + snapshot.loans.filter { $0.countsAsDebt }
                .reduce(0) { $0 + max(0, $1.remainingBalance) }
    }

    private var totalCreditLimit: Double {
        activeCreditCards.reduce(0) { $0 + max(0, $1.limit) }
    }

    private var availableCredit: Double {
        activeCreditCards.reduce(0) { $0 + max(0, $1.limit - $1.balance) }
    }

    private var debtToCreditRatio: String {
        guard totalCreditLimit > 0 else { return "—" }
        return (totalDebt / totalCreditLimit).formatted(.percent.precision(.fractionLength(0)))
    }

    private func accountBalances(matching predicate: (String) -> Bool) -> [String: Double] {
        activeAccounts.filter {
            predicate($0.type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }.reduce(into: [:]) { result, account in
            result[ExecutiveBriefingSnapshot.currency(account.currency), default: 0] += account.balance
        }
    }

    @ViewBuilder
    private func spendingComparison(_ summary: ExecutiveCurrencySummary) -> some View {
        let current = summary.insight.current.moneyOut
        let previous = summary.insight.previous.moneyOut
        if current > 0 || previous > 0 {
            let change = current - previous
            if abs(change) < 0.005 {
                receiptNote("Spent the same amount as last month.")
            } else {
                receiptNote(
                    "Spent \(receiptMoney(abs(change), summary.currency)) \(change > 0 ? "more" : "less") than last month."
                )
            }
        }
    }

    private func largestExpenseDetail(_ record: ResolvedTransaction) -> String {
        let rawCategory = TransactionIntelligence.categoryPrimary(for: record)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let category = rawCategory.isEmpty ? "Uncategorized" : rawCategory
        return "\(category.capitalized) · \(record.transaction.date)"
    }

    @ViewBuilder
    private var servicesContent: some View {
        receiptRow("Active bills", "\(snapshot.activeBillCount)")
        receiptRow("Subscriptions", "\(snapshot.activeSubscriptionCount)")
        receiptRow("Add-ons", "\(snapshot.supplementalCount)")
        receiptTotal("MONTHLY RECURRING", receiptAmounts(monthlyRecurringTotals, empty: "—"))
        receiptTotal("YEARLY RECURRING", receiptAmounts(yearlyRecurringTotals, empty: "—"))

        let projection = ExecutiveCardMetrics(snapshot: snapshot, now: now).upcoming
        highlightedReceiptSubheading("UPCOMING PAYMENTS · NEXT 7 DAYS")
        receiptRow("Payments due", "\(projection.chargeCount)")
        receiptRow("May fall short", "\(projection.atRiskCount)")
        receiptRow("Unable to verify", "\(projection.unknownCount)")
        if projection.groups.isEmpty {
            receiptNote(projection.unscheduledCount > 0
                ? "No dated payments in this window. \(projection.unscheduledCount) services need a renewal date."
                : "No scheduled payments in this window.")
        } else {
            ForEach(projection.groups.prefix(4)) { group in
                coverageRow(group)
            }
            if projection.groups.count > 4 {
                receiptNote("+\(projection.groups.count - 4) more payment sources")
            }
        }

        serviceDisclosure(.bill)
        serviceDisclosure(.subscription)
        if snapshot.unknownBillingCount > 0 {
            receiptNote("\(snapshot.unknownBillingCount) billing cycles could not be included in the monthly estimate.")
        }
    }

    private var activeServices: [Subscription] {
        snapshot.subscriptions.filter { ExecutiveBriefingSnapshot.isActive($0.status) }
    }

    private var monthlyRecurringTotals: [String: Double] {
        recurringTotals(forCycle: "monthly")
    }

    private var yearlyRecurringTotals: [String: Double] {
        recurringTotals(forCycle: "yearly")
    }

    private func recurringTotals(forCycle cycle: String) -> [String: Double] {
        activeServices.reduce(into: [:]) { result, service in
            let currency = ExecutiveBriefingSnapshot.currency(service.currency)
            let normalizedCycle = service.billingCycle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if normalizedCycle == cycle && !service.isFree {
                result[currency, default: 0] += service.cost
            }
            for addOn in service.subServices where addOn.status == .active {
                let matches = cycle == "monthly" ? addOn.billingCycle == .monthly : addOn.billingCycle == .yearly
                if matches { result[currency, default: 0] += addOn.cost }
            }
        }
    }

    private func monthlyEquivalentTotals(for services: [Subscription]) -> [String: Double] {
        services.reduce(into: [:]) { result, service in
            let currency = ExecutiveBriefingSnapshot.currency(service.currency)
            if let base = ExecutiveBriefingSnapshot.monthlyCost(service) {
                result[currency, default: 0] += base
            }
            for addOn in service.subServices where addOn.status == .active {
                result[currency, default: 0] += addOn.billingCycle == .yearly ? addOn.cost / 12 : addOn.cost
            }
        }
    }

    @ViewBuilder
    private func serviceDisclosure(_ type: RecurringServiceType) -> some View {
        let services = activeServices.filter { $0.resolvedServiceType == type }
        let isExpanded = type == .bill ? billsExpanded : subscriptionsExpanded
        let title = type == .bill ? "BILLS" : "SUBSCRIPTIONS"

        if !services.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        if type == .bill { billsExpanded.toggle() }
                        else { subscriptionsExpanded.toggle() }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(title)
                        Text("\(services.count) \(services.count == 1 ? "ITEM" : "ITEMS")")
                            .foregroundStyle(appearance.fadedInk)
                        Spacer(minLength: 8)
                        Text(receiptAmounts(monthlyEquivalentTotals(for: services), empty: "—") + "/MO")
                            .multilineTextAlignment(.trailing)
                        DisclosureStateChevron(isExpanded: isExpanded)
                            .font(.caption2.weight(.bold))
                    }
                    .font(.system(.caption2, design: appearance.fontDesign).weight(.bold))
                    .foregroundStyle(appearance.ink)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(appearance.paper, in: RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .stroke(appearance.gold.opacity(0.75), lineWidth: 1)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")

                if isExpanded {
                    ForEach(services) { service in
                        receiptResourceRow(
                            service.name,
                            receiptMoney(service.cost, service.currency),
                            detail: service.nextRenewalAt.map { "Due \($0.formatted(date: .abbreviated, time: .omitted))" }
                                ?? service.nextRenewal.map { "Due \($0)" }
                                ?? service.billingCycle,
                            kind: .subscription,
                            id: service.id
                        )
                    }
                }
            }
            .padding(.horizontal, 10)
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .stroke(appearance.ink.opacity(0.15), lineWidth: 1)
            }
        }
    }

    @ViewBuilder
    private var vaultContent: some View {
        let metrics = ExecutiveCardMetrics(snapshot: snapshot, now: now)
        receiptRow("Documents", "\(snapshot.documents.count)")
        receiptRow("With expiration dates", "\(metrics.datedDocumentCount)")
        receiptRow("Expired", "\(metrics.expiredDocuments.count)")
        receiptRow("Expiring in 60 days", "\(metrics.expiringDocuments.count)")

        let categories = Array(Set(snapshot.documents.map { CompanyDocument.normalizeType($0.type) })).sorted()
        if categories.isEmpty {
            receiptNote("No vault documents added.")
        } else {
            receiptSubheading("DOCUMENT CATEGORIES")
            ForEach(categories, id: \.self) { category in
                receiptRow(category, "\(snapshot.documents.filter { CompanyDocument.normalizeType($0.type) == category }.count)")
            }
        }
        let sortedDocuments = snapshot.documents.sorted {
            ($0.expiresAt ?? .distantFuture) < ($1.expiresAt ?? .distantFuture)
        }
        if !sortedDocuments.isEmpty {
            receiptSubheading("DOCUMENTS")
            ForEach(sortedDocuments) { document in
                receiptResourceRow(
                    document.name,
                    document.expiresAt?.formatted(date: .abbreviated, time: .omitted)
                        ?? CompanyDocument.normalizeType(document.type),
                    kind: .document,
                    id: document.id
                )
            }
        }
    }

    @ViewBuilder
    private var attentionContent: some View {
        if notices.isEmpty {
            Label("No urgent notices", systemImage: "checkmark.circle.fill")
                .font(.system(.caption, design: appearance.fontDesign).weight(.semibold))
                .foregroundStyle(Color.zifrGreen)
                .frame(minHeight: 44)
        } else {
            ForEach(notices.prefix(5)) { notice in
                Button { onOpenUrgent(notice) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundStyle(Color.red)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(notice.title.uppercased())
                                .font(.system(.caption, design: appearance.fontDesign).weight(.bold))
                            Text("\(notice.entityName) · \(notice.detail)")
                                .font(.system(.caption2, design: appearance.fontDesign))
                                .foregroundStyle(appearance.fadedInk)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right")
                    }
                    .foregroundStyle(appearance.ink)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func coverageRow(_ group: UpcomingCoverageGroup) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: coverageIcon(group.status))
                    .foregroundStyle(coverageColor(group.status))
                Text(group.sourceName)
                    .font(.system(.caption, design: appearance.fontDesign).weight(.semibold))
                Spacer(minLength: 6)
                Text(coverageTitle(group.status))
                    .font(.system(.caption2, design: appearance.fontDesign).weight(.bold))
                    .foregroundStyle(coverageColor(group.status))
            }
            Text(coverageDetail(group))
                .font(.system(.caption2, design: appearance.fontDesign))
                .foregroundStyle(appearance.fadedInk)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 5)
    }

    private func coverageTitle(_ status: UpcomingCoverageStatus) -> String {
        switch status {
        case .covered: return "FUNDED"
        case .atRisk: return "SHORT"
        case .unknown: return "CHECK LINK"
        }
    }

    private func coverageIcon(_ status: UpcomingCoverageStatus) -> String {
        switch status {
        case .covered: return "checkmark.circle.fill"
        case .atRisk: return "exclamationmark.triangle.fill"
        case .unknown: return "questionmark.circle.fill"
        }
    }

    private func coverageColor(_ status: UpcomingCoverageStatus) -> Color {
        switch status {
        case .covered: return Color.zifrGreen
        case .atRisk: return Color.red
        case .unknown: return Color.red
        }
    }

    private func coverageDetail(_ group: UpcomingCoverageGroup) -> String {
        let due = BriefingFormat.money(group.totalDue, group.currency)
        if let reason = group.reason { return "\(due) due · \(reason)" }
        guard let available = group.availableAmount, let difference = group.difference else {
            return "\(due) due · available funds unavailable"
        }
        let availableText = BriefingFormat.money(available, group.currency)
        let result = difference >= 0
            ? "\(BriefingFormat.money(difference, group.currency)) left"
            : "\(BriefingFormat.money(abs(difference), group.currency)) short"
        let route = group.paymentRoutes.isEmpty ? "" : " via \(group.paymentRoutes.joined(separator: ", "))"
        return "\(due) due · \(group.availableLabel) \(availableText) · \(result)\(route)"
    }

    private func receiptSection<Content: View>(
        title: String,
        icon: String,
        highlighted: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            dashedDivider
            ReceiptMarkerSectionHeader(title: title, icon: icon, highlighted: highlighted)
            content()
        }
    }

    @ViewBuilder
    private var dashedDivider: some View {
        if appearance == .duo {
            Rectangle().fill(appearance.ink.opacity(0.14)).frame(height: 1)
        } else {
            Text(String(repeating: "- ", count: 45))
                .font(.system(.caption2, design: appearance.fontDesign))
                .foregroundStyle(appearance.fadedInk)
                .lineLimit(1)
                .accessibilityHidden(true)
        }
    }

    private func receiptSubheading(_ text: String) -> some View {
        Text(text)
            .font(.system(.caption2, design: appearance.fontDesign).weight(.bold))
            .tracking(0.7)
            .foregroundStyle(appearance.fadedInk)
            .padding(.top, 3)
            .accessibilityAddTraits(.isHeader)
    }

    private func highlightedReceiptSubheading(_ text: String) -> some View {
        Text(text)
            .font(.system(.caption2, design: appearance.fontDesign).weight(.bold))
            .tracking(0.7)
            .foregroundStyle(Color.white)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
            .background(appearance.headingFill)
            .accessibilityAddTraits(.isHeader)
    }

    private func receiptRow(_ label: String, _ value: String, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(label)
                Spacer(minLength: 8)
                Text(value).fontWeight(.semibold).multilineTextAlignment(.trailing)
            }
            if let detail {
                Text(detail)
                    .font(.system(.caption2, design: appearance.fontDesign))
                    .foregroundStyle(appearance.fadedInk)
            }
        }
        .font(.system(appearance == .duo ? .subheadline : .caption, design: appearance.fontDesign))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func receiptTotal(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing)
        }
        .font(.system(.caption, design: appearance.fontDesign).weight(.bold))
        .padding(.vertical, 7)
        .overlay(alignment: .top) { Rectangle().frame(height: 1).foregroundStyle(appearance.ink) }
        .overlay(alignment: .bottom) { Rectangle().frame(height: 1).foregroundStyle(appearance.ink) }
    }

    private func receiptResourceRow(
        _ label: String,
        _ value: String,
        detail: String? = nil,
        kind: ResourceKind,
        id: UUID
    ) -> some View {
        Button { onOpenResource(kind, id) } label: {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label)
                    if let detail {
                        Text(detail)
                            .font(.system(.caption2, design: appearance.fontDesign))
                            .foregroundStyle(appearance.fadedInk)
                    }
                }
                Spacer(minLength: 8)
                Text(value).fontWeight(.semibold).multilineTextAlignment(.trailing)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(appearance.gold)
            }
            .font(.system(.caption, design: appearance.fontDesign))
            .foregroundStyle(appearance.ink)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func receiptNote(_ text: String) -> some View {
        Text(text)
            .font(.system(.caption2, design: appearance.fontDesign))
            .foregroundStyle(appearance.fadedInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func receiptMoney(_ value: Double, _ currency: String) -> String {
        guard currency != "Unknown currency" else { return value.formatted() }
        let formatted = value.formatted(
            .currency(code: currency).precision(.fractionLength(0...2))
        )
        return currency == "USD" ? formatted : "\(formatted) \(currency)"
    }

    private func receiptAmounts(_ values: [String: Double], empty: String) -> String {
        guard !values.isEmpty else { return empty }
        return values.keys.sorted().map { receiptMoney(values[$0] ?? 0, $0) }.joined(separator: "\n")
    }
}

// MARK: - Duo executive overview

private extension ExecutiveBriefingReceipt {
    var twoColumns: Bool {
        expansion?.wrappedValue == true && !typeSize.isAccessibilitySize
    }

    func duoOverview(_ report: DuoBriefingReport) -> some View {
        let metrics = ExecutiveCardMetrics(snapshot: snapshot, now: now)
        let columns = twoColumns
            ? AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            : AnyLayout(VStackLayout(spacing: 12))
        let active = report.financials.filter { summary in
            !summary.insight.records.isEmpty || (financialMonth.isCurrent(at: now, calendar: .current)
                && report.incomeSources[summary.currency]?.contains { $0.detected != nil } == true)
        }
        return VStack(alignment: .leading, spacing: 12) {
            overviewHeader
            if showsLoadingArtwork { ReportLoadingArtwork() }
            if let warning = metrics.coverageNote(for: snapshot) {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline).foregroundStyle(Color.miloomGold)
            }
            if !notices.isEmpty { priorityNotices }

            if active.isEmpty {
                briefingPanel {
                    Label("No posted transactions in \(financialMonth.title())", systemImage: "calendar")
                        .font(.subheadline).foregroundStyle(appearance.fadedInk)
                    transactionsLink
                }
            }
            ForEach(active) { summary in
                columns {
                    cashFlow(summary, days: report.dailyCashFlow[summary.currency] ?? [])
                    if !summary.insight.expenseCategories.isEmpty {
                        spending(summary, dayCount: report.dailyCashFlow[summary.currency]?.count ?? 0)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            if snapshot.unassignedTransactionCount > 0 {
                note("\(snapshot.unassignedTransactionCount) unassigned transactions are excluded from totals.")
            }
            columns {
                positionPanel(report.balances)
                servicesPanel(metrics)
            }
            .fixedSize(horizontal: false, vertical: true)
            columns {
                vaultPanel(metrics)
                if twoColumns {
                    connectionsPanel
                } else {
                    VStack(spacing: PhoneBentoSpacing.label) {
                        if layoutState.isStandardIPhone {
                            if reviewCount > 0 {
                                overviewLink("Review data suggestions", icon: "text.badge.checkmark",
                                             count: reviewCount, action: onShowReview)
                                Divider()
                            }
                            overviewLink("Reminders & complete later", icon: "checklist", action: onShowReminders)
                            Divider()
                        }
                        overviewLink("Explore connections", icon: "point.3.connected.trianglepath.dotted", action: onExploreConnections)
                    }
                    .padding(.horizontal, PhoneBentoSpacing.panelInset)
                    .padding(.vertical, PhoneBentoSpacing.label)
                    .background(PhoneBentoStyle.inactiveReportTile, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if snapshot.isLoaded && !snapshot.loadIssue && snapshot.connectionIssueCount == 0 {
                note(snapshot.coverage)
            }
        }
        .padding(fillsCompactPage ? 10 : 14)
        .foregroundStyle(.white)
        .background(appearance.paper)
        .clipShape(fillsCompactPage ? AnyShape(Rectangle()) : appearance.panelShape)
        .overlay {
            if !fillsCompactPage { appearance.panelShape.stroke(.white.opacity(0.12), lineWidth: 1) }
        }
    }

    var overviewHeader: some View {
        let layout = twoColumns
            ? AnyLayout(HStackLayout(spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        return layout {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Executive Briefing")
                        .font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    let date = now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    let time = now.formatted(date: .omitted, time: .shortened)
                    let stamp = Text("\(date) · \(time)")
                    if notices.isEmpty && snapshot.isLoaded && !snapshot.loadIssue && snapshot.connectionIssueCount == 0 {
                        let clear = Label("No urgent notices", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(appearance.fadedInk, DuoBriefingTrend.mint)
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 5) { stamp; Text("·"); clear }.fixedSize()
                            VStack(alignment: .leading, spacing: 3) { stamp; clear }
                        }
                        .font(.subheadline).foregroundStyle(appearance.fadedInk)
                    } else {
                        stamp.font(.subheadline).foregroundStyle(appearance.fadedInk)
                    }
                }
                Spacer(minLength: 0)
                if !twoColumns, let expansion { expandButton(expansion) }
                if layoutState.isStandardIPhone {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.body.weight(.semibold))
                            .frame(width: 44, height: 44)
                            .background(.white.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close briefing")
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    scopePicker.fixedSize(horizontal: true, vertical: false)
                    monthPicker.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 6) {
                    scopePicker
                    monthPicker
                }
            }
            if twoColumns, let expansion { expandButton(expansion) }
        }
        .padding(.horizontal, 3)
        .padding(.top, 2)
    }

    func expandButton(_ binding: Binding<Bool>) -> some View {
        DuoBriefingExpansionButton(expanded: binding)
            .background(.white.opacity(0.07), in: Circle())
    }

    var scopePicker: some View {
        Menu {
            Picker("Briefing profile", selection: $selectedScope) {
                ForEach(visibleScopes) { scope in Text(scope.rawValue).tag(scope) }
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selectedScope == .business ? "briefcase" : "person")
                    .foregroundStyle(Color.miloomGold)
                Text(selectedScope.rawValue)
                Image(systemName: "chevron.down").font(.caption.weight(.semibold))
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 14).frame(minHeight: 44)
            .background(PhoneBentoStyle.inactiveReportTile, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Briefing profile")
        .accessibilityValue(selectedScope.rawValue)
    }

    var monthPicker: some View {
        MiloomMonthPicker(selection: $financialMonth, anchorDate: now, usesPhoneFinanceStyle: true, usesBriefingAccent: true)
            .accessibilityLabel("Report month")
    }

    var priorityNotices: some View {
        briefingPanel {
            HStack {
                Label("Needs attention", systemImage: "exclamationmark.circle.fill")
                    .font(.headline).foregroundStyle(Color.miloomGold)
                Spacer()
                Text(notices.count.formatted()).font(.subheadline.bold())
                    .padding(.horizontal, 9).padding(.vertical, 3)
                    .background(PhoneBentoStyle.red, in: Capsule())
            }
            ForEach(notices.prefix(showAllNotices ? notices.count : 1)) { notice in
                Button { onOpenUrgent(notice) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(notice.title).font(PhoneBentoStyle.rowTitle)
                            note("\(notice.entityName) · \(notice.detail)")
                        }
                        Spacer(minLength: 4)
                        chevron
                    }
                    .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if notices.count > 1 {
                disclosure(showAllNotices ? "Show fewer" : "Show all \(notices.count) notices",
                           value: "", expanded: $showAllNotices)
            }
        }
    }

    func cashFlow(_ summary: ExecutiveCurrencySummary, days: [DuoCashFlowDay]) -> some View {
        let current = summary.insight.current
        let currency = summary.currency
        let sign = current.net > 0.005 ? "+" : ""
        return briefingPanel {
            HStack {
                Text("Net cash flow").font(.subheadline.weight(.medium))
                Spacer()
                Text(currency).font(.caption.weight(.semibold))
            }
            .foregroundStyle(appearance.fadedInk)
            .accessibilityAddTraits(.isHeader)
            Text(sign + receiptMoney(current.net, currency))
                .font(PhoneBentoStyle.primaryAmount).monospacedDigit()
                .minimumScaleFactor(0.6).lineLimit(1)
                .padding(.top, -8)
                .accessibilityIdentifier("duo.briefing.net")
            let pair = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            pair {
                flowValue("Money in", amount: receiptMoney(current.moneyIn, currency), incoming: true)
                flowValue("Money out", amount: receiptMoney(current.moneyOut, currency), incoming: false)
            }
            if summary.refunds > 0 {
                note("Income \(receiptMoney(summary.income, currency))  ·  Refunds \(receiptMoney(summary.refunds, currency))")
            }
            if let report = preparedReport {
                DuoIncomeOverview(report: report, currency: currency, days: days) { source in
                    onShowIncome?(currency, source)
                }
                .id(financialMonth)
            }
            if twoColumns { Spacer(minLength: 0) }
            Divider()
            transactionsLink
        }
    }

    func flowValue(_ title: LocalizedStringKey, amount: String, incoming: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: incoming ? "arrow.down.left" : "arrow.up.right")
                    .foregroundStyle(incoming ? DuoBriefingTrend.mint : Color.miloomGold)
                    .accessibilityHidden(true)
                Text(title).foregroundStyle(.white.opacity(0.8))
            }
            .font(.subheadline.weight(.medium))
            ViewThatFits(in: .horizontal) {
                Text(amount).fixedSize()
                Text(amount).lineLimit(1).minimumScaleFactor(0.7)
            }
            .font(.headline).monospacedDigit()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(PhoneBentoSpacing.tileInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PhoneBentoStyle.inactiveReportTile, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    var transactionsLink: some View {
        overviewLink("View transactions", icon: "list.bullet.rectangle", count: transactionCount, action: onShowTransactions)
    }

    func spending(_ summary: ExecutiveCurrencySummary, dayCount: Int) -> some View {
        let insight = summary.insight
        let change = insight.current.moneyOut - insight.previous.moneyOut
        let currency = summary.currency
        let sourceCount = preparedReport?.incomeSources[currency]?.filter { !$0.received.isEmpty }.count ?? 0
        let rows = twoColumns && sourceCount >= 3 ? 5 : 3
        return briefingPanel {
            HStack {
                Text("Spending").font(.subheadline.weight(.medium))
                Spacer()
                Text(currency).font(.caption.weight(.semibold))
            }
            .foregroundStyle(appearance.fadedInk)
            .accessibilityAddTraits(.isHeader)
            Text(receiptMoney(insight.current.moneyOut, currency))
                .font(PhoneBentoStyle.primaryAmount).monospacedDigit()
                .minimumScaleFactor(0.6).lineLimit(1)
                .padding(.top, -8)
                .accessibilityIdentifier("duo.briefing.spending")
            if insight.previous.moneyOut > 0 {
                let comparison = financialMonth.isCurrent(at: now) ? "this time last month" : "last month"
                if abs(change) < 0.005 {
                    note("Same spending as \(comparison)")
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Image(systemName: change > 0 ? "arrow.up.right" : "arrow.down.right")
                            .foregroundStyle(change > 0 ? Color.miloomGold : DuoBriefingTrend.mint)
                            .accessibilityHidden(true)
                        Text("\(receiptMoney(abs(change), currency)) \(change > 0 ? "more" : "less") than \(comparison)")
                            .foregroundStyle(appearance.fadedInk)
                    }
                    .font(.footnote.weight(.medium))
                }
            }
            DuoSpendingTrend(expenses: insight.expenseRecords, dayCount: dayCount, month: financialMonth, currency: currency,
                             extended: rows > 3)
                .id(financialMonth)
            PhoneReportPillPicker(options: [false, true], selection: $showsLargestExpenses) { largest in
                largest ? Text("Largest expenses") : Text("Top categories")
            }
            if showsLargestExpenses {
                let expenses = insight.expenseRecords.sorted {
                    abs($0.transaction.amount ?? 0) > abs($1.transaction.amount ?? 0)
                }
                ForEach(expenses.prefix(rows)) { record in
                    let category = TransactionIntelligence.categoryPrimary(for: record) ?? "Uncategorized"
                    overviewValue(TransactionIntelligence.displayName(for: record),
                                  receiptMoney(abs(record.transaction.amount ?? 0), currency),
                                  amountFont: .headline, detail: "\(category.replacingOccurrences(of: "_", with: " ").capitalized) · \(record.shortDateLabel)")
                        .padding(.vertical, 3)
                }
            } else {
                ForEach(insight.expenseCategories.prefix(rows), id: \.key) { item in
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(item.label).font(.subheadline)
                            Spacer(minLength: 0)
                            Text(item.share, format: .percent.precision(.fractionLength(0...1)))
                                .font(.footnote).foregroundStyle(appearance.fadedInk)
                            Text(receiptMoney(item.amount, currency)).font(.headline)
                                .frame(minWidth: 72, alignment: .trailing)
                        }
                        .monospacedDigit()
                        ProgressView(value: min(1, max(0, item.share)))
                            .tint(Color.zifrGreen).accessibilityHidden(true)
                    }
                    .padding(.vertical, rows > 3 ? 7 : 4)
                    .accessibilityElement(children: .combine)
                }
            }
            if twoColumns { Spacer(minLength: 0) }
            Divider()
            overviewLink("See all spending categories", icon: "chart.bar", action: onShowCategories)
        }
    }

    func positionPanel(_ balances: DuoBriefingBalances) -> some View {
        let currencies = balances.position.keys.sorted()
        return briefingPanel {
            Text("Financial position").font(.headline).accessibilityAddTraits(.isHeader)
            if currencies.isEmpty {
                note("No active asset balances recorded.")
            }
            ForEach(currencies, id: \.self) { currency in
                if currencies.count > 1 || currency != "USD" {
                    Text(currency).font(.subheadline.weight(.medium)).foregroundStyle(appearance.fadedInk)
                }
                DuoPositionChart(currency: currency, amounts: balances.position[currency] ?? [:]) { kind in
                    onShowAsset?(kind, currency)
                }
                .id(selectedScope)
            }
            Divider()
            let owed = balances.owed()
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
            layout {
                Button(action: onShowDebt ?? onShowAccounts) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Debt").font(.subheadline)
                            Spacer()
                            Image(systemName: "chevron.forward").font(.caption.bold()).foregroundStyle(Color.miloomGold)
                        }
                        Text(receiptAmounts(owed, empty: "$0"))
                            .font(.title2.bold()).monospacedDigit().minimumScaleFactor(0.7)
                            .lineLimit(max(1, owed.count))
                    }
                    .padding(PhoneBentoSpacing.tileInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .modifier(PhoneReportTileSurface(selected: true, cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityHint("Shows debt breakdown")
                .accessibilityIdentifier("duo.briefing.debt")
                recurringTile("Credit available", amounts: balances.creditAvailable)
            }
            .fixedSize(horizontal: false, vertical: true)
            if twoColumns { Spacer(minLength: 0) }
            Divider()
            overviewLink("Asset breakdown", icon: "building.columns",
                         count: balances.bankRows[.accounts]?.values.reduce(0) { $0 + $1.count } ?? 0,
                         action: onShowAccounts)
        }
    }

    func servicesPanel(_ metrics: ExecutiveCardMetrics) -> some View {
        let upcoming = metrics.upcoming
        let services = activeServices.sorted {
            ($0.nextRenewalAt ?? .distantFuture) < ($1.nextRenewalAt ?? .distantFuture)
        }
        let pair = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        return briefingPanel {
            VStack(alignment: .leading, spacing: 2) {
                Text("Services").font(.headline).accessibilityAddTraits(.isHeader)
                Text("Fixed costs").font(.subheadline).foregroundStyle(appearance.fadedInk)
            }
            pair {
                recurringTile("Monthly", amounts: monthlyRecurringTotals)
                recurringTile("Yearly", amounts: yearlyRecurringTotals)
            }
            if !services.isEmpty {
                CommandCenterLogoStrip(items: services, previousLabel: "Previous services", nextLabel: "More services") { service in
                    Button { onOpenResource(.subscription, service.id) } label: {
                        serviceLogo(service, size: PhoneBentoStyle.reportLogoSize)
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(service.name.isEmpty ? "Unnamed service" : service.name)
                    .accessibilityHint("Opens service details")
                    .accessibilityIdentifier("duo.briefing.service.\(service.id)")
                }
            }
            if snapshot.supplementalCount > 0 {
                note(BriefingFormat.count(snapshot.supplementalCount, "active add-on"))
            }
            Divider()
            if upcoming.groups.isEmpty {
                note("No scheduled payments in the next 7 days.")
            } else {
                disclosure("Due in the next 7 days", value: receiptAmounts(metrics.scheduledCosts, empty: "—"),
                           expanded: $showPayments)
                note("\(upcoming.chargeCount) due · \(upcoming.atRiskCount) may fall short · \(upcoming.unknownCount) unverified")
                if showPayments {
                    ForEach(upcoming.groups) { group in
                        overviewValue(group.sourceName, coverageTitle(group.status), detail: coverageDetail(group))
                    }
                }
            }
            if metrics.scheduleIncompleteCount > 0 {
                note("\(metrics.scheduleIncompleteCount) payments have incomplete schedules.")
            }
            if snapshot.unknownBillingCount > 0 {
                note("\(snapshot.unknownBillingCount) billing cycles are excluded from the monthly estimate.")
            }
            serviceList(.bill, expanded: $billsExpanded)
            serviceList(.subscription, expanded: $subscriptionsExpanded)
        }
    }

    func recurringTile(_ title: LocalizedStringKey, amounts: [String: Double]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline).foregroundStyle(.white.opacity(0.8))
            Text(receiptAmounts(amounts, empty: "—"))
                .font(.title2.bold()).monospacedDigit()
                .minimumScaleFactor(0.7)
                .lineLimit(max(1, amounts.count))
        }
        .padding(PhoneBentoSpacing.tileInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PhoneBentoStyle.inactiveReportTile, in: RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    func serviceLogo(_ service: Subscription, size: CGFloat) -> some View {
        let initial = String(service.name.prefix(1)).uppercased()
        if let website = service.website, !website.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            FaviconImage(website: website, size: size, fallbackInitial: initial)
                .accessibilityHidden(true)
        } else {
            let tint = service.resolvedServiceType == .bill ? Color.miloomGold : DuoBriefingTrend.mint
            Text(initial.isEmpty ? "?" : initial)
                .font(.headline.bold()).foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(tint.opacity(0.16), in: RoundedRectangle(cornerRadius: size * 0.28))
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    func serviceList(_ type: RecurringServiceType, expanded: Binding<Bool>) -> some View {
        let services = activeServices.filter { $0.resolvedServiceType == type }
        if !services.isEmpty {
            Divider()
            let cost = receiptAmounts(monthlyEquivalentTotals(for: services), empty: "—")
            disclosure(BriefingFormat.count(services.count, type == .bill ? "bill" : "subscription"),
                       value: "\(cost)/mo", expanded: expanded)
            if expanded.wrappedValue {
                ForEach(services) { service in
                    HStack(spacing: 10) {
                        serviceLogo(service, size: 32)
                        DuoBriefingRow(title: service.name,
                            detail: service.nextRenewalAt.map { "Due \($0.formatted(date: .abbreviated, time: .omitted))" }
                                ?? service.nextRenewal.map { "Due \($0)" } ?? service.billingCycle,
                            amount: receiptMoney(service.cost, service.currency)
                        ) { onOpenResource(.subscription, service.id) }
                    }
                }
            }
        }
    }

    // Preview the ownership links that the graph creates for this profile.
    var connectionsPanel: some View {
        let financials = snapshot.institutions.count + snapshot.cards.count + snapshot.loans.count
        let count = financials + snapshot.subscriptions.count + snapshot.documents.count
        return briefingPanel {
            HStack {
                Text("Connections").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(BriefingFormat.count(count, "record")).font(.subheadline)
            }
            Button(action: onExploreConnections) {
                VStack(spacing: 10) {
                    HStack(spacing: 0) {
                        VStack(spacing: 6) {
                            Image(systemName: selectedScope == .business ? "briefcase" : "person")
                                .font(.title2.weight(.medium)).foregroundStyle(Color.miloomGold)
                                .frame(width: 48, height: 48)
                                .background(Color.miloomGold.opacity(0.12), in: Circle())
                                .overlay { Circle().strokeBorder(Color.miloomGold.opacity(0.6)) }
                            Text(selectedScope.rawValue).font(.subheadline.weight(.semibold))
                        }
                        .frame(minWidth: 80)
                        VStack(spacing: 0) {
                            connectionBranch("Financials", "building.columns", financials, position: -1)
                            connectionBranch("Services", "square.stack.3d.up", snapshot.subscriptions.count, position: 0)
                            connectionBranch("Vault", "lock.shield", snapshot.documents.count, position: 1)
                        }
                    }
                    Divider()
                    HStack(spacing: 10) {
                        Image(systemName: "point.3.connected.trianglepath.dotted").foregroundStyle(Color.miloomGold)
                        Text("Explore connections").font(PhoneBentoStyle.rowTitle)
                        Spacer()
                        chevron
                    }
                    .frame(minHeight: 40)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Explore connections")
            .accessibilityValue("\(selectedScope.rawValue), \(financials) financial records, \(snapshot.subscriptions.count) services, \(snapshot.documents.count) documents")
        }
    }

    func connectionBranch(_ title: String, _ icon: String, _ count: Int, position: Int) -> some View {
        HStack(spacing: 0) {
            GeometryReader { proxy in
                let w = proxy.size.width
                let h = proxy.size.height
                Path { path in
                    path.move(to: CGPoint(x: w, y: h / 2))
                    path.addLine(to: CGPoint(x: w / 2, y: h / 2))
                    if position == 0 {
                        path.addLine(to: CGPoint(x: 0, y: h / 2))
                        path.move(to: CGPoint(x: w / 2, y: 0))
                    }
                    path.addLine(to: CGPoint(x: w / 2, y: position > 0 ? 0 : h))
                }
                .stroke(Color.miloomGold.opacity(0.65), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
            .frame(width: 48)
            Image(systemName: icon).font(.subheadline).foregroundStyle(Color.miloomGold)
                .frame(width: 32, height: 32)
                .background(PhoneBentoStyle.inactiveReportTile, in: Circle())
            Text(title).font(.subheadline).padding(.leading, 9)
            Spacer(minLength: 4)
            Text(count.formatted()).font(.headline).monospacedDigit()
        }
        .frame(minHeight: 44)
    }

    func vaultPanel(_ metrics: ExecutiveCardMetrics) -> some View {
        let groups = Dictionary(grouping: snapshot.documents, by: \.landscapeVaultType)
        let names = groups.keys.sorted()
        let current = vaultCategory.flatMap { names.contains($0) ? $0 : nil } ?? names.first
        let width: CGFloat = typeSize.isAccessibilitySize ? 180 : 94
        let columns = [GridItem(.adaptive(minimum: width, maximum: width * 1.4), spacing: 8, alignment: .leading)]
        return briefingPanel {
            HStack {
                Text("Vault").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Text(BriefingFormat.count(snapshot.documents.count, "document"))
                    .font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
            }
            if snapshot.documents.isEmpty {
                note("No documents saved.")
            } else {
                if !metrics.expiredDocuments.isEmpty {
                    overviewValue("Expired", metrics.expiredDocuments.count.formatted())
                }
                if !metrics.expiringDocuments.isEmpty {
                    overviewValue("Expiring in 60 days", metrics.expiringDocuments.count.formatted())
                }
                LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                    ForEach(names, id: \.self) { name in
                        vaultTile(name, count: groups[name]?.count ?? 0, selected: current == name,
                                  showCount: names.count > 1)
                    }
                }
                if let current, let documents = groups[current] {
                    let rows = documents.map { DuoVaultRowData(document: $0, now: now) }.sorted(by: DuoVaultRowData.ordered)
                    VStack(spacing: 0) {
                        ForEach(rows) { row in
                            if row.id != rows.first?.id { Divider().padding(.leading, 42) }
                            vaultDocumentRow(row)
                        }
                    }
                }
            }
        }
    }

    func vaultDocumentRow(_ row: DuoVaultRowData) -> some View {
        Button { onOpenResource(.document, row.id) } label: {
            HStack(spacing: 10) {
                Image(systemName: CompanyDocument.icon(for: row.document.landscapeVaultType))
                    .font(.body.weight(.medium)).foregroundStyle(Color.miloomGold)
                    .frame(width: 32, height: 32)
                    .background(PhoneBentoStyle.inactiveReportTile, in: RoundedRectangle(cornerRadius: 9))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.document.name).font(PhoneBentoStyle.rowTitle)
                        .fixedSize(horizontal: false, vertical: true)
                    if let subtitle = row.subtitle {
                        Text(subtitle).font(PhoneBentoStyle.rowSubtitle)
                            .foregroundStyle(row.urgentDate == nil ? PhoneBentoStyle.secondaryInk : Color.miloomGold)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                chevron
            }
            .frame(minHeight: 48)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("duo.briefing.document.\(row.id)")
    }

    func vaultTile(_ name: String, count: Int, selected: Bool, showCount: Bool) -> some View {
        Button {
            vaultCategory = name
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: CompanyDocument.icon(for: name))
                        .font(.body).foregroundStyle(Color.miloomGold)
                    Spacer(minLength: 2)
                    if showCount { Text(count.formatted()).font(.subheadline.bold()).monospacedDigit() }
                }
                Text(name).font(.subheadline.weight(.semibold)).minimumScaleFactor(0.85)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(PhoneReportTileSurface(selected: selected, cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityValue(BriefingFormat.count(count, "document"))
        .accessibilityHint(selected ? "Showing documents" : "Show documents")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("duo.briefing.vault.\(name)")
    }


    func briefingPanel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding(.horizontal, PhoneBentoSpacing.panelInset)
            .padding(.vertical, PhoneBentoSpacing.tileInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { PhoneReportSectionGlass() }
    }

    func note(_ message: String) -> some View {
        Text(message).font(.footnote).foregroundStyle(appearance.fadedInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    func overviewValue(_ title: String, _ value: String, amountFont: Font = PhoneBentoStyle.rowTitle, detail: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).font(.subheadline)
                Spacer(minLength: 0)
                Text(value).font(amountFont).multilineTextAlignment(.trailing).monospacedDigit()
            }
            if let detail { note(detail) }
        }
        .accessibilityElement(children: .combine)
    }

    var chevron: some View {
        Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
            .foregroundStyle(appearance.fadedInk).accessibilityHidden(true)
    }

    func overviewLink(_ title: LocalizedStringKey, icon: String, count: Int? = nil,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).foregroundStyle(Color.miloomGold).frame(width: 20)
                Text(title).font(PhoneBentoStyle.rowTitle)
                Spacer(minLength: 0)
                if let count { Text(count.formatted()).font(.subheadline).foregroundStyle(appearance.fadedInk) }
                chevron
            }
            .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    func disclosure(_ title: String, value: String, expanded: Binding<Bool>) -> some View {
        Button {
            expanded.wrappedValue.toggle()
        } label: {
            HStack(spacing: 8) {
                Text(title)
                Spacer(minLength: 0)
                if !value.isEmpty { Text(value).monospacedDigit().multilineTextAlignment(.trailing) }
                DisclosureStateChevron(isExpanded: expanded.wrappedValue)
                    .font(.caption.weight(.semibold)).foregroundStyle(appearance.fadedInk)
            }
            .font(PhoneBentoStyle.rowTitle).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(expanded.wrappedValue ? "Expanded" : "Collapsed")
    }
}

// MARK: - Duo chart scrubbing

/// Use travel, not display refresh rate, to space the light ticks. A new data
/// point takes priority and stationary fingers never produce repeated impacts.
struct DuoScrubCadence {
    enum Pulse { case tick, point }
    private var lastPosition: CGPoint?
    private var lastPoint: Int?
    private var lastPulse = -Double.infinity
    private var lastAccent = -Double.infinity

    mutating func advance(to position: CGPoint, point: Int?, time: TimeInterval) -> Pulse? {
        let previous = lastPosition ?? position
        let changed = point != nil && point != lastPoint
        lastPoint = point
        if lastPosition == nil { lastPosition = position }
        let pulse: Pulse
        if changed && time - lastAccent >= 0.045 {
            pulse = .point
            lastAccent = time
        } else {
            guard time - lastPulse >= 0.035,
                  hypot(position.x - previous.x, position.y - previous.y) >= 5 else { return nil }
            pulse = .tick
        }
        lastPosition = position
        lastPulse = time
        return pulse
    }
}

/// Decline vertical pans before recognition, leaving the surrounding report
/// scroll view in control. The user can change direction once scrubbing starts.
@available(iOS 18, *)
private struct DuoChartScrub: UIGestureRecognizerRepresentable {
    let circular: Bool
    let finish: () -> Void
    let inspect: (CGPoint) -> Int?

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let circular: Bool
        var cadence = DuoScrubCadence()
        let light = UIImpactFeedbackGenerator(style: .light)
        let accent = UIImpactFeedbackGenerator(style: .medium)

        init(circular: Bool) { self.circular = circular }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return circular || abs(velocity.x) > abs(velocity.y)
        }

        // The comparison chart can be wider than its pane. Allow its own
        // horizontal scroll view to move while the user explores the bars.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            guard let scroll = other.view as? UIScrollView, other === scroll.panGestureRecognizer else { return false }
            return scroll.contentSize.width > scroll.bounds.width + 1
        }

        func move(to position: CGPoint, point: Int?) {
            let location = CGPoint(x: position.x, y: circular ? position.y : 0)
            switch cadence.advance(to: location, point: point, time: ProcessInfo.processInfo.systemUptime) {
            case .tick:
                light.impactOccurred(intensity: 0.32)
                light.prepare()
            case .point:
                accent.impactOccurred(intensity: 0.85)
                accent.prepare()
            case nil: break
            }
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(circular: circular)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let coordinator = context.coordinator
        switch pan.state {
        case .began:
            coordinator.cadence = DuoScrubCadence()
            coordinator.light.prepare()
            coordinator.accent.prepare()
            fallthrough
        case .changed:
            let position = context.converter.localLocation
            coordinator.move(to: position, point: inspect(position))
        case .ended, .cancelled, .failed:
            finish()
        default: break
        }
    }
}

extension View {
    @ViewBuilder
    func duoChartScrub(circular: Bool = false, finish: @escaping () -> Void = {},
                       inspect: @escaping (CGPoint) -> Int?) -> some View {
        if #available(iOS 18, *) {
            gesture(DuoChartScrub(circular: circular, finish: finish, inspect: inspect))
        } else {
            self
        }
    }
}

/// All three daily charts use numerical x axes. Swift Charts supplies the
/// coordinate conversion so the drag follows the same padded plot as a tap.
struct DuoDayScrubber: View {
    let proxy: ChartProxy
    let bounds: ClosedRange<Int>
    let select: (Int, Bool) -> Void
    var isLandmark: (Int) -> Bool = { _ in true }

    var body: some View {
        GeometryReader { geometry in
            if let frame = proxy.plotFrame {
                let origin = geometry[frame].minX
                let index: (CGPoint) -> Int = { location in
                    let x: Double = proxy.value(atX: location.x - origin) ?? Double(bounds.lowerBound)
                    return min(bounds.upperBound, max(bounds.lowerBound, Int(x.rounded())))
                }
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onTapGesture { point in select(index(point), true) }
                    .duoChartScrub { point in
                        let value = index(point)
                        select(value, false)
                        return isLandmark(value) ? value : nil
                    }
            }
        }
    }
}


private extension DuoAssetKind {
    var color: Color {
        switch self {
        case .cash: return .miloomGold
        case .savings: return .zifrGreen
        case .retirement: return PhoneBentoStyle.inactiveReportAmount
        case .investments: return .zifrBlue
        case .other: return .gray
        }
    }
}

/// Shares stay proportional. Only the touch target grows for narrow sectors.
struct DuoPositionRing {
    struct Slice: Identifiable {
        let id: DuoAssetKind
        let share: Double
        let midpoint: Double
    }

    static let diameter: CGFloat = 150 // Includes room for the raised edge.
    let slices: [Slice]
    let total: Double

    init(amounts: [DuoAssetKind: Double]) {
        total = amounts.values.reduce(0, +)
        guard total.isFinite, total > 0, amounts.values.allSatisfy({ $0 >= 0 }) else {
            slices = []
            return
        }
        var start = 0.0
        var result: [Slice] = []
        for kind in DuoAssetKind.allCases {
            guard let amount = amounts[kind], amount > 0 else { continue }
            let share = amount / total
            result.append(Slice(id: kind, share: share, midpoint: start + share / 2))
            start += share
        }
        slices = result
    }

    func sector(at point: CGPoint) -> DuoAssetKind? {
        let x = point.x - Self.diameter / 2, y = point.y - Self.diameter / 2
        guard hypot(x, y) >= 31 else { return nil }
        let angle = atan2(x, -y) / (2 * .pi)
        let turn = Double(angle < 0 ? angle + 1 : angle)
        func distance(_ slice: Slice) -> Double {
            let delta = abs(slice.midpoint - turn)
            return min(delta, 1 - delta)
        }
        // Give slivers about 18 points of arc, including across twelve o'clock.
        // Nearest midpoint breaks ties between adjacent small balances.
        let nearby = slices.filter { $0.share < 0.05 && distance($0) < 0.025 }
        if let narrow = nearby.min(by: { distance($0) < distance($1) }) { return narrow.id }
        return slices.first { turn < $0.midpoint + $0.share / 2 }?.id ?? slices.last?.id
    }
}

/// A stationary long press needs a location even if the finger never moves.
/// Let the report scroll normally until the hold has been recognized.
private struct PositionRingTouch: UIViewRepresentable {
    let inspect: (CGPoint) -> Void
    let tap: (CGPoint) -> Void

    final class Coordinator: NSObject {
        var actions: PositionRingTouch

        init(_ actions: PositionRingTouch) { self.actions = actions }

        @objc func held(_ gesture: UILongPressGestureRecognizer) {
            if gesture.state == .began || gesture.state == .changed {
                actions.inspect(gesture.location(in: gesture.view))
            }
        }

        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            actions.tap(gesture.location(in: gesture.view))
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held))
        hold.minimumPressDuration = 0.28
        hold.allowableMovement = 14
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.require(toFail: hold)
        view.addGestureRecognizer(hold)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.actions = self
    }
}

private struct DuoPositionChart: View {
    let currency: String
    let amounts: [DuoAssetKind: Double]
    let open: (DuoAssetKind?) -> Void
    @State private var selected: DuoAssetKind?
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let ring = DuoPositionRing(amounts: amounts)
        let drawRing = currency != "Unknown currency" && !ring.slices.isEmpty
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 14))
        layout {
            if drawRing { donut(ring) }
            VStack(spacing: 0) {
                ForEach(DuoAssetKind.allCases.filter { amounts[$0] != nil }, id: \.self) { kind in
                    let canSelect = drawRing && amounts[kind, default: 0] > 0
                    let active = selected == kind && canSelect
                    HStack(spacing: 5) {
                        Button { selected = kind } label: {
                            HStack(spacing: 5) {
                                Circle().fill(kind.color).frame(width: 9, height: 9)
                                    .overlay { if active { Circle().stroke(kind.color, lineWidth: 1).padding(-2) } }
                                Text(kind.rawValue).font(.subheadline)
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .simultaneousGesture(LongPressGesture(minimumDuration: 0.28).onEnded { _ in
                            if canSelect { selected = kind }
                        })
                        .disabled(!canSelect)
                        .accessibilityAddTraits(active ? .isSelected : [])
                        .accessibilityIdentifier("duo.assets.\(kind.rawValue)")
                        .accessibilityHint(canSelect ? "Highlights this category in the chart" : "")

                        Button { open(kind) } label: {
                            HStack(spacing: 5) {
                                Text(amounts[kind].map(money) ?? "—").font(PhoneBentoStyle.rowTitle)
                                    .monospacedDigit()
                                Image(systemName: "chevron.forward").font(.caption2.bold())
                                    .foregroundStyle(PhoneBentoStyle.secondaryInk)
                            }
                            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel("\(kind.rawValue), \(money(amounts[kind, default: 0]))")
                        .accessibilityIdentifier("duo.assets.amount.\(kind.rawValue)")
                        .accessibilityHint("Opens asset breakdown")
                    }
                    .buttonStyle(.plain)
                    .lineLimit(1).allowsTightening(true).minimumScaleFactor(0.75)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 4)
        .onChange(of: ring.slices.map(\.id)) { _, kinds in
            if let selected, !kinds.contains(selected) { self.selected = nil }
        }
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func donut(_ ring: DuoPositionRing) -> some View {
        let label = selected?.rawValue ?? "Total"
        let value = money(selected.flatMap { amounts[$0] } ?? ring.total)
        let size = DuoPositionRing.diameter
        return Chart(ring.slices) { slice in
            let raised = selected == slice.id
            let color = slice.id.color
            let lift = raised && slice.share < 0.5 ? 3.0 : 0
            let angle = slice.midpoint * 2 * .pi
            SectorMark(angle: .value("Share", slice.share),
                       innerRadius: .fixed(51.5), outerRadius: .fixed(raised ? 71 : 67),
                       angularInset: ring.slices.count == 1 ? 0 : min(1.6, slice.share * 60))
                .cornerRadius(min(4, slice.share * 86))
                .foregroundStyle(LinearGradient(colors: raised ? [color, color, color.opacity(0.76)] : [color, color],
                                                startPoint: .top, endPoint: .bottom))
                .opacity(selected == nil || raised ? 1 : 0.55)
                .offset(x: sin(angle) * lift, y: -cos(angle) * lift)
                .shadow(color: .black.opacity(raised ? 0.5 : 0), radius: 3, y: 4)
                .zIndex(raised ? 1 : 0)
        }
        .frame(width: size, height: size)
        .animation(reduceMotion ? nil : .spring(duration: 0.26, bounce: 0.14), value: selected)
        .overlay {
            PositionRingTouch { point in
                if let kind = ring.sector(at: point) { selected = kind }
            } tap: { point in
                selected = ring.sector(at: point)
            }
            .contentShape(Circle())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("duo.assets.donut")
        .accessibilityLabel("Financial position")
        .accessibilityValue("\(label), \(value)")
        .accessibilityAction { selected = nil }
        .accessibilityHint("Swipe up or down to highlight a category. Double tap for Total.")
        .accessibilityAdjustableAction { direction in
            let options: [DuoAssetKind?] = [nil] + ring.slices.map(\.id)
            let index = options.firstIndex(of: selected) ?? 0
            switch direction {
            case .increment: selected = options[min(index + 1, options.count - 1)]
            case .decrement: selected = options[max(0, index - 1)]
            @unknown default: break
            }
        }
        // Keep the amount above the gesture layer so only its own bounds navigate.
        .overlay {
            VStack(spacing: 3) {
                Text(label).font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    .allowsHitTesting(false).accessibilityHidden(true)
                Button { open(selected) } label: {
                    Text(value).font(.headline.bold()).monospacedDigit()
                        .frame(minWidth: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(label), \(value)")
                .accessibilityIdentifier("duo.assets.centerAmount")
                .accessibilityHint("Opens asset breakdown")
            }
            .lineLimit(1).minimumScaleFactor(0.55)
            .frame(width: 89)
        }
        .padding(-8)
    }

    private func money(_ amount: Double) -> String {
        guard currency != "Unknown currency" else { return amount.formatted() }
        return amount.formatted(.currency(code: currency).precision(.fractionLength(amount.rounded() == amount ? 0 : 2)))
    }
}

struct DuoSpendingTrend: View {
    let expenses: [ResolvedTransaction]
    let dayCount: Int
    let month: CashFlowMonth
    let currency: String
    var category: String? = nil
    var extended = false
    @State private var weekly = false
    @State private var selected: Int?
    @Environment(\.dynamicTypeSize) private var typeSize

    private func label(_ period: DuoSpendingPeriod) -> String {
        let name = month.start(in: .current)?.formatted(.dateTime.month(.abbreviated)) ?? ""
        let range = period.firstDay == period.lastDay ? "\(period.firstDay)" : "\(period.firstDay)–\(period.lastDay)"
        let amount = currency == "Unknown currency" ? period.amount.formatted()
            : period.amount.formatted(.currency(code: currency).precision(.fractionLength(0...2)))
        return "\(name) \(range) · \(amount)"
    }

    var body: some View {
        let periods = DuoSpendingPeriod.series(expenses: expenses, dayCount: dayCount, weekly: weekly)
        if let last = periods.last {
            let focus = periods.first { $0.id == selected } ?? periods.last { $0.amount > 0 } ?? last
            VStack(alignment: .leading, spacing: 5) {
                if let category {
                    Text("\(category) spending").font(.subheadline.weight(.semibold))
                }
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
                layout {
                    PhoneReportPillPicker(options: [false, true], selection: $weekly) { isWeekly in
                        isWeekly ? Text("Weekly") : Text("Daily")
                    }
                    .frame(maxWidth: typeSize.isAccessibilitySize ? .infinity : 156)
                    .onChange(of: weekly) { _, _ in selected = nil }
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Text(label(focus)).font(.subheadline.weight(.semibold)).monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .accessibilityIdentifier("duo.spending.focus")
                }
                plot(periods, focus: focus)
                if periods.count > 1 {
                    let name = month.start(in: .current)?.formatted(.dateTime.month(.abbreviated)) ?? ""
                    HStack {
                        Text("\(name) 1")
                        Spacer()
                        Text(weekly ? "Tap or drag a week" : "Tap or drag a day")
                        Spacer()
                        Text("\(name) \(dayCount)")
                    }
                    .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    .accessibilityHidden(true)
                }
            }
        }
    }

    private func plot(_ periods: [DuoSpendingPeriod], focus: DuoSpendingPeriod) -> some View {
        let step = weekly ? 7 : 1
        let count = periods.count
        let tint = Color.miloomGold
        return Chart {
            RuleMark(y: .value("Zero", 0))
                .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                .foregroundStyle(.white.opacity(0.25))
            ForEach(periods) { period in
                let index = (period.firstDay - 1) / step
                AreaMark(x: .value("Period", index), y: .value("Spending", period.amount))
                    .foregroundStyle(LinearGradient(colors: [tint.opacity(0.32), tint.opacity(0.02)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value("Period", index), y: .value("Spending", period.amount))
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .foregroundStyle(tint)
                if weekly || period.id == focus.id {
                    PointMark(x: .value("Period", index), y: .value("Spending", period.amount))
                        .foregroundStyle(tint).symbolSize(period.id == focus.id ? 52 : 18)
                }
            }
            if selected != nil {
                RuleMark(x: .value("Selected", (focus.firstDay - 1) / step)).foregroundStyle(tint.opacity(0.5))
            }
        }
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .chartXScale(domain: 0...max(1, count - 1), range: .plotDimension(startPadding: 5, endPadding: 5))
        .chartYScale(domain: 0...max(0.01, periods.map(\.amount).max() ?? 0),
                     range: .plotDimension(startPadding: 6, endPadding: 6))
        .frame(height: extended ? 110 : category == nil ? 62 : 56)
        .chartOverlay { proxy in
            DuoDayScrubber(proxy: proxy, bounds: 0...max(0, count - 1)) { index, tapped in
                let id = periods[index].id
                selected = tapped && selected == id ? nil : id
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("duo.spending.trend")
        .accessibilityLabel(weekly ? "Weekly spending" : "Daily spending")
        .accessibilityValue(label(focus))
        .accessibilityHint("Adjust to explore spending")
        .accessibilityAdjustableAction { direction in
            let index = (focus.firstDay - 1) / step
            switch direction {
            case .increment: selected = periods[min(count - 1, index + 1)].id
            case .decrement: selected = periods[max(0, index - 1)].id
            @unknown default: break
            }
        }
    }
}


struct DuoBriefingTrend: View {
    static let mint = Color(hex: "#71CFB2")
    private static let loss = Color(hex: "#FF7878")
    let days: [DuoCashFlowDay]
    let month: CashFlowMonth
    let currency: String
    var expanded = false
    @State private var selectedDay: Int?

    private var focused: DuoCashFlowDay? {
        days.first { $0.day == selectedDay }
    }

    private func label(_ day: Int) -> String {
        let name = month.start(in: .current)?.formatted(.dateTime.month(.abbreviated)) ?? ""
        return "\(name) \(day)"
    }

    private func value(_ day: DuoCashFlowDay) -> String {
        let money = currency == "Unknown currency" ? day.net.formatted() : day.net.formatted(.currency(code: currency))
        return "\(label(day.day)) · \(money)"
    }

    var body: some View {
        VStack(spacing: 5) {
            Chart {
                RuleMark(y: .value("Zero", 0))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(.white.opacity(0.25))
                ForEach(DuoCashFlowDay.plotPoints(days)) { point in
                    let tint = point.negative ? Self.loss : Self.mint
                    AreaMark(x: .value("Day", point.day), yStart: .value("Zero", 0.0),
                             yEnd: .value("Net cash flow", point.value), series: .value("Run", point.run))
                        .foregroundStyle(LinearGradient(colors: [tint.opacity(0.32), tint.opacity(0.02)],
                                                        startPoint: point.negative ? .bottom : .top,
                                                        endPoint: point.negative ? .top : .bottom))
                    LineMark(x: .value("Day", point.day), y: .value("Net cash flow", point.value),
                             series: .value("Run", point.run))
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(tint)
                }
                if let focused {
                    RuleMark(x: .value("Selected day", Double(focused.day)))
                        .foregroundStyle(.white.opacity(0.5))
                }
                if let point = focused ?? days.last {
                    PointMark(x: .value("Day", Double(point.day)), y: .value("Net cash flow", point.net))
                        .foregroundStyle(point.net < 0 ? Self.loss : Self.mint).symbolSize(55)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartXScale(domain: 1.0...Double(days.count), range: .plotDimension(startPadding: 5, endPadding: 5))
            .chartYScale(range: .plotDimension(startPadding: 6, endPadding: 6))
            .frame(minHeight: 86, idealHeight: 86, maxHeight: expanded ? 260 : 86)
            .chartOverlay { proxy in
                DuoDayScrubber(proxy: proxy, bounds: 1...days.count) { day, tapped in
                    selectedDay = tapped && selectedDay == day ? nil : day
                }
            }
            HStack {
                Text(label(1))
                Spacer()
                if let focused {
                    Text(value(focused)).foregroundStyle(focused.net < 0 ? Self.loss : Self.mint).monospacedDigit()
                } else {
                    Text("Tap or drag a day")
                }
                Spacer()
                Text(label(days.count))
            }
            .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Cumulative net cash flow")
        .accessibilityIdentifier("duo.briefing.trend")
        .accessibilityValue((focused ?? days.last).map(value) ?? "")
        .accessibilityHint("Adjust to explore daily totals")
        .accessibilityAdjustableAction { direction in
            let day = selectedDay ?? days.count
            switch direction {
            case .increment: selectedDay = min(days.count, day + 1)
            case .decrement: selectedDay = max(1, day - 1)
            @unknown default: break
            }
        }
    }
}

struct ReceiptPaperShape: Shape {
    private let toothWidth: CGFloat = 12
    private let toothDepth: CGFloat = 8

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + toothDepth))

        var x = rect.minX
        var pointsUp = true
        while x < rect.maxX {
            x = min(x + toothWidth / 2, rect.maxX)
            path.addLine(to: CGPoint(x: x, y: rect.minY + (pointsUp ? 0 : toothDepth)))
            pointsUp.toggle()
        }

        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

struct ReceiptMarkerSectionHeader: View {
    @Environment(\.dashboardBriefingAppearance) private var appearance
    let title: String
    let icon: String
    let highlighted: Bool
    @State private var isRevealed = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
            Text(title)
        }
        .font(.system(.subheadline, design: appearance.fontDesign).weight(.bold))
        .padding(.horizontal, highlighted ? 7 : 0)
        .padding(.vertical, 3)
        .background(alignment: .leading) {
            if highlighted {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(appearance == .duo ? appearance.gold.opacity(0.22) : Color(hex: "#FFF09A").opacity(0.72))
                    .rotationEffect(.degrees(appearance == .duo ? 0 : -0.8))
                    .scaleEffect(x: isRevealed ? 1 : 0.02, y: 1, anchor: .leading)
            }
        }
        .accessibilityAddTraits(.isHeader)
        .onAppear {
            guard highlighted else { return }
            withAnimation(.easeOut(duration: 1.25).delay(0.12)) {
                isRevealed = true
            }
        }
    }
}

private struct ReceiptPickerLabel: View {
    @Environment(\.dashboardBriefingAppearance) private var appearance
    let label: String
    let value: String

    var body: some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(.caption2, design: appearance.fontDesign).weight(.bold))
                .foregroundStyle(appearance.fadedInk)
            Text(value.uppercased())
                .font(.system(.caption, design: appearance.fontDesign).weight(.bold))
                .foregroundStyle(appearance.ink)
            Spacer(minLength: 6)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2.weight(.bold))
                .foregroundStyle(appearance.gold)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(appearance.paper, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(appearance.gold.opacity(0.75), lineWidth: 1)
        }
        .contentShape(Rectangle())
    }
}

private struct ReceiptActionButton: View {
    @Environment(\.dashboardBriefingAppearance) private var appearance
    let title: String
    let detail: String?
    let icon: String
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(.caption2, design: appearance.fontDesign).weight(.bold))
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.system(.caption2, design: appearance.fontDesign))
                            .foregroundStyle(Color.white.opacity(0.68))
                    }
                }
                Spacer(minLength: 6)
                if enabled {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(appearance.gold)
                }
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(appearance == .duo ? appearance.headingFill : appearance.ink, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(appearance.gold.opacity(0.7), lineWidth: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.7)
    }
}

private struct ReceiptHUDShell<Content: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder let content: Content

    init(title: String, subtitle: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color(hex: "#1C1C1E")
                    .ignoresSafeArea()

                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(spacing: 4) {
                            Text(title.uppercased())
                                .font(.system(.subheadline, design: .monospaced).weight(.bold))
                            Text(subtitle.uppercased())
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(BriefingReceiptTheme.fadedInk)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isHeader)

                        ReceiptDash()
                        content
                        ReceiptDash()
                        Text("END OF REPORT")
                            .font(.system(.caption2, design: .monospaced).weight(.medium))
                            .foregroundStyle(BriefingReceiptTheme.fadedInk)
                            .frame(maxWidth: .infinity)
                    }
                    .padding(22)
                    .frame(width: max(geometry.size.width - 40, 0))
                    .background(BriefingReceiptTheme.paper)
                    .clipShape(ReceiptPaperShape())
                    .overlay {
                        ReceiptPaperShape()
                            .stroke(BriefingReceiptTheme.ink.opacity(0.14), lineWidth: 1)
                    }
                    .foregroundStyle(BriefingReceiptTheme.ink)
                    .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize, axes: .vertical)
                .scrollIndicators(.hidden)
                .clipped()
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(24)
        .presentationBackground(Color(hex: "#1C1C1E"))
        .preferredColorScheme(.light)
    }
}

private struct ReceiptDash: View {
    var body: some View {
        Text(String(repeating: "- ", count: 45))
            .font(.system(.caption2, design: .monospaced))
            .foregroundStyle(BriefingReceiptTheme.fadedInk)
            .lineLimit(1)
            .accessibilityHidden(true)
    }
}

private struct BriefingTransactionsReceipt: View {
    let snapshot: ExecutiveBriefingSnapshot
    let month: CashFlowMonth
    let now: Date

    private var financials: [ExecutiveCurrencySummary] {
        ExecutiveBriefingSnapshot.financials(records: snapshot.records, now: now, month: month)
    }

    var body: some View {
        ReceiptHUDShell(title: "Transactions", subtitle: "\(snapshot.scope.rawValue) · \(month.title())") {
            if financials.allSatisfy({ $0.insight.records.isEmpty }) {
                Text("NO POSTED TRANSACTIONS")
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 88)
            } else {
                ForEach(financials) { summary in
                    transactionSummary(summary)
                    ForEach(grouped(summary.insight.records), id: \.date) { group in
                        Text(formattedDate(group.date).uppercased())
                            .font(.system(.caption2, design: .monospaced).weight(.bold))
                            .tracking(0.6)
                            .foregroundStyle(BriefingReceiptTheme.fadedInk)
                            .padding(.top, 6)
                        ForEach(group.records) { record in
                            transactionRow(record, currency: summary.currency)
                        }
                    }
                    ReceiptDash()
                }
                Text("Posted transactions only. Transfers, ignored items, and pending transactions are excluded from cash flow totals.")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(BriefingReceiptTheme.fadedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func transactionSummary(_ summary: ExecutiveCurrencySummary) -> some View {
        VStack(spacing: 5) {
            Text(summary.currency)
                .font(.system(.caption, design: .monospaced).weight(.bold))
                .frame(maxWidth: .infinity, alignment: .leading)
            compactRow("INCOME", BriefingFormat.money(summary.income, summary.currency))
            compactRow("OUTFLOW", BriefingFormat.money(summary.insight.current.moneyOut, summary.currency))
            compactRow("NET", BriefingFormat.money(summary.insight.current.net, summary.currency), bold: true)
        }
    }

    private func transactionRow(_ record: ResolvedTransaction, currency: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(TransactionIntelligence.displayName(for: record))
                    .font(.system(.caption, design: .monospaced).weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(flowName(record)) · \(record.accountName)")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(BriefingReceiptTheme.fadedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(flowAmount(record, currency: currency))
                .font(.system(.caption, design: .monospaced).weight(.bold))
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }

    private func compactRow(_ label: String, _ value: String, bold: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
            Spacer(minLength: 8)
            Text(value)
        }
        .font(.system(.caption2, design: .monospaced).weight(bold ? .bold : .regular))
        .padding(.vertical, bold ? 5 : 0)
        .overlay(alignment: bold ? .top : .center) {
            if bold { Rectangle().frame(height: 1) }
        }
    }

    private func grouped(_ records: [ResolvedTransaction]) -> [(date: String, records: [ResolvedTransaction])] {
        Dictionary(grouping: records, by: { $0.transaction.date })
            .map { (date: $0.key, records: $0.value) }
            .sorted { $0.date > $1.date }
    }

    private func formattedDate(_ value: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: value) else { return value }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    private func flowName(_ record: ResolvedTransaction) -> String {
        switch TransactionIntelligence.effectiveFlow(for: record) {
        case .income: return "Income"
        case .refund: return "Refund"
        case .expense: return "Expense"
        case .transfer: return "Transfer"
        case .ignored: return "Ignored"
        }
    }

    private func flowAmount(_ record: ResolvedTransaction, currency: String) -> String {
        let amount = BriefingFormat.money(abs(record.transaction.amount ?? 0), currency)
        switch TransactionIntelligence.effectiveFlow(for: record) {
        case .income, .refund: return "+\(amount)"
        case .expense: return "−\(amount)"
        case .transfer, .ignored: return amount
        }
    }
}

private struct BriefingSpendingCategoriesReceipt: View {
    let summaries: [ExecutiveCurrencySummary]
    let month: CashFlowMonth
    @State private var expandedCategoryIDs: Set<String> = []

    var body: some View {
        ReceiptHUDShell(title: "Spending by category", subtitle: month.title()) {
            if summaries.allSatisfy({ $0.insight.expenseCategories.isEmpty }) {
                Text("NO SPENDING IN THIS MONTH")
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 88)
            } else {
                ForEach(summaries) { summary in
                    if summaries.count > 1 || summary.currency != "USD" {
                        Text(summary.currency)
                            .font(.system(.caption, design: .monospaced).weight(.bold))
                    }
                    compactRow("TOTAL SPENT", money(summary.insight.current.moneyOut, summary.currency), bold: true)

                    ForEach(summary.insight.expenseCategories, id: \.key) { category in
                        categoryDisclosure(category, summary: summary)
                    }
                    ReceiptDash()
                }
            }

            Text("Posted spending only. Transfers, payments, ignored items, and pending transactions are excluded.")
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(BriefingReceiptTheme.fadedInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func categoryDisclosure(
        _ category: CashFlowExpenseConcentration,
        summary: ExecutiveCurrencySummary
    ) -> some View {
        let categoryID = "\(summary.currency):\(category.key)"
        let expanded = expandedCategoryIDs.contains(categoryID)
        let transactions = categoryTransactions(category, summary: summary)

        return VStack(alignment: .leading, spacing: 5) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.easeInOut(duration: 0.2)) {
                    if expanded { expandedCategoryIDs.remove(categoryID) }
                    else { expandedCategoryIDs.insert(categoryID) }
                }
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(category.label.uppercased())
                            .font(.system(.caption2, design: .monospaced).weight(.bold))
                        Text("\(category.transactionCount) \(category.transactionCount == 1 ? "transaction" : "transactions") · \(Int((category.share * 100).rounded()))%")
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(BriefingReceiptTheme.fadedInk)
                    }
                    Spacer(minLength: 8)
                    Text(money(category.amount, summary.currency))
                        .font(.system(.caption, design: .monospaced).weight(.bold))
                    DisclosureStateChevron(isExpanded: expanded)
                        .font(.caption2.weight(.bold))
                }
                .foregroundStyle(BriefingReceiptTheme.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")

            if expanded {
                ForEach(transactions) { record in
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(TransactionIntelligence.displayName(for: record))
                                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                            Text("\(record.transaction.date) · \(record.accountName)")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(BriefingReceiptTheme.fadedInk)
                        }
                        Spacer(minLength: 8)
                        Text(money(abs(record.transaction.amount ?? 0), summary.currency))
                            .font(.system(.caption2, design: .monospaced).weight(.bold))
                    }
                    .padding(.leading, 10)
                    .padding(.vertical, 4)
                }
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().frame(height: 1).foregroundStyle(BriefingReceiptTheme.ink.opacity(0.12))
        }
    }

    private func categoryTransactions(
        _ category: CashFlowExpenseConcentration,
        summary: ExecutiveCurrencySummary
    ) -> [ResolvedTransaction] {
        summary.insight.expenseRecords.filter { record in
            let raw = TransactionIntelligence.categoryPrimary(for: record)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return (raw.isEmpty ? "OTHER" : raw).uppercased() == category.key
        }.sorted {
            if $0.transaction.date == $1.transaction.date { return $0.id.uuidString < $1.id.uuidString }
            return $0.transaction.date > $1.transaction.date
        }
    }

    private func compactRow(_ label: String, _ value: String, bold: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
            Spacer(minLength: 8)
            Text(value)
        }
        .font(.system(.caption, design: .monospaced).weight(bold ? .bold : .regular))
        .padding(.vertical, 6)
        .overlay(alignment: .top) { if bold { Rectangle().frame(height: 1) } }
        .overlay(alignment: .bottom) { if bold { Rectangle().frame(height: 1) } }
    }

    private func money(_ value: Double, _ currency: String) -> String {
        guard currency != "Unknown currency" else { return value.formatted() }
        let formatted = value.formatted(.currency(code: currency).precision(.fractionLength(0...2)))
        return currency == "USD" ? formatted : "\(formatted) \(currency)"
    }
}

private struct BriefingAccountsReceipt: View {
    let snapshot: ExecutiveBriefingSnapshot
    let onOpen: (ResourceKind, UUID) -> Void

    var body: some View {
        ReceiptHUDShell(title: "Financial records", subtitle: "\(snapshot.scope.rawValue) accounts, cards & loans") {
            if snapshot.institutions.isEmpty && snapshot.cards.isEmpty && snapshot.loans.isEmpty {
                Text("NO FINANCIAL RECORDS")
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .frame(maxWidth: .infinity, minHeight: 88)
            }

            ForEach(snapshot.institutions) { institution in
                resourceButton(
                    institution.name,
                    detail: institution.isDisconnected ? "RECONNECT REQUIRED" : "\(institution.accounts.count) ACCOUNTS",
                    icon: "building.columns",
                    kind: .institution,
                    id: institution.id
                )
                ForEach(institution.accounts) { account in
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("↳ \((account.name.isEmpty ? account.type : account.name).uppercased())")
                                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                            Text("\(account.type) · ••••\(account.last4.isEmpty ? "—" : account.last4)")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(BriefingReceiptTheme.fadedInk)
                        }
                        Spacer(minLength: 8)
                        Text(BriefingFormat.money(account.availableBalance ?? account.balance, account.currency))
                            .font(.system(.caption2, design: .monospaced).weight(.bold))
                            .multilineTextAlignment(.trailing)
                    }
                    .padding(.leading, 8)
                    .padding(.vertical, 4)
                }
                ReceiptDash()
            }

            if !snapshot.cards.isEmpty {
                sectionLabel("CARDS")
                ForEach(snapshot.cards) { card in
                    resourceButton(
                        card.name + ((card.last4 ?? "").isEmpty ? "" : " · ••••\(card.last4!)"),
                        detail: "\(card.type) · \(card.status) · BAL \(card.balance.formatted())",
                        icon: "creditcard",
                        kind: .card,
                        id: card.id
                    )
                }
            }

            if !snapshot.loans.isEmpty {
                sectionLabel("LOANS")
                ForEach(snapshot.loans) { loan in
                    resourceButton(
                        loan.name,
                        detail: "\(loan.role) · BAL \(loan.remainingBalance.formatted())",
                        icon: "banknote",
                        kind: .loan,
                        id: loan.id
                    )
                }
            }

            Text("Account balances use the latest saved values. Card and loan records show their stored balance without assuming a currency.")
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(BriefingReceiptTheme.fadedInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(.caption, design: .monospaced).weight(.bold))
            .tracking(0.7)
            .padding(.top, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func resourceButton(
        _ title: String,
        detail: String,
        icon: String,
        kind: ResourceKind,
        id: UUID
    ) -> some View {
        Button { onOpen(kind, id) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.uppercased())
                        .font(.system(.caption2, design: .monospaced).weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)
                    Text(detail)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(BriefingReceiptTheme.fadedInk)
                }
                Spacer(minLength: 6)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(BriefingReceiptTheme.gold)
            }
            .foregroundStyle(BriefingReceiptTheme.ink)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct BriefingReviewReceipt: View {
    let health: OwnerHealthSnapshot
    let onOpen: (OwnerHealthDataIssue) -> Void
    let onIgnore: (OwnerHealthDataIssue) -> Void
    let onReviewRecurring: ([DetectedSubscription]) -> Void
    @State private var ignoredInSheet: Set<String> = []

    private var issues: [OwnerHealthDataIssue] {
        health.categories.flatMap(\.dataIssues).filter { !ignoredInSheet.contains($0.id) }
    }

    private var recurring: [DetectedSubscription] {
        var seen = Set<String>()
        return health.categories.flatMap(\.recurringSuggestions).filter { seen.insert($0.id).inserted }
    }

    var body: some View {
        ReceiptHUDShell(title: "Review data", subtitle: "\(health.scope.rawValue) suggestions") {
            Text("Optional details that can make reports and reminders more complete.")
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(BriefingReceiptTheme.fadedInk)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(health.categories.filter { $0.requiresAttention }) { summary in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: summary.category.icon)
                        .foregroundStyle(summary.status == .critical ? Color.red : Color.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary.category.title.uppercased())
                            .font(.system(.caption2, design: .monospaced).weight(.bold))
                        Text(summary.summary)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(BriefingReceiptTheme.fadedInk)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
            }

            if issues.isEmpty && recurring.isEmpty {
                Label("SUGGESTIONS CLEARED", systemImage: "checkmark.circle.fill")
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .foregroundStyle(Color.zifrGreen)
                    .frame(maxWidth: .infinity, minHeight: 88)
            }

            ForEach(issues) { issue in
                ReceiptDash()
                VStack(alignment: .leading, spacing: 9) {
                    Text(issue.resourceName.uppercased())
                        .font(.system(.caption, design: .monospaced).weight(.bold))
                    Text(issue.entityName)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(BriefingReceiptTheme.fadedInk)
                    ForEach(issue.missingFields, id: \.self) { field in
                        Text("• \(field)")
                            .font(.system(.caption2, design: .monospaced))
                    }
                    HStack(spacing: 10) {
                        smallButton("ADD INFORMATION", filled: true) { onOpen(issue) }
                        smallButton("IGNORE", filled: false) {
                            ignoredInSheet.insert(issue.id)
                            onIgnore(issue)
                        }
                    }
                }
            }

            if !recurring.isEmpty {
                ReceiptDash()
                Text("DETECTED RECURRING CHARGES")
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                ForEach(recurring) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name.uppercased())
                                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                            Text("\(item.frequency) · \(item.occurrences) charges")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(BriefingReceiptTheme.fadedInk)
                        }
                        Spacer(minLength: 8)
                        Text(BriefingFormat.money(item.amount, item.currency))
                            .font(.system(.caption2, design: .monospaced).weight(.bold))
                    }
                }
                ReceiptActionButton(
                    title: "REVIEW RECURRING CHARGES",
                    detail: "\(recurring.count) possible services",
                    icon: "sparkle.magnifyingglass"
                ) {
                    onReviewRecurring(recurring)
                }
            }
        }
    }

    private func smallButton(_ title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(.caption2, design: .monospaced).weight(.bold))
                .foregroundStyle(filled ? Color.white : BriefingReceiptTheme.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(filled ? BriefingReceiptTheme.gold : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(BriefingReceiptTheme.gold, lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
    }
}

enum BriefingFormat {
    static func cardAmounts(_ values: [String: Double], empty: String, signed: Bool = false) -> String {
        guard !values.isEmpty else { return empty }
        guard values.count == 1 else { return "\(values.count) currencies" }
        let currency = values.keys.first!
        guard currency != "Unknown currency" else { return "Unknown" }
        let value = values[currency]!
        return (signed && value > 0 ? "+" : "") + compactMoney(value, currency)
    }

    static func count(_ value: Int, _ singular: String, plural: String? = nil) -> String {
        "\(value) \(value == 1 ? singular : plural ?? singular + "s")"
    }

    static func money(_ value: Double, _ currency: String) -> String {
        guard currency != "Unknown currency" else { return "\(value.formatted()) · currency unknown" }
        return value.formatted(.currency(code: currency).precision(.fractionLength(0...2))) + " \(currency)"
    }
    static func compactMoney(_ value: Double, _ currency: String) -> String {
        guard currency != "Unknown currency" else { return "—" }
        let absolute = abs(value)
        let scale: Double
        let magnitude: String
        switch absolute {
        case 1_000_000_000...: scale = 1_000_000_000; magnitude = "B"
        case 1_000_000...: scale = 1_000_000; magnitude = "M"
        case 10_000...: scale = 1_000; magnitude = "K"
        default: scale = 1; magnitude = ""
        }
        let code = currency == "USD" ? "" : " \(currency)"
        return (value / scale).formatted(
            .currency(code: currency).precision(.fractionLength(0...1))
        ) + magnitude + code
    }
    static func amounts(_ values: [String: Double], empty: String) -> String {
        values.isEmpty ? empty : values.keys.sorted().map { money(values[$0] ?? 0, $0) }.joined(separator: "\n")
    }
    static func compactAmounts(_ values: [String: Double], empty: String) -> String {
        values.isEmpty ? empty : values.keys.sorted().map { compactMoney(values[$0] ?? 0, $0) }.joined(separator: "\n")
    }
}


enum DuoBriefingDetail: Hashable {
    case transactions, categories, debt
    case income(String, String?)
    case assets(DuoAssetKind?, String?)
}

struct DuoBriefingFilters {
    enum Flow: String, CaseIterable {
        case all = "All activity"
        case incoming = "Money in"
        case outgoing = "Money out"
    }

    enum Records: String, CaseIterable {
        case accounts = "All assets"
        case cash = "Cash"
        case savings = "Savings"
        case retirement = "Retirement"
        case investments = "Investments"
        case other = "Other assets"
        case debt = "Debt"
        case cards = "Cards"
        case loans = "Loans"

        var asset: DuoAssetKind? { DuoAssetKind(rawValue: rawValue) }
        var isAsset: Bool { self == .accounts || asset != nil }
    }

    var categoryKeys: [String: String] = [:]
    var flows: [String: Flow] = [:]
    var records: Records = .accounts
    var assetCurrency: String?
}

struct DuoBriefingReportPage<Content: View>: View {
    let title: LocalizedStringKey
    let subtitle: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.panelInset) {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text(title).font(.callout.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(subtitle).font(.subheadline)
                        .foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
                content()
            }
            .padding(.horizontal, PhoneBentoSpacing.item)
            .padding(.vertical, PhoneBentoSpacing.panelInset)
        }
        .scrollIndicators(.hidden)
        .foregroundStyle(.white)
    }
}

struct DuoBriefingTiles<Choice: CaseIterable & Hashable & RawRepresentable>: View where Choice.RawValue == String {
    @Environment(\.dynamicTypeSize) private var typeSize
    let selected: Choice
    let value: (Choice) -> String
    let select: (Choice) -> Void

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: PhoneBentoSpacing.item))
            : AnyLayout(HStackLayout(spacing: PhoneBentoSpacing.item))
        layout {
            ForEach(Array(Choice.allCases), id: \.self) { choice in
                Button { select(choice) } label: {
                    PhoneFinanceMetricTile(LocalizedStringKey(choice.rawValue), value: value(choice),
                                           emphasized: selected == choice)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(choice == selected ? .isSelected : [])
                .accessibilityIdentifier("duo.briefing.filter.\(choice.rawValue)")
            }
        }
    }
}

struct DuoBriefingList<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        LazyVStack(spacing: 0) { content() }
            .padding(.horizontal, PhoneBentoSpacing.panelInset)
            .padding(.vertical, PhoneBentoSpacing.label)
            .background { PhoneReportSectionGlass() }
    }
}

struct DuoBriefingRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let title: String
    let detail: String
    let amount: String
    var amountColor: Color = .white
    let open: () -> Void

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: PhoneBentoSpacing.label))
            : AnyLayout(HStackLayout(spacing: PhoneBentoSpacing.item))
        Button(action: open) {
            HStack(spacing: 6) {
                layout {
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                        Text(title).font(PhoneBentoStyle.rowTitle)
                        Text(detail).font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if !amount.isEmpty {
                        Text(amount)
                            .font(PhoneBentoStyle.rowTitle).monospacedDigit()
                            .foregroundStyle(amountColor)
                            .multilineTextAlignment(.trailing)
                            .minimumScaleFactor(0.8)
                            .layoutPriority(1)
                    }
                }
                Image(systemName: "chevron.forward").font(.caption2.weight(.semibold))
                    .foregroundStyle(PhoneBentoStyle.secondaryInk).accessibilityHidden(true)
            }
            .frame(minHeight: 62)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct DuoDebtBreakdown: View {
    typealias Category = DuoBriefingBalances.Category
    typealias Debt = DuoBriefingBalances.Debt
    @State private var highlightedDebt: [String: Category] = [:]
    let balances: DuoBriefingBalances
    let onOpen: (ResourceKind, UUID) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let currencies = balances.owed().keys.sorted()
        let unused = balances.revolving.keys.filter { !currencies.contains($0) }.sorted()
        if currencies.isEmpty {
            DuoBriefingList {
                Label("No outstanding balances recorded", systemImage: "checkmark.circle")
                    .font(.headline).frame(maxWidth: .infinity, minHeight: 108)
            }
        }
        ForEach(unused, id: \.self) { currency in
            if let credit = balances.revolving[currency], credit.limit > 0 {
                utilization(credit, currency: currency)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(PhoneBentoSpacing.panelInset)
                    .background { PhoneReportSectionGlass() }
            }
        }
        ForEach(currencies, id: \.self) { currency in
            let lines = balances.debts.filter { $0.currency == currency }
            let groups = Dictionary(grouping: lines, by: \.category)
            let totals = groups.mapValues { $0.reduce(0) { $0 + $1.balance } }
            let categories = Category.allCases.filter { totals[$0] != nil }
                .sorted { totals[$0, default: 0] > totals[$1, default: 0] }
            let total = lines.reduce(0) { $0 + $1.balance }
            summary(categories, totals: totals, total: total, currency: currency)
            ForEach(categories, id: \.self) { category in
                let debts = groups[category] ?? []
                HStack {
                    Label(category == .loans ? "Borrowed" : category.rawValue, systemImage: icon(category))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white, Color.miloomGold)
                    Spacer()
                    Text(money(totals[category, default: 0], currency))
                        .font(.subheadline.bold()).monospacedDigit()
                }
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
                DuoBriefingList {
                    ForEach(debts) { line in
                        if line.id != debts.first?.id { Divider() }
                        debtRow(line)
                    }
                }
            }
        }

    }

    private func money(_ value: Double, _ currency: String) -> String {
        currency == "USD" ? value.formatted(.currency(code: currency).precision(.fractionLength(0...2)))
            : BriefingFormat.money(value, currency)
    }

    private func tint(_ category: Category) -> Color {
        switch category {
        case .cards: return .miloomGold
        case .loans: return .zifrGreen
        case .creditLines: return PhoneBentoStyle.inactiveReportAmount
        case .overdrafts: return Color(hex: "#A63830")
        }
    }

    private func icon(_ category: Category) -> String {
        switch category {
        case .cards: return "creditcard"
        case .loans: return "banknote"
        case .creditLines: return "chart.line.uptrend.xyaxis"
        case .overdrafts: return "building.columns"
        }
    }

    private func summary(_ categories: [Category], totals: [Category: Double], total: Double,
                         currency: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let header = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
                : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
            header {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Total owed").font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    Text(money(total, currency)).font(.title.bold()).monospacedDigit()
                        .minimumScaleFactor(0.7).lineLimit(2)
                        .accessibilityIdentifier("duo.debt.total")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let credit = balances.revolving[currency] {
                    utilization(credit, currency: currency)
                }
            }
            Chart(categories, id: \.self) { category in
                BarMark(x: .value("Balance", totals[category, default: 0]),
                        y: .value("Debt", "Total"), height: .ratio(1))
                    .foregroundStyle(tint(category))
            }
            .chartXAxis(.hidden).chartYAxis(.hidden)
            .chartXScale(domain: 0...total)
            .frame(height: 14).clipShape(Capsule())
            .overlay {
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .duoChartScrub { point in
                            var remaining = min(1, max(0, point.x / max(geo.size.width, 1))) * total
                            for (index, category) in categories.enumerated() {
                                remaining -= totals[category, default: 0]
                                if remaining <= 0 || index == categories.count - 1 {
                                    highlightedDebt[currency] = category
                                    return index
                                }
                            }
                            return nil
                        }
                }
            }
            .accessibilityHidden(true)
            if let category = highlightedDebt[currency], let amount = totals[category] {
                Text(category.rawValue + " · " + money(amount, currency)).font(.subheadline.bold())
            }
            let layout = typeSize.isAccessibilitySize || categories.count > 2
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 20))
            layout {
                ForEach(categories, id: \.self) { category in
                    HStack(spacing: 5) {
                        Circle().fill(tint(category)).frame(width: 9, height: 9)
                        Text(category.rawValue)
                        Text((totals[category, default: 0] / total).formatted(.percent.precision(.fractionLength(0...1))))
                            .fontWeight(.semibold).monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .font(.subheadline)
        }
        .padding(PhoneBentoSpacing.panelInset)
        .background { PhoneReportSectionGlass() }
    }

    private func utilization(_ credit: DuoBriefingBalances.RevolvingCredit, currency: String) -> some View {
        let alignment: HorizontalAlignment = typeSize.isAccessibilitySize ? .leading : .trailing
        return VStack(alignment: alignment, spacing: 4) {
            Text("Debt-to-credit").font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
            if let ratio = credit.debtToCredit {
                Text(ratio.formatted(.percent.precision(.fractionLength(0...1))))
                    .font(.title.bold()).monospacedDigit().foregroundStyle(Color.miloomGold)
                    .accessibilityIdentifier("duo.debt.ratio")
                Text("\(money(credit.used, currency)) of \(money(credit.limit, currency)) revolving credit")
                    .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                if credit.missingLimit {
                    Text("Excludes accounts without limits.").font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
            } else {
                Text("No limit recorded").font(.subheadline)
            }
        }
        .multilineTextAlignment(typeSize.isAccessibilitySize ? .leading : .trailing)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("duo.debt.utilization")
    }

    private func symbol(_ line: Debt) -> String {
        guard line.category == .loans else { return icon(line.category) }
        let words = Set(line.name.lowercased().split { !$0.isLetter })
        if !words.isDisjoint(with: ["home", "mortgage", "house"]) { return "house" }
        if !words.isDisjoint(with: ["auto", "vehicle", "car"]) { return "car" }
        if !words.isDisjoint(with: ["student", "education"]) { return "graduationcap" }
        return icon(line.category)
    }

    private func debtRow(_ line: Debt) -> some View {
        let suffix = line.last4.flatMap { $0.isEmpty ? nil : "•••• \($0.suffix(4))" }
        let due = line.nextPayment.map { "Due " + $0.formatted(date: .abbreviated, time: .omitted) }
        let status = ExecutiveBriefingSnapshot.isActive(line.status) ? nil : line.status
        let detail = [line.institution, suffix, due, status].compactMap { $0 }
            .filter { !$0.isEmpty }.joined(separator: " · ")
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return Button { onOpen(line.kind, line.resourceID) } label: {
            HStack(spacing: 12) {
                if let url = line.website, !url.isEmpty {
                    FaviconImage(website: url, size: 34, fallbackInitial: String((line.institution ?? line.name).prefix(1)))
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: symbol(line)).font(.headline).foregroundStyle(Color.miloomGold)
                        .frame(width: 36, height: 36)
                        .background(PhoneBentoStyle.inactiveReportTile, in: RoundedRectangle(cornerRadius: 9))
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 6) {
                    layout {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(line.name).font(PhoneBentoStyle.rowTitle)
                            if !detail.isEmpty {
                                Text(detail).font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(money(line.balance, line.currency)).font(.headline.bold()).monospacedDigit()
                            .layoutPriority(1)
                    }
                    if line.category == .loans, line.principal >= line.balance {
                        meter(1 - line.balance / line.principal, label: "paid off", tint: .zifrGreen)
                    } else if line.limit > 0 {
                        meter(line.balance / line.limit, label: "credit used", tint: .miloomGold)
                    }
                }
                Image(systemName: "chevron.forward").font(.caption2.bold())
                    .foregroundStyle(PhoneBentoStyle.secondaryInk).accessibilityHidden(true)
            }
            .padding(.vertical, 11).frame(minHeight: 62).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("duo.debt.row.\(line.id)")
    }

    private func meter(_ share: Double, label: String, tint: Color) -> some View {
        HStack(spacing: 10) {
            ProgressView(value: min(1, share)).tint(tint).accessibilityHidden(true)
            Text(share.formatted(.percent.precision(.fractionLength(0...1))) + " " + label)
                .font(.caption).monospacedDigit().foregroundStyle(PhoneBentoStyle.secondaryInk)
                .layoutPriority(1)
        }
    }
}


struct DuoBriefingAccounts: View {
    let snapshot: ExecutiveBriefingSnapshot
    let balances: DuoBriefingBalances
    @Environment(\.dynamicTypeSize) private var typeSize
    typealias Records = DuoBriefingFilters.Records
    @Binding var selection: Records
    @Binding var assetCurrency: String?
    let onOpen: (ResourceKind, UUID) -> Void

    private var currencies: [String] { balances.assets.keys.sorted() }
    private var currency: String? {
        if let assetCurrency, currencies.contains(assetCurrency) { return assetCurrency }
        return currencies.count == 1 ? currencies.first : nil
    }

    private func rows(_ bank: Institution, section: Records) -> [InstitutionAccount] {
        balances.accounts(at: bank.id, kind: section.asset, currency: currency)
    }

    private func tile(_ section: Records) -> some View {
        let values: [String: Double]
        let caption: String
        switch section {
        case .accounts, .cash, .savings, .retirement, .investments, .other:
            let totals: [String: Double]
            if let kind = section.asset {
                totals = balances.position.compactMapValues { $0[kind] }
            } else {
                totals = balances.assets
            }
            values = totals.filter { currency == nil || $0.key == currency }
            let count = snapshot.institutions.reduce(0) { $0 + rows($1, section: section).count }
            caption = BriefingFormat.count(count, "account")
        case .cards:
            values = balances.owed(.cards)
            caption = "Credit card debt"
        case .loans:
            values = balances.borrowed
            caption = "Borrowed"
        case .debt:
            values = balances.owed()
            caption = BriefingFormat.count(balances.debts.count, "balance")
        }
        return Button { selection = section } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if let kind = section.asset {
                        Circle().fill(kind.color).frame(width: 9, height: 9)
                    }
                    Text(section.rawValue).font(.subheadline.weight(.medium))
                    if section == .loans {
                        Spacer()
                        Image(systemName: "chevron.forward").font(.caption.bold())
                            .foregroundStyle(PhoneBentoStyle.secondaryInk).accessibilityHidden(true)
                    }
                }
                if section == .loans {
                    let layout = typeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                        : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                    layout {
                        figures(values, caption: caption, section: section)
                        Divider().overlay(Color.white.opacity(0.13))
                        figures(balances.receivables, caption: "Owed to you", section: section)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                } else {
                    figures(values, caption: caption, section: section)
                }
            }
            .padding(PhoneBentoSpacing.tileInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .modifier(PhoneReportTileSurface(selected: selection == section, cornerRadius: 11))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == section ? .isSelected : [])
        .accessibilityIdentifier("duo.briefing.filter.\(section.rawValue)")
    }

    private func figures(_ values: [String: Double], caption: String, section: Records) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if values.isEmpty {
                Text(section.isAsset ? "—" : "$0").font(.title2.bold())
            }
            ForEach(values.keys.sorted(), id: \.self) { code in
                Text(amount(values[code, default: 0], code))
                    .font(.title2.bold()).monospacedDigit().minimumScaleFactor(0.65)
                    .lineLimit(code == "USD" ? 1 : 2)
                    .foregroundStyle(selection == section ? .white : PhoneBentoStyle.inactiveReportAmount)
            }
            Text(caption).font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func amount(_ value: Double, _ code: String) -> String {
        code == "USD" ? value.formatted(.currency(code: code).precision(.fractionLength(0...2)))
            : BriefingFormat.money(value, code)
    }

    @ViewBuilder private var tiles: some View {
        let sections = Records.allCases.filter { section in
            guard section.isAsset == selection.isAsset else { return false }
            guard let kind = section.asset else { return true }
            return section == selection || balances.position.values.contains { $0[kind] != nil }
        }
        if typeSize.isAccessibilitySize {
            VStack(spacing: 8) { ForEach(sections, id: \.self) { tile($0) } }
        } else if !selection.isAsset {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    HStack(spacing: 8) { tile(.debt); tile(.cards) }.frame(maxWidth: .infinity)
                    tile(.loans)
                }.frame(minWidth: 570)
                VStack(spacing: 8) {
                    HStack(spacing: 8) { tile(.debt); tile(.cards) }
                    tile(.loans)
                }
            }.fixedSize(horizontal: false, vertical: true)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { ForEach(sections, id: \.self) { tile($0) } }
                    .frame(minWidth: CGFloat(sections.count) * 160)
                    .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 8) {
                    let fullWidthTotal = !sections.count.isMultiple(of: 2)
                    if fullWidthTotal { tile(.accounts) }
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 2), spacing: 8) {
                        ForEach(sections.dropFirst(fullWidthTotal ? 1 : 0), id: \.self) { tile($0) }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var body: some View {
        DuoBriefingReportPage(title: selection.isAsset ? "ASSET BREAKDOWN" : "DEBT BREAKDOWN",
                              subtitle: "\(snapshot.scope.rawValue) · Latest saved balances") {
            if selection.isAsset && currencies.count > 1 {
                Picker("Currency", selection: $assetCurrency) {
                    Text("All currencies").tag(String?.none)
                    ForEach(currencies, id: \.self) { code in Text(code).tag(Optional(code)) }
                }
                .tint(.white)
            }
            tiles
                .padding(PhoneBentoSpacing.panelInset)
                .background { PhoneReportSectionGlass() }
            switch selection {
            case .debt:
                DuoDebtBreakdown(balances: balances, onOpen: onOpen)
                loanGroup(balances.loanLines.filter { $0.loan.isLender && $0.balance > 0 },
                          title: "Owed to you", compact: true)
            case .accounts, .cash, .savings, .retirement, .investments, .other:
                let institutions = snapshot.institutions.filter {
                    !rows($0, section: selection).isEmpty || (selection == .accounts && $0.accounts.isEmpty)
                }
                if institutions.isEmpty { empty("No matching accounts") }
                ForEach(institutions) { bank in
                    bankSection(bank, accounts: rows(bank, section: selection))
                }
            case .cards:
                if snapshot.cards.isEmpty && balances.bankRows[.cards] == nil { empty("No cards") }
                if !snapshot.cards.isEmpty {
                    Text("Card balances · \(snapshot.cards.count)").phoneSectionHeading()
                    DuoBriefingList {
                        ForEach(snapshot.cards) { card in
                            if card.id != snapshot.cards.first?.id { Divider() }
                            DuoBriefingRow(
                                title: (card.name.isEmpty ? "Card" : card.name) + masked(card.last4),
                                detail: [card.institutionName, card.type, card.status].compactMap { $0 }
                                    .filter { !$0.isEmpty }.joined(separator: " · "),
                                amount: storedBalance(card.balance, kind: .card, id: card.id)
                            ) { onOpen(.card, card.id) }
                        }
                    }
                }
                importedSections(.cards)
            case .loans:
                let active = balances.loanLines.filter { $0.balance > 0 }
                if balances.loanLines.isEmpty && balances.bankRows[.loans] == nil { empty("No loans") }
                loanGroup(active.filter { $0.loan.isBorrower }, title: "Borrowed")
                loanGroup(active.filter { $0.loan.isLender }, title: "Owed to you")
                loanGroup(balances.loanLines.filter { $0.balance == 0 || (!$0.loan.isLender && !$0.loan.isBorrower) },
                          title: "Other loan records", compact: true)
                importedSections(.loans)
            }
            if !selection.isAsset && balances.assumesUSD { currencyNote }
        }
        .accessibilityIdentifier("duo.briefing.accounts")
    }

    @ViewBuilder
    private func loanGroup(_ lines: [DuoBriefingBalances.LoanLine], title: String, compact: Bool = false) -> some View {
        let groups = Dictionary(grouping: lines, by: \.currency)
        ForEach(groups.keys.sorted(), id: \.self) { code in
            let rows = groups[code] ?? []
            let total = rows.reduce(0) { $0 + $1.balance }
            HStack {
                Label(title, systemImage: rows.first?.loan.isLender == true ? "arrow.down.left.circle" : "banknote")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white, Color.miloomGold)
                Spacer()
                if total > 0 { Text(amount(total, code)).font(.subheadline.bold()).monospacedDigit() }
            }
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, PhoneBentoSpacing.panelInset)
            DuoBriefingList {
                ForEach(rows) { line in
                    if line.id != rows.first?.id { Divider() }
                    loanRow(line, compact: compact)
                }
            }
        }
    }

    private func loanRow(_ line: DuoBriefingBalances.LoanLine, compact: Bool) -> some View {
        let loan = line.loan
        let lending = loan.isLender
        let party = loan.counterparty.map { (lending ? "Borrower · " : "Lender · ") + $0 }
        let status = loan.countsAsDebt ? "Included in debt" : "Excluded from debt"
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 12))
        return Button { onOpen(.loan, loan.id) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Image(systemName: lending ? "person.crop.circle" : "banknote")
                        .font(.headline).foregroundStyle(Color.miloomGold)
                        .frame(width: 36, height: 36)
                        .background(PhoneBentoStyle.inactiveReportTile, in: RoundedRectangle(cornerRadius: 9))
                        .accessibilityHidden(true)
                    layout {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(loan.name.isEmpty ? "Loan" : loan.name).font(PhoneBentoStyle.rowTitle)
                            let info = [party, loan.status == "Active" ? nil : loan.status, compact ? status : nil]
                            Text(info.compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                        if compact {
                            Text(amount(line.balance, line.currency)).font(.headline.bold()).monospacedDigit()
                        } else {
                            Text(status).font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        }
                    }
                    Image(systemName: "chevron.forward").font(.caption.bold())
                        .foregroundStyle(PhoneBentoStyle.secondaryInk).accessibilityHidden(true)
                }
                if !compact {
                    Divider()
                    layout {
                        loanMetric("Original loan", loan.principalAmount > 0 ? loan.principalAmount : nil, line.currency)
                        loanMetric(lending ? "Received" : "Paid", line.paid, line.currency)
                        loanMetric("Remaining balance", line.balance, line.currency)
                    }
                    if loan.principalAmount > 0 {
                        ProgressView(value: loan.progressPercent).tint(.zifrGreen)
                    }
                }
            }
            .padding(.vertical, 10).frame(minHeight: 62).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("duo.briefing.loan.\(loan.id)")
    }

    private func loanMetric(_ label: String, _ value: Double?, _ currency: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
            Text(value.map { amount($0, currency) } ?? "—")
                .font(.headline).monospacedDigit().minimumScaleFactor(0.65)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func importedSections(_ ledger: DuoBriefingBalances.Ledger) -> some View {
        ForEach(snapshot.institutions) { bank in
            if let rows = balances.bankRows[ledger]?[bank.id] {
                bankSection(bank, accounts: rows)
            }
        }
    }

    private func bankSection(_ bank: Institution, accounts: [InstitutionAccount]) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            HStack(spacing: 8) {
                if let url = bank.loginUrl, !url.isEmpty {
                    FaviconImage(website: url, size: 22, fallbackInitial: String(bank.name.prefix(1)))
                        .accessibilityHidden(true)
                }
                Text(bank.name).font(.headline)
                Spacer()
                if selection.isAsset, let currency, !accounts.isEmpty {
                    let subtotal = accounts.filter { ExecutiveBriefingSnapshot.isActive($0.status) }
                        .reduce(0) { $0 + $1.balance }
                    if let kind = selection.asset, let total = balances.position[currency]?[kind],
                       total > 0, subtotal >= 0, subtotal < total {
                        Text((subtotal / total).formatted(.percent.precision(.fractionLength(0...1))))
                            .font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    }
                    Text(currency == "Unknown currency" ? subtotal.formatted() : DuoGlassReportStyle.amount(subtotal, currency: currency))
                        .font(.headline.bold()).monospacedDigit()
                }
            }
            .padding(.horizontal, PhoneBentoSpacing.panelInset)
            DuoBriefingList {
                if bank.isDisconnected || accounts.isEmpty {
                    DuoBriefingRow(title: bank.isDisconnected ? "Reconnect required" : bank.accounts.isEmpty ? "No saved accounts" : "See cards and loans",
                                    detail: bank.name, amount: "") { onOpen(.institution, bank.id) }
                }
                ForEach(accounts) { account in
                    if bank.isDisconnected || account.id != accounts.first?.id { Divider() }
                    let name = account.name.isEmpty ? account.type : account.name
                    let balance = account.balance
                    let currency = ExecutiveBriefingSnapshot.currency(account.currency)
                    let basis = ExecutiveBriefingSnapshot.isActive(account.status)
                        ? account.availableBalance.map { "Available " + BriefingFormat.money($0, currency) } ?? "Balance"
                        : account.status
                    DuoBriefingRow(
                        title: name + masked(account.last4),
                        detail: name == account.type ? basis : "\(account.type) · \(basis)",
                        amount: currency == "Unknown currency" ? BriefingFormat.money(balance, currency)
                            : DuoGlassReportStyle.amount(balance, currency: currency)
                    ) { onOpen(.institution, bank.id) }
                    .accessibilityHint("Opens institution details")
                }
            }
        }
    }

    private func masked(_ digits: String?) -> String {
        guard let digits, !digits.isEmpty else { return "" }
        return " · •••• \(digits.suffix(4))"
    }

    private func storedBalance(_ value: Double, kind: ResourceKind, id: UUID) -> String {
        guard let line = balances.debts.first(where: { $0.kind == kind && $0.resourceID == id }) else {
            return value.formatted(.number.precision(.fractionLength(2)))
        }
        return line.currency == "Unknown currency" ? BriefingFormat.money(value, line.currency)
            : DuoGlassReportStyle.amount(value, currency: line.currency)
    }

    private var currencyNote: some View {
        Text("Balances without a linked currency are shown in USD.")
            .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
            .padding(.horizontal, PhoneBentoSpacing.panelInset)
    }

    private func empty(_ title: LocalizedStringKey) -> some View {
        DuoBriefingList {
            Text(title).font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                .frame(maxWidth: .infinity, minHeight: 88)
        }
    }
}

#if compiler(>=6.4)
@available(iOS 27.1, *)
struct DuoBriefingPage<Content: View>: View {
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(\.layoutDirection) private var direction
    let showsDetail: Bool
    let onBack: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        let portrait = layout.usesExpandedPortrait
        let leading = layout.placesSplitControlsOnLeadingEdge(in: direction)
        GeometryReader { geometry in
            let statusBottom = geometry.reservedRegions(kind: .occlusion)
                .map(\.frame).filter { $0.minY <= 1 && $0.width < geometry.size.width / 2 }
                .map(\.maxY).max() ?? 0
            let barHeight = max(52, statusBottom)
            HStack(alignment: .top, spacing: 0) {
                if !portrait && leading { sideBack(statusBottom) }
                content()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.top, portrait ? barHeight : 0)
                if !portrait && !leading { sideBack(statusBottom) }
            }
            .overlay(alignment: .topLeading) {
                if portrait {
                    backButton
                        .padding(.leading, 22)
                        .padding(.bottom, PhoneBentoSpacing.item)
                        .frame(height: barHeight, alignment: .bottom)
                }
            }
        }
        .ignoresSafeArea(.container, edges: portrait ? [.top, .horizontal] : .horizontal)
        .background {
            if showsDetail { PhoneReportLightLeak().ignoresSafeArea() }
            else { DashboardBriefingAppearance.duo.paper.ignoresSafeArea() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, onBack)
    }

    private func sideBack(_ statusBottom: CGFloat) -> some View {
        backButton
            .padding(.top, max(statusBottom, layout.usesLeftSplitToolbar ? DuoLeftSplitToolbarClearance.height : 0) + 12)
            .padding(layout.placesSplitControlsOnLeadingEdge(in: direction) ? .leading : .trailing, 22)
    }

    private var backButton: some View {
        Button(action: onBack) {
            Image(systemName: "chevron.backward")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .miloomControlGlass(.clear.interactive(), in: Circle())
        .accessibilityLabel(showsDetail ? Text("Back to Executive Briefing") : Text("Back to Dashboard"))
        .accessibilityIdentifier("duo.briefing.back")
    }
}
#endif

// MARK: - Shared dashboard and iPhone sheet briefing
struct DuoInlineBriefingView: View {
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var vm: AppViewModel
    @Bindable var store: DuoBriefingStore
    let isActive: Bool
    let onShowDuoDetail: (DuoBriefingDetail) -> Void
    let onOpenResource: (PortfolioObligation) -> Void
    let onOpenHealthResource: (ResourceKind, UUID) -> Void
    let onExploreConnections: () -> Void
    var expansion: Binding<Bool>? = nil
    @State private var activeHUD: BriefingReceiptHUD?
    @State private var showingReminders = false
    @State private var selectedRecurringReview: RecurringSuggestionReview?
    @State private var queuedRecurringReview: RecurringSuggestionReview?
    @State private var ignoredDataIssueIDs = OwnerHealthDataIssueStore.load()
    @State private var pendingNavigation: (() -> Void)?

    private struct RefreshID: Hashable {
        let key: DuoBriefingKey
        let active: Bool
        let retry: Int
    }

    private var scopes: [OwnerBriefingScope] {
        let available = ExecutiveBriefingLayout.visibleScopes(companies: appState.companies)
        return [.personal, .business].filter(available.contains)
    }

    private func key(at date: Date) -> DuoBriefingKey {
        DuoBriefingKey(
            userID: appState.portfolioUserID, revision: appState.searchRevision,
            privacyRevision: appState.resourceShares.hashValue,
            scope: store.scope, month: store.month,
            minute: Int(date.timeIntervalSince1970 / 60),
            ignoredDataIssueIDs: ignoredDataIssueIDs
        )
    }

    private var visibleReport: DuoBriefingReport? {
        guard let report = store.report, key(at: report.generatedAt).canKeepVisible(report.key) else { return nil }
        return report
    }

    private var compactPage: Bool { layout.isStandardIPhone || layout.usesClosedStyleLayout }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let requested = key(at: context.date)
            let active = isActive && scenePhase == .active && appState.hasLoadedPortfolio
            ScrollView(.vertical) {
                VStack(spacing: 8) {
                    if let report = visibleReport {
                        ExecutiveBriefingReceipt(
                            fillsCompactPage: compactPage,
                            snapshot: report.snapshot, health: report.health, notices: report.notices,
                            selectedScope: $store.scope, financialMonth: $store.month,
                            visibleScopes: scopes, now: report.generatedAt,
                            onShowTransactions: {
                                if layout.usesV3Appearance { onShowDuoDetail(.transactions) }
                                else { activeHUD = .transactions }
                            },
                            onShowCategories: {
                                if layout.usesV3Appearance { onShowDuoDetail(.categories) }
                                else { activeHUD = .categories }
                            },
                            onShowAccounts: {
                                if layout.usesV3Appearance { onShowDuoDetail(.assets(nil, nil)) }
                                else { activeHUD = .accounts }
                            },
                            onShowIncome: { onShowDuoDetail(.income($0, $1)) },
                            onShowDebt: { onShowDuoDetail(.debt) },
                            onShowAsset: { kind, currency in onShowDuoDetail(.assets(kind, currency)) },
                            onShowReview: { activeHUD = .review },
                            onShowReminders: { showingReminders = true },
                            onExploreConnections: onExploreConnections,
                            onOpenResource: onOpenHealthResource,
                            onOpenUrgent: openUrgent,
                            preparedReport: report, expansion: expansion
                        )
                        .environment(\.dashboardBriefingAppearance, layout.usesV3Appearance ? .duo : .receipt)
                        .modifier(DuoReceiptReveal(store: store))
                        if store.isRefreshing {
                            Text("Updating saved records…")
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                    } else {
                        DuoBriefingPlaceholder(
                            message: store.preparationError ?? "Preparing your brief…",
                            isLoading: store.preparationError == nil,
                            animate: isActive,
                            actionTitle: "Try Again",
                            action: { store.retryRevision += 1 }, expansion: expansion
                        )
                    }
                }
                .frame(maxWidth: expansion == nil && !compactPage ? 560 : .infinity)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, compactPage ? 0 : (expansion == nil ? 20 : 4))
                .padding(.top, 4)
                .padding(.bottom, 20)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .accessibilityIdentifier("duo.executiveBriefing")
            .task(id: RefreshID(key: requested, active: active, retry: store.retryRevision)) {
                guard active else { store.suspend(); return }
                do {
                    // Coalesce a batch of existing portfolio-loader publications.
                    // Cached content is not hidden or held back for this delay.
                    if store.report?.key != requested {
                        try await Task.sleep(for: .milliseconds(100))
                    }
                    try Task.checkCancellation()
                    guard key(at: context.date) == requested else { return }
                    let input = SearchIndexSnapshot(appState)
                    await store.prepare(input: input, key: requested, now: context.date)
                } catch is CancellationError {
                    // A fold, navigation, backgrounding or newer revision won.
                } catch {}
            }
        }
        .onDisappear { store.suspend() }
        .onChange(of: appState.companies, initial: true) { _, _ in
            if !scopes.contains(store.scope) { store.scope = scopes.first ?? .personal }
        }
        .sheet(item: $activeHUD, onDismiss: finishHUD) { hud in
            if let report = visibleReport {
                switch hud {
                case .transactions:
                    BriefingTransactionsReceipt(snapshot: report.snapshot, month: store.month, now: report.generatedAt)
                case .categories:
                    BriefingSpendingCategoriesReceipt(summaries: report.financials, month: store.month)
                case .accounts:
                    BriefingAccountsReceipt(snapshot: report.snapshot) { kind, id in
                        pendingNavigation = { onOpenHealthResource(kind, id) }
                        activeHUD = nil
                    }
                case .review:
                    BriefingReviewReceipt(
                        health: report.health,
                        onOpen: { issue in
                            pendingNavigation = { onOpenHealthResource(issue.resourceType, issue.resourceID) }
                            activeHUD = nil
                        },
                        onIgnore: { issue in
                            ignoredDataIssueIDs.insert(issue.id)
                            OwnerHealthDataIssueStore.save(ignoredDataIssueIDs)
                        },
                        onReviewRecurring: { suggestions in
                            queuedRecurringReview = RecurringSuggestionReview(suggestions: suggestions)
                            activeHUD = nil
                        }
                    )
                }
            }
        }
        .sheet(isPresented: $showingReminders, onDismiss: finishPendingNavigation) {
            OwnerBriefingView(scope: store.scope) { obligation in
                pendingNavigation = { onOpenResource(obligation) }
                showingReminders = false
            }
        }
        .sheet(item: $selectedRecurringReview) { review in
            DetectedSubscriptionsSheet(
                detected: review.suggestions, cardId: nil,
                cardName: "\(store.scope.rawValue.lowercased()) accounts", companyId: nil,
                vm: vm, onDismissAll: { selectedRecurringReview = nil }
            )
            .environment(appState)
        }
    }

    private func finishHUD() {
        if let review = queuedRecurringReview {
            queuedRecurringReview = nil
            selectedRecurringReview = review
        } else { finishPendingNavigation() }
    }

    private func finishPendingNavigation() {
        let action = pendingNavigation
        pendingNavigation = nil
        action?()
    }

    private func openUrgent(_ notice: ExecutiveUrgentNotice) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let obligation = notice.obligation { onOpenResource(obligation) }
        else { onOpenHealthResource(notice.sourceType, notice.sourceID) }
    }
}

private struct DuoReceiptReveal: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let store: DuoBriefingStore
    @State private var reveal: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // A reveal mask, not animated receipt height or per-row insertion.
            .mask(alignment: .top) {
                Rectangle().scaleEffect(x: 1, y: reveal, anchor: .top)
            }
            .task {
                guard !store.hasRevealedReceipt else { reveal = 1; return }
                store.hasRevealedReceipt = true
                if reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled {
                    reveal = 1
                } else {
                    withAnimation(.easeOut(duration: 0.45)) { reveal = 1 }
                }
            }
            .onChange(of: reduceMotion) { _, reduced in
                if reduced { reveal = 1 }
            }
    }
}

private struct DuoBriefingExpansionButton: View {
    @Binding var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
                expanded.toggle()
            }
        } label: {
            Image(systemName: expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 16, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "Collapse executive briefing" : "Expand executive briefing")
    }
}

struct DuoBriefingPlaceholder: View {
    @Environment(MiloomDuoLayoutState.self) private var layout
    private var appearance: DashboardBriefingAppearance { layout.usesV3Appearance ? .duo : .receipt }
    let message: String
    var isLoading = false
    var animate = true
    var actionTitle = "Open Executive Briefing"
    let action: () -> Void
    var expansion: Binding<Bool>? = nil

    var body: some View {
        VStack(spacing: 16) {
            Text("EXECUTIVE BRIEFING")
                .font(.system(.headline, design: appearance.fontDesign).weight(.bold))
            Divider()
            if isLoading { ReportLoadingArtwork(active: animate) }
            Text(message)
                .font(.system(.callout, design: appearance.fontDesign))
                .multilineTextAlignment(.center)
            if !isLoading {
                Button(actionTitle, action: action)
                    .font(.system(.callout, design: appearance.fontDesign).weight(.semibold))
                    .tint(appearance.gold)
            }
        }
        .foregroundStyle(appearance.ink)
        .padding(22)
        .frame(maxWidth: .infinity, minHeight: 220)
        .background(appearance.paper)
        .clipShape(appearance.panelShape)
        .overlay(alignment: .topTrailing) {
            if let expansion {
                DuoBriefingExpansionButton(expanded: expansion)
                    .foregroundStyle(appearance.ink)
            }
        }
        .padding(.horizontal, expansion == nil ? 20 : 4)
        .padding(.top, 4)
    }
}

/// Child ordering never changes. The same List and receipt move between their
/// frames on rotation; neither navigation nor scroll state is rebuilt.
private struct DuoDashboardPanelLayout: Layout {
    let expanded: Bool
    let briefingFillsPage: Bool
    let division: CGRect?
    let footerControlCenterY: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 4 else { return }
        let panels = DuoDashboardPanelFrames.resolve(size: bounds.size, expanded: expanded, division: division)
        let chromeWidth = expanded && bounds.width >= bounds.height ? panels.cards.width : bounds.width
        let measurement = ProposedViewSize(width: chromeWidth, height: nil)
        let frames = DuoDashboardChromeFrames.resolve(
            size: bounds.size, expanded: expanded, division: division,
            headerHeight: subviews[2].sizeThatFits(measurement).height,
            footerHeight: subviews[3].sizeThatFits(measurement).height,
            footerControlCenterY: footerControlCenterY
        )
        let ordered = [frames.cards, briefingFillsPage ? CGRect(origin: .zero, size: bounds.size) : frames.receipt, frames.header, frames.footer]
        for (index, subview) in subviews.enumerated() where index < ordered.count {
            let frame = ordered[index].offsetBy(dx: bounds.minX, dy: bounds.minY)
            subview.place(at: frame.origin, anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }
}

#if compiler(>=6.4)
@available(iOS 27.1, *)
struct DuoDashboardPanels<Cards: View, Receipt: View, Header: View, Footer: View>: View {
    let expanded: Bool
    let briefingFillsPage: Bool
    let bottomControlCenterY: CGFloat?
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(\.duoFloatingFooterHeight) private var enclosingFooterHeight
    @State private var footerHeight: CGFloat = 0
    let cards: (Bool) -> Cards
    let receipt: () -> Receipt
    let header: () -> Header
    let footer: () -> Footer

    init(expanded: Bool, briefingFillsPage: Bool, bottomControlCenterY: CGFloat?,
         @ViewBuilder cards: @escaping (Bool) -> Cards, @ViewBuilder receipt: @escaping () -> Receipt,
         @ViewBuilder header: @escaping () -> Header, @ViewBuilder footer: @escaping () -> Footer) {
        self.expanded = expanded
        self.briefingFillsPage = briefingFillsPage
        self.bottomControlCenterY = bottomControlCenterY
        self.cards = cards
        self.receipt = receipt
        self.header = header
        self.footer = footer
    }

    var body: some View {
        GeometryReader { geometry in
            let portrait = geometry.size.height > geometry.size.width
            let region = geometry.reservedRegions(kind: .division).first {
                portrait ? $0.frame.width > $0.frame.height : $0.frame.height > $0.frame.width
            }
            let division = region.map {
                CGRect(
                    x: $0.frame.minX - $0.margins.leading,
                    y: $0.frame.minY - $0.margins.top,
                    width: $0.frame.width + $0.margins.leading + $0.margins.trailing,
                    height: $0.frame.height + $0.margins.top + $0.margins.bottom
                )
            }
            let landscape = expanded && !portrait
            let localBottomControlCenterY = bottomControlCenterY.map { $0 - geometry.frame(in: .global).minY }
            let fullPage = landscape && briefingFillsPage
            // The toolbar narrows the content proposal. Center the briefing against the full display.
            let screenCenter = layout.expandedWindowWidth / 2 - geometry.frame(in: .global).minX
            let dashboardDivision = landscape && screenCenter > 0 && screenCenter < geometry.size.width
                ? CGRect(x: screenCenter, y: 0, width: 12, height: geometry.size.height)
                : division
            DuoDashboardPanelLayout(expanded: expanded, briefingFillsPage: fullPage, division: dashboardDivision,
                                    footerControlCenterY: landscape ? localBottomControlCenterY : nil) {
                ZStack {
                    if !fullPage {
                        cards(expanded)
                            .contentMargins(.bottom, landscape ? footerHeight : enclosingFooterHeight, for: .scrollContent)
                    }
                }
                .clipped()
                ZStack {
                    if expanded { receipt() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .accessibilityIdentifier("duo.receiptPanel")
                ZStack {
                    if landscape && !fullPage { header() }
                }
                .frame(height: landscape ? nil : 0)
                ZStack {
                    if landscape && !fullPage {
                        footer().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
                    }
                }
                .frame(height: landscape ? nil : 0)
            }
        }
    }
}
#endif
