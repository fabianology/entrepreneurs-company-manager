import Foundation

struct LoanPayment: Identifiable, Codable, Hashable {
    var id: UUID
    var userId: UUID
    var loanId: UUID
    var date: Date
    var amount: Double
    var source: String?

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case loanId = "loan_id"
        case date
        case amount
        case source
    }
    
    init(id: UUID = UUID(), userId: UUID, loanId: UUID, date: Date = Date(), amount: Double = 0, source: String? = nil) {
        self.id = id
        self.userId = userId
        self.loanId = loanId
        self.date = date
        self.amount = amount
        self.source = source
    }
}

struct Loan: Identifiable, Codable, Hashable {
    var id: UUID
    var userId: UUID
    var companyId: UUID
    var role: String
    var lender: String?
    var name: String
    var principalAmount: Double
    var remainingBalance: Double
    var interestType: String
    var interestRate: Double
    var term: String
    var termYears: Int
    var termMonths: Int
    var scheduleFrequency: String
    var monthlyPayment: Double
    var startDate: Date
    var maturityDate: Date?
    var nextPaymentAt: Date?
    var paidOffDate: Date?
    var status: String
    var notes: String?
    var plaidAccountId: String?
    var payments: [LoanPayment]? = nil
    // Nil means a new draft or a legacy/incomplete snapshot, never revision zero.
    var revision: Int64? = nil

    var borrower: String? {
        get {
            guard let notes = notes else { return nil }
            if let range = notes.range(of: "\\[Borrower: ([^\\]]+)\\]", options: .regularExpression) {
                let match = String(notes[range])
                return match.replacingOccurrences(of: "[Borrower: ", with: "").replacingOccurrences(of: "]", with: "")
            }
            return nil
        }
        set {
            var currentNotes = notes ?? ""
            if let range = currentNotes.range(of: "\\[Borrower: [^\\]]+\\]\\n?", options: .regularExpression) {
                currentNotes.removeSubrange(range)
            }
            if let newBorrower = newValue?.trimmingCharacters(in: .whitespacesAndNewlines), !newBorrower.isEmpty {
                currentNotes = "[Borrower: \(newBorrower)]\n" + currentNotes
            }
            notes = currentNotes.isEmpty ? nil : currentNotes
        }
    }

    enum CodingKeys: String, CodingKey {
        case id
        case userId = "user_id"
        case companyId = "company_id"
        case role
        case lender
        case name
        case principalAmount = "principal_amount"
        case remainingBalance = "remaining_balance"
        case interestType = "interest_type"
        case interestRate = "interest_rate"
        case term
        case termYears = "term_years"
        case termMonths = "term_months"
        case scheduleFrequency = "schedule_frequency"
        case monthlyPayment = "monthly_payment"
        case startDate = "start_date"
        case maturityDate = "maturity_date"
        case nextPaymentAt = "next_payment_at"
        case paidOffDate = "paid_off_date"
        case status
        case notes
        case plaidAccountId = "plaid_account_id"
        case revision
    }
    
    init(
        id: UUID = UUID(),
        userId: UUID,
        companyId: UUID,
        role: String = "Borrower",
        lender: String? = nil,
        borrower: String? = nil,
        name: String = "",
        principalAmount: Double = 0,
        remainingBalance: Double = 0,
        interestType: String = "Percentage",
        interestRate: Double = 0,
        term: String = "0 months",
        termYears: Int = 0,
        termMonths: Int = 0,
        scheduleFrequency: String = "Monthly",
        monthlyPayment: Double = 0,
        startDate: Date = Date(),
        maturityDate: Date? = nil,
        nextPaymentAt: Date? = nil,
        paidOffDate: Date? = nil,
        status: String = "Active",
        notes: String? = nil,
        plaidAccountId: String? = nil,
        payments: [LoanPayment]? = nil
    ) {
        self.id = id
        self.userId = userId
        self.companyId = companyId
        self.role = role
        self.lender = lender
        self.name = name
        self.principalAmount = principalAmount
        self.remainingBalance = remainingBalance
        self.interestType = interestType
        self.interestRate = interestRate
        self.term = term
        self.termYears = termYears
        self.termMonths = termMonths
        self.scheduleFrequency = scheduleFrequency
        self.monthlyPayment = monthlyPayment
        self.startDate = startDate
        self.maturityDate = maturityDate
        self.nextPaymentAt = nextPaymentAt
        self.paidOffDate = paidOffDate
        self.status = status
        self.notes = notes
        self.plaidAccountId = plaidAccountId
        self.payments = payments
        if let b = borrower, !b.isEmpty {
            self.borrower = b
        }
    }

    var totalPayments: Double {
        (payments ?? []).reduce(0.0) { $0 + $1.amount }
    }

    mutating func recalculateBalance() {
        let totalPaid = totalPayments
        if interestType == "Fixed" {
            let totalOwed = principalAmount + interestRate
            remainingBalance = max(0, totalOwed - totalPaid)
        } else {
            remainingBalance = max(0, principalAmount - totalPaid)
        }
    }

    var progressPercent: Double {
        guard principalAmount > 0 else { return 0 }
        return max(0, min(1, (principalAmount - remainingBalance) / principalAmount))
    }

    struct AmortizationRow: Identifiable {
        var id: Int { month }
        var month: Int
        var payment: Double
        var principal: Double
        var interest: Double
        var balance: Double
    }

    struct AmortizationResult {
        var monthlyPayment: Double
        var totalPrincipal: Double
        var totalInterest: Double
        var totalCost: Double
        var principalPct: Double
        var interestPct: Double
        var schedule: [AmortizationRow] = []
    }

    var amortization: AmortizationResult {
        let principal = principalAmount
        let rate = interestRate
        let isFixed = interestType == "Fixed"
        let totalMonths = Double(termYears * 12 + termMonths)

        if principal <= 0 {
            return AmortizationResult(monthlyPayment: 0, totalPrincipal: 0, totalInterest: 0, totalCost: 0, principalPct: 0, interestPct: 0, schedule: [])
        }

        if isFixed {
            let totalCost = principal + rate
            let pPct = totalCost > 0 ? (principal / totalCost) * 100 : 0
            let iPct = totalCost > 0 ? (rate / totalCost) * 100 : 0
            var schedule: [AmortizationRow] = []
            var pmt: Double = 0
            if totalMonths > 0 {
                let periodsPerYear: Double = scheduleFrequency == "Weekly" ? 52 : (scheduleFrequency == "Yearly" ? 1 : 12)
                let totalPeriods = scheduleFrequency == "Weekly" ? (totalMonths / 12) * 52 : (scheduleFrequency == "Yearly" ? (totalMonths / 12) : totalMonths)
                let n = max(1, Int(totalPeriods))
                pmt = totalCost / Double(n)
                let principalPerPeriod = principal / Double(n)
                let interestPerPeriod = rate / Double(n)
                var balance = principal
                for i in 1...n {
                    balance -= principalPerPeriod
                    schedule.append(AmortizationRow(month: i, payment: pmt, principal: principalPerPeriod, interest: interestPerPeriod, balance: max(0, balance)))
                }
            }
            return AmortizationResult(monthlyPayment: pmt, totalPrincipal: principal, totalInterest: rate, totalCost: totalCost, principalPct: pPct, interestPct: iPct, schedule: schedule)
        }

        if totalMonths <= 0 {
            return AmortizationResult(monthlyPayment: 0, totalPrincipal: principal, totalInterest: 0, totalCost: principal, principalPct: 100, interestPct: 0, schedule: [])
        }

        let periodsPerYear: Double = scheduleFrequency == "Weekly" ? 52 : (scheduleFrequency == "Yearly" ? 1 : 12)
        let totalPeriods = scheduleFrequency == "Weekly" ? (totalMonths / 12) * 52 : (scheduleFrequency == "Yearly" ? (totalMonths / 12) : totalMonths)

        let perPeriodRate = (rate / 100) / periodsPerYear

        var schedule: [AmortizationRow] = []
        var balance = principal
        let pmt: Double

        if perPeriodRate <= 0 {
            pmt = principal / totalPeriods
            for i in 1...max(1, Int(totalPeriods)) {
                balance -= pmt
                schedule.append(AmortizationRow(month: i, payment: pmt, principal: pmt, interest: 0, balance: max(0, balance)))
            }
            return AmortizationResult(monthlyPayment: pmt, totalPrincipal: principal, totalInterest: 0, totalCost: principal, principalPct: 100, interestPct: 0, schedule: schedule)
        } else {
            let compound = pow(1 + perPeriodRate, totalPeriods)
            pmt = principal * (perPeriodRate * compound) / (compound - 1)
            let totalCost = pmt * totalPeriods
            let totalInterest = totalCost - principal
            let pPct = totalCost > 0 ? (principal / totalCost) * 100 : 0
            let iPct = totalCost > 0 ? (totalInterest / totalCost) * 100 : 0

            for i in 1...max(1, Int(totalPeriods)) {
                let interestForPeriod = balance * perPeriodRate
                let principalForPeriod = pmt - interestForPeriod
                balance -= principalForPeriod
                schedule.append(AmortizationRow(month: i, payment: pmt, principal: principalForPeriod, interest: interestForPeriod, balance: max(0, balance)))
            }

            return AmortizationResult(monthlyPayment: pmt, totalPrincipal: principal, totalInterest: totalInterest, totalCost: totalCost, principalPct: pPct, interestPct: iPct, schedule: schedule)
        }
    }

    // Role describes the owner of the loan record. Older records use action labels.
    private var roleKey: String { role.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    var isBorrower: Bool { ["", "borrower", "bank loan"].contains(roleKey) }
    var isLender: Bool { ["lender", "i'm lending", "i’m lending"].contains(roleKey) }

    var hasOutstandingBalance: Bool {
        remainingBalance > 0 && paidOffDate == nil
            && status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != "paid off"
    }

    var countsAsDebt: Bool { isBorrower && hasOutstandingBalance }

    var counterparty: String? {
        let name = isLender ? borrower : lender
        return name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? name : nil
    }

    mutating func setLending(_ lending: Bool) {
        guard lending != isLender else { return }
        // A single counterparty follows the switch. Preserve explicit names on both sides.
        if lending, borrower == nil, let name = counterparty {
            borrower = name
            lender = nil
        } else if !lending, (lender ?? "").isEmpty, let name = counterparty {
            lender = name
            borrower = nil
        }
        role = lending ? "Lender" : "Borrower"
    }

    static let statuses = ["Active", "Paid Off", "Default"]
    static let frequencies = ["Weekly", "Monthly", "Yearly", "N/A"]
    static let interestTypes = ["Percentage", "Fixed"]
}

struct LoanSnapshot: Decodable {
    var loan: Loan
    let payments: [LoanPayment]

    var value: Loan {
        var result = loan
        result.payments = payments
        return result
    }
}

struct LoanSaveRequest: Encodable {
    let p_loan: Loan
    let p_payments: [LoanPayment]
    let p_expected_revision: Int64?

    init(_ loan: Loan) throws {
        guard loan.revision == nil || loan.payments != nil else {
            throw LoanSaveError.incompleteSnapshot
        }
        p_loan = loan
        p_payments = loan.payments ?? []
        p_expected_revision = loan.revision
    }

    enum CodingKeys: String, CodingKey { case p_loan, p_payments, p_expected_revision }
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(p_loan, forKey: .p_loan)
        try values.encode(p_payments, forKey: .p_payments)
        // PostgREST requires the null argument to resolve a new-loan RPC call.
        try values.encode(p_expected_revision, forKey: .p_expected_revision)
    }
}

enum LoanSaveError: LocalizedError {
    case changed, accessDenied, incompleteSnapshot, unavailable, unconfirmed

    var errorDescription: String? {
        switch self {
        case .changed:
            return "This loan changed on another device. Your draft is still here. Reopen the loan after refreshing before making your changes again."
        case .accessDenied:
            return "You no longer have permission to save this loan. Your draft has not been submitted."
        case .incompleteSnapshot:
            return "The complete payment history is not loaded. Refresh and reopen the loan before saving."
        case .unavailable:
            return "Loan saving is not available on this server yet. Your draft is still here."
        case .unconfirmed:
            return "Miloom couldn’t confirm the loan save. Your draft is still here. Check your connection and refresh before retrying."
        }
    }
}
