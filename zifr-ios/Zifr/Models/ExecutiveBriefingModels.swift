import Foundation
import Observation

/// Read-only inputs; the live AppState never crosses into the report actor.
protocol ExecutiveBriefingData {
    var companies: [Company] { get }
    var subscriptions: [Subscription] { get }
    var institutions: [Institution] { get }
    var cards: [FinancialCard] { get }
    var loans: [Loan] { get }
    var documents: [CompanyDocument] { get }
    var transactions: [Transaction] { get }
    var transactionOverrides: [TransactionOverride] { get }
    var transactionCategoryRules: [TransactionCategoryRule] { get }
    var localCompanyOverrides: [String: UUID] { get }
    var plaidItems: [PlaidItemSummary] { get }
    var resourceShares: [ResourceShare] { get }
    var openObligations: [PortfolioObligation] { get }
    var transactionsForAnalysis: [Transaction] { get }
    var hasLoadedPortfolio: Bool { get }
    var portfolioLoadIssue: String? { get }
}

extension AppState: ExecutiveBriefingData {}

extension SearchIndexSnapshot: ExecutiveBriefingData {
    var openObligations: [PortfolioObligation] {
        OwnerBriefingPresentation.activeObligations(in: obligations)
    }

    var transactionsForAnalysis: [Transaction] {
        let ignored = Set(transactionOverrides.filter { $0.flowOverride == .ignored }.map(\.transactionId))
        return transactions.filter { !ignored.contains($0.id) }
    }
}

enum ExecutiveBriefingSection: String, Hashable {
    case financial = "Financial"
    case services = "Services"
    case vault = "Vault"
}

/// Card-only values; the existing breakdown projections and saved records stay unchanged.
struct ExecutiveCardMetrics {
    let bankCash: [String: Double]
    let scheduledCosts: [String: Double]
    let upcoming: UpcomingCoverageProjection
    let scheduleIncompleteCount: Int
    let hasStaleBankData: Bool
    let expiredDocuments: [CompanyDocument]
    let expiringDocuments: [CompanyDocument]
    let datedDocumentCount: Int

    init(snapshot: ExecutiveBriefingSnapshot, now: Date, calendar: Calendar = .current) {
        bankCash = snapshot.institutions.flatMap(\.accounts).filter {
            ["checking", "savings"].contains($0.type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                && ExecutiveBriefingSnapshot.isActive($0.status)
        }.reduce(into: [:]) { result, account in
            result[ExecutiveBriefingSnapshot.currency(account.currency), default: 0] += account.balance
        }

        // The shared scheduler supports monthly/yearly recurrence. Do not guess dates for
        // other cycles or change their behavior elsewhere in the app.
        let active = snapshot.subscriptions.filter { ExecutiveBriefingSnapshot.isActive($0.status) }
        var unsupported = 0
        let schedulable = active.compactMap { original -> Subscription? in
            var service = original
            service.status = "Active"
            switch service.billingCycle.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "monthly": service.billingCycle = "Monthly"
            case "yearly", "annual", "annually": service.billingCycle = "Yearly"
            default:
                unsupported += 1 + service.subServices.filter { $0.status == .active }.count
                return nil
            }
            return service
        }
        // The shared window is inclusive: today through day six is seven calendar days.
        upcoming = UpcomingCoverageEngine.project(subscriptions: schedulable,
            institutions: snapshot.institutions, cards: snapshot.cards, plaidItems: snapshot.plaidItems,
            now: now, days: 6, calendar: calendar)
        scheduledCosts = upcoming.groups.reduce(into: [:]) { result, group in
            result[group.currency, default: 0] += group.totalDue
        }
        scheduleIncompleteCount = upcoming.unscheduledCount + unsupported

        let today = calendar.startOfDay(for: now)
        let staleBefore = calendar.date(byAdding: .day, value: -7, to: today) ?? today
        hasStaleBankData = snapshot.oldestSync.map { $0 < staleBefore } ?? false
        let lastDay = calendar.date(byAdding: .day, value: 60, to: today) ?? today
        datedDocumentCount = snapshot.documents.filter { $0.expiresAt != nil }.count
        expiredDocuments = snapshot.documents.filter {
            $0.expiresAt.map { calendar.startOfDay(for: $0) < today } ?? false
        }
        expiringDocuments = snapshot.documents.filter {
            guard let expiry = $0.expiresAt.map({ calendar.startOfDay(for: $0) }) else { return false }
            return expiry >= today && expiry <= lastDay
        }
    }

    func coverageNote(for snapshot: ExecutiveBriefingSnapshot) -> String? {
        if !snapshot.isLoaded { return "Loading tracked records" }
        if snapshot.loadIssue { return "Some data unavailable · totals incomplete" }
        if snapshot.connectionIssueCount > 0 { return "Bank connection issue · totals may be incomplete" }
        if hasStaleBankData { return "Bank balances out of date · review updates" }
        if snapshot.unknownBillingCount > 0 || scheduleIncompleteCount > 0 {
            return "Service estimates incomplete · review dates and cycles"
        }
        if snapshot.companies.isEmpty { return "No profiles added" }
        if snapshot.institutions.isEmpty && snapshot.subscriptions.isEmpty && snapshot.documents.isEmpty {
            return "No records added"
        }
        return nil
    }
}

/// A read-only projection. Resource ownership, persisted totals, and connection records are never mutated.
struct ExecutiveBriefingSnapshot {
    let scope: OwnerBriefingScope
    let companies: [Company]
    let subscriptions: [Subscription]
    let institutions: [Institution]
    let cards: [FinancialCard]
    let loans: [Loan]
    let documents: [CompanyDocument]
    let records: [ResolvedTransaction]
    let financials: [ExecutiveCurrencySummary]
    let recurringCosts: [String: Double]
    let unknownBillingCount: Int
    let activeSubscriptionCount: Int
    let activeBillCount: Int
    let supplementalCount: Int
    let connectionIssueCount: Int
    let oldestSync: Date?
    let isLoaded: Bool
    let loadIssue: Bool
    let unassignedTransactionCount: Int
    let upcomingCoverage: UpcomingCoverageProjection
    let plaidItems: [PlaidItemSummary]

    init(appState: some ExecutiveBriefingData, scope: OwnerBriefingScope, companyID: UUID? = nil,
         now: Date = Date(), classifyDuoCredits: Bool = false) {
        self.scope = scope
        companies = appState.companies.filter { scope.includes($0) && (companyID == nil || $0.id == companyID) }
        let ids = Set(companies.map(\.id))
        func includes(_ id: UUID, _ owner: UUID) -> Bool {
            ids.contains(appState.localCompanyOverrides[id.uuidString] ?? owner)
        }
        subscriptions = appState.subscriptions.filter { includes($0.id, $0.companyId) }
        institutions = appState.institutions.filter { includes($0.id, $0.companyId) }
        cards = appState.cards.filter { includes($0.id, $0.companyId) }
        loans = appState.loans.filter { includes($0.id, $0.companyId) }
        documents = appState.documents.filter { includes($0.id, $0.companyId) }
        let active = subscriptions.filter { Self.isActive($0.status) }
        activeSubscriptionCount = active.filter { $0.resolvedServiceType == .subscription }.count
        activeBillCount = active.filter { $0.resolvedServiceType == .bill }.count
        supplementalCount = active.flatMap(\.subServices).filter { $0.status == .active }.count
        var costs: [String: Double] = [:]
        var unknown = 0
        for service in active {
            let currency = Self.currency(service.currency)
            if let monthly = Self.monthlyCost(service) {
                costs[currency, default: 0] += monthly
            } else {
                unknown += 1
            }
            for addon in service.subServices where addon.status == .active {
                costs[currency, default: 0] += addon.billingCycle == .yearly ? addon.cost / 12 : addon.cost
            }
        }
        recurringCosts = costs
        unknownBillingCount = unknown
        // Resolve with existing classification and override rules, then apply local resource moves.
        let resolved = TransactionIntelligence.resolveAll(
            appState.transactions, companies: appState.companies,
            institutions: appState.institutions, cards: appState.cards,
            overrides: appState.transactionOverrides,
            categoryRules: appState.transactionCategoryRules
        ).map { record -> ResolvedTransaction in
            var owner = record.companyId
            if let card = appState.cards.first(where: { $0.id.uuidString == record.accountId || $0.plaidAccountId == record.accountId }),
               owner == card.companyId || owner == nil {
                owner = appState.localCompanyOverrides[card.id.uuidString] ?? owner
            } else if let bank = appState.institutions.first(where: {
                $0.id == record.transaction.institutionId || $0.accounts.contains { $0.id == record.accountId || $0.plaidAccountId == record.accountId }
            }), owner == bank.companyId || owner == nil {
                owner = appState.localCompanyOverrides[bank.id.uuidString] ?? owner
            }
            return ResolvedTransaction(transaction: record.transaction, companyId: owner,
                companyName: appState.companies.first { $0.id == owner }?.name ?? "Unassigned",
                accountName: record.accountName, institutionName: record.institutionName,
                override: record.override, categoryRule: record.categoryRule)
        }
        unassignedTransactionCount = resolved.filter { $0.companyId == nil }.count
        let scoped = resolved.filter { $0.companyId.map(ids.contains) ?? false }
        records = classifyDuoCredits ? DuoCreditClassifier.classify(scoped) : scoped
        financials = Self.financials(records: records, now: now)
        let bankIDs = Set(institutions.map(\.id))
        let brokenIDs = Set(institutions.filter(\.isDisconnected).map(\.id))
        let items = appState.plaidItems.filter { item in
            item.institutionId.map(bankIDs.contains) ?? ids.contains(item.companyId)
        }
        plaidItems = items
        upcomingCoverage = UpcomingCoverageEngine.project(
            subscriptions: subscriptions,
            institutions: institutions,
            cards: cards,
            plaidItems: items,
            now: now
        )
        connectionIssueCount = brokenIDs.union(items.filter(\.requiresReconnect).compactMap(\.institutionId)).count
            + items.filter { $0.requiresReconnect && $0.institutionId == nil }.count
        let syncDates = institutions.compactMap(\.lastSyncedAt) + items.compactMap(\.lastSyncedAt)
        oldestSync = syncDates.min()
        isLoaded = appState.hasLoadedPortfolio
        loadIssue = appState.portfolioLoadIssue != nil
    }

    static func companyID(for obligation: PortfolioObligation, in state: some ExecutiveBriefingData) -> UUID? {
        if let override = state.localCompanyOverrides[obligation.sourceId.uuidString] { return override }
        switch obligation.sourceType {
        case .company: return obligation.sourceId
        case .institution: return state.institutions.first { $0.id == obligation.sourceId }?.companyId ?? obligation.companyId
        case .subscription: return state.subscriptions.first { $0.id == obligation.sourceId }?.companyId ?? obligation.companyId
        case .card: return state.cards.first { $0.id == obligation.sourceId }?.companyId ?? obligation.companyId
        case .loan: return state.loans.first { $0.id == obligation.sourceId }?.companyId ?? obligation.companyId
        case .document: return state.documents.first { $0.id == obligation.sourceId }?.companyId ?? obligation.companyId
        case .collaborator: return obligation.companyId
        }
    }

    static func isActive(_ status: String) -> Bool {
        status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "active"
    }

    static func currency(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return trimmed.isEmpty ? "Unknown currency" : trimmed
    }

    /// Base cost only. Supplemental services are added exactly once by the projection.
    static func monthlyCost(_ service: Subscription) -> Double? {
        if service.isFree { return 0 }
        switch service.billingCycle.lowercased() {
        case "monthly": return service.cost
        case "yearly", "annual", "annually": return service.cost / 12
        case "weekly": return service.cost * 52 / 12
        case "quarterly": return service.cost / 3
        default: return nil
        }
    }

    static func financials(
        records: [ResolvedTransaction],
        now: Date,
        month: CashFlowMonth? = nil
    ) -> [ExecutiveCurrencySummary] {
        let selectedMonth = month ?? CashFlowMonth(containing: now)
        return Dictionary(grouping: records, by: { currency($0.transaction.currency) }).map { code, values in
            let insight = CashFlowInsightEngine.analyze(records: values, month: selectedMonth, anchorDate: now)
            let incomeOnly = values.filter { TransactionIntelligence.effectiveFlow(for: $0) == .income }
            let refundsOnly = values.filter { TransactionIntelligence.effectiveFlow(for: $0) == .refund }
            return ExecutiveCurrencySummary(currency: code, insight: insight,
                income: CashFlowInsightEngine.analyze(records: incomeOnly, month: selectedMonth, anchorDate: now).current.moneyIn,
                refunds: CashFlowInsightEngine.analyze(records: refundsOnly, month: selectedMonth, anchorDate: now).current.moneyIn)
        }.sorted { $0.currency < $1.currency }
    }

    var coverage: String {
        if !isLoaded { return "Waiting for portfolio data" }
        if loadIssue { return "Some portfolio data is unavailable" }
        if companies.isEmpty { return "No \(scope == .business ? "business entities" : "personal profiles") added" }
        if connectionIssueCount > 0 { return "\(connectionIssueCount) bank connection\(connectionIssueCount == 1 ? " needs" : "s need") attention · totals may be incomplete" }
        if records.isEmpty { return "No transaction history available" }
        if let oldestSync {
            return "Oldest bank update \(oldestSync.formatted(date: .abbreviated, time: .shortened))"
        }
        return "Based on available records · bank sync time unavailable"
    }

    var balances: [String: Double] {
        institutions.flatMap(\.accounts).reduce(into: [:]) { result, account in
            result[Self.currency(account.currency), default: 0] += account.balance
        }
    }
}

enum UpcomingCoverageStatus: String {
    case covered
    case atRisk
    case unknown
}

struct UpcomingCoverageCharge: Identifiable {
    let id: String
    let name: String
    let dueAt: Date
    let amount: Double
    let currency: String
    let isSupplemental: Bool
}

struct UpcomingCoverageGroup: Identifiable {
    let id: String
    let sourceName: String
    let sourceDetail: String
    let currency: String
    let charges: [UpcomingCoverageCharge]
    let availableAmount: Double?
    let availableLabel: String
    let status: UpcomingCoverageStatus
    let reason: String?
    let paymentRoutes: [String]
    var fundingRoute: NotificationRoute? = nil
    var balanceSyncedAt: Date? = nil

    var totalDue: Double { charges.reduce(0) { $0 + $1.amount } }
    var difference: Double? { availableAmount.map { $0 - totalDue } }
}

enum InboxCoverageEstimate {
    case likelyCovered
    case tight
    case likelyShort(Double)
    case unknown
}

struct InboxSubscriptionFunding {
    var amount: Double? = nil
    var group: UpcomingCoverageGroup? = nil
    var paymentRoute: String? = nil
    var matchesAlertSchedule = false
    var hasReliableBalance = false
    let reason: String?

    var estimate: InboxCoverageEstimate {
        guard reason == nil, let group, group.status != .unknown,
              let remaining = group.difference, remaining.isFinite else { return .unknown }
        if remaining < 0 { return .likelyShort(-remaining) }

        // Less than 10% of the scheduled total leaves little room for variation.
        return remaining < group.totalDue * 0.10 ? .tight : .likelyCovered
    }
}

struct UpcomingCoverageProjection {
    let days: Int
    let groups: [UpcomingCoverageGroup]
    let unscheduledCount: Int

    var chargeCount: Int { groups.reduce(0) { $0 + $1.charges.count } }
    var atRiskCount: Int { groups.filter { $0.status == .atRisk }.count }
    var unknownCount: Int { groups.filter { $0.status == .unknown }.count }
}

/// Cross-references scheduled recurring charges with their existing saved payment-source links.
/// This is a read-only estimate and never changes a subscription, account, card, or connection.
enum UpcomingCoverageEngine {
    static func isBankBalanceStale(lastSyncedAt: Date, now: Date, calendar: Calendar) -> Bool {
        guard let cutoff = calendar.date(byAdding: .day, value: -7, to: now) else { return false }
        return lastSyncedAt < cutoff
    }

    private struct ResolvedCharge {
        let key: String
        let sourceName: String
        let sourceDetail: String
        let availableAmount: Double?
        let availableLabel: String
        let unknownReason: String?
        let paymentRoute: String?
        let charge: UpcomingCoverageCharge
        var fundingRoute: NotificationRoute? = nil
        var balanceSyncedAt: Date? = nil
    }

    static func project(
        subscriptions: [Subscription],
        institutions: [Institution],
        cards: [FinancialCard],
        plaidItems: [PlaidItemSummary],
        now: Date = Date(),
        days: Int = 30,
        calendar: Calendar = .current
    ) -> UpcomingCoverageProjection {
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: days, to: start) ?? start
        var resolved: [ResolvedCharge] = []
        var unscheduled = 0

        for original in subscriptions where ExecutiveBriefingSnapshot.isActive(original.status) {
            let service = SubscriptionRenewalScheduler.normalized(original, now: now, calendar: calendar)
            let currency = ExecutiveBriefingSnapshot.currency(service.currency)

            if let dueAt = service.nextRenewalAt {
                if isWithin(dueAt, start: start, end: end, calendar: calendar) {
                    let charge = UpcomingCoverageCharge(
                        id: "service:\(service.id)", name: service.name, dueAt: dueAt,
                        amount: max(0, service.isFree ? 0 : service.cost), currency: currency,
                        isSupplemental: false
                    )
                    resolved.append(resolve(
                        charge, paymentMethod: service.paymentMethod,
                        paymentMethodID: service.paymentMethodId, plaidAccountID: service.plaidAccountId,
                        institutions: institutions, cards: cards, plaidItems: plaidItems, now: now,
                        calendar: calendar
                    ))
                }
            } else {
                unscheduled += 1
            }

            for addon in service.subServices where addon.status == .active {
                guard let dueAt = addon.renewsOn else {
                    unscheduled += 1
                    continue
                }
                guard isWithin(dueAt, start: start, end: end, calendar: calendar) else { continue }
                let addonMethod = addon.paymentMethod.trimmingCharacters(in: .whitespacesAndNewlines)
                let charge = UpcomingCoverageCharge(
                    id: "service:\(service.id):addon:\(addon.id)", name: addon.name, dueAt: dueAt,
                    amount: max(0, addon.cost), currency: currency, isSupplemental: true
                )
                resolved.append(resolve(
                    charge,
                    paymentMethod: addonMethod.isEmpty ? service.paymentMethod : addonMethod,
                    paymentMethodID: addon.paymentMethodId ?? service.paymentMethodId,
                    plaidAccountID: addon.paymentMethodId == nil && addonMethod.isEmpty ? service.plaidAccountId : nil,
                    institutions: institutions, cards: cards, plaidItems: plaidItems, now: now,
                    calendar: calendar
                ))
            }
        }

        let groups = Dictionary(grouping: resolved, by: \.key).values.map { values -> UpcomingCoverageGroup in
            let first = values[0]
            let charges = values.map(\.charge).sorted { $0.dueAt < $1.dueAt }
            let total = charges.reduce(0) { $0 + $1.amount }
            let status: UpcomingCoverageStatus
            if first.unknownReason != nil || first.availableAmount == nil {
                status = .unknown
            } else if (first.availableAmount ?? 0) >= total {
                status = .covered
            } else {
                status = .atRisk
            }
            return UpcomingCoverageGroup(
                id: first.key, sourceName: first.sourceName, sourceDetail: first.sourceDetail,
                currency: first.charge.currency, charges: charges,
                availableAmount: first.availableAmount, availableLabel: first.availableLabel,
                status: status, reason: first.unknownReason,
                paymentRoutes: Array(Set(values.compactMap(\.paymentRoute))).sorted(),
                fundingRoute: first.fundingRoute, balanceSyncedAt: first.balanceSyncedAt
            )
        }.sorted {
            if $0.status != $1.status {
                let rank: [UpcomingCoverageStatus: Int] = [.atRisk: 0, .unknown: 1, .covered: 2]
                return rank[$0.status, default: 3] < rank[$1.status, default: 3]
            }
            return ($0.charges.first?.dueAt ?? .distantFuture) < ($1.charges.first?.dueAt ?? .distantFuture)
        }

        return UpcomingCoverageProjection(days: days, groups: groups, unscheduledCount: unscheduled)
    }

    static func inboxFunding(
        subscription: Subscription,
        payment: InboxScheduledPayment,
        subscriptions: [Subscription],
        institutions: [Institution],
        cards: [FinancialCard],
        plaidItems: [PlaidItemSummary],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> InboxSubscriptionFunding {
        let days = payment.daysUntil(from: now, calendar: calendar)
        let savedAmount = subscription.isFree ? 0 : subscription.cost
        let amount = savedAmount.isFinite && savedAmount >= 0 ? savedAmount : nil
        let active = ExecutiveBriefingSnapshot.isActive(subscription.status)
        let sameDay = [subscription.renewalBeforeLocalNormalization, subscription.nextRenewalAt]
            .compactMap { $0 }
            .contains { payment.matchesServerDay($0, timeZone: calendar.timeZone) }
        let matchesAlertSchedule = days >= 0 && active && sameDay
        let scheduleReason: String?
        if days < 0 {
            scheduleReason = "This alert’s scheduled date has passed."
        } else if !active {
            scheduleReason = "This subscription is currently inactive."
        } else {
            scheduleReason = nil
        }

        var target = subscription
        target.nextRenewalAt = payment.date
        let chargeID = "service:\(target.id)"
        let openCharge = UpcomingCoverageCharge(
            id: chargeID, name: target.name, dueAt: payment.date, amount: amount ?? 0,
            currency: ExecutiveBriefingSnapshot.currency(target.currency), isSupplemental: false
        )
        let paymentLabel = target.paymentMethod?.trimmingCharacters(in: .whitespacesAndNewlines)
        var plaidID = target.plaidAccountId.flatMap { $0.isEmpty ? nil : $0 }

        if target.paymentMethodId == nil, plaidID == nil, let paymentLabel, !paymentLabel.isEmpty {
            let cardMatches = cards.filter { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(paymentLabel) == .orderedSame }.count
            let accountMatches = institutions.flatMap(\.accounts).filter {
                ($0.name.isEmpty ? $0.type : $0.name)
                    .trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(paymentLabel) == .orderedSame
            }.count
            if cardMatches + accountMatches > 1 {
                return .init(amount: amount, matchesAlertSchedule: matchesAlertSchedule, reason: "More than one account matches the saved payment name. Choose the payment account in the subscription.")
            }
        }

        if let savedID = target.paymentMethodId, let linkedID = plaidID {
            let saved = resolve(openCharge, paymentMethod: paymentLabel, paymentMethodID: savedID, plaidAccountID: nil,
                                institutions: institutions, cards: cards, plaidItems: plaidItems, now: now, calendar: calendar)
            let linked = resolve(openCharge, paymentMethod: nil, paymentMethodID: nil, plaidAccountID: linkedID,
                                  institutions: institutions, cards: cards, plaidItems: plaidItems, now: now, calendar: calendar)
            if saved.key != linked.key {
                // An explicit picker selection can retain an older Plaid
                // account ID. Use it only when its displayed name confirms it.
                let savedName = (saved.paymentRoute ?? saved.sourceName).components(separatedBy: " •").first
                guard saved.fundingRoute != nil,
                      let paymentLabel, savedName?.caseInsensitiveCompare(paymentLabel) == .orderedSame else {
                    return .init(amount: amount, matchesAlertSchedule: matchesAlertSchedule,
                                 reason: "The saved payment sources disagree. Review the payment account in the subscription.")
                }
                target.plaidAccountId = nil
                plaidID = nil
            }
        }

        let selected = resolve(openCharge, paymentMethod: paymentLabel, paymentMethodID: target.paymentMethodId,
                               plaidAccountID: plaidID, institutions: institutions, cards: cards, plaidItems: plaidItems,
                               now: now, calendar: calendar)
        let balanceReason: String? = selected.unknownReason ?? (
            selected.balanceSyncedAt == nil || selected.availableAmount?.isFinite != true
                || ["Current balance", "Recorded balance"].contains(selected.availableLabel)
            ? "A synced available balance is unavailable for this payment account." : nil
        )

        // Always provide the current payment source and independent balance facts.
        // A mismatched alert date only prevents a coverage estimate for that alert.
        let savedSource = UpcomingCoverageGroup(
            id: selected.key, sourceName: selected.sourceName, sourceDetail: selected.sourceDetail,
            currency: openCharge.currency, charges: [], availableAmount: selected.availableAmount,
            availableLabel: selected.availableLabel, status: .unknown, reason: balanceReason,
            paymentRoutes: [], fundingRoute: selected.fundingRoute, balanceSyncedAt: selected.balanceSyncedAt
        )
        let reason = scheduleReason ?? (amount == nil ? "The saved charge amount is unavailable." : balanceReason)
        if let reason {
            return .init(amount: amount, group: savedSource, paymentRoute: selected.paymentRoute,
                         matchesAlertSchedule: matchesAlertSchedule, hasReliableBalance: balanceReason == nil, reason: reason)
        }

        let projection = project(
            subscriptions: subscriptions.filter { $0.id != target.id } + [target],
            institutions: institutions, cards: cards, plaidItems: plaidItems,
            now: now, days: days, calendar: calendar
        )
        let group = projection.groups.first { $0.charges.contains { $0.id == chargeID } }
        return .init(amount: amount, group: group ?? savedSource, paymentRoute: selected.paymentRoute,
                     matchesAlertSchedule: matchesAlertSchedule, hasReliableBalance: true,
                     reason: group == nil ? "Coverage is unavailable for this schedule." : nil)
    }

    private static func resolve(
        _ charge: UpcomingCoverageCharge,
        paymentMethod: String?,
        paymentMethodID: UUID?,
        plaidAccountID: String?,
        institutions: [Institution],
        cards: [FinancialCard],
        plaidItems: [PlaidItemSummary],
        now: Date,
        calendar: Calendar
    ) -> ResolvedCharge {
        if let card = PaymentSourceResolver.card(
            paymentMethod: paymentMethod, paymentMethodId: paymentMethodID,
            plaidAccountId: plaidAccountID, cards: cards
        ) {
            let cardName = displayName(for: card)

            // A card explicitly linked to a funding account uses that account's money.
            // Grouping by the account also prevents its balance from being counted once per card.
            if let account = linkedFundingAccount(for: card, institutions: institutions) {
                return resolveAccount(
                    account, charge: charge, plaidItems: plaidItems, now: now,
                    calendar: calendar, paymentRoute: cardName
                )
            }

            // Retain the older paid-from name as a fallback for records saved before account links had IDs.
            if let paidFrom = card.paidFrom,
               let account = PaymentSourceResolver.account(
                    paymentMethod: paidFrom, paymentMethodId: nil,
                    plaidAccountId: nil, institutions: institutions
               ) {
                return resolveAccount(
                    account, charge: charge, plaidItems: plaidItems, now: now,
                    calendar: calendar, paymentRoute: cardName
                )
            }

            // A debit card's coverage comes from its backing account when that account is available.
            if !card.type.lowercased().contains("credit"),
               let account = PaymentSourceResolver.account(
                    paymentMethod: paymentMethod, paymentMethodId: paymentMethodID,
                    plaidAccountId: plaidAccountID, institutions: institutions
               ) {
                return resolveAccount(
                    account, charge: charge, plaidItems: plaidItems, now: now,
                    calendar: calendar, paymentRoute: cardName
                )
            }
            let active = ExecutiveBriefingSnapshot.isActive(card.status)
            let isUSD = charge.currency == "USD"
            let isCredit = card.type.lowercased().contains("credit")
            let available = isCredit && card.limit > 0 ? max(0, card.limit - card.balance) : nil
            let reason: String?
            if !active { reason = "Card is not active" }
            else if !isCredit { reason = "Backing account balance is unavailable" }
            else if !isUSD { reason = "Card currency is not recorded" }
            else if available == nil { reason = "Available credit is unavailable" }
            else { reason = nil }
            return ResolvedCharge(
                key: "card:\(card.id):\(charge.currency)", sourceName: cardName,
                sourceDetail: card.institutionName ?? card.type, availableAmount: available,
                availableLabel: isCredit ? "Available credit" : "Available funds",
                unknownReason: reason, paymentRoute: nil, charge: charge,
                fundingRoute: .resource(.card, card.id)
            )
        }

        if let account = PaymentSourceResolver.account(
            paymentMethod: paymentMethod, paymentMethodId: paymentMethodID,
            plaidAccountId: plaidAccountID, institutions: institutions
        ) {
            return resolveAccount(account, charge: charge, plaidItems: plaidItems, now: now, calendar: calendar)
        }

        let label = paymentMethod?.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = (label?.isEmpty == false) ? label! : "Payment source not linked"
        return ResolvedCharge(
            key: "unlinked:\(source.lowercased()):\(charge.currency)", sourceName: source,
            sourceDetail: "No linked funding account", availableAmount: nil,
            availableLabel: "Available funds", unknownReason: "Link its payment account to verify funds",
            paymentRoute: nil, charge: charge
        )
    }

    private static func resolveAccount(
        _ source: (institution: Institution, account: InstitutionAccount),
        charge: UpcomingCoverageCharge,
        plaidItems: [PlaidItemSummary],
        now: Date,
        calendar: Calendar,
        paymentRoute: String? = nil
    ) -> ResolvedCharge {
        let account = source.account
        let suffix = account.last4.isEmpty ? "" : " ••••\(account.last4)"
        let accountName = (account.name.isEmpty ? account.type : account.name) + suffix
        let item = plaidItems.first { $0.institutionId == source.institution.id }
        let isLinked = item != nil || !(account.plaidAccountId ?? "").isEmpty
        let accountCurrency = ExecutiveBriefingSnapshot.currency(account.currency)
        let available: Double
        let availableLabel: String
        if account.isCard && account.limit > 0 {
            available = max(0, account.limit - account.balance)
            availableLabel = "Available credit"
        } else if let amount = account.availableBalance {
            available = amount
            availableLabel = "Available balance"
        } else {
            available = account.balance
            availableLabel = isLinked ? "Current balance" : "Recorded balance"
        }

        let reason: String?
        if source.institution.isDisconnected || item?.requiresReconnect == true {
            reason = "Bank connection needs attention"
        } else if !ExecutiveBriefingSnapshot.isActive(account.status) {
            reason = "Account is not active"
        } else if accountCurrency != charge.currency {
            reason = "Charge and account currencies do not match"
        } else if item?.isStale(referenceDate: now) == true {
            reason = "Connected balance is out of date"
        } else if isLinked, item == nil, let sync = source.institution.lastSyncedAt,
                  isBankBalanceStale(lastSyncedAt: sync, now: now, calendar: calendar) {
            reason = "Connected balance is out of date"
        } else if isLinked, item == nil, source.institution.lastSyncedAt == nil {
            reason = "Connected balance update time is unavailable"
        } else {
            reason = nil
        }

        return ResolvedCharge(
            key: "account:\(source.institution.id):\(account.id):\(charge.currency)",
            sourceName: accountName, sourceDetail: source.institution.name,
            availableAmount: available, availableLabel: availableLabel,
            unknownReason: reason, paymentRoute: paymentRoute, charge: charge,
            fundingRoute: .institution(source.institution.id),
            balanceSyncedAt: item?.lastSyncedAt ?? source.institution.lastSyncedAt
        )
    }

    private static func linkedFundingAccount(
        for card: FinancialCard,
        institutions: [Institution]
    ) -> (institution: Institution, account: InstitutionAccount)? {
        for institution in institutions {
            if let account = institution.accounts.first(where: { account in
                guard let linkedCardID = account.linkedCardId else { return false }
                return linkedCardID == card.id.uuidString || UUID(uuidString: linkedCardID) == card.id
            }) {
                return (institution, account)
            }
        }
        return nil
    }

    private static func displayName(for card: FinancialCard) -> String {
        let suffix = (card.last4 ?? "").isEmpty ? "" : " ••••\(card.last4!)"
        return card.name + suffix
    }

    private static func isWithin(_ date: Date, start: Date, end: Date, calendar: Calendar) -> Bool {
        let day = calendar.startOfDay(for: date)
        return day >= start && day <= end
    }
}

struct ExecutiveCurrencySummary: Identifiable {
    let currency: String
    let insight: CashFlowInsightSnapshot
    let income: Double
    let refunds: Double
    var id: String { currency }
}

enum ExecutiveBriefingLayout {
    static func visibleScopes(companies: [Company]) -> [OwnerBriefingScope] {
        var scopes: [OwnerBriefingScope] = []
        if companies.contains(where: OwnerBriefingScope.business.includes) {
            scopes.append(.business)
        }
        scopes.append(.personal)
        return scopes
    }
}

struct ExecutiveUrgentNotice: Identifiable {
    let id: String
    let title: String
    let detail: String
    let entityName: String
    let companyID: UUID?
    let sourceType: ResourceKind
    let sourceID: UUID
    let obligation: PortfolioObligation?
    let dueAt: Date?

    /// Position-plus-attention ordering is confined to the two summary cards.
    static func cardNotices(in state: some ExecutiveBriefingData, scope: OwnerBriefingScope, now: Date,
        calendar: Calendar = .current, preparedSnapshot: ExecutiveBriefingSnapshot? = nil) -> [Self] {
        let snapshot = preparedSnapshot ?? ExecutiveBriefingSnapshot(appState: state, scope: scope, now: now)
        let metrics = ExecutiveCardMetrics(snapshot: snapshot, now: now, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        var ranked: [(rank: Int, notice: Self)] = notices(in: state).filter {
            $0.belongs(to: scope, in: state)
        }.map { notice in
            let overdue = notice.dueAt.map { calendar.startOfDay(for: $0) < today } ?? false
            return (overdue ? 0 : (notice.obligation == nil ? 3 : 1), notice)
        }

        func entityName(_ companyID: UUID?) -> String {
            state.companies.first { $0.id == companyID }?.name ?? "Unassigned"
        }
        var existingIDs = Set(ranked.compactMap { $0.notice.obligation?.id })
        for obligation in state.openObligations where !existingIDs.contains(obligation.id) {
            guard let due = obligation.dueAt, calendar.startOfDay(for: due) < today else { continue }
            let owner = ExecutiveBriefingSnapshot.companyID(for: obligation, in: state)
            let notice = Self(id: "overdue:\(obligation.id)", title: obligation.title,
                detail: obligation.summary, entityName: entityName(owner), companyID: owner,
                sourceType: obligation.sourceType, sourceID: obligation.sourceId,
                obligation: obligation, dueAt: due)
            if notice.belongs(to: scope, in: state) {
                existingIDs.insert(obligation.id)
                ranked.append((0, notice))
            }
        }

        for document in metrics.expiredDocuments + metrics.expiringDocuments {
            guard !ranked.contains(where: { $0.notice.sourceType == .document && $0.notice.sourceID == document.id }) else { continue }
            let expired = document.expiresAt.map { calendar.startOfDay(for: $0) < today } ?? false
            let owner = state.localCompanyOverrides[document.id.uuidString] ?? document.companyId
            ranked.append((expired ? 0 : 2, Self(id: "document:\(document.id)",
                title: "\(document.name) \(expired ? "expired" : "expires soon")",
                detail: document.expiresAt.map { "Recorded expiration: " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "",
                entityName: entityName(owner), companyID: owner, sourceType: .document,
                sourceID: document.id, obligation: nil, dueAt: document.expiresAt)))
        }
        for group in metrics.upcoming.groups where group.status == .atRisk {
            guard let charge = group.charges.first,
                  let serviceID = charge.id.split(separator: ":").dropFirst().first.flatMap({ UUID(uuidString: String($0)) }),
                  let service = snapshot.subscriptions.first(where: { $0.id == serviceID }),
                  !ranked.contains(where: { $0.notice.sourceType == .subscription && $0.notice.sourceID == serviceID }) else { continue }
            let owner = state.localCompanyOverrides[service.id.uuidString] ?? service.companyId
            ranked.append((1, Self(id: "funding:\(group.id)", title: "Scheduled payments may exceed funds",
                detail: "Review \(group.sourceName) and its scheduled charges.", entityName: entityName(owner),
                companyID: owner, sourceType: .subscription, sourceID: service.id,
                obligation: nil, dueAt: charge.dueAt)))
        }
        return ranked.sorted {
            if $0.rank != $1.rank { return $0.rank < $1.rank }
            let lhs = $0.notice.dueAt ?? .distantFuture
            let rhs = $1.notice.dueAt ?? .distantFuture
            if lhs != rhs { return lhs < rhs }
            return $0.notice.id < $1.notice.id
        }.map(\.notice)
    }

    static func notices(in state: some ExecutiveBriefingData) -> [Self] {
        func entity(_ companyID: UUID?, resourceID: UUID) -> String {
            let effective = state.localCompanyOverrides[resourceID.uuidString] ?? companyID
            guard let company = state.companies.first(where: { $0.id == effective }) else { return "Unassigned" }
            return "\(OwnerBriefingScope.personal.includes(company) ? "Personal" : "Business") · \(company.name)"
        }
        var notices: [Self] = []
        var brokenBankIDs = Set<UUID>()
        for bank in state.institutions where bank.isDisconnected || state.plaidItems.contains(where: { $0.institutionId == bank.id && $0.requiresReconnect }) {
            brokenBankIDs.insert(bank.id)
            notices.append(Self(id: "bank:\(bank.id)", title: "Reconnect \(bank.name)",
                detail: "Bank access needs attention. Open the account to reconnect.",
                entityName: entity(bank.companyId, resourceID: bank.id),
                companyID: state.localCompanyOverrides[bank.id.uuidString] ?? bank.companyId,
                sourceType: .institution,
                sourceID: bank.id, obligation: nil, dueAt: nil))
        }
        for item in state.plaidItems where item.requiresReconnect && !brokenBankIDs.contains(item.institutionId ?? item.id) {
            notices.append(Self(id: "item:\(item.id)", title: "Review \(item.institutionName ?? "bank connection")",
                detail: "This connection needs attention. Review its entity’s financial accounts.",
                entityName: entity(item.companyId, resourceID: item.companyId), companyID: item.companyId,
                sourceType: .company,
                sourceID: item.companyId, obligation: nil, dueAt: nil))
        }
        var seen = Set<String>()
        for obligation in state.openObligations.filter({ $0.severity == .urgent }).sorted(by: { ($0.dueAt ?? .distantFuture) < ($1.dueAt ?? .distantFuture) }) {
            let connectionNotice = ["connection", "reconnect", "reauth", "stale"].contains { obligation.kind.lowercased().contains($0) }
            if obligation.sourceType == .institution && brokenBankIDs.contains(obligation.sourceId) && connectionNotice { continue }
            let key = "\(obligation.sourceType.rawValue):\(obligation.sourceId):\(obligation.kind)"
            guard seen.insert(key).inserted else { continue }
            notices.append(Self(id: key, title: obligation.title, detail: obligation.summary,
                entityName: entity(obligation.companyId, resourceID: obligation.sourceId),
                companyID: ExecutiveBriefingSnapshot.companyID(for: obligation, in: state),
                sourceType: obligation.sourceType, sourceID: obligation.sourceId,
                obligation: obligation, dueAt: obligation.dueAt))
        }
        return notices
    }

    func belongs(to scope: OwnerBriefingScope, in state: some ExecutiveBriefingData) -> Bool {
        guard let companyID,
              let company = state.companies.first(where: { $0.id == companyID })
        else {
            let hasBusiness = state.companies.contains(where: OwnerBriefingScope.business.includes)
            return scope == (hasBusiness ? .business : .personal)
        }
        return scope.includes(company)
    }
}


// MARK: - Duo report preparation

struct DuoBriefingKey: Hashable, Sendable {
    let userID: UUID?
    let revision: UInt64
    let privacyRevision: Int
    let scope: OwnerBriefingScope
    let month: CashFlowMonth
    let minute: Int
    let ignoredDataIssueIDs: Set<String>

    func canKeepVisible(_ previous: Self) -> Bool {
        userID == previous.userID && privacyRevision == previous.privacyRevision
            && scope == previous.scope && month == previous.month
    }
}

/// Only approaching or overdue expirations take precedence over the upload date.
struct DuoVaultRowData: Identifiable {
    let document: CompanyDocument
    let urgentDate: Date?
    let added: Date?
    let subtitle: String?
    var id: UUID { document.id }

    init(document: CompanyDocument, now: Date, calendar: Calendar = .current) {
        self.document = document
        let today = calendar.startOfDay(for: now)
        let limit = calendar.date(byAdding: .day, value: 60, to: today) ?? today
        let raw = document.uploadDate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Older Vault uploads use the editor's abbreviated month format.
        let isoDate = SearchText.date(raw, calendar: calendar)
        if raw.isEmpty || isoDate != nil {
            added = isoDate
        } else {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.dateFormat = "MMM d, yyyy"
            added = formatter.date(from: raw)
        }
        if let date = document.expiresAt, calendar.startOfDay(for: date) <= limit {
            urgentDate = date
            let label = date < today ? "Expired" : "Expires"
            subtitle = "\(label) \(date.formatted(date: .abbreviated, time: .omitted))"
        } else {
            urgentDate = nil
            let date = added?.formatted(date: .abbreviated, time: .omitted) ?? raw
            subtitle = date.isEmpty ? nil : "Added \(date)"
        }
    }

    static func ordered(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.urgentDate != rhs.urgentDate {
            return (lhs.urgentDate ?? .distantFuture) < (rhs.urgentDate ?? .distantFuture)
        }
        if lhs.added != rhs.added {
            return (lhs.added ?? .distantPast) > (rhs.added ?? .distantPast)
        }
        return lhs.document.name.localizedStandardCompare(rhs.document.name) == .orderedAscending
    }
}

/// Closing net cash flow for each calendar day, including days with no movement.
/// The report actor supplies the same posted, scoped records as the transaction list.
struct DuoCashFlowDay: Identifiable, Sendable {
    let day: Int
    let net: Double
    var id: Int { day }

    struct PlotPoint: Identifiable {
        let day: Double
        let value: Double
        let run: Int
        let negative: Bool
        var id: String { "\(run)-\(day)" }
    }

    /// Duplicate just the zero crossing so adjacent series meet at the
    /// exact interpolated day. Scrubbing continues to use actual days.
    static func plotPoints(_ days: [Self]) -> [PlotPoint] {
        var points = [PlotPoint]()
        var run = 0
        for (left, right) in zip(days, days.dropFirst()) {
            let x = Double(left.day)
            let y = Double(right.day)
            let negative = left.net < 0 || (left.net == 0 && right.net < 0)
            if points.last?.negative != negative {
                run += 1
                points.append(PlotPoint(day: x, value: left.net, run: run, negative: negative))
            }
            if left.net != 0 && right.net != 0 && (left.net < 0) != (right.net < 0) {
                let crossing = x + (y - x) * left.net / (left.net - right.net)
                points.append(PlotPoint(day: crossing, value: 0, run: run, negative: negative))
                run += 1
                points.append(PlotPoint(day: crossing, value: 0, run: run, negative: !negative))
            }
            points.append(PlotPoint(day: y, value: right.net, run: run,
                                    negative: right.net == 0 ? negative : right.net < 0))
        }
        return points
    }

    static func series(for insight: CashFlowInsightSnapshot, month: CashFlowMonth, now: Date) -> [Self] {
        let calendar = Calendar(identifier: .gregorian)
        guard insight.current.transactionCount > 0,
              let start = month.start(in: calendar),
              let days = calendar.range(of: .day, in: .month, for: start) else { return [] }
        let end = month.isCurrent(at: now, calendar: calendar) ? calendar.component(.day, from: now) : days.count
        let byDay = Dictionary(grouping: insight.records) { record in
            Int(record.transaction.date.split(separator: "-").last ?? "") ?? 0
        }
        var total = 0.0
        return (1...end).map { day in
            if let records = byDay[day] {
                total += CashFlowInsightEngine.periodSummary(for: records).net
            }
            return Self(day: day, net: total)
        }
    }
}

/// Spending is a period total, unlike the running net cash flow above.
/// Seven-day intervals start on the first of the report month and end at the reporting cutoff.
struct DuoSpendingPeriod: Identifiable, Sendable {
    let firstDay: Int
    let lastDay: Int
    let amount: Double
    var id: Int { firstDay }

    static func series(expenses: [ResolvedTransaction], dayCount: Int, weekly: Bool) -> [Self] {
        guard dayCount > 0 else { return [] }
        var daily = Array(repeating: 0.0, count: dayCount)
        for record in expenses {
            guard let day = Int(record.transaction.date.prefix(10).suffix(2)),
                  (1...dayCount).contains(day) else { continue }
            daily[day - 1] += abs(record.transaction.amount ?? 0)
        }
        let step = weekly ? 7 : 1
        return stride(from: 0, to: dayCount, by: step).map { start in
            let end = min(start + step, dayCount)
            return Self(firstDay: start + 1, lastDay: end, amount: daily[start..<end].reduce(0, +))
        }
    }
}

enum DuoAssetKind: String, CaseIterable, Sendable {
    case cash = "Cash"
    case savings = "Savings"
    case retirement = "Retirement"
    case investments = "Investments"
    case other = "Other assets"

    // Classify only active asset rows, after removing cards, loans and duplicates.
    static func classify(_ account: InstitutionAccount, at bank: Institution) -> Self {
        let type = account.type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if type == "cash management" {
            // SoFi reports its savings vaults as Cash Management alongside a
            // separate savings account. A standalone cash management account stays cash.
            let provider = bank.name.lowercased().split { !$0.isLetter && !$0.isNumber }.first
            let hasSavings = provider == "sofi" && bank.accounts.contains {
                $0.type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == "savings"
                    && ExecutiveBriefingSnapshot.isActive($0.status)
                    && ExecutiveBriefingSnapshot.currency($0.currency) == ExecutiveBriefingSnapshot.currency(account.currency)
            }
            return hasSavings ? .savings : .cash
        }
        if ["checking", "cash"].contains(type) { return .cash }
        if ["savings", "savings account", "high yield savings", "high-yield savings", "cd", "money market"].contains(type) {
            return .savings
        }
        if isRetirement(type) { return .retirement }

        // Older imports can have a generic subtype. Never reclassify an
        // explicit checking or savings account based on its nickname.
        let generic = ["", "other", "unknown", "unspecified", "depository"].contains(type)
        let investment = account.isPhoneReportInvestment
        if generic || ["brokerage", "investment", "investing"].contains(type) {
            let name = account.name.lowercased()
            if type != "depository" && isRetirement(name) { return .retirement }
            if generic && !investment {
                let words = name.split { !$0.isLetter && !$0.isNumber }
                if words.contains("savings") { return .savings }
                if type == "depository" || words.contains("checking") { return .cash }
            }
        }
        return investment ? .investments : .other
    }

    private static func isRetirement(_ label: String) -> Bool {
        let words = label.filter { $0 != "(" && $0 != ")" }.split { !$0.isLetter && !$0.isNumber }
        return words.contains { retirementTerms.contains(String($0)) }
            || words.joined(separator: " ").contains("thrift savings plan")
    }

    private static let retirementTerms: Set<String> = [
        "401", "401a", "401k", "403", "403b", "457", "457b", "ira", "iras", "roth",
        "retirement", "pension", "rrsp", "rrif", "sipp", "keogh", "sarsep"
    ]
}

/// One read-only projection for the Duo position, record tiles and debt report.
struct DuoBriefingBalances: Sendable {
    enum Category: String, CaseIterable {
        case cards = "Credit cards"
        case loans = "Loans"
        case creditLines = "Lines of credit"
        case overdrafts = "Overdrafts"
    }

    struct Debt: Identifiable, Sendable {
        let id: String
        let category: Category
        let kind: ResourceKind
        let resourceID: UUID
        let name: String
        let institution: String?
        let website: String?
        let last4: String?
        let currency: String
        let balance: Double
        var limit: Double = 0
        var principal: Double = 0
        var nextPayment: Date?
        var status = ""
    }

    struct LoanLine: Identifiable, Sendable {
        let loan: Loan
        let currency: String
        var id: UUID { loan.id }
        var balance: Double { loan.hasOutstandingBalance ? loan.remainingBalance : 0 }
        var paid: Double? {
            // Prefer recorded payments. Only infer principal reduction for manual loans.
            if loan.payments?.isEmpty == false { return loan.totalPayments }
            guard (loan.plaidAccountId ?? "").isEmpty, loan.principalAmount > 0 else { return nil }
            let original = loan.principalAmount + (loan.interestType == "Fixed" ? loan.interestRate : 0)
            return original >= balance ? original - balance : nil
        }
    }

    private(set) var loanLines: [LoanLine] = []
    var borrowed: [String: Double] { owed(.loans).merging(owed(.creditLines), uniquingKeysWith: +) }
    var receivables: [String: Double] {
        loanLines.reduce(into: [:]) { sums, line in
            if line.loan.isLender && line.balance > 0 {
                sums[line.currency, default: 0] += line.balance
            }
        }
    }

    enum Ledger { case accounts, cards, loans }
    private(set) var bankRows: [Ledger: [UUID: [InstitutionAccount]]] = [:]
    private(set) var debts: [Debt] = []
    private var groupedAssets: [DuoAssetKind: [UUID: [InstitutionAccount]]] = [:]
    var assets: [String: Double] { position.mapValues { $0.values.reduce(0, +) } }
    private(set) var position: [String: [DuoAssetKind: Double]] = [:]

    func accounts(at bank: UUID, kind: DuoAssetKind?, currency: String?) -> [InstitutionAccount] {
        let rows = kind.map { groupedAssets[$0]?[bank] ?? [] } ?? bankRows[.accounts]?[bank] ?? []
        guard let currency else { return rows }
        return rows.filter { ExecutiveBriefingSnapshot.currency($0.currency) == currency }
    }
    private(set) var creditAvailable: [String: Double] = [:]

    struct RevolvingCredit: Sendable {
        private(set) var used: Double = 0
        private(set) var limit: Double = 0
        private(set) var missingLimit = false
        var debtToCredit: Double? { limit > 0 ? used / limit : nil }

        mutating func include(balance: Double, limit: Double) {
            guard limit > 0 else {
                missingLimit = true
                return
            }
            used += max(0, balance)
            self.limit += limit
        }
    }

    private(set) var revolving: [String: RevolvingCredit] = [:]
    private(set) var assumesUSD = false

    func owed(_ category: Category? = nil) -> [String: Double] {
        debts.reduce(into: [:]) { sums, line in
            if category == nil || line.category == category {
                sums[line.currency, default: 0] += line.balance
            }
        }
    }

    init(institutions: [Institution], cards: [FinancialCard], loans: [Loan],
         connections: [ResourceConnection] = [], overrides: [String: UUID] = [:]) {
        let links = InstitutionRelationships(institutions: institutions, cards: cards, loans: loans,
                                             connections: connections, companyOverrides: overrides)
        let banks = Dictionary(grouping: institutions, by: \.id)
        func bank(_ kind: ResourceKind, _ id: UUID) -> Institution? {
            let ids = links.banks(for: kind, id: id)
            guard ids.count == 1, let key = ids.first else { return nil }
            return banks[key]?.first
        }
        func key(_ text: String?) -> String {
            (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        func plaid(_ id: String?) -> String? {
            guard let id, !id.isEmpty else { return nil }
            return id
        }

        let accounts = institutions.flatMap(\.accounts)
        let byPlaid = Dictionary(grouping: accounts.filter { plaid($0.plaidAccountId) != nil },
                                 by: { $0.plaidAccountId ?? "" })
        let byCard = Dictionary(grouping: accounts, by: { $0.linkedCardId.flatMap(UUID.init(uuidString:)) })
        let ids = Set(cards.map(\.id))
        var seen = Set<String>()
        // A standalone card or loan has no currency field. Keep the briefing's USD
        // convention only when no linked bank record supplies a currency.
        func code(_ account: InstitutionAccount?) -> String {
            ExecutiveBriefingSnapshot.currency(account?.currency ?? "USD")
        }
        for card in cards where key(card.type).contains("credit") {
            let linked = byCard[card.id]?.first
            let source = plaid(card.plaidAccountId) ?? plaid(linked?.plaidAccountId)
            if let source, !seen.insert(source).inserted { continue }
            let account = linked ?? source.flatMap { byPlaid[$0]?.first }
            let currency = code(account)
            let limit = card.limit > 0 ? card.limit : (account?.limit ?? 0)
            if ExecutiveBriefingSnapshot.isActive(card.status) {
                if limit > 0 {
                    creditAvailable[currency, default: 0] += max(0, limit - card.balance)
                }
                revolving[currency, default: RevolvingCredit()].include(balance: card.balance, limit: limit)
                if account == nil && limit > 0 { assumesUSD = true }
            }
            guard card.balance > 0 else { continue }
            if account == nil { assumesUSD = true }
            let issuer = bank(.card, card.id)
            debts.append(Debt(id: "card-\(card.id)", category: .cards, kind: .card, resourceID: card.id,
                              name: card.name.isEmpty ? "Credit card" : card.name,
                              institution: issuer?.name ?? card.institutionName, website: issuer?.loginUrl,
                              last4: card.last4, currency: currency, balance: card.balance,
                              limit: limit, status: card.status))
        }
        for loan in loans {
            let source = plaid(loan.plaidAccountId)
            if let source, !seen.insert(source).inserted { continue }
            let account = source.flatMap { byPlaid[$0]?.first }
            loanLines.append(LoanLine(loan: loan, currency: code(account)))
            if account == nil && loan.hasOutstandingBalance { assumesUSD = true }
            guard loan.countsAsDebt else { continue }
            let lender = bank(.loan, loan.id)
            debts.append(Debt(id: "loan-\(loan.id)", category: .loans, kind: .loan, resourceID: loan.id,
                              name: loan.name.isEmpty ? "Loan" : loan.name,
                              institution: lender?.name ?? loan.lender, website: lender?.loginUrl,
                              last4: account?.last4, currency: code(account), balance: loan.remainingBalance,
                              principal: loan.principalAmount, nextPayment: loan.nextPaymentAt, status: loan.status))
        }
        // Include debts imported only as bank accounts. Never add linked balances twice.
        for bank in institutions {
            for account in bank.accounts {
                let type = key(account.type)
                let family = key(account.plaidAccountType)
                let currency = code(account)
                let category: Category
                if let source = plaid(account.plaidAccountId), !seen.insert(source).inserted { continue }
                let linked = account.linkedCardId.flatMap(UUID.init(uuidString:)).map(ids.contains) ?? false
                if type.contains("line of credit") || type == "credit line" {
                    category = .creditLines
                } else if type.contains("credit card") || family == "credit" || type == "credit" {
                    if linked { continue }
                    category = .cards
                } else if family == "loan" || type.contains("loan") || ["mortgage", "student", "auto"].contains(type) {
                    category = .loans
                } else {
                    if type.contains("debit") {
                        if !linked { bankRows[.cards, default: [:]][bank.id, default: []].append(account) }
                        continue
                    }
                    bankRows[.accounts, default: [:]][bank.id, default: []].append(account)
                    guard ExecutiveBriefingSnapshot.isActive(account.status) else { continue }
                    let kind = DuoAssetKind.classify(account, at: bank)
                    groupedAssets[kind, default: [:]][bank.id, default: []].append(account)
                    position[currency, default: [:]][kind, default: 0] += account.balance
                    guard account.balance < 0, family == "depository" || ["checking", "savings", "cash management", "depository"].contains(type) else { continue }
                    category = .overdrafts
                }
                if category != .overdrafts {
                    let ledger: Ledger = category == .cards ? .cards : .loans
                    bankRows[ledger, default: [:]][bank.id, default: []].append(account)
                }
                if (category == .cards || category == .creditLines), ExecutiveBriefingSnapshot.isActive(account.status) {
                    revolving[currency, default: RevolvingCredit()].include(balance: account.balance, limit: account.limit)
                    if category == .cards, account.limit > 0 {
                        creditAvailable[currency, default: 0] += max(0, account.limit - account.balance)
                    }
                }
                let balance = category == .overdrafts ? -account.balance : account.balance
                guard balance > 0, key(account.status) != "paid off" else { continue }
                debts.append(Debt(id: "bank-\(bank.id)-\(account.id)", category: category,
                                  kind: .institution, resourceID: bank.id,
                                  name: account.name.isEmpty ? account.type : account.name,
                                  institution: bank.name, website: bank.loginUrl, last4: account.last4,
                                  currency: currency, balance: balance, limit: account.limit, status: account.status))
            }
        }
        debts.sort { $0.balance > $1.balance }
    }
}


struct DuoBriefingReport: Sendable {
    let balances: DuoBriefingBalances
    let key: DuoBriefingKey
    let snapshot: ExecutiveBriefingSnapshot
    let health: OwnerHealthSnapshot
    let notices: [ExecutiveUrgentNotice]
    let financials: [ExecutiveCurrencySummary]
    let incomeSources: [String: [DuoIncomeSource]]
    let incomeComparisons: [String: DuoIncomeComparison]
    let dailyCashFlow: [String: [DuoCashFlowDay]]
    let generatedAt: Date
    let builtOnMainThread: Bool
}

/// Actor-isolated synchronous calculation runs on its executor, not the UI actor.
/// Only a Sendable, copy-on-write value snapshot enters this actor.
actor DuoBriefingBuilder {
    private(set) var buildCount = 0

    func build(input: SearchIndexSnapshot, key: DuoBriefingKey, now: Date) throws -> DuoBriefingReport {
        try Task.checkCancellation()
        buildCount += 1
        let snapshot = ExecutiveBriefingSnapshot(appState: input, scope: key.scope, now: now, classifyDuoCredits: true)
        try Task.checkCancellation()
        let health = OwnerHealthEngine.snapshot(
            appState: input, scope: key.scope, now: now,
            ignoredDataIssueIDs: key.ignoredDataIssueIDs
        )
        try Task.checkCancellation()
        let notices = ExecutiveUrgentNotice.cardNotices(
            in: input, scope: key.scope, now: now, preparedSnapshot: snapshot
        )
        let financials = key.month == CashFlowMonth(containing: now)
            ? snapshot.financials
            : ExecutiveBriefingSnapshot.financials(records: snapshot.records, now: now, month: key.month)
        try Task.checkCancellation()
        let dailyCashFlow = Dictionary(uniqueKeysWithValues: financials.map {
            ($0.currency, DuoCashFlowDay.series(for: $0.insight, month: key.month, now: now))
        })
        let byCurrency = Dictionary(grouping: snapshot.records, by: {
            ExecutiveBriefingSnapshot.currency($0.transaction.currency)
        })
        let comparisons = byCurrency.mapValues { DuoIncomeComparison(records: $0, month: key.month) }
        let sources = byCurrency.mapValues { DuoIncomeSource.group($0, month: key.month, now: now, owner: key.userID) }
        return DuoBriefingReport(
            balances: DuoBriefingBalances(institutions: snapshot.institutions, cards: snapshot.cards,
                                          loans: snapshot.loans, connections: input.resourceConnections,
                                          overrides: input.localCompanyOverrides),
            key: key, snapshot: snapshot, health: health, notices: notices,
            financials: financials, incomeSources: sources, incomeComparisons: comparisons, dailyCashFlow: dailyCashFlow,
            generatedAt: now, builtOnMainThread: Thread.isMainThread
        )
    }
}

@MainActor
@Observable
final class DuoBriefingStore {
    var scope: OwnerBriefingScope = .personal
    var month: CashFlowMonth = .current
    var hasRevealedReceipt = false
    private(set) var report: DuoBriefingReport?
    private(set) var isRefreshing = false
    private(set) var preparationError: String?
    private(set) var completedBuildCount = 0
    var retryRevision = 0

    @ObservationIgnored private let builder = DuoBriefingBuilder()
    @ObservationIgnored private var cache: [DuoBriefingKey: DuoBriefingReport] = [:]
    @ObservationIgnored private var requestedKey: DuoBriefingKey?
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var pending: Task<DuoBriefingReport, Error>?

    func prepare(input: SearchIndexSnapshot, key: DuoBriefingKey, now: Date) async {
        guard !Task.isCancelled else { return }
        if report?.key == key { return }
        pending?.cancel()
        generation = UUID()
        let token = generation
        requestedKey = key
        if let previous = report?.key, !key.canKeepVisible(previous) {
            // Never retain another user's, scope's or permission context's figures.
            report = nil
            if key.userID != previous.userID || key.privacyRevision != previous.privacyRevision {
                cache.removeAll()
            }
        }
        preparationError = nil
        if let cached = cache[key] {
            report = cached
            isRefreshing = false
            return
        }
        isRefreshing = true
        let worker = builder
        let work = Task.detached(priority: .utility) {
            try await worker.build(input: input, key: key, now: now)
        }
        pending = work
        do {
            let result = try await withTaskCancellationHandler {
                try await work.value
            } onCancel: {
                work.cancel()
            }
            try Task.checkCancellation()
            guard generation == token, requestedKey == key else { return }
            if cache.count >= 4 { cache.removeAll() }
            cache[key] = result
            report = result
            completedBuildCount += 1
            isRefreshing = false
            pending = nil
        } catch {
            guard generation == token else { return }
            isRefreshing = false
            pending = nil
            if !(error is CancellationError) {
                preparationError = "Your brief couldn’t be prepared. Please try again."
            }
        }
    }

    func suspend() {
        generation = UUID()
        pending?.cancel()
        pending = nil
        requestedKey = nil
        isRefreshing = false
    }

    func invalidate() {
        suspend()
        report = nil
        cache.removeAll()
        preparationError = nil
        hasRevealedReceipt = false
    }
}

// MARK: - Duo panel placement (no device-name or screen-size guesses)

struct DuoDashboardPanelFrames: Equatable {
    let cards: CGRect
    let receipt: CGRect

    static func resolve(size: CGSize, expanded: Bool, division: CGRect? = nil) -> Self {
        let width = max(0, size.width)
        let height = max(0, size.height)
        guard expanded else {
            return Self(cards: CGRect(x: 0, y: 0, width: width, height: height), receipt: .zero)
        }
        let gap: CGFloat = 12
        if height > width {
            let center = division?.midY ?? height / 2
            let halfGap = max(gap / 2, (division?.height ?? 0) / 2)
            let topEnd = min(height, max(0, center - halfGap))
            let bottomStart = min(height, max(topEnd, center + halfGap))
            return Self(
                cards: CGRect(x: 0, y: 0, width: width, height: topEnd),
                receipt: CGRect(x: 0, y: bottomStart, width: width, height: height - bottomStart)
            )
        }
        let center = division?.midX ?? width / 2
        let halfGap = max(gap / 2, (division?.width ?? 0) / 2)
        let leftEnd = min(width, max(0, center - halfGap))
        let rightStart = min(width, max(leftEnd, center + halfGap))
        return Self(
            cards: CGRect(x: rightStart, y: 0, width: width - rightStart, height: height),
            receipt: CGRect(x: 0, y: 0, width: leftEnd, height: height)
        )
    }
}

/// Header and search belong to the entity pane only in expanded landscape.
/// Other poses retain the original page-wide header and bottom controls.
struct DuoDashboardChromeFrames: Equatable {
    let cards: CGRect
    let receipt: CGRect
    let header: CGRect
    let footer: CGRect

    static func resolve(size: CGSize, expanded: Bool, division: CGRect? = nil,
                        headerHeight: CGFloat, footerHeight: CGFloat,
                        footerControlCenterY: CGFloat? = nil) -> Self {
        let landscape = expanded && size.width >= size.height
        let headerHeight = min(size.height, max(0, headerHeight))
        let footerHeight = min(max(0, size.height - headerHeight), max(0, footerHeight))
        if landscape {
            let panels = DuoDashboardPanelFrames.resolve(size: size, expanded: true, division: division)
            // The existing footer has twelve points of bottom padding. Align
            // the actual 44-point search control, not its padded container.
            let proposedY = footerControlCenterY.map { $0 - (footerHeight - 12) / 2 }
                ?? (size.height - footerHeight)
            // The native side bar may sit slightly into the bottom safe-area
            // inset. Match its center there instead of lifting Search above it.
            let footerY = min(size.height - max(0, footerHeight - 12) / 2, max(headerHeight, proposedY))
            return Self(
                cards: CGRect(x: panels.cards.minX, y: headerHeight,
                              width: panels.cards.width, height: max(0, size.height - headerHeight)),
                receipt: panels.receipt,
                header: CGRect(x: panels.cards.minX, y: 0, width: panels.cards.width, height: headerHeight),
                footer: CGRect(x: panels.cards.minX, y: footerY, width: panels.cards.width, height: footerHeight)
            )
        }
        let bodySize = CGSize(width: size.width, height: max(0, size.height - headerHeight))
        let bodyDivision = division?.offsetBy(dx: 0, dy: -headerHeight)
        let panels = DuoDashboardPanelFrames.resolve(size: bodySize, expanded: expanded, division: bodyDivision)
        return Self(
            cards: panels.cards.offsetBy(dx: 0, dy: headerHeight),
            receipt: expanded ? panels.receipt.offsetBy(dx: 0, dy: headerHeight) : .zero,
            header: CGRect(x: 0, y: 0, width: size.width, height: headerHeight),
            footer: CGRect(x: 0, y: size.height - footerHeight, width: size.width, height: footerHeight)
        )
    }
}
