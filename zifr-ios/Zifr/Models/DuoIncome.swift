import Foundation
import CryptoKit

/// Only hashed source IDs and the two user choices are stored on this device.
struct DuoIncomeRule: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable {
        case paycheck = "Paycheck", business = "Business income", recurring = "Other recurring", once = "One-time income"
    }
    enum Frequency: String, Codable, CaseIterable {
        case weekly = "Weekly", biweekly = "Every two weeks", twice = "Twice a month", monthly = "Monthly"
    }
    var kind: Kind?
    var frequency: Frequency?

    static let storageKey = "duo.income.rules.v1"
    static func read(_ data: Data) -> [String: Self] {
        (try? JSONDecoder().decode([String: Self].self, from: data)) ?? [:]
    }
}

/// Read-only classifications for the Duo briefing. Keep the same flow through
/// month totals, income history, forecasts and the transaction detail list.
enum DuoCreditClassifier {
    private struct Merchant: Hashable {
        let company: UUID?
        let account: String
        let currency: String
        let name: String

        init(_ record: ResolvedTransaction) {
            company = record.companyId
            account = record.transaction.canonicalAccountId.flatMap { $0.isEmpty ? nil : $0 } ?? record.accountId
            currency = record.transaction.currency.uppercased()
            name = TransactionIntelligence.displayName(for: record).lowercased()
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
        }
    }

    private static let retail = ["GENERAL_MERCHANDISE", "HOME_IMPROVEMENT", "FOOD_AND_DRINK",
                                 "GROCERIES", "SHOPPING", "SHOPS", "SUPERSTORES", "WAREHOUSE_CLUBS"]

    private static func category(_ record: ResolvedTransaction) -> String {
        [TransactionIntelligence.categoryPrimary(for: record), TransactionIntelligence.categoryDetailed(for: record)]
            .compactMap { $0 }.joined(separator: " ").uppercased().replacingOccurrences(of: " ", with: "_")
    }

    static func payroll(_ record: ResolvedTransaction) -> Bool {
        let tx = record.transaction
        let text = [tx.name, tx.merchantName, TransactionIntelligence.categoryDetailed(for: record),
                    TransactionIntelligence.categoryPrimary(for: record)]
            .compactMap { $0 }.joined(separator: " ").lowercased()
        return ["payroll", "paycheck", "salary", "wages", "pay roll", "payrol ", "payrl",
                "direct deposit", "dir dep", "direct dep", "dirdep"].contains(where: text.contains)
    }

    static func classify(_ records: [ResolvedTransaction]) -> [ResolvedTransaction] {
        let calendar = Calendar(identifier: .gregorian)
        var purchases: [Merchant: [(date: Date, amount: Double, retail: Bool)]] = [:]
        for record in records {
            let tx = record.transaction
            guard tx.pending != true, let amount = tx.amount, amount > 0,
                  TransactionIntelligence.effectiveFlow(for: record) == .expense,
                  let date = CashFlowInsightEngine.parseDate(tx.date, calendar: calendar) else { continue }
            let key = Merchant(record)
            guard !key.name.isEmpty, key.name != "unknown transaction", !key.account.isEmpty else { continue }
            let code = category(record)
            purchases[key, default: []].append((date, amount, retail.contains(where: code.contains)))
        }

        return records.map { original in
            let tx = original.transaction
            guard tx.pending != true, let amount = tx.amount, amount < -0.005,
                  original.override?.flowOverride == nil else { return original }
            var record = original
            let code = category(record)
            let description = [tx.name, tx.merchantName, code].compactMap { $0 }.joined(separator: " ")
                .lowercased().replacingOccurrences(of: "_", with: " ")
            let explicitReturn = description.range(of: #"\b(refunds?|refunded|merchant credit|purchase return|return credit|merchandise return|pos return|reversal|returned purchase)\b"#,
                                                   options: .regularExpression) != nil
            if explicitReturn {
                record.briefingFlow = .refund
                return record
            }
            let wage = payroll(record)
            if wage && !code.contains("TRANSFER") && !code.contains("PAYMENT") && !code.contains("WITHDRAWAL") {
                record.briefingFlow = .income
                return record
            }
            guard TransactionIntelligence.effectiveFlow(for: record) == .income, !wage,
                  !code.hasPrefix("INCOME"), !code.contains("INTEREST") else { return record }
            if retail.contains(where: code.contains) {
                record.briefingFlow = .refund
            } else if let matches = purchases[Merchant(record)],
                      let date = CashFlowInsightEngine.parseDate(tx.date, calendar: calendar),
                      let cutoff = calendar.date(byAdding: .day, value: -180, to: date),
                      matches.contains(where: { purchase in
                          purchase.date >= cutoff && purchase.date <= date &&
                              (abs(purchase.amount + amount) < 0.005 || (purchase.retail && purchase.amount >= -amount))
                      }) {
                record.briefingFlow = .refund
            }
            return record
        }
    }
}


struct DuoIncomeSource: Identifiable, Sendable {
    typealias Frequency = DuoIncomeRule.Frequency
    struct Deposit: Identifiable, Sendable {
        let id: UUID
        let date: Date
        let amount: Double
    }
    let id: String
    let legacyIDs: [String]
    let name: String
    let account: String
    let logo: String?
    let history: [Deposit]
    let received: [Deposit]
    let payroll: Bool
    let business: Bool
    let detected: Frequency?
    let anchor: Date?
    let payDates: [Date]
    let typical: Double
    let stable: Bool
    var rule = DuoIncomeRule()
    var total: Double { received.reduce(0) { $0 + $1.amount } }
    var kind: DuoIncomeRule.Kind {
        if let kind = rule.kind { return kind }
        if payroll { return .paycheck }
        if business { return .business }
        return frequency == nil ? .once : .recurring
    }
    var frequency: Frequency? { rule.frequency ?? detected }

    private static let calendar = Calendar(identifier: .gregorian)
    private static func median(_ values: [Double]) -> Double {
        let ordered = values.sorted()
        return (ordered[(ordered.count - 1) / 2] + ordered[ordered.count / 2]) / 2
    }

    private struct Schedule {
        let frequency: Frequency
        let anchor: Date
    }

    /// Map the last few deposits back onto the same cycle. A check arriving
    /// early should not move all subsequent paydays to a new weekday.
    private static func detect(_ dates: [Date]) -> Schedule? {
        let sample = Array(Set(dates).sorted().suffix(8))
        guard sample.count >= 3, let last = sample.last else { return nil }
        let gaps = zip(sample, sample.dropFirst()).map { calendar.dateComponents([.day], from: $0, to: $1).day ?? 0 }
        if gaps.allSatisfy({ (26...33).contains($0) }) {
            return Schedule(frequency: .monthly, anchor: last)
        }
        let monthlyPairs = gaps.allSatisfy { (11...19).contains($0) } &&
            zip(sample, sample.dropFirst(2)).allSatisfy { first, second in
                guard let next = calendar.date(byAdding: .month, value: 1, to: first) else { return false }
                return abs(calendar.dateComponents([.day], from: next, to: second).day ?? 99) <= 1
            }
        for stride in [7, 14] {
            let offsets = sample.enumerated().map { index, date in
                let distance = calendar.dateComponents([.day], from: last, to: date).day ?? 0
                return distance + (sample.count - 1 - index) * stride
            }
            let center = offsets.sorted()[offsets.count / 2]
            let matches = offsets.filter { $0 == center }.count
            guard offsets.allSatisfy({ (-3...2).contains($0 - center) }),
                  let anchor = calendar.date(byAdding: .day, value: center, to: last) else { continue }
            if monthlyPairs && (matches * 2 <= sample.count || (sample.count == 3 && gaps.contains(where: { $0 >= 16 }))) {
                break
            }
            return Schedule(frequency: stride == 7 ? .weekly : .biweekly, anchor: anchor)
        }
        return monthlyPairs ? Schedule(frequency: .twice, anchor: last) : nil
    }

    /// Strip common bank decorations only for payroll. Preserve the account,
    /// employer and currency boundaries, and retain old source IDs for local rules.
    private static func employer(_ payer: String) -> String {
        payer.replacingOccurrences(of: #"\b(?:ach|credit|direct deposit|dir dep|direct dep|dirdep|payroll|pay roll|payrol|payrl|paycheck|salary|wages|bonus|overtime|ppd|ccd|inc|llc|corp|corporation)\b"#,
                                   with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\b(?:id|ref|trace|conf|co id|company id)\s+[a-z0-9]*\d[a-z0-9]*\b|\b\d{1,2}\s+\d{1,2}(?:\s+\d{2,4})?\b"#,
                                  with: " ", options: .regularExpression)
            .split(separator: " ").joined(separator: " ")
    }

    private static func hashed(_ key: String) -> String {
        Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
    }


    func upcoming(today: Date, through end: Date) -> [Date] {
        guard kind != .once, let frequency, let last = payDates.last,
              (stable || rule.frequency != nil) else { return [] }
        let cal = Self.calendar
        let day = cal.component(.day, from: last)
        let previous = payDates.dropLast().last
        let partner = previous.map { cal.component(.day, from: $0) }
        let fallback = day <= 15 ? day + 15 : day - 15
        let second = partner.flatMap { (11...18).contains(abs($0 - day)) ? $0 : nil } ?? fallback
        let anchors = frequency == .twice ? [day, second].sorted() : [day]
        guard let monthStart = cal.dateInterval(of: .month, for: last)?.start else { return [] }
        let paidAtMonthEnd = payDates.suffix(6).filter {
            cal.component(.day, from: $0) == cal.range(of: .day, in: .month, for: $0)?.count
        }.count >= 2
        var dates = [Date]()
        switch frequency {
        case .weekly, .biweekly:
            let stride = frequency == .weekly ? 7 : 14
            let base = frequency == detected ? (anchor ?? last) : last
            dates = (1...6).compactMap { cal.date(byAdding: .day, value: $0 * stride, to: base) }
        case .monthly, .twice:
            for offset in 0...2 {
                guard let month = cal.date(byAdding: .month, value: offset, to: monthStart),
                      let count = cal.range(of: .day, in: .month, for: month)?.count else { continue }
                for anchor in anchors {
                    let monthEnd = anchor >= 28 && paidAtMonthEnd
                    if offset == 0 && anchor <= day { continue }
                    let target = monthEnd ? count : min(anchor, count)
                    if let date = cal.date(byAdding: .day, value: target - 1, to: month), date > last {
                        dates.append(date)
                    }
                }
            }
        }
        // Stop after a missed payday. A new posting re-anchors the schedule.
        guard let next = dates.first, next >= today else { return [] }
        return dates.filter { $0 < end || $0 == next }
    }

    private struct Entry {
        let record: ResolvedTransaction
        let deposit: Deposit
        let payroll: Bool
        let bonus: Bool
        let legacyID: String
    }

    static func group(_ records: [ResolvedTransaction], month: CashFlowMonth, now: Date, owner: UUID?) -> [Self] {
        let cal = calendar
        guard let start = month.start(in: cal), let cutoff = cal.date(byAdding: .month, value: -5, to: start),
              let next = cal.date(byAdding: .month, value: 1, to: start) else { return [] }
        var groups: [String: [Entry]] = [:]
        var seen = Set<String>()
        for record in records {
            let tx = record.transaction
            guard tx.pending != true, abs(tx.amount ?? 0) > 0.005,
                  let date = CashFlowInsightEngine.parseDate(tx.date, calendar: cal),
                  date >= cutoff, date < next, date <= now,
                  TransactionIntelligence.effectiveFlow(for: record) == .income else { continue }
            let identity = tx.plaidTransactionId.flatMap { $0.isEmpty ? nil : $0 } ?? tx.id.uuidString
            guard seen.insert(identity).inserted else { continue }
            let name = TransactionIntelligence.displayName(for: record)
            let hints = [name, tx.name, TransactionIntelligence.categoryPrimary(for: record),
                         TransactionIntelligence.categoryDetailed(for: record)].compactMap { $0 }.joined(separator: " ").lowercased()
            let payroll = DuoCreditClassifier.payroll(record)
            let bonus = hints.range(of: #"\b(?:bonus|bonuses)\b"#, options: .regularExpression) != nil
            let payer = name.lowercased()
                .replacingOccurrences(of: #"\b(?:trace|ref|id)?\s*#?\d{4,}\b"#, with: "", options: .regularExpression)
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
            let prefix = [(owner ?? tx.userId).uuidString, record.companyId?.uuidString ?? "", record.accountId,
                          tx.currency].joined(separator: "|") + "|"
            let legacy = payer.isEmpty ? identity : payer
            let cleaned = payroll || bonus ? employer(payer) : payer
            let key = prefix + (cleaned.isEmpty ? legacy : cleaned)
            let deposit = Deposit(id: tx.id, date: date, amount: abs(tx.amount ?? 0))
            groups[key, default: []].append(Entry(record: record, deposit: deposit, payroll: payroll,
                                                   bonus: bonus, legacyID: hashed(prefix + legacy)))
        }
        return groups.compactMap { key, values -> Self? in
            let entries = values.sorted { $0.deposit.date < $1.deposit.date }
            let history = entries.map(\.deposit)
            let pay = entries.filter { !$0.bonus }
            guard let record = (pay.last ?? entries.last)?.record else { return nil }
            let name = TransactionIntelligence.displayName(for: record)
            let markedPay = pay.contains(where: \.payroll)
            let hints = [name, record.transaction.name, TransactionIntelligence.categoryDetailed(for: record)]
                .compactMap { $0 }.joined(separator: " ").lowercased()
            let business = ["client", "invoice", "business income"].contains(where: hints.contains)
            var dates = pay.map(\.deposit.date)
            var schedule = detect(dates)
            let count = Set(dates).count
            let unrelated = business || ["interest", "dividend", "benefit", "pension", "reimbursement", "rental",
                                         "royalt", "cashback", "cash back", "reward"].contains(where: hints.contains)
            // A bank may only send the employer name. Require a repeating
            // two-week cycle before inferring payroll without a wage label.
            if schedule == nil, !unrelated, count >= 4 {
                let recent = detect(Array(dates.suffix(4)))
                if recent?.frequency == .biweekly { schedule = recent }
            }
            let named = !["unknown transaction", "income", "deposit", "direct deposit", "check",
                          "ach credit", "ach deposit", "transfer"].contains(name.lowercased())
            let inferred = named && !unrelated && schedule?.frequency == .biweekly && count >= 3
            let payroll = !unrelated && (markedPay || inferred)
            let amounts = pay.suffix(8).map(\.deposit.amount)
            let center = amounts.isEmpty ? 0 : median(amounts)
            let tolerance = payroll ? 0.40 : 0.25
            let regular = amounts.filter { abs($0 - center) <= tolerance * center }
            let consistent = payroll ? regular.count * 2 > amounts.count : regular.count * 4 >= amounts.count * 3
            let stable = named && regular.count >= 3 && consistent
            // Test one off-cycle outlier at a time. An unusually large check
            // that landed on payday still provides valid timing information.
            if payroll && stable && schedule == nil {
                for index in pay.indices.suffix(8).reversed() {
                    guard abs(pay[index].deposit.amount - center) > tolerance * center else { continue }
                    var candidate = dates
                    candidate.remove(at: index)
                    if let match = detect(candidate) {
                        schedule = match
                        dates = candidate
                        break
                    }
                }
            }
            return Self(id: hashed(key), legacyIDs: entries.reversed().map(\.legacyID),
                        name: name, account: record.accountName, logo: record.transaction.merchantLogoURL,
                        history: history, received: history.filter { $0.date >= start },
                        payroll: payroll, business: business,
                        detected: schedule?.frequency, anchor: schedule?.anchor, payDates: dates,
                        typical: regular.isEmpty ? center : median(regular), stable: stable)
        }.sorted { $0.total == $1.total ? $0.name < $1.name : $0.total > $1.total }
    }
}

/// A gap in imported history is unknown. A month with posted spending but
/// no income is a genuine zero for the comparison.
struct DuoIncomeComparison: Sendable {
    let previous: Double?
    let average: Double?
    var annualized: Double? { average.map { $0 * 12 } }

    init(records: [ResolvedTransaction], month: CashFlowMonth) {
        let calendar = Calendar(identifier: .gregorian)
        var totals = [Int: Double]()
        var seen = Set<String>()
        for record in records {
            let tx = record.transaction
            guard tx.pending != true, abs(tx.amount ?? 0) > 0.005,
                  let date = CashFlowInsightEngine.parseDate(tx.date, calendar: calendar) else { continue }
            let period = CashFlowMonth(containing: date, calendar: calendar)
            let distance = (month.year - period.year) * 12 + month.month - period.month
            guard (1...6).contains(distance) else { continue }
            let flow = TransactionIntelligence.effectiveFlow(for: record)
            guard flow != .ignored,
                  seen.insert(tx.plaidTransactionId.flatMap { $0.isEmpty ? nil : $0 } ?? tx.id.uuidString).inserted else { continue }
            totals[distance, default: 0] += flow == .income ? abs(tx.amount ?? 0) : 0
        }
        previous = totals[1]
        average = totals.count == 6 ? totals.values.reduce(0, +) / 6 : nil
    }
}


struct DuoIncomeProjection {
    struct Event: Identifiable {
        let source: DuoIncomeSource
        let date: Date
        let amount: Double
        var postingID: UUID? = nil
        var id: String { postingID?.uuidString ?? (source.id + String(date.timeIntervalSince1970)) }
    }
    let comparison: DuoIncomeComparison?
    let sources: [DuoIncomeSource]
    let posted: [Event]
    let expected: [Event]
    let nextPaycheck: Event?
    let today: Date
    let month: CashFlowMonth
    let days: Int
    let isCurrent: Bool
    var received: Double { posted.reduce(0) { $0 + $1.amount } }
    var remaining: Double { expected.reduce(0) { $0 + $1.amount } }
    var projected: Double { received + remaining }

    init(sources raw: [DuoIncomeSource], rules: [String: DuoIncomeRule], month: CashFlowMonth, now: Date,
         comparison: DuoIncomeComparison? = nil) {
        self.comparison = comparison
        let cal = Calendar(identifier: .gregorian)
        let start = month.start(in: cal) ?? now
        let end = cal.date(byAdding: .month, value: 1, to: start) ?? now
        let current = month.isCurrent(at: now, calendar: cal)
        let anchor = cal.startOfDay(for: now)
        self.month = month
        today = anchor
        isCurrent = current
        days = cal.range(of: .day, in: .month, for: start)?.count ?? 30
        var incoming = [Event]()
        var actual = [Event]()
        var visible = [DuoIncomeSource]()
        for var source in raw {
            source.rule = rules[source.id] ?? source.legacyIDs.lazy.compactMap { rules[$0] }.first ?? DuoIncomeRule()
            let future = current ? source.upcoming(today: anchor, through: end) : []
            if !source.received.isEmpty || !future.isEmpty || (current && source.detected != nil) {
                visible.append(source)
            }
            for item in source.received {
                actual.append(Event(source: source, date: item.date, amount: item.amount, postingID: item.id))
            }
            for date in future {
                incoming.append(Event(source: source, date: date, amount: source.typical))
            }
        }
        sources = visible
        posted = actual.sorted { $0.date < $1.date }
        incoming.sort { $0.date < $1.date }
        expected = incoming.filter { $0.date < end }
        nextPaycheck = incoming.first { $0.source.kind == .paycheck }
    }
}
