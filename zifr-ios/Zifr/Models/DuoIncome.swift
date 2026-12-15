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

struct DuoIncomeSource: Identifiable, Sendable {
    typealias Frequency = DuoIncomeRule.Frequency
    struct Deposit: Identifiable, Sendable {
        let id: UUID
        let date: Date
        let amount: Double
    }
    let id: String
    let name: String
    let account: String
    let logo: String?
    let history: [Deposit]
    let received: [Deposit]
    let payroll: Bool
    let business: Bool
    let detected: Frequency?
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

    /// Compare actual calendar dates, including February and month-end paydays.
    private static func detect(_ dates: [Date]) -> Frequency? {
        guard dates.count >= 3 else { return nil }
        let sample = Array(dates.suffix(6))
        let gaps = zip(sample, sample.dropFirst()).map { calendar.dateComponents([.day], from: $0, to: $1).day ?? 0 }
        if gaps.allSatisfy({ (5...9).contains($0) }) { return .weekly }
        if gaps.allSatisfy({ (26...33).contains($0) }) { return .monthly }
        if gaps.allSatisfy({ (12...17).contains($0) }) {
            if gaps.allSatisfy({ $0 == 14 }) { return .biweekly }
            let monthlyPairs = zip(sample, sample.dropFirst(2)).allSatisfy { first, second in
                guard let next = calendar.date(byAdding: .month, value: 1, to: first) else { return false }
                return abs(calendar.dateComponents([.day], from: next, to: second).day ?? 99) <= 1
            }
            if monthlyPairs { return .twice }
            if gaps.allSatisfy({ $0 <= 16 }) { return .biweekly }
        }
        return nil
    }

    func upcoming(today: Date, through end: Date) -> [Date] {
        guard kind != .once, let frequency, let last = history.last,
              (stable || rule.frequency != nil) else { return [] }
        let cal = Self.calendar
        let day = cal.component(.day, from: last.date)
        let previous = history.dropLast().last?.date
        let partner = previous.map { cal.component(.day, from: $0) }
        let fallback = day <= 15 ? day + 15 : day - 15
        let second = partner.flatMap { (11...18).contains(abs($0 - day)) ? $0 : nil } ?? fallback
        let anchors = frequency == .twice ? [day, second].sorted() : [day]
        guard let monthStart = cal.dateInterval(of: .month, for: last.date)?.start else { return [] }
        let paidAtMonthEnd = history.suffix(6).filter {
            cal.component(.day, from: $0.date) == cal.range(of: .day, in: .month, for: $0.date)?.count
        }.count >= 2
        var dates = [Date]()
        switch frequency {
        case .weekly, .biweekly:
            let stride = frequency == .weekly ? 7 : 14
            dates = (1...6).compactMap { cal.date(byAdding: .day, value: $0 * stride, to: last.date) }
        case .monthly, .twice:
            for offset in 0...2 {
                guard let month = cal.date(byAdding: .month, value: offset, to: monthStart),
                      let count = cal.range(of: .day, in: .month, for: month)?.count else { continue }
                for anchor in anchors {
                    let monthEnd = anchor >= 28 && paidAtMonthEnd
                    if offset == 0 && anchor <= day { continue }
                    let target = monthEnd ? count : min(anchor, count)
                    if let date = cal.date(byAdding: .day, value: target - 1, to: month), date > last.date {
                        dates.append(date)
                    }
                }
            }
        }
        // Stop after a missed payday. A new posting re-anchors the schedule.
        guard let next = dates.first, next >= today else { return [] }
        return dates.filter { $0 < end || $0 == next }
    }

    static func group(_ records: [ResolvedTransaction], month: CashFlowMonth, now: Date, owner: UUID?) -> [Self] {
        let cal = calendar
        guard let start = month.start(in: cal), let cutoff = cal.date(byAdding: .month, value: -5, to: start),
              let next = cal.date(byAdding: .month, value: 1, to: start) else { return [] }
        var groups: [String: [(ResolvedTransaction, Deposit)]] = [:]
        var seen = Set<String>()
        for record in records {
            let tx = record.transaction
            guard tx.pending != true, abs(tx.amount ?? 0) > 0.005,
                  let date = CashFlowInsightEngine.parseDate(tx.date, calendar: cal),
                  date >= cutoff, date < next, date <= now,
                  TransactionIntelligence.effectiveFlow(for: record) == .income else { continue }
            let identity = tx.plaidTransactionId.flatMap { $0.isEmpty ? nil : $0 } ?? tx.id.uuidString
            guard seen.insert(identity).inserted else { continue }
            let payer = TransactionIntelligence.displayName(for: record).lowercased()
                .replacingOccurrences(of: #"\b(?:trace|ref|id)?\s*#?\d{4,}\b"#, with: "", options: .regularExpression)
                .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
            let key = [(owner ?? tx.userId).uuidString, record.companyId?.uuidString ?? "", record.accountId,
                       tx.currency, payer.isEmpty ? identity : payer].joined(separator: "|")
            let deposit = Deposit(id: tx.id, date: date, amount: abs(tx.amount ?? 0))
            groups[key, default: []].append((record, deposit))
        }
        return groups.map { key, values in
            let history = values.map(\.1).sorted { $0.date < $1.date }
            let record = values.max { $0.1.date < $1.1.date }!.0
            let name = TransactionIntelligence.displayName(for: record)
            let hints = [name, record.transaction.name, TransactionIntelligence.categoryPrimary(for: record),
                         TransactionIntelligence.categoryDetailed(for: record)].compactMap { $0 }.joined(separator: " ").lowercased()
            let amounts = history.suffix(6).map(\.amount)
            let typical = median(amounts)
            let regular = amounts.filter { abs($0 - typical) <= 0.25 * typical }
            let generic = ["unknown transaction", "income", "deposit", "direct deposit", "check"].contains(name.lowercased())
            let stable = !generic && regular.count >= 3 && regular.count * 4 >= amounts.count * 3
            let id = Data(SHA256.hash(data: Data(key.utf8))).base64EncodedString()
            return Self(id: id, name: name, account: record.accountName, logo: record.transaction.merchantLogoURL,
                        history: history, received: history.filter { $0.date >= start },
                        payroll: ["payroll", "paycheck", "salary", "wages"].contains(where: hints.contains),
                        business: ["client", "invoice", "business income"].contains(where: hints.contains),
                        detected: detect(history.map(\.date)), typical: regular.isEmpty ? typical : median(regular), stable: stable)
        }.sorted { $0.total == $1.total ? $0.name < $1.name : $0.total > $1.total }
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

    init(sources raw: [DuoIncomeSource], rules: [String: DuoIncomeRule], month: CashFlowMonth, now: Date) {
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
            source.rule = rules[source.id] ?? DuoIncomeRule()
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
