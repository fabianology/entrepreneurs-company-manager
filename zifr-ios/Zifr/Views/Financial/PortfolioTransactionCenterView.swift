import SwiftUI
import Charts

enum TransactionFlowFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case moneyOut = "Money Out"
    case moneyIn = "Money In"
    case ignored = "Ignored"

    var id: String { rawValue }
}

enum TransactionPostingFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case posted = "Posted"
    case pending = "Pending"

    var id: String { rawValue }
}

struct CashFlowMonth: Identifiable, Hashable {
    let year: Int
    let month: Int

    var id: Int { year * 100 + month }

    static var current: CashFlowMonth {
        CashFlowMonth(containing: Date())
    }

    init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    init(containing date: Date, calendar: Calendar = .current) {
        year = calendar.component(.year, from: date)
        month = calendar.component(.month, from: date)
    }

    static func recent(
        count: Int = 12,
        from anchorDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [CashFlowMonth] {
        guard count > 0 else { return [] }
        let current = CashFlowMonth(containing: anchorDate, calendar: calendar)
        guard let currentStart = current.start(in: calendar) else { return [current] }
        return (0..<count).compactMap { offset in
            calendar.date(byAdding: .month, value: -offset, to: currentStart).map {
                CashFlowMonth(containing: $0, calendar: calendar)
            }
        }
    }

    func start(in calendar: Calendar) -> Date? {
        calendar.date(from: DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: 1
        ))
    }

    func previous(in calendar: Calendar) -> CashFlowMonth {
        guard let start = start(in: calendar),
              let previous = calendar.date(byAdding: .month, value: -1, to: start) else { return self }
        return CashFlowMonth(containing: previous, calendar: calendar)
    }

    func title(calendar: Calendar = .current, locale: Locale = .current) -> String {
        guard let start = start(in: calendar) else { return "Selected month" }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.dateFormat = "LLLL yyyy"
        return formatter.string(from: start)
    }

    func isCurrent(at date: Date, calendar: Calendar = .current) -> Bool {
        self == CashFlowMonth(containing: date, calendar: calendar)
    }

    func containsTransactionDate(_ value: String) -> Bool {
        let parts = value.prefix(10).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, let day = Int(parts[2]), (1...31).contains(day) else { return false }
        return Int(parts[0]) == year && Int(parts[1]) == month
    }
}

enum DuoTransactionSection: Equatable {
    case all, cashFlow, transactions, spendingCategories
}

struct ResolvedTransaction: Identifiable, Equatable {
    let transaction: Transaction
    let companyId: UUID?
    let companyName: String
    let accountName: String
    let institutionName: String
    let override: TransactionOverride?
    let categoryRule: TransactionCategoryRule?
    // Local to copies in the Duo briefing. Never overrides an explicit user choice.
    var briefingFlow: TransactionFlowOverride? = nil

    init(
        transaction: Transaction,
        companyId: UUID?,
        companyName: String,
        accountName: String,
        institutionName: String,
        override: TransactionOverride? = nil,
        categoryRule: TransactionCategoryRule? = nil
    ) {
        self.transaction = transaction
        self.companyId = companyId
        self.companyName = companyName
        self.accountName = accountName
        self.institutionName = institutionName
        self.override = override
        self.categoryRule = categoryRule
    }

    var id: UUID { transaction.id }
    var accountId: String { transaction.accountId }

    var shortDateLabel: String {
        let value = transaction.date
        let input = DateFormatter()
        input.locale = Locale(identifier: "en_US_POSIX")
        input.dateFormat = "yyyy-MM-dd"
        guard let date = input.date(from: value) else { return value }
        let output = DateFormatter()
        output.dateFormat = "MMM d"
        return output.string(from: date)
    }
}

struct TransactionPortfolioSummary: Equatable {
    let moneyOut: Double
    let moneyIn: Double
    let pendingCount: Int
    let financialMovementCount: Int
}

struct CashFlowPeriodSummary: Equatable {
    let moneyOut: Double
    let moneyIn: Double
    let transactionCount: Int

    var net: Double { moneyIn - moneyOut }
}

struct CashFlowExpenseConcentration: Equatable {
    let key: String
    let label: String
    let amount: Double
    let transactionCount: Int
    let share: Double
}

struct CashFlowInsightSnapshot: Equatable {
    let current: CashFlowPeriodSummary
    let previous: CashFlowPeriodSummary
    let expenseCategories: [CashFlowExpenseConcentration]
    let previousMonthExpenseCategories: [CashFlowExpenseConcentration]
    let expenseRecords: [ResolvedTransaction]
    let largestExpense: ResolvedTransaction?
    let records: [ResolvedTransaction]

    var largestPurchases: [ResolvedTransaction] {
        largestByAmount(expenseRecords)
    }

    var largestTransactions: [ResolvedTransaction] {
        largestByAmount(records.filter { record in
            switch TransactionIntelligence.effectiveFlow(for: record) {
            case .income, .refund, .expense: true
            case .transfer, .ignored: false
            }
        })
    }

    private func largestByAmount(_ records: [ResolvedTransaction]) -> [ResolvedTransaction] {
        let ranked = records.filter { record in
            !TransactionIntelligence.isStatementPayment(record)
        }
        return Array(ranked.sorted { lhs, rhs in
            let left = abs(lhs.transaction.amount ?? 0)
            let right = abs(rhs.transaction.amount ?? 0)
            if left != right { return left > right }
            if lhs.transaction.date != rhs.transaction.date { return lhs.transaction.date > rhs.transaction.date }
            return lhs.id.uuidString < rhs.id.uuidString
        }.prefix(3))
    }

    var topExpenseCategory: CashFlowExpenseConcentration? { expenseCategories.first }
    var netChange: Double { current.net - previous.net }
    var hasCurrentActivity: Bool { current.transactionCount > 0 }
}

enum CashFlowInsightEngine {
    private struct CategoryBucket {
        var label: String
        var amount: Double
        var transactionCount: Int
    }

    static func analyze(
        records: [ResolvedTransaction],
        month: CashFlowMonth? = nil,
        anchorDate: Date = Date(),
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> CashFlowInsightSnapshot {
        let calendar = calendar
        let anchor = calendar.startOfDay(for: anchorDate)
        let anchorMonth = CashFlowMonth(containing: anchor, calendar: calendar)
        let selectedMonth = month ?? anchorMonth
        let currentStart = selectedMonth.start(in: calendar) ?? anchor
        let nextMonthStart = calendar.date(byAdding: .month, value: 1, to: currentStart) ?? anchor
        let fullMonthEnd = calendar.date(byAdding: .day, value: -1, to: nextMonthStart) ?? anchor
        let currentEnd = selectedMonth == anchorMonth ? min(anchor, fullMonthEnd) : fullMonthEnd
        let previousStart = selectedMonth.previous(in: calendar).start(in: calendar) ?? currentStart
        let previousEnd: Date
        if selectedMonth == anchorMonth {
            let elapsedDays = calendar.dateComponents([.day], from: currentStart, to: anchor).day ?? 0
            let previousMonthDays = calendar.range(of: .day, in: .month, for: previousStart)?.count ?? 1
            previousEnd = calendar.date(
                byAdding: .day, value: min(elapsedDays, previousMonthDays - 1), to: previousStart
            ) ?? previousStart
        } else {
            previousEnd = calendar.date(byAdding: .day, value: -1, to: currentStart) ?? currentStart
        }

        let posted = records.compactMap { record -> (ResolvedTransaction, Date)? in
            guard record.transaction.pending != true,
                  let date = parseDate(record.transaction.date, calendar: calendar) else { return nil }
            return (record, date)
        }
        let currentRecords = posted
            .filter { $0.1 >= currentStart && $0.1 <= currentEnd }
            .map(\.0)
        let previousMonthPosted = posted.filter { $0.1 >= previousStart && $0.1 < currentStart }
        let previousRecords = previousMonthPosted.filter { $0.1 <= previousEnd }.map(\.0)

        let currentSummary = periodSummary(for: currentRecords)
        let previousSummary = periodSummary(for: previousRecords)
        let currentExpenses = expenses(in: currentRecords)
        let categories = expenseConcentration(from: currentExpenses)
        let previousMonthCategories = expenseConcentration(from: expenses(in: previousMonthPosted.map(\.0)))
        let largestExpense = currentExpenses.max {
            abs($0.transaction.amount ?? 0) < abs($1.transaction.amount ?? 0)
        }
        let reviewableRecords = currentRecords.filter {
            abs($0.transaction.amount ?? 0) > 0.005
                && TransactionIntelligence.effectiveFlow(for: $0) != .ignored
        }.sorted {
            if $0.transaction.date == $1.transaction.date {
                return $0.id.uuidString < $1.id.uuidString
            }
            return $0.transaction.date > $1.transaction.date
        }

        return CashFlowInsightSnapshot(
            current: currentSummary,
            previous: previousSummary,
            expenseCategories: categories,
            previousMonthExpenseCategories: previousMonthCategories,
            expenseRecords: currentExpenses,
            largestExpense: largestExpense,
            records: reviewableRecords
        )
    }

    static func periodSummary(for records: [ResolvedTransaction]) -> CashFlowPeriodSummary {
        var moneyOut = 0.0
        var moneyIn = 0.0
        var transactionCount = 0

        for record in records {
            let amount = abs(record.transaction.amount ?? 0)
            guard amount > 0.005 else { continue }
            switch TransactionIntelligence.effectiveFlow(for: record) {
            case .expense:
                moneyOut += amount
                transactionCount += 1
            case .income, .refund:
                moneyIn += amount
                transactionCount += 1
            case .transfer, .ignored:
                break
            }
        }

        return CashFlowPeriodSummary(
            moneyOut: moneyOut,
            moneyIn: moneyIn,
            transactionCount: transactionCount
        )
    }

    private static func expenses(in records: [ResolvedTransaction]) -> [ResolvedTransaction] {
        records.filter {
            TransactionIntelligence.effectiveFlow(for: $0) == .expense
                && abs($0.transaction.amount ?? 0) > 0.005
        }
    }

    private static func expenseConcentration(from records: [ResolvedTransaction]) -> [CashFlowExpenseConcentration] {
        let totalExpense = records.reduce(0) { $0 + abs($1.transaction.amount ?? 0) }
        guard totalExpense > 0 else { return [] }
        var buckets: [String: CategoryBucket] = [:]

        for record in records {
            let rawCategory = TransactionIntelligence.categoryPrimary(for: record)?.nonEmpty ?? "OTHER"
            let key = rawCategory.uppercased()
            let label = displayLabel(rawCategory)
            var bucket = buckets[key] ?? CategoryBucket(label: label, amount: 0, transactionCount: 0)
            bucket.amount += abs(record.transaction.amount ?? 0)
            bucket.transactionCount += 1
            buckets[key] = bucket
        }

        return buckets.sorted(by: {
            if $0.value.amount == $1.value.amount { return $0.key < $1.key }
            return $0.value.amount > $1.value.amount
        }).map { key, bucket in
            CashFlowExpenseConcentration(
                key: key,
                label: bucket.label,
                amount: bucket.amount,
                transactionCount: bucket.transactionCount,
                share: bucket.amount / totalExpense
            )
        }
    }

    static func parseDate(_ value: String, calendar: Calendar) -> Date? {
        let components = value.split(separator: "-", omittingEmptySubsequences: false)
        guard components.count == 3,
              let year = Int(components[0]),
              let month = Int(components[1]),
              let day = Int(components[2]) else { return nil }
        return calendar.date(from: DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day
        ))
    }

    private static func displayLabel(_ value: String) -> String {
        value
            .replacingOccurrences(of: "_", with: " ")
            .lowercased()
            .capitalized
    }
}

struct MiloomMonthPicker: View {
    @Binding var selection: CashFlowMonth
    let anchorDate: Date
    var usesSearchGlass = false
    var usesPhoneFinanceStyle = false
    var usesBriefingAccent = false

    private var months: [CashFlowMonth] {
        CashFlowMonth.recent(from: anchorDate)
    }

    var body: some View {
        Menu {
            ForEach(months) { month in
                Button {
                    selection = month
                } label: {
                    if month == selection {
                        Label(month.title(), systemImage: "checkmark")
                    } else {
                        Text(month.title())
                    }
                }
            }
        } label: {
            HStack(spacing: 10) {
                if !usesPhoneFinanceStyle {
                    Image(systemName: "calendar")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.miloomGold)
                        .accessibilityHidden(true)
                }
                Text(selection.title())
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !usesPhoneFinanceStyle { Spacer(minLength: 8) }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(usesPhoneFinanceStyle ? Color.white.opacity(0.66) : .miloomGold)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: usesPhoneFinanceStyle ? nil : .infinity, minHeight: usesPhoneFinanceStyle ? 44 : 48)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .tint(Color.miloomGold)
        .background {
            if usesBriefingAccent {
                Capsule().fill(PhoneBentoStyle.activeReportTile)
                    .overlay { Capsule().strokeBorder(PhoneBentoStyle.selectedReportOutline, lineWidth: 1) }
            } else {
                pickerGlass(Capsule())
            }
        }
        .shadow(color: usesSearchGlass ? Color.black.opacity(0.4) : .clear,
                radius: 6, x: 0, y: 3)
        .accessibilityLabel("Choose transaction month")
        .accessibilityValue(selection.title())
        .accessibilityHint("Shows the latest twelve calendar months")
    }

    @ViewBuilder
    private func pickerGlass<S: Shape>(_ shape: S) -> some View {
        let financeTint = Color.black.opacity(0.82)
        if #available(iOS 26.0, *) {
            let tint: Color? = if usesPhoneFinanceStyle { financeTint }
                else if usesSearchGlass { Color.zifrTabBarFill.opacity(0.28) }
                else { nil }
            Color.clear
                .glassEffect(.clear.tint(tint).interactive(), in: shape)
        } else {
            shape
                .fill(.ultraThinMaterial)
                .overlay { if usesPhoneFinanceStyle { shape.fill(financeTint) } }
        }
    }
}

struct TransactionCenterAnalysis {
    let records: [ResolvedTransaction]
    let detectedSubscriptions: [DetectedSubscription]
    let duplicateAlerts: [DuplicateChargeAlert]

    static func prepare(
        transactions: [Transaction], companies: [Company], institutions: [Institution],
        cards: [FinancialCard], subscriptions: [Subscription],
        overrides: [TransactionOverride] = [], categoryRules: [TransactionCategoryRule] = [],
        companyID: UUID? = nil
    ) -> Self {
        // Resolve inferred Plaid ownership before scoping. Every insight and
        // review banner must use the same entity as the visible transaction rows.
        let resolved = TransactionIntelligence.resolveAll(
            transactions, companies: companies, institutions: institutions,
            cards: cards, overrides: overrides, categoryRules: categoryRules
        )
        let records = companyID.map { id in resolved.filter { $0.companyId == id } } ?? resolved
        return Self(
            records: records,
            detectedSubscriptions: SubscriptionDetector.detect(
                transactions: TransactionIntelligence.enrichedTransactions(from: records),
                existingSubscriptions: subscriptions
            ),
            duplicateAlerts: DuplicateChargeDetector.detect(records: records)
        )
    }
}

struct DuplicateChargeAlert: Identifiable, Equatable {
    let merchantKey: String
    let displayName: String
    let amount: Double
    let currency: String
    let companyId: UUID?
    let records: [ResolvedTransaction]

    var id: String {
        records
            .map { $0.transaction.plaidTransactionId ?? $0.transaction.id.uuidString }
            .sorted()
            .joined(separator: ":")
    }

    var possibleDuplicateAmount: Double {
        amount * Double(max(records.count - 1, 0))
    }
}

enum DuplicateChargeDetector {
    private struct MerchantScope: Hashable {
        let merchantKey: String
        let companyId: UUID?
        let accountId: String
        let currency: String
    }

    static func detect(
        records: [ResolvedTransaction],
        calendar: Calendar = Calendar(identifier: .gregorian)
    ) -> [DuplicateChargeAlert] {
        var calendar = calendar
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!

        let eligible = records.filter { record in
            let transaction = record.transaction
            return transaction.pending != true
                && (transaction.amount ?? 0) > 0
                && TransactionIntelligence.effectiveFlow(for: record) == .expense
                && !SubscriptionDetector.normalize(TransactionIntelligence.displayName(for: record)).isEmpty
        }
        let scoped = Dictionary(grouping: eligible) { record in
            MerchantScope(
                merchantKey: SubscriptionDetector.normalize(TransactionIntelligence.displayName(for: record)),
                companyId: record.companyId,
                accountId: record.accountId,
                currency: record.transaction.currency
            )
        }

        var alerts: [DuplicateChargeAlert] = []
        for (scope, merchantRecords) in scoped {
            let sorted = merchantRecords.sorted { $0.transaction.date < $1.transaction.date }
            var consumed = Set<UUID>()

            for base in sorted where !consumed.contains(base.id) {
                guard let baseDate = parseDate(base.transaction.date, calendar: calendar),
                      let baseAmount = base.transaction.amount else { continue }
                var cluster = [base]

                for candidate in sorted where candidate.id != base.id && !consumed.contains(candidate.id) {
                    guard let candidateDate = parseDate(candidate.transaction.date, calendar: calendar),
                          let candidateAmount = candidate.transaction.amount else { continue }
                    let days = abs(calendar.dateComponents([.day], from: baseDate, to: candidateDate).day ?? 999)
                    guard days <= 3, amountsMatch(baseAmount, candidateAmount) else { continue }
                    let basePlaidId = base.transaction.plaidTransactionId
                    let candidatePlaidId = candidate.transaction.plaidTransactionId
                    guard basePlaidId == nil || candidatePlaidId == nil || basePlaidId != candidatePlaidId else { continue }
                    cluster.append(candidate)
                }

                guard cluster.count >= 2 else { continue }
                cluster.forEach { consumed.insert($0.id) }
                alerts.append(DuplicateChargeAlert(
                    merchantKey: scope.merchantKey,
                    displayName: TransactionIntelligence.displayName(for: cluster.last ?? base),
                    amount: baseAmount,
                    currency: scope.currency,
                    companyId: scope.companyId,
                    records: cluster.sorted { $0.transaction.date > $1.transaction.date }
                ))
            }
        }

        return alerts.sorted {
            if $0.possibleDuplicateAmount == $1.possibleDuplicateAmount {
                return $0.displayName < $1.displayName
            }
            return $0.possibleDuplicateAmount > $1.possibleDuplicateAmount
        }
    }

    private static func amountsMatch(_ lhs: Double, _ rhs: Double) -> Bool {
        let tolerance = max(0.01, max(abs(lhs), abs(rhs)) * 0.005)
        return abs(lhs - rhs) <= tolerance
    }

    private static func parseDate(_ value: String, calendar: Calendar) -> Date? {
        let components = value.split(separator: "-", omittingEmptySubsequences: false)
        guard components.count == 3,
              let year = Int(components[0]),
              let month = Int(components[1]),
              let day = Int(components[2]) else { return nil }
        return calendar.date(from: DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day
        ))
    }

}

enum DuplicateChargeDismissalStore {
    private static let defaultsKey = "miloom.dismissedDuplicateChargeAlerts.v1"

    static func dismiss(_ alert: DuplicateChargeAlert, defaults: UserDefaults = .standard) {
        var dismissed = Set(defaults.stringArray(forKey: defaultsKey) ?? [])
        dismissed.insert(alert.id)
        defaults.set(Array(dismissed), forKey: defaultsKey)
    }

    static func isDismissed(_ alert: DuplicateChargeAlert, defaults: UserDefaults = .standard) -> Bool {
        Set(defaults.stringArray(forKey: defaultsKey) ?? []).contains(alert.id)
    }

    static func clear(_ alert: DuplicateChargeAlert, defaults: UserDefaults = .standard) {
        var dismissed = Set(defaults.stringArray(forKey: defaultsKey) ?? [])
        dismissed.remove(alert.id)
        defaults.set(Array(dismissed), forKey: defaultsKey)
    }
}

enum TransactionIntelligence {
    static func resolve(
        _ transaction: Transaction,
        companies: [Company],
        institutions: [Institution],
        cards: [FinancialCard]
    ) -> ResolvedTransaction {
        resolveAll(
            [transaction],
            companies: companies,
            institutions: institutions,
            cards: cards
        )[0]
    }

    static func resolveAll(
        _ transactions: [Transaction],
        companies: [Company],
        institutions: [Institution],
        cards: [FinancialCard],
        overrides: [TransactionOverride] = [],
        categoryRules: [TransactionCategoryRule] = []
    ) -> [ResolvedTransaction] {
        let companiesById = companies.reduce(into: [UUID: Company]()) { $0[$1.id] = $1 }
        let institutionsById = institutions.reduce(into: [UUID: Institution]()) { $0[$1.id] = $1 }
        var institutionsByAccountId: [String: Institution] = [:]
        var accountsByInstitutionId: [UUID: [String: InstitutionAccount]] = [:]
        for institution in institutions {
            var accountsById: [String: InstitutionAccount] = [:]
            for account in institution.accounts {
                accountsById[account.id] = account
                institutionsByAccountId[account.id] = institution
            }
            accountsByInstitutionId[institution.id] = accountsById
        }

        var cardsByAccountId: [String: FinancialCard] = [:]
        for card in cards {
            cardsByAccountId[card.id.uuidString] = card
            if let plaidAccountId = card.plaidAccountId?.nonEmpty {
                cardsByAccountId[plaidAccountId] = card
            }
        }
        let overridesByTransactionId = overrides.reduce(into: [UUID: TransactionOverride]()) {
            $0[$1.transactionId] = $1
        }
        let categoryRulesByMerchant = categoryRules.reduce(into: [String: TransactionCategoryRule]()) {
            $0[merchantRuleKey(scopeKey: $1.scopeKey, merchantKey: $1.merchantKey)] = $1
        }

        return transactions
            .map { transaction in
                let card = cardsByAccountId[transaction.accountId]
                let institution = transaction.institutionId.flatMap { institutionsById[$0] }
                    ?? institutionsByAccountId[transaction.accountId]
                let account = institution.flatMap {
                    accountsByInstitutionId[$0.id]?[transaction.accountId]
                }
                let resolvedCompanyId = transaction.companyId ?? card?.companyId ?? institution?.companyId
                let companyName = resolvedCompanyId.flatMap { companiesById[$0]?.name } ?? "Unassigned"
                let accountName = account?.name.nonEmpty
                    ?? card?.name.nonEmpty
                    ?? transaction.accountId.suffixLabel
                let institutionName = institution?.name.nonEmpty
                    ?? card?.institutionName?.nonEmpty
                    ?? "Connected account"
                let scopeKey = TransactionCategoryRule.scopeKey(companyId: resolvedCompanyId)
                let merchantKey = SubscriptionDetector.normalize(displayName(for: transaction))
                let categoryRule = merchantKey.isEmpty ? nil : categoryRulesByMerchant[
                    merchantRuleKey(scopeKey: scopeKey, merchantKey: merchantKey)
                ]

                return ResolvedTransaction(
                    transaction: transaction,
                    companyId: resolvedCompanyId,
                    companyName: companyName,
                    accountName: accountName,
                    institutionName: institutionName,
                    override: overridesByTransactionId[transaction.id],
                    categoryRule: categoryRule
                )
            }
            .sorted {
                if $0.transaction.date == $1.transaction.date {
                    return displayName(for: $0) < displayName(for: $1)
                }
                return $0.transaction.date > $1.transaction.date
            }
    }

    static func enrichedTransactions(from records: [ResolvedTransaction]) -> [Transaction] {
        records.compactMap { record in
            guard record.override?.flowOverride != .ignored else { return nil }
            var transaction = record.transaction
            if transaction.companyId == nil {
                transaction.companyId = record.companyId
            }
            if let merchantName = record.override?.merchantName?.nonEmpty {
                transaction.merchantName = merchantName
                transaction.name = merchantName
            }
            if let primary = categoryPrimary(for: record) {
                transaction.personalFinancePrimary = primary
            }
            if let detailed = categoryDetailed(for: record) {
                transaction.personalFinanceDetailed = detailed
            }
            switch record.override?.flowOverride {
            case .expense:
                transaction.amount = abs(transaction.amount ?? 0)
            case .income, .refund:
                transaction.amount = -abs(transaction.amount ?? 0)
            case .transfer:
                transaction.category = ["Transfer"]
            case .ignored:
                return nil
            case nil:
                break
            }
            return transaction
        }
    }

    static func displayName(for transaction: Transaction) -> String {
        transaction.merchantName?.nonEmpty
            ?? transaction.name?.nonEmpty
            ?? "Unknown transaction"
    }

    static func displayName(for record: ResolvedTransaction) -> String {
        record.override?.merchantName?.nonEmpty ?? displayName(for: record.transaction)
    }

    static func categoryPrimary(for record: ResolvedTransaction) -> String? {
        record.override?.categoryPrimary?.nonEmpty
            ?? record.categoryRule?.categoryPrimary.nonEmpty
            ?? record.transaction.personalFinancePrimary?.nonEmpty
            ?? record.transaction.category?.first?.nonEmpty
    }

    static func categoryDetailed(for record: ResolvedTransaction) -> String? {
        record.override?.categoryDetailed?.nonEmpty
            ?? record.categoryRule?.categoryDetailed?.nonEmpty
            ?? record.transaction.personalFinanceDetailed?.nonEmpty
            ?? record.transaction.category?.dropFirst().first?.nonEmpty
    }

    static func isFinancialMovement(_ transaction: Transaction) -> Bool {
        let personalFinance = [
            transaction.personalFinancePrimary,
            transaction.personalFinanceDetailed
        ]
            .compactMap { $0?.lowercased() }
            .joined(separator: " ")
        let legacyCategory = (transaction.category ?? []).joined(separator: " ").lowercased()
        let classification = "\(personalFinance) \(legacyCategory)"
        if ["transfer", "payment", "cash", "deposit", "withdrawal"].contains(where: classification.contains) {
            return true
        }

        let name = displayName(for: transaction).lowercased()
        let patterns = [
            #"\bzelle\b"#,
            #"\batm\b"#,
            #"\bwithdrawal\b"#,
            #"\bpayment to\b"#,
            #"\bautopay\b"#,
            #"\bmonthly payment\b"#,
            #"\b(card|loan) payment\b"#,
            #"\btransfer (to|from)\b"#,
            #"\bmobile check deposit\b"#
        ]
        return patterns.contains { name.range(of: $0, options: .regularExpression) != nil }
    }

    static func isStatementPayment(_ record: ResolvedTransaction) -> Bool {
        // A payment can carry the bank's name as its merchant and the payment label only in its description.
        let categories = [categoryPrimary(for: record), categoryDetailed(for: record)].compactMap { $0 }
        if categories.contains(where: { $0.localizedCaseInsensitiveContains("payment") }) { return true }
        let paymentLabel = #"(?i)^\s*(?:(?:online|automatic|mobile|credit card|loan|ach)\s+payment\b|payment(?:\s*$|[\s\-:]+(?:thank\s*you|received|to)\b))"#
        return [record.transaction.name, record.transaction.merchantName].compactMap { $0 }.contains {
            $0.range(of: paymentLabel, options: .regularExpression) != nil
        }
    }

    static func effectiveFlow(for record: ResolvedTransaction) -> TransactionFlowOverride {
        if let flowOverride = record.override?.flowOverride {
            return flowOverride
        }
        return record.briefingFlow ?? automaticFlow(for: record.transaction)
    }

    static func automaticFlow(for transaction: Transaction) -> TransactionFlowOverride {
        if isFinancialMovement(transaction) {
            return .transfer
        }
        return (transaction.amount ?? 0) < 0 ? .income : .expense
    }

    static func summary(for records: [ResolvedTransaction]) -> TransactionPortfolioSummary {
        var moneyOut = 0.0
        var moneyIn = 0.0
        var pendingCount = 0
        var financialMovementCount = 0

        for record in records {
            let transaction = record.transaction
            guard effectiveFlow(for: record) != .ignored else { continue }
            if transaction.pending == true {
                pendingCount += 1
                continue
            }
            let flow = effectiveFlow(for: record)
            if flow == .transfer {
                financialMovementCount += 1
                continue
            }
            let amount = transaction.amount ?? 0
            switch flow {
            case .expense:
                moneyOut += abs(amount)
            case .income, .refund:
                moneyIn += abs(amount)
            case .transfer, .ignored:
                break
            }
        }

        return TransactionPortfolioSummary(
            moneyOut: moneyOut,
            moneyIn: moneyIn,
            pendingCount: pendingCount,
            financialMovementCount: financialMovementCount
        )
    }

    static func matchesSearch(_ record: ResolvedTransaction, query: String) -> Bool {
        let normalizedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalizedQuery.isEmpty else { return true }
        let transaction = record.transaction
        let primaryCategory = categoryPrimary(for: record) ?? ""
        let detailedCategory = categoryDetailed(for: record) ?? ""
        let searchable = [
            displayName(for: record),
            transaction.name ?? "",
            record.companyName,
            record.accountName,
            record.institutionName,
            primaryCategory,
            primaryCategory.replacingOccurrences(of: "_", with: " "),
            detailedCategory,
            detailedCategory.replacingOccurrences(of: "_", with: " "),
            record.override?.note ?? "",
            (transaction.category ?? []).joined(separator: " ")
        ].joined(separator: " ").lowercased()
        return searchable.contains(normalizedQuery)
    }

    private static func merchantRuleKey(scopeKey: String, merchantKey: String) -> String {
        "\(scopeKey)|\(merchantKey)"
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    var suffixLabel: String {
        guard !isEmpty else { return "Unknown account" }
        return "Account •••• \(suffix(4))"
    }
}

struct PortfolioTransactionCenterView: View {
    @Bindable var vm: AppViewModel
    var initialTransactionID: UUID? = nil
    @Environment(MiloomDuoLayoutState.self) private var layout
    var initiallyShowsReviewQueue: Bool = false
    /// Scope embedded Finance reports and their drill-downs to one company.
    var embeddedCompanyID: UUID? = nil
    var embeddedSection: DuoTransactionSection = .all
    var usesGlassSummaryStyle = false
    var reportMonth: Binding<CashFlowMonth>? = nil
    var usesPhoneFinanceStyle = false
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var searchText = ""
    @State private var flowFilter: TransactionFlowFilter = .all
    @State private var postingFilter: TransactionPostingFilter = .all
    @State private var localMonth: CashFlowMonth = .current
    private var monthSelection: Binding<CashFlowMonth> { reportMonth ?? $localMonth }
    private var cashFlowMonth: CashFlowMonth { monthSelection.wrappedValue }
    @State private var selectedCompanyId: UUID?
    @State private var selectedAccountId: String?
    @State private var isSyncing = false
    @State private var syncError: String?
    @State private var showDuplicateReview = false
    @State private var showSpendingCategories = false
    @State private var showTaxOpportunities = false
    @State private var showNeedsReviewOnly = false
    @State private var dismissedDuplicateIds: Set<String> = []
    @State private var assigningTransactionId: UUID?
    @State private var assignmentError: String?
    @State private var allRecords: [ResolvedTransaction] = []
    @State private var detectedSubscriptions: [DetectedSubscription] = []
    @State private var analyzedDuplicateAlerts: [DuplicateChargeAlert] = []
    @State private var isPreparing = true
    @State private var analysisRevision = UUID()
    @State private var selectedTransaction: ResolvedTransaction?
    @State private var didApplyInitialRoute = false

    private var filteredRecords: [ResolvedTransaction] {
        allRecords.filter { record in
            let transaction = record.transaction
            if embeddedCompanyID != nil && embeddedSection == .transactions,
               !cashFlowMonth.containsTransactionDate(transaction.date) { return false }
            guard TransactionIntelligence.matchesSearch(record, query: searchText) else { return false }
            if showNeedsReviewOnly && TransactionIntelligence.effectiveFlow(for: record) == .ignored { return false }
            if showNeedsReviewOnly && record.companyId != nil && !record.accountId.isEmpty { return false }
            if let selectedCompanyId, record.companyId != selectedCompanyId { return false }
            if let selectedAccountId, record.accountId != selectedAccountId { return false }

            switch postingFilter {
            case .all: break
            case .posted where transaction.pending == true: return false
            case .pending where transaction.pending != true: return false
            default: break
            }

            let effectiveFlow = TransactionIntelligence.effectiveFlow(for: record)
            switch flowFilter {
            case .all: return true
            case .moneyOut: return effectiveFlow == .expense
            case .moneyIn: return effectiveFlow == .income || effectiveFlow == .refund
            case .ignored: return effectiveFlow == .ignored
            }
        }
    }

    private var groupedRecords: [(date: String, records: [ResolvedTransaction])] {
        Dictionary(grouping: filteredRecords, by: { $0.transaction.date })
            .map { (date: $0.key, records: $0.value) }
            .sorted { $0.date > $1.date }
    }

    private var cashFlowScopeRecords: [ResolvedTransaction] {
        allRecords.filter { record in
            if let selectedCompanyId, record.companyId != selectedCompanyId { return false }
            if let selectedAccountId, record.accountId != selectedAccountId { return false }
            return true
        }
    }

    private var cashFlowInsights: CashFlowInsightSnapshot {
        CashFlowInsightEngine.analyze(records: cashFlowScopeRecords, month: cashFlowMonth)
    }

    private var duplicateAlerts: [DuplicateChargeAlert] {
        analyzedDuplicateAlerts.filter {
            !dismissedDuplicateIds.contains($0.id) && !DuplicateChargeDismissalStore.isDismissed($0)
        }
    }

    private var duplicateTransactionIds: Set<UUID> {
        Set(duplicateAlerts.flatMap { $0.records.map(\.id) })
    }

    private var needsReviewRecords: [ResolvedTransaction] {
        allRecords.filter {
            TransactionIntelligence.effectiveFlow(for: $0) != .ignored
                && ($0.companyId == nil || $0.accountId.isEmpty)
        }
    }

    private enum AccountFilter: Hashable {
        case all, unassigned, account(String)
    }

    private var accountFilter: Binding<AccountFilter> {
        Binding {
            if layout.usesV3Appearance && showNeedsReviewOnly { return .unassigned }
            return selectedAccountId.map(AccountFilter.account) ?? .all
        } set: { filter in
            if layout.usesV3Appearance { showNeedsReviewOnly = filter == .unassigned }
            if case let .account(id) = filter { selectedAccountId = id }
            else { selectedAccountId = nil }
            if filter == .unassigned && flowFilter == .ignored { flowFilter = .all }
        }
    }

    private var accountFilterLabel: String? {
        if accountFilter.wrappedValue == .unassigned { return "Unassigned" }
        return accountOptions.first { $0.id == selectedAccountId }?.label
    }

    private var accountOptions: [(id: String, label: String)] {
        let grouped = Dictionary(grouping: allRecords, by: \.accountId)
        return grouped.compactMap { accountId, records in
            guard let first = records.first, !accountId.isEmpty else { return nil }
            return (accountId, "\(first.institutionName) · \(first.accountName)")
        }.sorted { $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
    }

    private var analysisInputSignature: Int {
        var hasher = Hasher()
        hasher.combine(embeddedCompanyID)
        for transaction in appState.transactions {
            hasher.combine(transaction.id)
            hasher.combine(transaction.companyId)
            hasher.combine(transaction.institutionId)
            hasher.combine(transaction.accountId)
            hasher.combine(transaction.amount)
            hasher.combine(transaction.date)
            hasher.combine(transaction.merchantName)
            hasher.combine(transaction.personalFinancePrimary)
            hasher.combine(transaction.personalFinanceDetailed)
            hasher.combine(transaction.pending)
        }
        appState.transactionOverrides.forEach { hasher.combine($0) }
        appState.transactionCategoryRules.forEach { hasher.combine($0) }
        appState.companies.forEach { hasher.combine($0) }
        appState.institutions.forEach { hasher.combine($0) }
        appState.cards.forEach { hasher.combine($0) }
        appState.subscriptions.forEach { hasher.combine($0) }
        return hasher.finalize()
    }

    private var flowFilterSelection: Binding<String> {
        Binding(
            get: { flowFilter.rawValue },
            set: {
                flowFilter = TransactionFlowFilter(rawValue: $0) ?? .all
                if flowFilter == .ignored { showNeedsReviewOnly = false }
            }
        )
    }

    private var postingFilterSelection: Binding<String> {
        Binding(
            get: { postingFilter.rawValue },
            set: { postingFilter = TransactionPostingFilter(rawValue: $0) ?? .all }
        )
    }

    @ViewBuilder
    var body: some View {
        if let embeddedCompanyID {
            embeddedTransactions(companyID: embeddedCompanyID)
                .task(id: analysisInputSignature) {
                    await rebuildAnalysis(showLoading: allRecords.isEmpty)
                }
        } else {
            transactionNavigation
                .presentationDetents([.fraction(0.92), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(24)
                .presentationBackground(Color(hex: "#1C1C1E"))
                .task(id: analysisInputSignature) {
                    await rebuildAnalysis(showLoading: allRecords.isEmpty)
                }
        }
    }

    private var taxReviewCount: Int {
        appState.businessExpenseReviews.filter {
            BusinessExpenseFilter.needsReview.includes($0) && $0.belongs(to: embeddedCompanyID)
        }.count
    }

    private var companyName: String {
        appState.companies.first { $0.id == embeddedCompanyID }?.name ?? ""
    }

    private var cashFlowActionBackground: Color {
        embeddedCompanyID == nil ? .zifrBG : Color(hex: "#0D4635")
    }

    private func embeddedTransactions(companyID: UUID) -> some View {
        VStack(spacing: 0) {
            if embeddedSection == .spendingCategories {
                SpendingCategorySheet(insights: cashFlowInsights, month: cashFlowMonth,
                    phoneCompanyName: companyName, inlineMonth: monthSelection,
                    isPreparing: isPreparing, transactionDetail: transactionDetail)
            } else if embeddedSection == .cashFlow && usesGlassSummaryStyle {
                if usesPhoneFinanceStyle {
                    phoneCashFlow
                        .environment(\.phoneMetricFill, PhoneBentoStyle.inactiveReportTile)
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Cash flow").font(.headline).accessibilityAddTraits(.isHeader)
                        if isPreparing {
                            MiloomLoadingIndicator("Preparing cash flow…")
                        } else if allRecords.isEmpty {
                            Text("No transactions for this company yet.").foregroundStyle(DuoGlassReportStyle.muted)
                            reportTransactionsButton
                        } else {
                            portraitCashFlow
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if usesPhoneFinanceStyle && embeddedSection == .transactions {
                PhoneFinanceActivitySheet(title: "Transactions", companyName: companyName) {
                    if isPreparing || (allRecords.isEmpty && isSyncing) {
                        loadingState(isPreparing ? "Preparing transactions…" : "Syncing all accounts…")
                    } else if allRecords.isEmpty && !showsDetectedSubscriptionsAbovePeriod {
                        taxOpportunitiesAction
                        emptyState
                    } else {
                        transactionSections
                    }
                }
            } else {
                transactionContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: embeddedSection == .cashFlow && usesGlassSummaryStyle ? nil : .infinity)
        .clipShape(RoundedRectangle(cornerRadius: usesPhoneFinanceStyle ? 0 : 20))
        .sheet(isPresented: $showTaxOpportunities) { TaxOpportunitiesView(initialCompanyId: companyID) }
        .sheet(isPresented: $showSpendingCategories) {
            SpendingCategorySheet(
                insights: cashFlowInsights, month: cashFlowMonth,
                phoneCompanyName: usesPhoneFinanceStyle ? companyName : nil,
                transactionDetail: transactionDetail
            )
        }
        .sheet(isPresented: $showDuplicateReview) {
            DuplicateChargeReviewSheet(
                alerts: duplicateAlerts,
                onDismissAlert: dismissDuplicate
            )
        }
        .sheet(item: $selectedTransaction, content: transactionDetail)
    }

    private func transactionDetail(_ record: ResolvedTransaction) -> TransactionDetailSheet {
        let match = layout.usesV3Appearance ? duplicateAlerts.first { alert in
            alert.records.contains { $0.id == record.id }
        } : nil
        return TransactionDetailSheet(
            record: record,
            duplicateMatch: match,
            onDismissMatch: dismissDuplicate,
            onSave: { draft in try await appState.saveTransactionOverride(draft, for: record) },
            onReset: { try await appState.resetTransactionOverride(for: record) }
        )
    }

    private func dismissDuplicate(_ alert: DuplicateChargeAlert) {
        DuplicateChargeDismissalStore.dismiss(alert)
        dismissedDuplicateIds.insert(alert.id)
    }

    private var transactionNavigation: some View {
        NavigationStack {
            transactionContent
            .navigationTitle("Transactions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(hex: "#1C1C1E"), for: .navigationBar)
            .toolbar { transactionToolbar }
            .sheet(isPresented: $showTaxOpportunities) { TaxOpportunitiesView() }
            .sheet(isPresented: $showSpendingCategories) {
                SpendingCategorySheet(
                    insights: cashFlowInsights,
                    month: cashFlowMonth,
                    transactionDetail: transactionDetail
                )
            }
            .sheet(isPresented: $showDuplicateReview) {
                DuplicateChargeReviewSheet(
                    alerts: duplicateAlerts,
                    onDismissAlert: dismissDuplicate
                )
            }
            .sheet(item: $selectedTransaction, content: transactionDetail)
        }
    }

    @ViewBuilder
    private var transactionContent: some View {
        ZStack {
            if embeddedCompanyID == nil {
                Color(hex: "#1C1C1E").ignoresSafeArea()
            }

            if usesGlassSummaryStyle && (isPreparing || allRecords.isEmpty) {
                DuoGlassReportBody {
                    portraitTransactionsTitle
                    if isPreparing || isSyncing {
                        loadingState(isPreparing ? "Preparing transactions…" : "Syncing all accounts…")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                    } else {
                        taxOpportunitiesAction
                        emptyState
                    }
                }
            } else if isPreparing {
                loadingState("Preparing transactions…")
            } else if allRecords.isEmpty && isSyncing {
                loadingState("Syncing all accounts…")
            } else if allRecords.isEmpty {
                VStack {
                    taxOpportunitiesAction.padding(20)
                    emptyState
                }
            } else {
                transactionList
            }
        }
    }

    @ViewBuilder
    private var transactionList: some View {
        if usesGlassSummaryStyle {
            DuoGlassReportBody {
                portraitTransactionsTitle
                transactionSections
            }
        } else {
            ScrollView {
                transactionSections
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    .padding(.bottom, 36)
            }
        }
    }

    private var portraitTransactionsTitle: some View {
        Text("Transactions")
            .font(.title2.bold())
            .accessibilityAddTraits(.isHeader)
    }

    private var transactionSections: some View {
        LazyVStack(alignment: .leading, spacing: usesPhoneFinanceStyle ? PhoneBentoSpacing.section : 16) {
            if embeddedSection == .all || embeddedSection == .cashFlow { cashFlowInsightsCard }
            if showsDetectedSubscriptionsAbovePeriod { detectedSubscriptionsBanner }
            if embeddedSection == .transactions && !usesPhoneFinanceStyle {
                MiloomMonthPicker(selection: monthSelection, anchorDate: Date(), usesSearchGlass: true)
            }
            if embeddedSection != .cashFlow {
                if usesPhoneFinanceStyle {
                    phoneCashFlowPanel {
                        VStack(spacing: PhoneBentoSpacing.item) {
                            HStack {
                                Text("Period").phoneSectionHeading(panelProvidesInset: true)
                                Spacer(minLength: 0)
                                phoneMonthPicker
                            }
                            searchAndFilters
                        }
                    }
                } else {
                    searchAndFilters
                }
                if layout.usesV3Appearance {
                    if let assignmentError {
                        Label(assignmentError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    }
                } else {
                    reviewQueueCard
                }

                if !showsDetectedSubscriptionsAbovePeriod { detectedSubscriptionsBanner }

                if filteredRecords.isEmpty {
                    filteredEmptyState
                } else {
                    ForEach(groupedRecords, id: \.date) { group in
                        transactionSection(group)
                    }
                }
            }
        }
        .background { CashFlowPullToRefresh { await syncAndRefresh() } }
    }

    private var showsDetectedSubscriptionsAbovePeriod: Bool {
        layout.isDuoDevice && embeddedSection == .transactions && usesPhoneFinanceStyle
    }

    private var detectedSubscriptionsBanner: some View {
        DetectedSubscriptionsBanner(detected: detectedSubscriptions, cardId: nil, cardName: "your accounts",
            isPersistent: showsDetectedSubscriptionsAbovePeriod, vm: vm)
    }

    @ToolbarContentBuilder
    private var transactionToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                Task { await syncAndRefresh() }
            } label: {
                if isSyncing {
                    ReportLoadingArtwork(width: 32)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .foregroundStyle(Color.zifrGold)
                }
            }
            .disabled(isSyncing)
            .accessibilityLabel(isSyncing ? "Syncing transactions" : "Sync available transactions")
        }
        ToolbarItem(placement: .principal) {
            Text("Transactions")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Color(hex: "#C1AA78"))
        }
        ToolbarItem(placement: .topBarTrailing) {
            Button("Done") { dismiss() }
                .fontWeight(.semibold)
        }
    }

    @ViewBuilder
    private var cashFlowInsightsCard: some View {
        if usesGlassSummaryStyle { portraitCashFlow } else { legacyCashFlowInsightsCard }
    }

    private var phoneCashFlowHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: PhoneBentoSpacing.item) {
                phoneCashFlowHeading
                Spacer(minLength: 0)
                phoneMonthPicker.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                phoneCashFlowHeading
                phoneMonthPicker
            }
        }
    }

    private var phoneCashFlowHeading: some View {
        Text("Cash flow").phoneSectionHeading(panelProvidesInset: true)
            .fixedSize(horizontal: true, vertical: false)
    }

    private var phoneMonthPicker: some View {
        MiloomMonthPicker(selection: monthSelection, anchorDate: Date(), usesPhoneFinanceStyle: true)
    }

    private var phoneCashFlow: some View {
        let insights = cashFlowInsights
        return VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
            if layout.usesExpandedDuoDesign && reportMonth != nil {
                if !isPreparing { reportTransactionsButton }
            } else {
                phoneCashFlowPanel {
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                        phoneCashFlowHeader
                        if isPreparing {
                            MiloomLoadingIndicator("Preparing cash flow…")
                        } else if allRecords.isEmpty {
                            Text("No transactions for this company yet.")
                                .foregroundStyle(.white.opacity(0.66))
                        } else {
                            PhoneFinanceMetricTile("Net cash flow", value: signedCurrency(insights.current.net),
                                prominent: true, footer: cashFlowComparisonText(insights))
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: PhoneBentoSpacing.item) { phoneCashFlowFigures(insights) }
                                VStack(spacing: PhoneBentoSpacing.item) { phoneCashFlowFigures(insights) }
                            }
                            if let syncError {
                                Label(syncError, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(DuoHologram.coral)
                            }
                        }
                        if !isPreparing {
                            reportTransactionsButton
                            if !allRecords.isEmpty {
                                phoneSpendingButton(insights)
                            }
                        }
                    }
                }
            }

            if !isPreparing && !allRecords.isEmpty {
                phoneTaxButton
                phoneLargestTransactions(insights.largestTransactions)
            }
        }
        .foregroundStyle(.white)
    }

    private func phoneCashFlowPanel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(PhoneBentoSpacing.panelInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { PhoneReportSectionGlass() }
    }

    @ViewBuilder
    private func phoneCashFlowFigures(_ insights: CashFlowInsightSnapshot) -> some View {
        PhoneFinanceMetricTile("Money in", value: formatCurrency(insights.current.moneyIn))
        PhoneFinanceMetricTile("Money out", value: formatCurrency(insights.current.moneyOut))
    }

    private func phoneSpendingButton(_ insights: CashFlowInsightSnapshot) -> some View {
        let categories = insights.expenseCategories.count
        let categorySubtitle = categories == 0 ? "No spending in this period"
            : "Explore \(categories) \(categories == 1 ? "category" : "categories")"
        return Button { showSpendingCategories = true } label: {
            PhoneCashFlowActionLabel(icon: "chart.pie", title: "Spending by Category", subtitle: categorySubtitle)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens a pie chart with transactions by category")
    }

    private var phoneTaxButton: some View {
        let taxSubtitle = taxReviewCount > 0 ? "\(taxReviewCount) potential business expenses to review"
            : "Find and organize potential business expenses"
        return Button { showTaxOpportunities = true } label: {
            PhoneCashFlowActionLabel(icon: "doc.text.magnifyingglass", title: "Tax Opportunities", subtitle: taxSubtitle)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("taxOpportunitiesButton")
        .accessibilityHint("Opens business expense review across your accounts")
    }

    private func phoneLargestTransactions(_ records: [ResolvedTransaction]) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Text("Largest transactions").phoneSectionHeading()

            phoneCashFlowPanel {
                if records.isEmpty {
                    Text("No posted transactions this month.")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.66))
                        .padding(.vertical, PhoneBentoSpacing.item)
                } else {
                    VStack(spacing: 0) {
                        ForEach(records) { record in
                            let isExpense = TransactionIntelligence.effectiveFlow(for: record) == .expense
                            let amount = abs(record.transaction.amount ?? 0)
                            Button { selectedTransaction = record } label: {
                                PhoneCashFlowActionLabel(title: TransactionIntelligence.displayName(for: record),
                                    subtitle: record.shortDateLabel,
                                    amount: signedCurrency(isExpense ? -amount : amount, currency: record.transaction.currency))
                            }
                            .buttonStyle(.plain)
                            if record.id != records.last?.id {
                                Divider().overlay(Color.white.opacity(0.10)).padding(.horizontal, PhoneBentoSpacing.tileInset)
                            }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var portraitCashFlow: some View {
        let insights = cashFlowInsights
        return VStack(alignment: .leading, spacing: 14) {
            MiloomMonthPicker(selection: monthSelection, anchorDate: Date())
            VStack(alignment: .leading, spacing: 4) {
                Text("Net cash flow")
                    .font(.subheadline)
                    .foregroundStyle(DuoGlassReportStyle.muted)
                Text(signedCurrency(insights.current.net))
                    .font(.largeTitle.bold())
                    .monospacedDigit()
                    .foregroundStyle(Color.zifrGold)
            }
            .accessibilityElement(children: .combine)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) {
                    cashFlowFigure("Money in", amount: insights.current.moneyIn, icon: "arrow.down.left")
                    Spacer(minLength: 4)
                    moneyOutFigure(insights)
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 10) {
                    cashFlowFigure("Money in", amount: insights.current.moneyIn, icon: "arrow.down.left")
                    moneyOutFigure(insights)
                }
            }
            Divider().overlay(DuoGlassReportStyle.border)
            Text(cashFlowComparisonText(insights))
                .font(.caption)
                .foregroundStyle(DuoGlassReportStyle.muted)

            VStack(spacing: 8) {
                if embeddedSection == .cashFlow { reportTransactionsButton }
                spendingByCategory(insights)
                taxOpportunitiesAction
                if embeddedSection == .cashFlow { largestPurchasesSection(insights.largestPurchases) }
            }
            if let syncError {
                Label(syncError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(DuoHologram.coral)
            }
        }
    }

    @ViewBuilder private var reportTransactionsButton: some View {
        if let companyID = embeddedCompanyID {
            DuoReportTransactionsButton(vm: vm, companyID: companyID, month: monthSelection,
                                        usesPhoneFinanceStyle: usesPhoneFinanceStyle)
        }
    }

    @ViewBuilder private func largestPurchasesSection(_ purchases: [ResolvedTransaction]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Largest outflows")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.zifrGold)
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 10)
            if purchases.isEmpty {
                Text("No posted purchases this month.")
                    .font(.subheadline)
                    .foregroundStyle(DuoGlassReportStyle.muted)
                    .padding(.vertical, 10)
            }
            ForEach(purchases) { record in
                Button { selectedTransaction = record } label: {
                    insightActionRow(icon: "arrow.up.right.circle", title: TransactionIntelligence.displayName(for: record),
                        subtitle: record.shortDateLabel,
                        trailing: formatCurrency(abs(record.transaction.amount ?? 0), currency: record.transaction.currency))
                }
                .buttonStyle(.plain)
                if record.id != purchases.last?.id { Divider() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func moneyOutFigure(_ insights: CashFlowInsightSnapshot) -> some View {
        let figure = cashFlowFigure("Money out", amount: insights.current.moneyOut, icon: "arrow.up.right")
        if embeddedSection == .cashFlow {
            spendingCategoryShortcut {
                HStack { figure; Image(systemName: "chevron.right").font(.caption) }
            }
        } else {
            figure
        }
    }

    private func spendingCategoryShortcut<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        Button { showSpendingCategories = true } label: {
            label()
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows spending by category")
    }

    private func cashFlowFigure(_ title: String, amount: Double, icon: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.zifrGold)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.caption).foregroundStyle(DuoGlassReportStyle.muted)
                Text(formatCurrency(amount)).font(.headline).monospacedDigit()
            }
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
    }

    private var taxOpportunitiesAction: some View {
        TaxOpportunitiesButton(count: taxReviewCount, backgroundColor: cashFlowActionBackground,
            usesGlassSummaryStyle: usesGlassSummaryStyle) { showTaxOpportunities = true }
    }

    private var legacyCashFlowInsightsCard: some View {
        let insights = cashFlowInsights
        return ZifrSheetCard(
            title: "CASH-FLOW INSIGHTS",
            icon: "waveform.path.ecg",
            subtitle: cashFlowMonth.title().uppercased(),
            showsBorder: embeddedCompanyID != nil,
            usesClearGlass: embeddedCompanyID != nil,
            contentHorizontalPadding: 20,
            contentTopPadding: 18,
            contentBottomPadding: 18,
            contentSpacing: 16,
            trailing: {
                if let syncError {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .accessibilityLabel(syncError)
                }
            },
            content: {
                VStack(alignment: .leading, spacing: 16) {
                    MiloomMonthPicker(selection: monthSelection, anchorDate: Date(), usesSearchGlass: embeddedCompanyID != nil)

                    if insights.hasCurrentActivity {
                        cashFlowNetSummary(insights)
                        spendingByCategory(insights)
                        TaxOpportunitiesButton(count: taxReviewCount, backgroundColor: cashFlowActionBackground) { showTaxOpportunities = true }

                        VStack(spacing: 0) {
                            if let largestExpense = insights.largestExpense {
                                Button {
                                    selectedTransaction = largestExpense
                                } label: {
                                    insightActionRow(
                                        icon: "arrow.up.right.circle.fill",
                                        title: TransactionIntelligence.displayName(for: largestExpense),
                                        subtitle: "Largest outflow · \(largestExpense.shortDateLabel)",
                                        trailing: formatCurrency(abs(largestExpense.transaction.amount ?? 0))
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityHint("Opens this transaction for review")
                            }
                        }
                        .background(Color(hex: "#2C2C2E"))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14)
                                .stroke(Color.white.opacity(0.06), lineWidth: 1)
                        )
                    } else {
                        TaxOpportunitiesButton(count: taxReviewCount, backgroundColor: cashFlowActionBackground) { showTaxOpportunities = true }
                        HStack(spacing: 12) {
                            Image(systemName: "calendar.badge.exclamationmark")
                                .font(.system(size: 19, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.35))
                            VStack(alignment: .leading, spacing: 3) {
                                Text("No activity in \(cashFlowMonth.title())")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.white)
                                Text("Sync Plaid or choose another company or account to analyze the selected period.")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.45))
                            }
                        }
                    }
                }
            }
        )
    }

    private func cashFlowNetSummary(_ insights: CashFlowInsightSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("NET CASH FLOW")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.6)
                    .foregroundStyle(Color.white.opacity(0.52))
                Text(signedCurrency(insights.current.net))
                    .font(.system(size: 28, weight: .black, design: .rounded))
                    .foregroundStyle(netCashFlowColor(insights.current.net))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }

            HStack(spacing: 12) {
                cashFlowMetric(
                    title: "MONEY IN",
                    value: formatCurrency(insights.current.moneyIn),
                    color: embeddedCompanyID == nil ? Color.zifrBG : .white
                )
                cashFlowMetric(
                    title: "MONEY OUT",
                    value: formatCurrency(insights.current.moneyOut),
                    color: .white
                )
            }

            Label(
                cashFlowComparisonText(insights),
                systemImage: cashFlowComparisonIcon(insights)
            )
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
        }
        .padding(18)
        .background(embeddedCompanyID == nil ? Color(hex: "#2C2C2E") : .clear)
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .overlay(
            RoundedRectangle(cornerRadius: 15)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(hex: "#918457"),
                            Color(hex: "#918457").opacity(0.3)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: embeddedCompanyID == nil ? 1.5 : 0
                )
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(cashFlowAccessibilityLabel(insights))
    }

    private func cashFlowMetric(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .tracking(0.5)
                .foregroundStyle(Color.white.opacity(0.52))
            Text(value)
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.black.opacity(0.18))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func insightActionRow(
        icon: String,
        title: String,
        subtitle: String,
        trailing: String
    ) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Color.zifrGold)
                .frame(width: 34, height: 34)
                .background(Color.zifrGold.opacity(0.12))
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.43))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Text(trailing)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(Color.zifrGold)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
    }

    private func spendingByCategory(_ insights: CashFlowInsightSnapshot) -> some View {
        let categoryCount = insights.expenseCategories.count
        let categoryNoun = usesGlassSummaryStyle && categoryCount == 1 ? "category" : "categories"
        return Button {
            showSpendingCategories = true
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "chart.pie.fill")
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(Color.zifrGold)
                    .frame(width: 30, height: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Spending by Category")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                    Text(insights.expenseCategories.isEmpty
                        ? "No spending in this period"
                        : "Explore \(categoryCount) \(categoryNoun)")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(usesGlassSummaryStyle ? DuoGlassReportStyle.muted : Color.white.opacity(0.75))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(usesGlassSummaryStyle ? Color.zifrGold : .white)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens a pie chart with transactions by category")
        .background {
            if usesGlassSummaryStyle {
                let shape = RoundedRectangle(cornerRadius: 14)
                shape.fill(DuoGlassReportStyle.tile)
                    .overlay {
                        shape.strokeBorder(DuoGlassReportStyle.border)
                            .allowsHitTesting(false)
                    }
            } else {
                RoundedRectangle(cornerRadius: 14).fill(cashFlowActionBackground)
            }
        }
    }

    private func cashFlowComparisonText(_ insights: CashFlowInsightSnapshot) -> String {
        let previousMonth = cashFlowMonth.previous(in: .current).title()
        guard insights.previous.transactionCount > 0 else {
            return "No activity in \(previousMonth) to compare"
        }
        let direction = insights.netChange >= 0 ? "better" : "lower"
        return "\(formatCurrency(abs(insights.netChange))) \(direction) than \(previousMonth)"
    }

    private func cashFlowAccessibilityLabel(_ insights: CashFlowInsightSnapshot) -> String {
        "\(cashFlowMonth.title()). Net cash flow \(signedCurrency(insights.current.net)). "
            + "Income \(formatCurrency(insights.current.moneyIn)). "
            + "Outflow \(formatCurrency(insights.current.moneyOut)). "
            + cashFlowComparisonText(insights)
    }

    private func cashFlowComparisonIcon(_ insights: CashFlowInsightSnapshot) -> String {
        guard insights.previous.transactionCount > 0 else { return "minus.circle" }
        return insights.netChange >= 0 ? "arrow.up.right" : "arrow.down.right"
    }

    private func netCashFlowColor(_ value: Double) -> Color {
        if embeddedCompanyID != nil { return .zifrGold }
        if value > 0.005 { return Color.zifrBG }
        if value < -0.005 { return .orange }
        return .white
    }

    private func signedCurrency(_ value: Double, currency: String = "USD") -> String {
        if value > 0.005 { return "+\(formatCurrency(value, currency: currency))" }
        if value < -0.005 { return "−\(formatCurrency(abs(value), currency: currency))" }
        return formatCurrency(0, currency: currency)
    }

    @Environment(\.dynamicTypeSize) private var typeSize

    private var searchAndFilters: some View {
        let placeholder: LocalizedStringKey = usesPhoneFinanceStyle ? "Search transactions" : "Search merchant, account, or company"
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Color.white.opacity(0.45))
                TextField(placeholder, text: $searchText,
                    prompt: usesGlassSummaryStyle
                        ? Text(placeholder).foregroundStyle(DuoGlassReportStyle.muted)
                        : nil)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(.white)
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Color.white.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: usesGlassSummaryStyle ? nil : 44)
            .frame(minHeight: usesGlassSummaryStyle ? 44 : nil)
            .background(usesPhoneFinanceStyle ? PhoneBentoStyle.financialTile : usesGlassSummaryStyle ? DuoGlassReportStyle.panel : Color(hex: "#2C2C2E"))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay {
                let shape = RoundedRectangle(cornerRadius: 10)
                if usesPhoneFinanceStyle {
                    EmptyView()
                } else if usesGlassSummaryStyle {
                    shape.strokeBorder(DuoGlassReportStyle.border)
                        .allowsHitTesting(false)
                } else {
                    shape.stroke(Color.white.opacity(0.06), lineWidth: 1)
                }
            }

            if usesPhoneFinanceStyle {
                let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                layout { portraitFilterMenus }
            } else if usesGlassSummaryStyle {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { portraitFilterMenus }
                        .fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 8) { portraitFilterMenus }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                legacyFilterControls
            }

            if showNeedsReviewOnly && !layout.usesV3Appearance {
                clearReviewFilter
            }
        }
    }

    @ViewBuilder private var portraitFilterMenus: some View {
        let account = accountFilterLabel
        portraitFilterMenu(field: "Account", value: account ?? "All", title: account ?? "All Accounts",
            icon: "creditcard"
        ) {
            accountFilterPicker
        }
        portraitFilterMenu(field: "Flow", value: flowFilter.rawValue, title: "Flow · \(flowFilter.rawValue)", icon: "arrow.up.arrow.down") {
            Picker("Flow", selection: flowFilterSelection) {
                ForEach(TransactionFlowFilter.allCases) { option in
                    Text(option.rawValue).tag(option.rawValue)
                }
            }
        }
        portraitFilterMenu(field: "Status", value: postingFilter.rawValue, title: "Status · \(postingFilter.rawValue)", icon: "checkmark.circle") {
            Picker("Posting status", selection: postingFilterSelection) {
                ForEach(TransactionPostingFilter.allCases) { option in
                    Text(option.rawValue).tag(option.rawValue)
                }
            }
        }
    }

    private var accountFilterPicker: some View {
        Picker("Account", selection: accountFilter) {
            Text("All Accounts").tag(AccountFilter.all)
            if layout.usesV3Appearance { Text("Unassigned").tag(AccountFilter.unassigned) }
            ForEach(accountOptions, id: \.id) { account in
                Text(account.label).tag(AccountFilter.account(account.id))
            }
        }
    }

    @ViewBuilder
    private func portraitFilterMenu<Content: View>(
        field: LocalizedStringKey, value: String, title: String, icon: String, @ViewBuilder content: () -> Content
    ) -> some View {
        let menu = Menu(content: content) {
            if usesPhoneFinanceStyle {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text(field).font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    HStack(spacing: 4) {
                        Text(value).font(PhoneBentoStyle.rowTitle).lineLimit(2)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.caption2).accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, PhoneBentoSpacing.tileInset)
                .padding(.vertical, PhoneBentoSpacing.item)
                .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
                .background(PhoneBentoStyle.inactiveReportTile, in: RoundedRectangle(cornerRadius: 12))
            } else {
                HStack(spacing: 5) {
                    Label(title, systemImage: icon)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .accessibilityHidden(true)
                }
                .font(.caption.weight(.semibold))
            }
        }
        if usesPhoneFinanceStyle {
            menu.buttonStyle(.plain).accessibilityLabel(Text(field)).accessibilityValue(value)
        } else if #available(iOS 26.0, *) {
            menu.menuStyle(.button).buttonStyle(.glass(.clear)).controlSize(.large)
        } else {
            menu.buttonStyle(.bordered)
        }
    }

    @ViewBuilder private var legacyFilterControls: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if embeddedCompanyID == nil {
                    filterMenu(
                        title: selectedCompanyId.flatMap { id in appState.companies.first { $0.id == id }?.name } ?? "All Companies",
                        icon: "building.2"
                    ) {
                        Button("All Companies") { selectedCompanyId = nil }
                        ForEach(appState.companies.sorted { $0.name < $1.name }) { company in
                            Button(company.name) { selectedCompanyId = company.id }
                        }
                    }
                }

                filterMenu(
                    title: accountFilterLabel ?? "All Accounts",
                    icon: "creditcard"
                ) {
                    Button("All Accounts") { accountFilter.wrappedValue = .all }
                    if layout.usesV3Appearance {
                        Button("Unassigned") { accountFilter.wrappedValue = .unassigned }
                    }
                    ForEach(accountOptions, id: \.id) { account in
                        Button(account.label) { accountFilter.wrappedValue = .account(account.id) }
                    }
                }
            }
        }

        CustomSegmentedControl(
            options: TransactionFlowFilter.allCases.map(\.rawValue),
            selection: flowFilterSelection
        )

        CustomSegmentedControl(
            options: TransactionPostingFilter.allCases.map(\.rawValue),
            selection: postingFilterSelection
        )
    }

    private var clearReviewFilter: some View {
        Button {
            showNeedsReviewOnly = false
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text("Needs Review")
                Image(systemName: "xmark.circle.fill")
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.orange)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(Color.orange.opacity(0.12))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var reviewQueueCard: some View {
        if !duplicateAlerts.isEmpty || !needsReviewRecords.isEmpty {
            ZifrSheetCard(
                title: "REVIEW QUEUE",
                icon: "checklist",
                subtitle: "No data is changed automatically",
                usesClearGlass: usesGlassSummaryStyle
            ) {
                VStack(alignment: .leading, spacing: 12) {
                    if !duplicateAlerts.isEmpty {
                        Button {
                            showDuplicateReview = true
                        } label: {
                            reviewQueueRow(
                                icon: "rectangle.on.rectangle.badge.exclamationmark",
                                title: "\(duplicateAlerts.count) possible duplicate\(duplicateAlerts.count == 1 ? "" : "s")",
                                subtitle: "Review nearly identical charges within three days",
                                color: .orange
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    if !needsReviewRecords.isEmpty {
                        Button {
                            showNeedsReviewOnly = true
                            selectedCompanyId = nil
                            selectedAccountId = nil
                            postingFilter = .all
                            flowFilter = .all
                            searchText = ""
                        } label: {
                            reviewQueueRow(
                                icon: "building.2.crop.circle",
                                title: "\(needsReviewRecords.count) unassigned transaction\(needsReviewRecords.count == 1 ? "" : "s")",
                                subtitle: "Plaid account or company context needs review",
                                color: Color.zifrGold
                            )
                        }
                        .buttonStyle(.plain)
                    }

                    if let assignmentError {
                        Label(assignmentError, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    private func reviewQueueRow(icon: String, title: String, subtitle: String, color: Color) -> some View {
        HStack(spacing: 11) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.12))
                .clipShape(Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                Text(subtitle)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.45))
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.3))
        }
        .padding(12)
        .background(usesGlassSummaryStyle ? DuoGlassReportStyle.panel : Color(hex: "#2C2C2E"))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        )
    }

    private func filterMenu<Content: View>(
        title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        Menu(content: content) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .foregroundStyle(Color(hex: "#C1AA78"))
                Text(title)
                    .lineLimit(1)
                    .foregroundStyle(.white)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.45))
            }
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(Color(hex: "#2C2C2E"))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.white.opacity(0.06), lineWidth: 1)
            )
        }
    }

    private func transactionSection(_ group: (date: String, records: [ResolvedTransaction])) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if usesPhoneFinanceStyle {
                Text(sectionDate(group.date).capitalized).phoneSectionHeading()
                transactionRows(group.records)
                    .padding(.horizontal, PhoneBentoSpacing.panelInset)
                    .padding(.vertical, PhoneBentoSpacing.label)
                    .background { PhoneReportSectionGlass() }
            } else {
                Text(sectionDate(group.date))
                    .font(.system(size: 11, weight: .bold))
                    .tracking(0.8)
                    .foregroundStyle(usesGlassSummaryStyle ? DuoGlassReportStyle.muted : Color.white.opacity(0.45))
                    .padding(.leading, 4)

                if usesGlassSummaryStyle {
                    transactionRows(group.records)
                        .background(DuoGlassReportStyle.tile, in: RoundedRectangle(cornerRadius: 14))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14).strokeBorder(DuoGlassReportStyle.border)
                                .allowsHitTesting(false)
                        }
                } else {
                    transactionRows(group.records)
                        .background(Color.black.opacity(0.70))
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(
                                    LinearGradient(
                                        colors: [
                                            Color(hex: "#918457").opacity(0.7),
                                            Color(hex: "#918457").opacity(0.2)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 1
                                )
                        )
                }
            }
        }
    }

    private func transactionRows(_ records: [ResolvedTransaction]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(records.enumerated()), id: \.element.id) { index, record in
                transactionRow(record)
                if index < records.count - 1 {
                    Divider().overlay(Color.white.opacity(0.07)).padding(.leading, usesPhoneFinanceStyle ? 0 : 58)
                }
            }
        }
    }

    private func transactionRow(_ record: ResolvedTransaction) -> some View {
        let transaction = record.transaction
        let assignableCompanies = appState.companies
            .filter { $0.userId == transaction.userId }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let row = HStack(spacing: usesPhoneFinanceStyle ? 6 : 12) {
            if !usesPhoneFinanceStyle {
                ZStack {
                    Circle()
                        .fill(usesGlassSummaryStyle ? Color.zifrGold.opacity(0.12) : transactionColor(record).opacity(0.16))
                        .frame(width: 42, height: 42)
                    Image(systemName: transactionIcon(record))
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(usesGlassSummaryStyle ? Color.zifrGold : transactionColor(record))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                if let review = appState.businessExpenseReviews.first(where: { $0.transactionId == record.id }) {
                    Text(review.statusLabel).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.zifrGold)
                }
                Text(TransactionIntelligence.displayName(for: record))
                    .font(usesPhoneFinanceStyle ? PhoneBentoStyle.rowTitle : .system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(usesPhoneFinanceStyle ? 2 : 1)
                HStack(spacing: 4) {
                    if !usesPhoneFinanceStyle {
                        Text(record.companyName)
                        Text("·")
                    }
                    Text(record.accountName)
                    if transaction.pending == true {
                        Text("· Pending")
                            .foregroundStyle(.orange)
                    }
                    if !layout.usesV3Appearance && duplicateTransactionIds.contains(record.id) {
                        Text("· Possible duplicate")
                            .foregroundStyle(.orange)
                    }
                    if record.override?.flowOverride == .ignored {
                        Text("· Ignored")
                            .foregroundStyle(Color.white.opacity(0.55))
                    } else if record.override != nil {
                        Text("· Reviewed")
                            .foregroundStyle(Color.zifrGold)
                    }
                }
                .font(usesPhoneFinanceStyle ? .caption : .system(size: 11, weight: .medium))
                .foregroundStyle(usesGlassSummaryStyle ? DuoGlassReportStyle.muted : Color.white.opacity(0.45))
                .lineLimit(1)
                if layout.usesV3Appearance && duplicateTransactionIds.contains(record.id) {
                    Text("Possible duplicate").font(.caption).foregroundStyle(Color.zifrGold)
                }
            }

            Spacer(minLength: 8)

            Text(signedAmount(for: record))
                .font(usesPhoneFinanceStyle ? PhoneBentoStyle.rowTitle.monospacedDigit() : .system(size: 14, weight: .bold, design: .rounded))
                .foregroundStyle(usesGlassSummaryStyle ? .white : transactionAmountColor(record))
                .lineLimit(1)

            if usesGlassSummaryStyle {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(usesPhoneFinanceStyle ? PhoneBentoStyle.secondaryInk : Color.zifrGold)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, usesPhoneFinanceStyle ? 0 : 12)
        .padding(.vertical, 11)
        .frame(minHeight: usesPhoneFinanceStyle ? 62 : nil)
        .contentShape(Rectangle())

        return VStack(spacing: 0) {
            if usesGlassSummaryStyle {
                Button { selectedTransaction = record } label: { row }
                    .buttonStyle(.plain)
            } else {
                row.onTapGesture { selectedTransaction = record }
                    .accessibilityAddTraits(.isButton)
            }

            if record.companyId == nil {
                Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 58)
                HStack(spacing: 10) {
                    Label("Assign a company", systemImage: "building.2")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.orange)
                    Spacer()
                    if assigningTransactionId == record.id {
                        MiloomLoadingIndicator().scaleEffect(0.8)
                    } else if assignableCompanies.isEmpty {
                        Text("No owned companies")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.4))
                    } else {
                        Menu {
                            ForEach(assignableCompanies) { company in
                                Button(company.name) {
                                    Task { await assign(record, to: company) }
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text("Choose")
                                Image(systemName: "chevron.down")
                                    .font(.system(size: 9, weight: .bold))
                            }
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .frame(height: 30)
                            .background(Color.zifrGold.opacity(0.22))
                            .clipShape(Capsule())
                        }
                    }
                }
                .padding(.leading, 58)
                .padding(.trailing, 12)
                .padding(.bottom, 10)
            } else if record.accountId.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                    Text("Plaid account link is missing; reconnect this institution to repair it.")
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.orange)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }
        }
    }

    private func loadingState(_ message: String) -> some View {
        VStack(spacing: 16) {
            ReportLoadingArtwork()
            Text(message)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "tray")
                .font(.system(size: 42))
                .foregroundStyle(Color.white.opacity(0.18))
            Text("No Transactions Yet")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
            Text(syncError ?? "Transactions update automatically. Sync to retrieve the latest available data from your connected accounts.")
                .font(.system(size: 13))
                .foregroundStyle(Color.white.opacity(0.5))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 36)
            Button("Sync Available Data") { Task { await syncAndRefresh() } }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .background(Color.zifrGold)
                .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    private var filteredEmptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 30))
                .foregroundStyle(Color.white.opacity(0.25))
            Text("No matching transactions")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
            Button("Clear Filters") {
                searchText = ""
                selectedCompanyId = nil
                selectedAccountId = nil
                flowFilter = .all
                postingFilter = .all
                showNeedsReviewOnly = false
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(Color.zifrGold)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
    }

    @MainActor
    private func syncAndRefresh() async {
        guard !isSyncing else { return }
        isSyncing = true
        syncError = nil
        do {
            try await PlaidService.shared.syncLatestAvailableData()
        } catch {
            let message = error.localizedDescription
            if !message.contains("No active Plaid connection") {
                syncError = message
            }
        }
        do {
            try await DataRepository.shared.refreshTransactions(appState: appState)
            await rebuildAnalysis()
        } catch {
            syncError = "Transactions could not be refreshed: \(error.localizedDescription)"
        }
        isSyncing = false
    }

    @MainActor
    private func rebuildAnalysis(showLoading: Bool = false) async {
        let revision = UUID()
        analysisRevision = revision
        if showLoading && allRecords.isEmpty {
            isPreparing = true
        }

        let transactions = appState.transactions
        let companies = appState.companies
        let institutions = appState.institutions
        let cards = appState.cards
        let subscriptions = appState.subscriptions
        let overrides = appState.transactionOverrides
        let categoryRules = appState.transactionCategoryRules
        let companyID = embeddedCompanyID

        let analysis = await Task.detached(priority: .userInitiated) {
            TransactionCenterAnalysis.prepare(
                transactions: transactions, companies: companies, institutions: institutions,
                cards: cards, subscriptions: subscriptions, overrides: overrides,
                categoryRules: categoryRules, companyID: companyID
            )
        }.value

        guard !Task.isCancelled, analysisRevision == revision else { return }
        allRecords = analysis.records
        detectedSubscriptions = analysis.detectedSubscriptions
        analyzedDuplicateAlerts = analysis.duplicateAlerts
        if !didApplyInitialRoute {
            didApplyInitialRoute = true
            showNeedsReviewOnly = initiallyShowsReviewQueue
            if let initialTransactionID {
                selectedTransaction = analysis.records.first { $0.id == initialTransactionID }
            }
        }
        isPreparing = false
    }

    @MainActor
    private func assign(_ record: ResolvedTransaction, to company: Company) async {
        guard record.transaction.userId == company.userId else {
            assignmentError = "Only a company you own can receive this transaction."
            return
        }

        assigningTransactionId = record.id
        assignmentError = nil
        defer { assigningTransactionId = nil }

        do {
            try await DataRepository.shared.assignPlaidTransaction(record.id, to: company.id)
            if let index = appState.transactions.firstIndex(where: { $0.id == record.id }) {
                appState.transactions[index].companyId = company.id
            }
        } catch {
            assignmentError = "Could not assign the transaction: \(error.localizedDescription)"
        }
    }

    private func transactionIcon(_ record: ResolvedTransaction) -> String {
        let transaction = record.transaction
        if transaction.pending == true { return "clock.fill" }
        switch TransactionIntelligence.effectiveFlow(for: record) {
        case .income: return "arrow.down.left"
        case .refund: return "arrow.uturn.left"
        case .transfer: return "arrow.left.arrow.right"
        case .ignored: return "eye.slash"
        case .expense: break
        }
        let category = [
            TransactionIntelligence.categoryPrimary(for: record),
            TransactionIntelligence.categoryDetailed(for: record)
        ].compactMap { $0 }.joined(separator: " ").lowercased()
        if category.contains("food") || category.contains("restaurant") { return "fork.knife" }
        if category.contains("travel") { return "airplane" }
        return "creditcard.fill"
    }

    private func transactionColor(_ record: ResolvedTransaction) -> Color {
        let transaction = record.transaction
        if transaction.pending == true { return .orange }
        switch TransactionIntelligence.effectiveFlow(for: record) {
        case .income, .refund: return Color.zifrGreen
        case .transfer: return Color.zifrGold
        case .ignored: return .gray
        case .expense: return Color(hex: "#1A7077")
        }
    }

    private func sectionDate(_ value: String) -> String {
        let input = DateFormatter()
        input.locale = Locale(identifier: "en_US_POSIX")
        input.dateFormat = "yyyy-MM-dd"
        guard let date = input.date(from: value) else { return value }

        if Calendar.current.isDateInToday(date) { return "TODAY" }
        if Calendar.current.isDateInYesterday(date) { return "YESTERDAY" }
        let output = DateFormatter()
        output.dateFormat = "EEEE, MMM d"
        return output.string(from: date).uppercased()
    }

    private func signedAmount(for record: ResolvedTransaction) -> String {
        let amount = record.transaction.amount ?? 0
        let currency = record.transaction.currency
        let absolute = formatCurrency(abs(amount), currency: currency)
        if abs(amount) <= 0.005 { return formatCurrency(0, currency: currency) }
        switch TransactionIntelligence.effectiveFlow(for: record) {
        case .income, .refund:
            return "+\(absolute)"
        case .expense:
            return "−\(absolute)"
        case .transfer, .ignored:
            return amount < 0 ? "+\(absolute)" : "−\(absolute)"
        }
    }

    private func transactionAmountColor(_ record: ResolvedTransaction) -> Color {
        switch TransactionIntelligence.effectiveFlow(for: record) {
        case .income, .refund: return Color.zifrGreen
        case .transfer: return Color.zifrGold
        case .ignored: return .gray
        case .expense: return .white
        }
    }

    private func formatCurrency(_ amount: Double, currency: String = "USD") -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: amount)) ?? "$\(String(format: "%.2f", amount))"
    }
}

private struct PhoneFinanceActivitySheet<Content: View>: View {
    let title: LocalizedStringKey
    let companyName: String
    @ViewBuilder let content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                HStack {
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                        Text(title).textCase(.uppercase).font(.callout.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        if !companyName.isEmpty {
                            Text(companyName).font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        }
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Text("Done").font(PhoneBentoStyle.rowTitle)
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .background(.white.opacity(0.10), in: Capsule())
                            .frame(minHeight: 44)
                    }.buttonStyle(.plain)
                }
                content()
            }
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.vertical, PhoneBentoSpacing.section)
        }
        .foregroundStyle(.white)
        .accessibilityIdentifier("finance.activityList")
        .scrollIndicators(.hidden)
        .background { PhoneReportLightLeak().ignoresSafeArea() }
        .toolbar(.hidden, for: .navigationBar)
    }
}

private struct DuoCompanyTransactionsSheet: View {
    let vm: AppViewModel
    let companyID: UUID
    @Binding var month: CashFlowMonth
    let usesPhoneFinanceStyle: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PortfolioTransactionCenterView(vm: vm, embeddedCompanyID: companyID,
                embeddedSection: .transactions, usesGlassSummaryStyle: true, reportMonth: $month,
                usesPhoneFinanceStyle: usesPhoneFinanceStyle)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
        .preferredColorScheme(.dark)
        .scrollIndicators(.hidden)
    }
}

private struct PhoneCashFlowActionLabel: View {
    var icon: String? = nil
    let title: String
    let subtitle: String
    var amount: String?

    var body: some View {
        HStack(spacing: PhoneBentoSpacing.item) {
            if let icon {
                Image(systemName: icon)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.58))
                    .frame(width: 17)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text(title).font(PhoneBentoStyle.rowTitle)
                Text(subtitle).font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let amount {
                Text(amount)
                    .font(PhoneBentoStyle.rowTitle)
                    .monospacedDigit()
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.forward")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.60))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, PhoneBentoSpacing.tileInset)
        .padding(.vertical, PhoneBentoSpacing.item)
        .frame(minHeight: amount == nil ? 50 : 44)
        .background(amount == nil ? PhoneBentoStyle.activeReportTile : Color.clear, in: RoundedRectangle(cornerRadius: 13))
        .contentShape(Rectangle())
    }
}

private struct DuoReportTransactionsButton: View {
    let vm: AppViewModel
    let companyID: UUID
    @Binding var month: CashFlowMonth
    var usesPhoneFinanceStyle = false
    @Namespace private var transition
    @State private var showsTransactions = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let tile = Button { showsTransactions = true } label: {
            if usesPhoneFinanceStyle {
                PhoneCashFlowActionLabel(icon: "list.bullet", title: "Transactions",
                    subtitle: month.title())
            } else {
                HStack(spacing: 14) {
                    Image(systemName: "list.bullet.rectangle.portrait")
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(Color.zifrGold)
                        .frame(width: 30)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Transactions").font(.subheadline.bold())
                        Text(month.title()).font(.caption).foregroundStyle(DuoGlassReportStyle.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.up").font(.caption.bold()).foregroundStyle(Color.zifrGold)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(minHeight: 64)
                .background {
                    let shape = RoundedRectangle(cornerRadius: 14)
                    shape.fill(DuoGlassReportStyle.tile)
                        .overlay { shape.strokeBorder(DuoGlassReportStyle.border) }
                }
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(usesPhoneFinanceStyle ? "finance.reportTransactions" : "duo.reportTransactions")
        .accessibilityHint("Opens this company’s transactions for the selected month")
        Group {
            if #available(iOS 18.0, *), !reduceMotion {
                tile.matchedTransitionSource(id: "transactions", in: transition) { source in
                    source.clipShape(.rect(cornerRadius: 14))
                }
            } else {
                tile
            }
        }
        .sheet(isPresented: $showsTransactions) {
            let sheet = DuoCompanyTransactionsSheet(vm: vm, companyID: companyID, month: $month, usesPhoneFinanceStyle: usesPhoneFinanceStyle)
                .presentationDragIndicator(.visible)
            if #available(iOS 18.0, *), !reduceMotion {
                sheet.navigationTransition(.zoom(sourceID: "transactions", in: transition))
            } else {
                sheet
            }
        }
    }
}

struct TransactionOverrideDraft: Equatable {
    var merchantName: String?
    var categoryPrimary: String?
    var categoryDetailed: String?
    var flowOverride: TransactionFlowOverride?
    var note: String?
    var rememberCategory: Bool = false
    var categoryChanged: Bool = false
}

private struct SpendingComparisonCategory: Identifiable {
    let id: String
    let label: String
    let current: Double
    let previous: Double
    let share: Double

    var axisLabel: String {
        switch id {
        case "GENERAL_MERCHANDISE": "Shopping"
        case "GENERAL_SERVICES": "Services"
        case "RENT_AND_UTILITIES": "Rent & utilities"
        case "FOOD_AND_DRINK": "Food & drink"
        case "TRANSPORTATION": "Transport"
        default: label
        }
    }
}

private struct SpendingComparisonChart: View {
    let categories: [SpendingComparisonCategory]
    let month: CashFlowMonth
    let selectedID: String?
    let currency: String
    var showsMonthRoles = false
    let onSelect: (SpendingComparisonCategory) -> Void

    @Environment(\.dynamicTypeSize) private var typeSize

    private let barColor = Color.zifrGreen

    private var previousMonth: CashFlowMonth { month.previous(in: .current) }

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            let legendLayout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: PhoneBentoSpacing.label))
                : AnyLayout(HStackLayout(spacing: PhoneBentoSpacing.panelInset))
            legendLayout {
                Label {
                    Text(showsMonthRoles
                         ? (month == .current ? "Current month · " : "Selected month · ") + monthLabel(month)
                         : monthLabel(month))
                } icon: {
                    RoundedRectangle(cornerRadius: 2).fill(barColor).frame(width: 10, height: 10)
                }
                Label {
                    Text(showsMonthRoles ? "Previous month · " + monthLabel(previousMonth) : monthLabel(previousMonth))
                } icon: {
                    Capsule().fill(Color.miloomGold).frame(width: 14, height: 2)
                }
            }
            .font(.caption)
            .foregroundStyle(PhoneBentoStyle.secondaryInk)
            .padding(.leading, PhoneBentoSpacing.panelInset)
            GeometryReader { geometry in
                let width = max(geometry.size.width, CGFloat(categories.count) * 61 + 36)
                ScrollView(.horizontal) {
                    chart.padding(.top, 6).frame(width: width, height: geometry.size.height)
                }
                .scrollIndicators(.hidden)
            }
            .frame(height: typeSize.isAccessibilitySize ? 232 : 196)
        }
    }

    private var chart: some View {
        Chart {
            ForEach(categories) { category in
                BarMark(
                    x: .value("Category", category.id),
                    y: .value("Selected month", category.current),
                    width: .ratio(0.62)
                )
                .foregroundStyle(barColor.opacity(category.id == selectedID ? 1 : 0.70))
                .cornerRadius(4)
                .accessibilityHidden(true)
            }

            ForEach(categories) { category in
                LineMark(
                    x: .value("Category", category.id),
                    y: .value("Previous month", category.previous)
                )
                .foregroundStyle(Color.miloomGold)
                .lineStyle(StrokeStyle(lineWidth: 2))
                .symbol {
                    Circle().fill(Color.miloomGold).frame(width: 5, height: 5)
                }
                .accessibilityHidden(true)
            }
        }
        .chartXScale(domain: categories.map(\.id))
        .chartXAxis {
            AxisMarks(values: categories.map(\.id)) { value in
                AxisValueLabel(collisionResolution: .disabled) {
                    if let id = value.as(String.self), let category = categories.first(where: { $0.id == id }) {
                        Text(category.axisLabel)
                            .font(.caption2)
                            .foregroundStyle(category.id == selectedID ? .white : PhoneBentoStyle.secondaryInk)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .frame(width: 60)
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine().foregroundStyle(.white.opacity(0.14))
                AxisValueLabel {
                    if let amount = value.as(Double.self) {
                        Text((currency == "USD" ? "$" : "") + amount.formatted(.number.notation(.compactName)))
                            .font(.caption2)
                            .foregroundStyle(PhoneBentoStyle.secondaryInk)
                    }
                }
            }
        }
        .chartLegend(.hidden)
        .chartOverlay { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let plot = geometry[anchor]
                    let controls = HStack(spacing: 0) {
                        ForEach(categories) { category in
                            Button { onSelect(category) } label: {
                                Color.clear
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(category.label)
                            .accessibilityValue(
                                "\(monthLabel(month)) \(category.current.formatted(.currency(code: currency))), \(monthLabel(previousMonth)) \(category.previous.formatted(.currency(code: currency)))"
                            )
                            .accessibilityAddTraits(category.id == selectedID ? .isSelected : [])
                            .accessibilityIdentifier("spending.category.\(category.id)")
                        }
                    }
                    .frame(width: plot.width, height: geometry.size.height)
                    if showsMonthRoles {
                        controls.duoChartScrub { point in
                            guard !categories.isEmpty, plot.width > 0 else { return nil }
                            let fraction = point.x / plot.width
                            let index = min(categories.count - 1, max(0, Int(fraction * CGFloat(categories.count))))
                            let category = categories[index]
                            if selectedID != category.id { onSelect(category) }
                            return index
                        }
                        .position(x: plot.midX, y: geometry.size.height / 2)
                    } else {
                        controls.position(x: plot.midX, y: geometry.size.height / 2)
                    }
                }
            }
        }
    }

    private func monthLabel(_ value: CashFlowMonth) -> String {
        value.start(in: .current)?.formatted(.dateTime.month(.abbreviated)) ?? value.title()
    }
}

private extension TransactionDetailSheet {
    static func briefing(_ record: ResolvedTransaction) -> Self {
        Self(record: record, duplicateMatch: nil, onDismissMatch: { _ in },
             onSave: { _ in }, onReset: {}, canEdit: false)
    }
}

private extension DuoBriefingReport {
    var periodLabel: String { "\(key.scope.rawValue) · \(key.month.title())" }
}

struct DuoBriefingTransactions: View {
    typealias Flow = DuoBriefingFilters.Flow
    let report: DuoBriefingReport
    @Binding var filters: [String: Flow]
    @State private var selectedTransaction: ResolvedTransaction?

    var body: some View {
        let summaries = report.financials.filter { !$0.insight.records.isEmpty }
        DuoBriefingReportPage(title: "TRANSACTIONS", subtitle: report.periodLabel) {
            if summaries.isEmpty {
                DuoBriefingList {
                    Text("No posted transactions this month")
                        .font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        .frame(maxWidth: .infinity, minHeight: 88)
                }
            }
            ForEach(summaries) { summary in
                activity(summary)
            }
        }
        .accessibilityIdentifier("duo.briefing.transactions")
        .sheet(item: $selectedTransaction) { TransactionDetailSheet.briefing($0) }
    }

    private func activity(_ summary: ExecutiveCurrencySummary) -> some View {
        let currency = summary.currency
        let filter = filters[currency] ?? .all
        let current = summary.insight.current
        let all = summary.insight.records
        let records = all.filter { record in
            switch filter {
            case .all: return true
            case .incoming:
                let flow = TransactionIntelligence.effectiveFlow(for: record)
                return flow == .income || flow == .refund
            case .outgoing: return TransactionIntelligence.effectiveFlow(for: record) == .expense
            }
        }
        return VStack(alignment: .leading, spacing: PhoneBentoSpacing.panelInset) {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                HStack {
                    Text("Net cash flow · \(currency)")
                    Spacer()
                    Text((current.net > 0 ? "+" : "") + money(current.net, currency))
                        .monospacedDigit()
                }
                .font(.callout.weight(.semibold))
                DuoBriefingTiles(selected: filter) { choice in
                    switch choice {
                    case .all: return all.count.formatted()
                    case .incoming: return money(current.moneyIn, currency)
                    case .outgoing: return money(current.moneyOut, currency)
                    }
                } select: { filters[currency] = $0 }
                if all.contains(where: { TransactionIntelligence.effectiveFlow(for: $0) == .transfer }) {
                    Text("Transfers appear in All activity and are excluded from cash flow.")
                        .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
            }
            .padding(PhoneBentoSpacing.panelInset)
            .background { PhoneReportSectionGlass() }

            VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                Text(BriefingFormat.count(records.count, "posted transaction")).phoneSectionHeading()
                DuoBriefingList {
                    if records.isEmpty {
                        Text("No matching transactions")
                            .font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                            .frame(maxWidth: .infinity, minHeight: 62)
                    }
                    ForEach(records) { record in
                        if record.id != records.first?.id { Divider() }
                        row(record, currency: currency)
                    }
                }
            }
        }
    }

    private func row(_ record: ResolvedTransaction, currency: String) -> some View {
        let flow = TransactionIntelligence.effectiveFlow(for: record)
        let incoming = flow == .income || flow == .refund
        let sign = incoming ? "+" : (flow == .expense ? "−" : "")
        return DuoBriefingRow(
            title: TransactionIntelligence.displayName(for: record),
            detail: "\(record.shortDateLabel) · \(flow.label) · \(record.accountName)",
            amount: sign + money(abs(record.transaction.amount ?? 0), currency),
            amountColor: incoming ? Color(hex: "#76B4B1") : .white
        ) { selectedTransaction = record }
    }

    private func money(_ value: Double, _ currency: String) -> String {
        currency == "Unknown currency" ? value.formatted() : value.formatted(.currency(code: currency))
    }
}

struct DuoBriefingSpendingCategories: View {
    let report: DuoBriefingReport
    @Binding var categoryKeys: [String: String]

    var body: some View {
        DuoBriefingReportPage(title: "SPENDING BY CATEGORY", subtitle: report.periodLabel) {
            ForEach(report.financials) { summary in
                if report.financials.count > 1 || summary.currency != "USD" {
                    Text(summary.currency).phoneSectionHeading()
                }
                SpendingCategorySheet(
                    insights: summary.insight, month: report.key.month,
                    briefing: (summary.currency, $categoryKeys[summary.currency], report.dailyCashFlow[summary.currency]?.count ?? 0),
                    transactionDetail: TransactionDetailSheet.briefing
                )
            }
        }
        .accessibilityIdentifier("duo.briefing.categories")
    }
}

private struct SpendingCategorySheet: View {
    let insights: CashFlowInsightSnapshot
    let month: CashFlowMonth
    var phoneCompanyName: String? = nil
    var inlineMonth: Binding<CashFlowMonth>? = nil
    var isPreparing = false
    var briefing: (currency: String, selection: Binding<String?>, dayCount: Int)? = nil
    let transactionDetail: (ResolvedTransaction) -> TransactionDetailSheet

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedCategoryKey: String?
    @State private var selectedAngle: Double?
    @State private var selectedTransaction: ResolvedTransaction?

    private let palette = [
        "#C1AA78", "#73AFA6", "#879DCB", "#CE927B", "#AA91BB", "#A9B879",
        "#D1BC92", "#6C9BB0", "#B98192", "#8AA28A", "#AA947F"
    ]

    private var selectedCategory: CashFlowExpenseConcentration? {
        insights.expenseCategories.first { $0.key == selectedCategoryKey }
    }

    private var comparisonCategories: [SpendingComparisonCategory] {
        let previous = Dictionary(uniqueKeysWithValues: insights.previousMonthExpenseCategories.map { ($0.key, $0.amount) })
        return insights.expenseCategories.map {
            SpendingComparisonCategory(id: $0.key, label: $0.label, current: $0.amount,
                                       previous: previous[$0.key] ?? 0, share: $0.share)
        }
    }

    private var comparisonSelection: Binding<String?> {
        briefing?.selection ?? $selectedCategoryKey
    }

    private var selectedComparison: SpendingComparisonCategory? {
        let categories = comparisonCategories
        let key = comparisonSelection.wrappedValue
        return categories.first { $0.id == key } ?? categories.first
    }

    private var usesComparisonChart: Bool { inlineMonth != nil || briefing != nil }

    private var categoryTransactions: [ResolvedTransaction] {
        let selectedKey = usesComparisonChart ? selectedComparison?.id : selectedCategory?.key
        let records = insights.expenseRecords.filter {
            guard let selectedKey else { return true }
            let key = (TransactionIntelligence.categoryPrimary(for: $0)?.nonEmpty ?? "OTHER").uppercased()
            return key == selectedKey
        }
        return records.sorted {
            if $0.transaction.date == $1.transaction.date { return $0.id.uuidString < $1.id.uuidString }
            return $0.transaction.date > $1.transaction.date
        }
    }

    private var selectedAmount: Double {
        selectedCategory?.amount ?? insights.current.moneyOut
    }

    private var selectedTitle: String {
        selectedCategory?.label ?? "All Spending"
    }

    var body: some View {
        if briefing != nil {
            VStack(spacing: PhoneBentoSpacing.panelInset) {
                spendingBreakdown
                if selectedComparison != nil { phoneTransactions }
            }
            .sheet(item: $selectedTransaction, content: transactionDetail)
        } else if let inlineMonth {
            ScrollView {
                VStack(spacing: PhoneBentoSpacing.item) {
                    spendingHeader(selection: inlineMonth)
                    if isPreparing {
                        MiloomLoadingIndicator("Preparing spending…")
                    } else {
                        spendingBreakdown
                        if selectedComparison != nil {
                            phoneTransactions.padding(.top, PhoneBentoSpacing.item)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, PhoneBentoSpacing.section)
            }
            .scrollIndicators(.hidden)
            .foregroundStyle(.white)
            .sheet(item: $selectedTransaction, content: transactionDetail)
        } else {
            sheetContent
        }
    }

    private var sheetContent: some View {
        NavigationStack {
            Group {
                if let phoneCompanyName {
                    PhoneFinanceActivitySheet(title: "Spending by Category", companyName: phoneCompanyName) {
                        phoneSummary
                        if !insights.expenseCategories.isEmpty { phoneTransactions }
                    }
                } else {
                    legacyContent
                }
            }
            .sheet(item: $selectedTransaction, content: transactionDetail)
        }
        .tint(Color(hex: "#C1AA78"))
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(24)
        .presentationBackground(Color(hex: "#1C1C1E"))
    }

    private var legacyContent: some View {
        ScrollView {
            VStack(spacing: 16) {
                spendingSummary

                if !insights.expenseCategories.isEmpty {
                    spendingTransactions
                }
            }
            .padding(20)
        }
        .background(Color(hex: "#1C1C1E"))
        .navigationTitle("Spending by Category")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color(hex: "#1C1C1E"), for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Spending by Category")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color(hex: "#C1AA78"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
                    .fontWeight(.semibold)
            }
        }
    }

    private func spendingHeader(selection: Binding<CashFlowMonth>) -> some View {
        let title = Text("Spending breakdown")
            .font(.callout.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
        let month = MiloomMonthPicker(selection: selection, anchorDate: Date(), usesPhoneFinanceStyle: true)

        return ViewThatFits(in: .horizontal) {
            if !typeSize.isAccessibilitySize {
                HStack(spacing: PhoneBentoSpacing.item) {
                    title.fixedSize(horizontal: true, vertical: false)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    month.fixedSize(horizontal: true, vertical: false)
                }
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                title
                month
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, PhoneBentoSpacing.panelInset)
    }

    private var spendingBreakdown: some View {
        let categories = comparisonCategories
        let figures = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: PhoneBentoSpacing.item))
            : AnyLayout(HStackLayout(spacing: PhoneBentoSpacing.item))
        return VStack(alignment: .leading, spacing: PhoneBentoSpacing.panelInset) {
            if briefing == nil {
                let net = insights.current.net
                let netLabel = (net > 0.005 ? "+" : "") + formatCurrency(net)
                figures {
                    PhoneFinanceMetricTile("Net cash flow", value: netLabel, emphasized: false)
                    PhoneFinanceMetricTile("Money in", value: formatCurrency(insights.current.moneyIn), emphasized: false)
                    PhoneFinanceMetricTile("Money out", value: formatCurrency(insights.current.moneyOut), emphasized: false)
                }
            }
            if categories.isEmpty {
                Text("No spending in this period")
                    .font(.subheadline)
                    .foregroundStyle(PhoneBentoStyle.secondaryInk)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, PhoneBentoSpacing.section)
            } else {
                SpendingComparisonChart(
                    categories: categories, month: month, selectedID: selectedComparison?.id,
                    currency: briefing?.currency ?? "USD", showsMonthRoles: briefing != nil
                ) { category in
                    comparisonSelection.wrappedValue = category.id
                }
            }
            if let briefing {
                briefingFigures
                if let category = selectedComparison {
                    Divider()
                    DuoSpendingTrend(expenses: categoryTransactions, dayCount: briefing.dayCount,
                                     month: month, currency: briefing.currency, category: category.label)
                        .id(month)
                }
            }
        }
        .padding(PhoneBentoSpacing.panelInset)
        .background { PhoneReportSectionGlass() }
    }

    @ViewBuilder
    private var briefingFigures: some View {
        let total = briefingMetric("Total spend", value: formatCurrency(insights.current.moneyOut))
            .accessibilityIdentifier("duo.briefing.totalSpend")
        if let category = selectedComparison {
            let amount = briefingMetric(category.label, value: formatCurrency(category.current))
                .accessibilityIdentifier("duo.briefing.categoryTotal")
            let share = briefingMetric("Share of spending", value: category.share.formatted(.percent.precision(.fractionLength(0...1))))
                .accessibilityIdentifier("duo.briefing.categoryShare")
            if typeSize.isAccessibilitySize {
                VStack(spacing: PhoneBentoSpacing.item) { total; amount; share }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: PhoneBentoSpacing.item) { total; amount; share }
                        .frame(minWidth: 540)
                    VStack(spacing: PhoneBentoSpacing.item) {
                        total
                        HStack(spacing: PhoneBentoSpacing.item) { amount; share }
                    }
                }
            }
        } else {
            total
        }
    }

    private func briefingMetric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.88))
            Text(value)
                .font(.title2.bold()).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.65)
        }
        .padding(PhoneBentoSpacing.tileInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PhoneReportTileSurface(selected: false, cornerRadius: 11))
        .accessibilityElement(children: .combine)
    }

    private var phoneSummary: some View {
        VStack(spacing: PhoneBentoSpacing.panelInset) {
            HStack {
                Text("Spending breakdown").phoneSectionHeading(panelProvidesInset: true)
                Spacer()
                Text(month.title()).font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
            }
            if insights.expenseCategories.isEmpty {
                Text(formatCurrency(selectedAmount)).font(.title.bold())
                Text("No spending in this period").font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
            } else {
                categoryPie
                    .overlay {
                        VStack(spacing: 4) {
                            Text(selectedCategory?.label ?? "All spending")
                                .font(PhoneBentoStyle.metricCaption)
                                .foregroundStyle(PhoneBentoStyle.secondaryInk)
                            Text(formatCurrency(selectedAmount)).font(.title.bold()).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.55)
                        }
                        .frame(maxWidth: 115)
                        .allowsHitTesting(false)
                    }
                    .padding(.vertical, PhoneBentoSpacing.item)
                ForEach(insights.expenseCategories, id: \.key) { category in
                    HStack {
                        Circle().fill(categoryColor(category)).frame(width: 8, height: 8)
                        Text(category.label).font(.subheadline)
                        Spacer()
                        Text(category.share, format: .percent.precision(.fractionLength(0)))
                            .font(PhoneBentoStyle.rowTitle)
                    }
                }
                Menu {
                    Picker("Category", selection: categorySelection) { categoryChoices }
                } label: {
                    HStack {
                        Text(selectedCategory?.label ?? "All categories").font(PhoneBentoStyle.rowTitle)
                        Spacer()
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                    }
                    .padding(.horizontal, PhoneBentoSpacing.panelInset)
                    .frame(minHeight: 44)
                    .background(PhoneBentoStyle.inactiveReportTile, in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(.plain)
                .accessibilityLabel("Spending category")
                .accessibilityValue(selectedCategory?.label ?? "All categories")
            }
            Text("Posted spending only · Excludes transfers and payments")
                .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk).multilineTextAlignment(.center)
        }
        .padding(PhoneBentoSpacing.panelInset)
        .background { PhoneReportSectionGlass() }
    }

    private var phoneTransactions: some View {
        let records = categoryTransactions
        let comparison = usesComparisonChart ? selectedComparison : nil
        let count = records.count == 1 ? "1 transaction" : "\(records.count) transactions"
        return VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            if briefing != nil {
                Text(count).phoneSectionHeading()
            } else {
                let details = comparison.map { "\(Int(($0.share * 100).rounded()))% of spend · \(count)" } ?? count
                HStack {
                    Text(comparison?.label ?? selectedCategory?.label ?? "All spending").phoneSectionHeading(panelProvidesInset: true)
                    Spacer()
                    Text(details)
                        .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        .multilineTextAlignment(.trailing)
                }
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
            }
            LazyVStack(spacing: 0) {
                if comparison != nil && records.isEmpty {
                    Text("No transactions in this category")
                        .font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
                }
                ForEach(records) { record in
                    if record.id != records.first?.id { Divider() }
                    Button { selectedTransaction = record } label: {
                        HStack(spacing: 6) {
                            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                                Text(TransactionIntelligence.displayName(for: record)).font(PhoneBentoStyle.rowTitle)
                                Text("\(record.shortDateLabel) · \(record.accountName)")
                                    .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                            }
                            Spacer(minLength: 2)
                            Text(formatCurrency(abs(record.transaction.amount ?? 0)))
                                .font(PhoneBentoStyle.rowTitle).monospacedDigit()
                            Image(systemName: "chevron.forward").font(.caption2.weight(.semibold))
                                .foregroundStyle(PhoneBentoStyle.secondaryInk).accessibilityHidden(true)
                        }
                        .frame(minHeight: 62)
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, PhoneBentoSpacing.panelInset)
            .padding(.vertical, PhoneBentoSpacing.label)
            .background { PhoneReportSectionGlass() }
        }
    }

    private var spendingSummary: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("SPENDING BY CATEGORY")
                    .font(.system(size: 12, weight: .black))
                    .tracking(1.5)
                    .foregroundStyle(Color(hex: "#C1AA78"))
                Text(month.title())
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.5))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider().overlay(Color.white.opacity(0.08))

            VStack(spacing: 16) {
                Text(formatCurrency(selectedAmount))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                if insights.expenseCategories.isEmpty {
                    Text("No spending in this period")
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 30)
                } else {
                    categoryPie
                    categoryPicker
                }

                Text("Posted spending only · Excludes transfers and payments")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.42))
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 20)
        }
        .background(Color.black.opacity(0.70), in: RoundedRectangle(cornerRadius: 24))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .clipShape(RoundedRectangle(cornerRadius: 24))
    }

    private var spendingTransactions: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(selectedTitle.uppercased())
                    .font(.system(size: 12, weight: .black))
                    .tracking(1.5)
                    .foregroundStyle(Color(hex: "#C1AA78"))
                Spacer(minLength: 0)
                Text("\(categoryTransactions.count) transactions · \(formatCurrency(selectedAmount))")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.5))
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider().overlay(Color.white.opacity(0.08))

            LazyVStack(spacing: 8) {
                ForEach(categoryTransactions) { record in
                    Button {
                        selectedTransaction = record
                    } label: {
                        categoryTransactionRow(record)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .background(Color.black.opacity(0.70), in: RoundedRectangle(cornerRadius: 24))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .clipShape(RoundedRectangle(cornerRadius: 24))
    }

    private var categoryPie: some View {
        Chart(insights.expenseCategories, id: \.key) { category in
            SectorMark(
                angle: .value("Spending", category.amount),
                innerRadius: .ratio(phoneCompanyName == nil ? 0 : 0.80),
                outerRadius: .ratio(selectedCategory == nil || selectedCategory?.key == category.key ? 1 : 0.92),
                angularInset: 2
            )
            .foregroundStyle(categoryColor(category))
            .opacity(selectedCategory == nil || selectedCategory?.key == category.key ? 1 : 0.65)
            .accessibilityLabel(category.label)
            .accessibilityValue("\(formatCurrency(category.amount)), \(Int((category.share * 100).rounded())) percent of spending")
        }
        .chartLegend(.hidden)
        .chartAngleSelection(value: $selectedAngle)
        .frame(height: phoneCompanyName == nil ? 235 : 164)
        .onChange(of: selectedAngle) { _, value in
            guard let value else { return }
            var runningTotal = 0.0
            for category in insights.expenseCategories {
                runningTotal += category.amount
                if value <= runningTotal {
                    selectedCategoryKey = category.key
                    break
                }
            }
        }
    }

    private var categorySelection: Binding<String> {
        Binding(get: { selectedCategoryKey ?? "" }, set: {
            selectedCategoryKey = $0.isEmpty ? nil : $0
            selectedAngle = nil
        })
    }

    @ViewBuilder private var categoryChoices: some View {
        Text("All Categories").tag("")
        ForEach(insights.expenseCategories, id: \.key) { category in
            Text("\(category.label) · \(formatCurrency(category.amount))").tag(category.key)
        }
    }

    private var categoryPicker: some View {
        Picker(selection: categorySelection) {
            categoryChoices
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .foregroundStyle(Color(hex: "#C1AA78"))
                Text(selectedTitle)
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
                Text(selectedCategory.map { "\(Int(($0.share * 100).rounded()))%" } ?? "All")
                    .foregroundStyle(Color.white.opacity(0.5))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.45))
            }
            .font(.system(size: 13, weight: .semibold))
        }
        .pickerStyle(.menu)
        .tint(Color(hex: "#C1AA78"))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Color(hex: "#2C2C2E"))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        )
        .accessibilityHint("Shows transactions for the selected category below the chart")
    }

    private func categoryColor(_ category: CashFlowExpenseConcentration) -> Color {
        let index = insights.expenseCategories.firstIndex { $0.key == category.key } ?? 0
        if phoneCompanyName != nil {
            if index == 0 { return Color(hex: "#76B4B1") }
            return Color(hex: palette[(index + 1) % palette.count])
        }
        return Color(hex: palette[index % palette.count])
    }

    private func formatCurrency(_ amount: Double) -> String {
        amount.formatted(.currency(code: briefing?.currency ?? "USD"))
    }

    private func categoryTransactionRow(_ record: ResolvedTransaction) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(TransactionIntelligence.displayName(for: record))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text("\(record.transaction.date) · \(record.companyName)")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.5))
                Text(record.accountName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.5))
            }
            Spacer(minLength: 8)
            Text(formatCurrency(abs(record.transaction.amount ?? 0)))
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(Color(hex: "#C1AA78"))
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.4))
        }
        .padding(12)
        .background(Color(hex: "#2C2C2E"))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
    }
}

extension AppState {
    @MainActor
    func saveTransactionOverride(
        _ draft: TransactionOverrideDraft,
        for record: ResolvedTransaction
    ) async throws {
        if draft.rememberCategory,
           (record.categoryRule == nil || draft.categoryChanged),
           let category = draft.categoryPrimary?.nonEmpty {
            try await saveCategoryRule(
                for: record,
                categoryPrimary: category,
                categoryDetailed: draft.categoryDetailed?.nonEmpty
            )
        } else if let rule = record.categoryRule {
            try await deleteCategoryRule(rule)
        }

        let transactionCategoryPrimary = draft.rememberCategory
            ? (draft.categoryChanged ? nil : record.override?.categoryPrimary?.nonEmpty)
            : draft.categoryPrimary?.nonEmpty
        let transactionCategoryDetailed = draft.rememberCategory
            ? (draft.categoryChanged ? nil : record.override?.categoryDetailed?.nonEmpty)
            : draft.categoryDetailed?.nonEmpty
        let hasTransactionChanges = draft.merchantName != nil
            || transactionCategoryPrimary != nil
            || transactionCategoryDetailed != nil
            || draft.flowOverride != nil
            || draft.note != nil

        if hasTransactionChanges {
            var transactionOverride = record.override ?? TransactionOverride(
                userId: record.transaction.userId,
                transactionId: record.id
            )
            transactionOverride.merchantName = draft.merchantName
            transactionOverride.categoryPrimary = transactionCategoryPrimary
            transactionOverride.categoryDetailed = transactionCategoryDetailed
            transactionOverride.flowOverride = draft.flowOverride
            transactionOverride.note = draft.note
            transactionOverride.updatedAt = Date()

            let saved = try await DataRepository.shared.upsertTransactionOverride(transactionOverride)
            if let index = transactionOverrides.firstIndex(where: { $0.transactionId == record.id }) {
                transactionOverrides[index] = saved
            } else {
                transactionOverrides.append(saved)
            }
        } else if transactionOverrides.contains(where: { $0.transactionId == record.id }) {
            try await DataRepository.shared.deleteTransactionOverride(transactionId: record.id)
            transactionOverrides.removeAll { $0.transactionId == record.id }
        }
    }

    @MainActor
    private func saveCategoryRule(
        for record: ResolvedTransaction,
        categoryPrimary: String,
        categoryDetailed: String?
    ) async throws {
        let rawMerchantName = TransactionIntelligence.displayName(for: record.transaction)
        let merchantKey = SubscriptionDetector.normalize(rawMerchantName)
        guard !merchantKey.isEmpty else { return }

        var rule = record.categoryRule ?? TransactionCategoryRule(
            userId: record.transaction.userId,
            scopeKey: TransactionCategoryRule.scopeKey(companyId: record.companyId),
            merchantKey: merchantKey,
            merchantName: rawMerchantName,
            categoryPrimary: categoryPrimary
        )
        rule.merchantName = rawMerchantName
        rule.categoryPrimary = categoryPrimary
        rule.categoryDetailed = categoryDetailed
        rule.updatedAt = Date()

        let saved = try await DataRepository.shared.upsertTransactionCategoryRule(rule)
        if let index = transactionCategoryRules.firstIndex(where: { $0.id == saved.id }) {
            transactionCategoryRules[index] = saved
        } else {
            transactionCategoryRules.removeAll {
                $0.scopeKey == saved.scopeKey && $0.merchantKey == saved.merchantKey
            }
            transactionCategoryRules.append(saved)
        }
    }

    @MainActor
    private func deleteCategoryRule(_ rule: TransactionCategoryRule) async throws {
        try await DataRepository.shared.deleteTransactionCategoryRule(id: rule.id)
        transactionCategoryRules.removeAll { $0.id == rule.id }
    }

    @MainActor
    func resetTransactionOverride(for record: ResolvedTransaction) async throws {
        if transactionOverrides.contains(where: { $0.transactionId == record.id }) {
            try await DataRepository.shared.deleteTransactionOverride(transactionId: record.id)
            transactionOverrides.removeAll { $0.transactionId == record.id }
        }
        if let rule = record.categoryRule {
            try await deleteCategoryRule(rule)
        }
    }
}

struct TransactionDetailSheet: View {
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(AppState.self) private var appState
    @State private var showBusinessReview = false
    @State private var presentedMatch: DuplicateChargeAlert?
    let duplicateMatch: DuplicateChargeAlert?
    let onDismissMatch: (DuplicateChargeAlert) -> Void
    let record: ResolvedTransaction
    let onSave: (TransactionOverrideDraft) async throws -> Void
    let onReset: () async throws -> Void
    let onBack: (() -> Void)?
    let canEdit: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var merchantName: String
    @State private var categoryPrimary: String
    @State private var categoryDetailed: String
    @State private var rememberCategory: Bool
    @State private var flowSelection: String
    @State private var note: String
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var showResetConfirmation = false

    private static let primaryCategories = [
        "FOOD_AND_DRINK",
        "GENERAL_MERCHANDISE",
        "TRANSPORTATION",
        "TRAVEL",
        "RENT_AND_UTILITIES",
        "ENTERTAINMENT",
        "MEDICAL",
        "GENERAL_SERVICES",
        "INCOME",
        "TRANSFER",
        "OTHER"
    ]

    private var categoryChoices: [String] {
        let learned = appState.transactionCategoryRules.map(\.categoryPrimary)
            + appState.transactionOverrides.compactMap(\.categoryPrimary)
        return Array(Set(Self.primaryCategories + learned))
            .sorted { displayLabel($0).localizedCaseInsensitiveCompare(displayLabel($1)) == .orderedAscending }
    }

    private var merchantKey: String {
        SubscriptionDetector.normalize(TransactionIntelligence.displayName(for: record.transaction))
    }

    private var recurringPatternDetected: Bool {
        guard !merchantKey.isEmpty else { return false }
        if appState.subscriptions.contains(where: {
            $0.companyId == record.companyId && SubscriptionDetector.normalize($0.name) == merchantKey
        }) {
            return true
        }

        let matching = appState.transactions.filter { transaction in
            guard transaction.pending != true,
                  (transaction.amount ?? 0) > 0,
                  !TransactionIntelligence.isFinancialMovement(transaction),
                  SubscriptionDetector.normalize(TransactionIntelligence.displayName(for: transaction)) == merchantKey
            else { return false }
            return transaction.accountId == record.accountId || transaction.companyId == record.companyId
        }
        guard matching.count >= 2 else { return false }

        let amounts = matching.compactMap(\.amount)
        let average = amounts.reduce(0, +) / Double(amounts.count)
        guard average > 0,
              amounts.allSatisfy({ abs($0 - average) / average < 0.25 })
        else { return false }

        let dates = matching.compactMap { Self.transactionDate($0.date) }.sorted()
        guard let first = dates.first, let last = dates.last else { return false }
        return last.timeIntervalSince(first) >= 15 * 24 * 60 * 60
    }

    private static func transactionDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: value)
    }

    init(
        record: ResolvedTransaction,
        duplicateMatch: DuplicateChargeAlert?,
        onDismissMatch: @escaping (DuplicateChargeAlert) -> Void,
        onSave: @escaping (TransactionOverrideDraft) async throws -> Void,
        onReset: @escaping () async throws -> Void,
        onBack: (() -> Void)? = nil,
        canEdit: Bool = true
    ) {
        self.record = record
        self.duplicateMatch = duplicateMatch
        self.onDismissMatch = onDismissMatch
        self.onSave = onSave
        self.onReset = onReset
        self.onBack = onBack
        self.canEdit = canEdit
        _merchantName = State(initialValue: TransactionIntelligence.displayName(for: record))
        _categoryPrimary = State(initialValue: TransactionIntelligence.categoryPrimary(for: record) ?? "")
        _categoryDetailed = State(initialValue: TransactionIntelligence.categoryDetailed(for: record) ?? "")
        _rememberCategory = State(initialValue: record.categoryRule != nil)
        _flowSelection = State(initialValue: record.override?.flowOverride?.rawValue ?? "automatic")
        _note = State(initialValue: record.override?.note ?? "")
    }

    private var draft: TransactionOverrideDraft {
        let rawMerchant = TransactionIntelligence.displayName(for: record.transaction)
        let rawPrimary = record.transaction.personalFinancePrimary?.nonEmpty
            ?? record.transaction.category?.first?.nonEmpty
        let rawDetailed = record.transaction.personalFinanceDetailed?.nonEmpty
            ?? record.transaction.category?.dropFirst().first?.nonEmpty
        let cleanedMerchant = merchantName.nonEmpty
        let cleanedPrimary = categoryPrimary.nonEmpty
        let cleanedDetailed = categoryDetailed.nonEmpty
        let primaryOverride = rememberCategory
            ? cleanedPrimary
            : (cleanedPrimary == rawPrimary ? nil : cleanedPrimary)
        let detailedOverride = rememberCategory
            ? cleanedDetailed
            : (cleanedDetailed == rawDetailed ? nil : cleanedDetailed)

        return TransactionOverrideDraft(
            merchantName: cleanedMerchant == rawMerchant.nonEmpty ? nil : cleanedMerchant,
            categoryPrimary: primaryOverride,
            categoryDetailed: detailedOverride,
            flowOverride: TransactionFlowOverride(rawValue: flowSelection),
            note: note.nonEmpty,
            rememberCategory: rememberCategory,
            categoryChanged: cleanedPrimary != TransactionIntelligence.categoryPrimary(for: record)?.nonEmpty
                || cleanedDetailed != TransactionIntelligence.categoryDetailed(for: record)?.nonEmpty
        )
    }

    private var persistedDraft: TransactionOverrideDraft {
        TransactionOverrideDraft(
            merchantName: record.override?.merchantName?.nonEmpty,
            categoryPrimary: record.override?.categoryPrimary?.nonEmpty
                ?? record.categoryRule?.categoryPrimary.nonEmpty,
            categoryDetailed: record.override?.categoryDetailed?.nonEmpty
                ?? record.categoryRule?.categoryDetailed?.nonEmpty,
            flowOverride: record.override?.flowOverride,
            note: record.override?.note?.nonEmpty,
            rememberCategory: record.categoryRule != nil,
            categoryChanged: false
        )
    }

    private var isDirty: Bool { draft != persistedDraft }

    var body: some View {
        Group {
            if onBack != nil {
                configuredDetails
            } else {
                NavigationStack { configuredDetails }
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(24)
                    .presentationBackground(Color(hex: "#1C1C1E"))
            }
        }
        .onAppear {
            if record.categoryRule == nil && recurringPatternDetected {
                rememberCategory = true
            }
        }
    }

    private var configuredDetails: some View {
        Group {
            if layout.usesV3Appearance { phoneDetails } else { standardDetails }
        }
        .sheet(item: $presentedMatch) { match in
            DuplicateChargeReviewSheet(alerts: [match]) { alert in
                onDismissMatch(alert)
                presentedMatch = nil
            }
        }
        .sheet(isPresented: $showBusinessReview) { BusinessExpenseReviewSheet(transaction: record) }
        .confirmationDialog(
            "Reset this transaction?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset to Plaid Data", role: .destructive) {
                Task { await reset() }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(record.categoryRule == nil
                ? "Your merchant, category, cash-flow, and note corrections will be removed. The original Plaid transaction stays intact."
                : "Your corrections and the remembered category for this merchant will be removed. Matching transactions will return to their own saved or Plaid categories.")
        }
    }

    private var standardDetails: some View {
        ZStack {
            Color(hex: "#1C1C1E").ignoresSafeArea()
            ScrollView {
                VStack(spacing: 16) {
                    transactionHero
                    sourceDetails
                    TaxOpportunitiesButton(count: 0) { showBusinessReview = true }
                    businessReviewStatus
                    correctionForm
                    resetButton
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 36)
            }
        }
        .navigationTitle("Transaction Details")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color(hex: "#1C1C1E"), for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                cancelButton
            }
            ToolbarItem(placement: .principal) {
                Text("Transaction Details")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color(hex: "#C1AA78"))
            }
            ToolbarItem(placement: .topBarTrailing) {
                saveButton
            }
        }
    }

    private var cancelButton: some View {
        Button("Cancel") { dismiss() }.disabled(isSaving)
    }

    private var saveButton: some View {
        Button {
            Task { await save() }
        } label: {
            if isSaving {
                MiloomLoadingIndicator()
            } else {
                Text("Save").fontWeight(.semibold)
            }
        }
        .disabled(isSaving || !isDirty)
    }

    @ViewBuilder private var businessReviewStatus: some View {
        if let review = appState.businessExpenseReviews.first(where: { $0.transactionId == record.id }) {
            Text(review.statusLabel).font(.caption).foregroundStyle(Color.zifrGold)
        }
    }

    @ViewBuilder private var resetButton: some View {
        if record.override != nil || record.categoryRule != nil {
            let button = Button(role: .destructive) {
                showResetConfirmation = true
            } label: {
                Label("Reset to Plaid Data", systemImage: "arrow.uturn.backward")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
            }
            if layout.usesV3Appearance {
                button.buttonStyle(.plain).foregroundStyle(.white)
                    .background(PhoneBentoStyle.red, in: RoundedRectangle(cornerRadius: 12))
            } else {
                button.buttonStyle(.bordered).tint(.red)
            }
        }
    }

    private var phoneDetails: some View {
        PhoneReviewSheet(title: "Transaction Details", subtitle: record.companyName, isEmbedded: onBack != nil) {
            HStack(spacing: 6) {
                if let onBack {
                    DuoBackSlot(title: "Back to account", action: { if !isSaving { onBack() } }) {
                        Button("Back", action: onBack)
                            .buttonStyle(PhoneReviewButtonStyle(compact: true))
                            .accessibilityLabel("Back to account")
                            .disabled(isSaving)
                    }
                } else {
                    cancelButton.buttonStyle(PhoneReviewButtonStyle(compact: true))
                }
                if canEdit { saveButton.buttonStyle(PhoneReviewButtonStyle(primary: true, compact: true)) }
            }
        } content: {
            phonePurchase
            if let duplicateMatch, !DuplicateChargeDismissalStore.isDismissed(duplicateMatch) {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    Text("Possible duplicate").phoneSectionHeading()
                    Button { presentedMatch = duplicateMatch } label: {
                        PhoneCashFlowActionLabel(title: "Review match", subtitle: "Compare matching posted charges on this account")
                            .overlay {
                                RoundedRectangle(cornerRadius: 13).strokeBorder(PhoneBentoStyle.selectedReportOutline)
                                    .allowsHitTesting(false)
                            }
                    }.buttonStyle(.plain)
                }
            }
            PhoneReviewPanel(title: Text("Plaid details")) {
                VStack(spacing: 0) { sourceRows }
            }
            if canEdit {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Button { showBusinessReview = true } label: {
                        PhoneCashFlowActionLabel(title: "Tax Opportunities", subtitle: "Review this purchase for business use")
                    }.buttonStyle(.plain)
                    businessReviewStatus
                }
                PhoneReviewPanel(title: Text("Review & correct")) { correctionFields }
                PhoneReviewPanel(title: Text("Cash-flow type")) { flowControls }
                PhoneReviewPanel(title: Text("Note")) { noteField }
                correctionFooter.font(.caption).padding(.horizontal, PhoneBentoSpacing.panelInset)
                resetButton
            }
        }
    }

    private var phonePurchase: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            HStack(spacing: 10) {
                merchantMark.accessibilityHidden(true)
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text(merchantName.nonEmpty ?? "Unknown transaction").font(.headline)
                    Text("\(record.institutionName) · \(record.accountName)")
                        .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
            }
            Text(phoneAmount).font(.largeTitle.weight(.semibold)).monospacedDigit()
                .padding(.vertical, PhoneBentoSpacing.label)
            Divider()
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(flowLabel)
                    if record.transaction.pending == true { Text("Pending").foregroundStyle(.orange) }
                    if record.override != nil || record.categoryRule != nil {
                        Text(record.categoryRule == nil ? "Reviewed" : "Remembered").foregroundStyle(Color.zifrGold)
                    }
                }
                Spacer()
                Text(formattedDate(record.transaction.date))
            }
            .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
        }
        .padding(PhoneBentoSpacing.panelInset).frame(maxWidth: .infinity, alignment: .leading)
        .background { PhoneReportSectionGlass() }
    }

    private var phoneAmount: String {
        let amount = record.transaction.amount ?? 0
        guard abs(amount) > 0.005 else { return formatCurrency(0, currency: record.transaction.currency) }
        let prefix: String
        switch selectedFlow {
        case .expense: prefix = "−"
        case .income, .refund: prefix = "+"
        case .transfer, .ignored: prefix = amount < 0 ? "+" : "−"
        }
        return prefix + formatCurrency(abs(amount), currency: record.transaction.currency)
    }

    private var transactionHero: some View {
        VStack(spacing: 10) {
            merchantMark
            Text(merchantName.nonEmpty ?? "Unknown transaction")
                .font(.system(size: 21, weight: .bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Text(formatCurrency(abs(record.transaction.amount ?? 0), currency: record.transaction.currency))
                .font(.system(size: 30, weight: .black, design: .rounded))
                .foregroundStyle(flowColor)
            HStack(spacing: 7) {
                Label(flowLabel, systemImage: flowIcon)
                if record.transaction.pending == true {
                    Text("·")
                    Label("Pending", systemImage: "clock.fill")
                        .foregroundStyle(.orange)
                }
                if record.override != nil || record.categoryRule != nil {
                    Text("·")
                    Label(record.categoryRule == nil ? "Reviewed" : "Remembered", systemImage: "checkmark.seal.fill")
                        .foregroundStyle(Color.zifrGold)
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .padding(.horizontal, 16)
        .background(Color.black.opacity(0.70))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(
            RoundedRectangle(cornerRadius: 20)
                .stroke(
                    LinearGradient(
                        colors: [Color(hex: "#918457"), Color(hex: "#918457").opacity(0.3)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.5
                )
        )
    }

    private var merchantMarkSize: CGFloat { layout.usesV3Appearance ? 38 : 54 }

    @ViewBuilder
    private var merchantMark: some View {
        if let value = record.transaction.merchantLogoURL,
           let url = URL(string: value) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFit()
                } else {
                    merchantFallback
                }
            }
            .frame(width: merchantMarkSize, height: merchantMarkSize)
            .background(Color(hex: "#2C2C2E"))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        } else {
            merchantFallback
        }
    }

    private var merchantFallback: some View {
        Image(systemName: flowIcon)
            .font(.system(size: 21, weight: .bold))
            .foregroundStyle(flowColor)
            .frame(width: merchantMarkSize, height: merchantMarkSize)
            .background(flowColor.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var sourceDetails: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle("PLAID DETAILS", icon: "building.columns")
            sourceRows
        }
        .padding(16)
        .background(Color.black.opacity(0.70))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(
                    LinearGradient(
                        colors: [Color(hex: "#918457"), Color(hex: "#918457").opacity(0.3)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.5
                )
        )
    }

    private var correctionForm: some View {
        VStack(alignment: .leading, spacing: 15) {
            sectionTitle("REVIEW & CORRECT", icon: "slider.horizontal.3")

            correctionFields
            fieldLabel("Cash-flow type")
            flowControls
            fieldLabel("Note")
            noteField
            correctionFooter
        }
        .padding(16)
        .background(Color.black.opacity(0.70))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(
                    LinearGradient(
                        colors: [Color(hex: "#918457"), Color(hex: "#918457").opacity(0.3)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.5
                )
        )
    }

    @ViewBuilder private var sourceRows: some View {
        detailRow("Institution", record.institutionName)
        detailRow("Account", record.accountName)
        detailRow("Company", record.companyName)
        detailRow("Posted", formattedDate(record.transaction.date))
        if let authorizedDate = record.transaction.authorizedDate?.nonEmpty {
            detailRow("Authorized", formattedDate(authorizedDate))
        }
        if let channel = record.transaction.paymentChannel?.nonEmpty {
            detailRow("Channel", displayLabel(channel))
        }
        if let originalName = record.transaction.name?.nonEmpty,
           originalName.localizedCaseInsensitiveCompare(merchantName) != .orderedSame {
            detailRow("Original", originalName)
        }
        if let website = record.transaction.merchantWebsite?.nonEmpty,
           let url = normalizedURL(website) {
            HStack {
                Text("Website")
                Spacer()
                Link(destination: url) {
                    HStack(spacing: 5) {
                        Text(website).lineLimit(1)
                        Image(systemName: "arrow.up.right")
                    }
                }
                .foregroundStyle(Color.zifrGold)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.vertical, 11)
        }
    }

    @ViewBuilder private var correctionFields: some View {
        fieldLabel("Merchant name")
        TextField("Merchant name", text: $merchantName)
            .textInputAutocapitalization(.words)
            .foregroundStyle(.white)
            .padding(.horizontal, 13)
            .frame(height: 44)
            .background(fieldBackground, in: RoundedRectangle(cornerRadius: 10))

        fieldLabel("Primary category")
        HStack(spacing: 8) {
            TextField("e.g. Kids Sports", text: $categoryPrimary)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .foregroundStyle(.white)

            Menu {
                Button("Use Plaid Category", action: restorePlaidCategory)
                Divider()
                ForEach(categoryChoices, id: \.self) { category in
                    Button(displayLabel(category)) { categoryPrimary = category }
                }
            } label: {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color.zifrGold)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Choose category")
        }
        .padding(.leading, 13)
        .frame(height: 44)
        .background(fieldBackground, in: RoundedRectangle(cornerRadius: 10))

        if layout.usesV3Appearance {
            Button("Use Plaid category", action: restorePlaidCategory)
                .font(.footnote).foregroundStyle(Color.zifrGold)
        }

        if !merchantKey.isEmpty {
            Toggle(isOn: $rememberCategory) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(layout.usesV3Appearance ? "Remember for this merchant" : "REMEMBER FOR THIS MERCHANT")
                        .font(layout.usesV3Appearance ? .subheadline : .system(size: 10, weight: .bold))
                        .tracking(0.7)
                    Text(recurringPatternDetected
                        ? "Recurring activity detected. Matching transactions will use this category."
                        : "Apply this category to matching transactions from this merchant.")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.48))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .tint(layout.usesV3Appearance ? PhoneBentoStyle.activeReportTile : Color.zifrGold)
            .frame(minHeight: 44)
        }

        fieldLabel("Detailed category")
        TextField("Optional detailed category", text: $categoryDetailed)
            .textInputAutocapitalization(.words)
            .foregroundStyle(.white)
            .padding(.horizontal, 13)
            .frame(height: 44)
            .background(fieldBackground, in: RoundedRectangle(cornerRadius: 10))
    }

    private func restorePlaidCategory() {
        categoryPrimary = record.transaction.personalFinancePrimary ?? record.transaction.category?.first ?? ""
    }

    @ViewBuilder private var flowControls: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
            flowButton(value: "automatic", label: "Automatic", icon: "wand.and.stars")
            ForEach(TransactionFlowOverride.allCases) { flow in
                flowButton(value: flow.rawValue, label: flow.label, icon: icon(for: flow))
            }
        }

        if flowSelection == TransactionFlowOverride.ignored.rawValue {
            Text("Excluded from cash flow, spending categories, and recurring-charge suggestions. This transaction stays in your history. Your card's reported balance is unchanged. Choose Automatic to include it again.")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var noteField: some View {
        TextField("Optional note", text: $note, axis: .vertical)
            .lineLimit(2...5)
            .foregroundStyle(.white)
            .padding(13)
            .background(fieldBackground, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var correctionFooter: some View {
        if let saveError {
            Label(saveError, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }

        Text("Corrections change Miloom's summaries and insights. Plaid's original data is never overwritten.")
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.38))
            .fixedSize(horizontal: false, vertical: true)
    }

    private var fieldBackground: Color {
        layout.usesV3Appearance ? PhoneBentoStyle.financialTile : Color(hex: "#2C2C2E")
    }

    private func sectionTitle(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.system(size: 11, weight: .black))
            .tracking(1.2)
            .foregroundStyle(Color.zifrGold)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 5)
    }

    private func fieldLabel(_ value: String) -> some View {
        Text(value).textCase(layout.usesV3Appearance ? nil : .uppercase)
            .font(layout.usesV3Appearance ? .footnote : .system(size: 9, weight: .bold))
            .tracking(layout.usesV3Appearance ? 0 : 0.8)
            .foregroundStyle(layout.usesV3Appearance ? PhoneBentoStyle.secondaryInk : Color.white.opacity(0.42))
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label)
                .foregroundStyle(Color.white.opacity(0.45))
            Spacer(minLength: 18)
            Text(value)
                .foregroundStyle(.white)
                .multilineTextAlignment(.trailing)
        }
        .font(layout.usesV3Appearance ? .subheadline : .system(size: 12, weight: .medium))
        .padding(.vertical, layout.usesV3Appearance ? 12 : 10)
        .overlay(alignment: .bottom) {
            Divider().overlay(Color.white.opacity(0.06))
        }
    }

    private func flowButton(value: String, label: String, icon: String) -> some View {
        Button {
            flowSelection = value
        } label: {
            if layout.usesV3Appearance {
                let selected = flowSelection == value
                let shape = RoundedRectangle(cornerRadius: 12)
                Text(label)
                    .font(PhoneBentoStyle.rowTitle)
                    .foregroundStyle(selected ? Color.white : PhoneBentoStyle.secondaryInk)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(selected ? PhoneBentoStyle.activeReportTile : PhoneBentoStyle.inactiveReportTile, in: shape)
                    .overlay { if selected { shape.strokeBorder(PhoneBentoStyle.selectedReportOutline) } }
                    .accessibilityAddTraits(selected ? .isSelected : [])
            } else {
                HStack(spacing: 7) {
                    Image(systemName: icon)
                    Text(label)
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(flowSelection == value ? Color(hex: "#121212") : .white)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(flowSelection == value ? Color(hex: "#C1AA78") : Color(hex: "#2C2C2E"))
                .clipShape(RoundedRectangle(cornerRadius: 11))
            }
        }
        .buttonStyle(.plain)
    }

    private var selectedFlow: TransactionFlowOverride {
        TransactionFlowOverride(rawValue: flowSelection)
            ?? TransactionIntelligence.automaticFlow(for: record.transaction)
    }

    private var flowLabel: String {
        if selectedFlow == .ignored { return "Ignored" }
        return flowSelection == "automatic" ? "\(selectedFlow.label) · Automatic" : selectedFlow.label
    }

    private var flowIcon: String { icon(for: selectedFlow) }

    private var flowColor: Color {
        switch selectedFlow {
        case .expense: return .white
        case .income, .refund: return Color.zifrGreen
        case .transfer: return Color.zifrGold
        case .ignored: return .gray
        }
    }

    private func icon(for flow: TransactionFlowOverride) -> String {
        switch flow {
        case .expense: return "arrow.up.right"
        case .income: return "arrow.down.left"
        case .transfer: return "arrow.left.arrow.right"
        case .refund: return "arrow.uturn.left"
        case .ignored: return "eye.slash"
        }
    }

    @MainActor
    private func save() async {
        guard canEdit && isDirty else { return }
        isSaving = true
        saveError = nil
        do {
            try await onSave(draft)
            if let onBack { onBack() } else { dismiss() }
        } catch {
            saveError = "Could not save this correction: \(error.localizedDescription)"
            isSaving = false
        }
    }

    @MainActor
    private func reset() async {
        guard canEdit else { return }
        isSaving = true
        saveError = nil
        do {
            try await onReset()
            if let onBack { onBack() } else { dismiss() }
        } catch {
            saveError = "Could not reset this transaction: \(error.localizedDescription)"
            isSaving = false
        }
    }

    private func formattedDate(_ value: String) -> String {
        let input = DateFormatter()
        input.locale = Locale(identifier: "en_US_POSIX")
        input.dateFormat = "yyyy-MM-dd"
        guard let date = input.date(from: value) else { return value }
        let output = DateFormatter()
        output.dateStyle = .medium
        return output.string(from: date)
    }

    private func displayLabel(_ value: String) -> String {
        value
            .replacingOccurrences(of: "_", with: " ")
            .lowercased()
            .capitalized
    }

    private func normalizedURL(_ value: String) -> URL? {
        if let url = URL(string: value), url.scheme != nil { return url }
        return URL(string: "https://\(value)")
    }

    private func formatCurrency(_ amount: Double, currency: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: amount)) ?? "$\(String(format: "%.2f", amount))"
    }
}

private struct DuplicateChargeReviewSheet: View {
    let alerts: [DuplicateChargeAlert]
    let onDismissAlert: (DuplicateChargeAlert) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(MiloomDuoLayoutState.self) private var layout
    @State private var dismissedIds: Set<String> = []

    private var remainingAlerts: [DuplicateChargeAlert] {
        alerts.filter { !dismissedIds.contains($0.id) }
    }

    var body: some View {
        Group {
            if layout.usesV3Appearance {
                phoneReview
            } else {
                legacyReview
            }
        }
        .presentationDetents([.fraction(0.86), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(24)
    }

    private var legacyReview: some View {
        NavigationStack {
            ZStack {
                Color(hex: "#1C1C1E").ignoresSafeArea()

                if remainingAlerts.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 48))
                            .foregroundStyle(Color.zifrGreen)
                        Text("Review Complete")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                        Text("Dismissed matches will stay hidden unless a new transaction creates a new pattern.")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.white.opacity(0.5))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 34)
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 14) {
                            VStack(spacing: 5) {
                                Text("Possible Duplicate Charges")
                                    .font(.system(size: 19, weight: .bold))
                                    .foregroundStyle(.white)
                                Text("Miloom only flags posted charges on the same account with the same merchant and nearly identical amount within three days.")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.white.opacity(0.5))
                                    .multilineTextAlignment(.center)
                            }
                            .padding(.horizontal, 20)
                            .padding(.bottom, 4)

                            ForEach(remainingAlerts) { alert in
                                duplicateCard(alert)
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 18)
                    }
                }
            }
            .navigationTitle("Duplicate Review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(hex: "#1C1C1E"), for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Duplicate Review")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color(hex: "#C1AA78"))
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationBackground(Color(hex: "#1C1C1E"))
    }

    private func clearMatch(_ alert: DuplicateChargeAlert) {
        onDismissAlert(alert)
        withAnimation(.spring(response: 0.3)) {
            _ = dismissedIds.insert(alert.id)
        }
    }

    private var phoneReview: some View {
        PhoneReviewSheet(title: "Duplicate Review", subtitle: alerts.count == 1 ? alerts.first?.records.first?.companyName : nil) {
            Button("Done") { dismiss() }
                .buttonStyle(PhoneReviewButtonStyle(compact: true))
        } content: {
            if remainingAlerts.isEmpty {
                ContentUnavailableView("Review Complete", systemImage: "checkmark.circle",
                    description: Text("Dismissed matches will stay hidden unless a new transaction creates a new pattern."))
            }
            ForEach(remainingAlerts) { alert in
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                    phoneSummary(alert)
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                        Text("Matching charges").phoneSectionHeading()
                        VStack(spacing: 0) {
                            ForEach(alert.records) { record in
                                if record.id != alert.records.first?.id { Divider() }
                                HStack {
                                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                                        Text(formattedDate(record.transaction.date)).font(PhoneBentoStyle.rowTitle)
                                        Text("Posted").font(PhoneBentoStyle.rowSubtitle)
                                            .foregroundStyle(PhoneBentoStyle.secondaryInk)
                                    }
                                    Spacer()
                                    Text("−" + formatCurrency(abs(record.transaction.amount ?? 0), currency: record.transaction.currency))
                                        .font(PhoneBentoStyle.rowTitle).monospacedDigit()
                                }
                                .padding(.vertical, PhoneBentoSpacing.item)
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .padding(.horizontal, PhoneBentoSpacing.panelInset)
                        .padding(.vertical, PhoneBentoSpacing.label)
                        .background { PhoneReportSectionGlass() }
                        Text(matchExplanation(alert))
                            .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                            .padding(.horizontal, PhoneBentoSpacing.panelInset)
                    }
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                        Button("Not a Duplicate") { clearMatch(alert) }
                            .buttonStyle(PhoneReviewButtonStyle(primary: true))
                        Text(alert.records.count == 2
                             ? "Clears the flag. Both charges still count toward spending."
                             : "Clears the flag. All charges still count toward spending.")
                            .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                            .padding(.horizontal, PhoneBentoSpacing.panelInset)
                    }
                }
            }
        }
    }

    private func phoneSummary(_ alert: DuplicateChargeAlert) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 21, weight: .bold)).frame(width: 38, height: 38)
                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text(alert.displayName).font(.headline)
                    if let record = alert.records.first {
                        Text([record.institutionName, record.accountName, alerts.count > 1 ? record.companyName : nil]
                            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    }
                }
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text("Possible extra spend").font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                Text(formatCurrency(alert.possibleDuplicateAmount, currency: alert.currency))
                    .font(.largeTitle.weight(.semibold)).monospacedDigit()
            }
        }
        .padding(PhoneBentoSpacing.panelInset).frame(maxWidth: .infinity, alignment: .leading)
        .background { PhoneReportSectionGlass() }
    }

    private func matchExplanation(_ alert: DuplicateChargeAlert) -> String {
        let amountsMatchExactly = alert.records.allSatisfy { $0.transaction.amount == alert.amount }
        let reason = amountsMatchExactly ? "Same merchant, account and amount." : "Same merchant and account, with similar amounts."
        let dates = alert.records.map(\.transaction.date).sorted()
        let parser = Date.ISO8601FormatStyle().year().month().day()
        guard let first = dates.first.flatMap({ try? parser.parse($0) }),
              let last = dates.last.flatMap({ try? parser.parse($0) }) else { return reason }
        let days = Int(last.timeIntervalSince(first) / 86_400)
        if days == 0 { return reason + " These charges posted on the same day." }
        if days == 1 { return reason + " These charges posted one day apart." }
        return reason + " These charges posted within \(days) days."
    }

    private func duplicateCard(_ alert: DuplicateChargeAlert) -> some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top) {
                ZStack {
                    Circle()
                        .fill(Color.orange.opacity(0.14))
                        .frame(width: 42, height: 42)
                    Image(systemName: "rectangle.on.rectangle.badge.exclamationmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.orange)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(alert.displayName)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                    Text("\(alert.records.count) matching charges · \(alert.records.first?.companyName ?? "Unassigned")")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.45))
                }

                Spacer()

                Text(formatCurrency(alert.amount, currency: alert.currency))
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }

            VStack(spacing: 0) {
                ForEach(Array(alert.records.enumerated()), id: \.element.id) { index, record in
                    HStack(spacing: 10) {
                        Image(systemName: index == 0 ? "1.circle.fill" : "2.circle.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(index == 0 ? Color.zifrGold : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(record.accountName)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("\(record.institutionName) · \(formattedDate(record.transaction.date))")
                                .font(.system(size: 10))
                                .foregroundStyle(Color.white.opacity(0.42))
                        }
                        Spacer()
                        Text(formatCurrency(record.transaction.amount ?? 0, currency: record.transaction.currency))
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)

                    if index < alert.records.count - 1 {
                        Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 36)
                    }
                }
            }
            .background(Color(hex: "#2C2C2E"))
            .clipShape(RoundedRectangle(cornerRadius: 12))

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("POSSIBLE EXTRA SPEND")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.4))
                    Text(formatCurrency(alert.possibleDuplicateAmount, currency: alert.currency))
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.orange)
                }
                Spacer()
                Button("Not a Duplicate") {
                    clearMatch(alert)
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .background(Color(hex: "#2C2C2E"))
                .clipShape(Capsule())
            }
        }
        .padding(14)
        .background(Color.black.opacity(0.70))
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17))
        .clipShape(RoundedRectangle(cornerRadius: 17))
        .overlay(
            RoundedRectangle(cornerRadius: 17)
                .stroke(
                    LinearGradient(
                        colors: [Color(hex: "#918457"), Color(hex: "#918457").opacity(0.3)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.5
                )
        )
    }

    private func formattedDate(_ value: String) -> String {
        let input = DateFormatter()
        input.locale = Locale(identifier: "en_US_POSIX")
        input.dateFormat = "yyyy-MM-dd"
        guard let date = input.date(from: value) else { return value }
        let output = DateFormatter()
        output.dateFormat = "MMM d, yyyy"
        return output.string(from: date)
    }

    private func formatCurrency(_ amount: Double, currency: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: amount)) ?? "$\(String(format: "%.2f", amount))"
    }
}
