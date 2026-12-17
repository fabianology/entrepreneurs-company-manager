import XCTest
import SwiftUI
@testable import Zifr

final class ExecutiveBriefingTests: XCTestCase {
    func testPositionRingExpandsTouchTargetsWithoutChangingShares() throws {
        let ring = DuoPositionRing(amounts: [.cash: 400, .savings: 16, .retirement: 9584, .other: 0])
        XCTAssertEqual(ring.total, 10000)
        XCTAssertEqual(ring.slices.map(\.id), [.cash, .savings, .retirement])
        XCTAssertEqual(try XCTUnwrap(ring.slices.first { $0.id == .savings }).share, 0.0016, accuracy: 0.000001)

        let center = DuoPositionRing.diameter / 2
        func hit(_ turn: Double, radius: CGFloat = 59) -> DuoAssetKind? {
            let angle = turn * 2 * .pi
            return ring.sector(at: CGPoint(x: center + radius * sin(angle), y: center - radius * cos(angle)))
        }
        XCTAssertNil(hit(0, radius: 0))
        XCTAssertEqual(hit(0.998), .cash)
        XCTAssertEqual(hit(0.02, radius: 36), .cash)
        XCTAssertEqual(hit(0.0408), .savings)
        XCTAssertEqual(hit(0.055, radius: 73), .savings)
        XCTAssertEqual(hit(0.10), .retirement)
        XCTAssertEqual(hit(0.75), .retirement)
    }

    func testPositionRingHandlesSingleAndNonChartableBalances() {
        let ring = DuoPositionRing(amounts: [.savings: 50])
        XCTAssertEqual(ring.slices.map(\.share), [1])
        XCTAssertEqual(ring.sector(at: CGPoint(x: 10, y: 75)), .savings)
        XCTAssertTrue(DuoPositionRing(amounts: [.cash: 0]).slices.isEmpty)
        XCTAssertTrue(DuoPositionRing(amounts: [.cash: -10, .savings: 20]).slices.isEmpty)
        XCTAssertTrue(DuoPositionRing(amounts: [.cash: .infinity]).slices.isEmpty)
    }

    func testDuoPositionMatchesScopedBankAccountsAndExcludesDebt() {
        let owner = UUID(), company = UUID()
        let first = Institution(userId: owner, companyId: company, accounts: [
            InstitutionAccount(type: "Checking", balance: 300, availableBalance: 250),
            InstitutionAccount(type: "Savings", balance: 440),
            InstitutionAccount(type: "CD", balance: 60),
            InstitutionAccount(type: "Roth IRA", balance: 1200),
            InstitutionAccount(type: "Savings", balance: 70, currency: "EUR"),
            InstitutionAccount(type: "Savings", balance: 50, status: "Closed"),
            InstitutionAccount(type: "Credit Card", balance: 30)
        ])
        let second = Institution(userId: owner, companyId: company, accounts: [
            InstitutionAccount(type: "Money Market", balance: 70),
            InstitutionAccount(type: "401(k)", balance: 200)
        ])
        let balances = DuoBriefingBalances(institutions: [first, second], cards: [], loans: [])
        XCTAssertEqual(balances.position["USD"], [.cash: 300, .savings: 570, .retirement: 1400])
        XCTAssertEqual(balances.position["EUR"], [.savings: 70])
        for kind in DuoAssetKind.allCases {
            let accounts = [first, second].flatMap { balances.accounts(at: $0.id, kind: kind, currency: "USD") }
            XCTAssertEqual(accounts.reduce(0) { $0 + $1.balance }, balances.position["USD"]?[kind] ?? 0)
        }
        XCTAssertEqual(balances.accounts(at: first.id, kind: .savings, currency: "USD").count, 2)
        XCTAssertEqual(balances.accounts(at: first.id, kind: nil, currency: nil).count, 6)
    }

    func testDuoSoFiVaultsRothAndBrokerageReconcileToActiveAssets() throws {
        let bank = Institution(userId: UUID(), companyId: UUID(), name: "SoFi", accounts: [
            InstitutionAccount(name: "Travel", type: "Cash Management", balance: 100),
            InstitutionAccount(name: "Repairs", type: "Cash Management", balance: 40),
            InstitutionAccount(name: "Rainy day", type: "Cash Management", balance: 10),
            InstitutionAccount(type: "Checking", balance: 800, availableBalance: 600),
            InstitutionAccount(type: "Savings", balance: 200),
            InstitutionAccount(name: "Self-directed", type: "Brokerage", balance: 300, availableBalance: 0),
            InstitutionAccount(plaidAccountId: "ret", name: "Self-directed Roth IRA", type: "Roth",
                               balance: 7000, availableBalance: 1),
            InstitutionAccount(plaidAccountId: "ret", type: "Roth", balance: 7000),
            InstitutionAccount(type: "Roth", balance: 500, status: "Closed")
        ])
        let report = DuoBriefingBalances(institutions: [bank], cards: [], loans: [])
        let position = try XCTUnwrap(report.position["USD"])
        XCTAssertEqual(position, [.cash: 800, .savings: 350, .retirement: 7000, .investments: 300])
        XCTAssertEqual(report.assets["USD"], 8450)
        let grouped = DuoAssetKind.allCases.flatMap { kind in
            let rows = report.accounts(at: bank.id, kind: kind, currency: "USD")
            XCTAssertEqual(rows.reduce(0) { $0 + $1.balance }, position[kind] ?? 0)
            return rows
        }
        XCTAssertEqual(grouped.count, 7)
        XCTAssertEqual(Set(grouped.map(\.id)).count, 7)
        XCTAssertEqual(report.accounts(at: bank.id, kind: .savings, currency: "USD").count, 4)
        XCTAssertTrue(report.debts.isEmpty)
    }

    func testDuoAssetClassificationRespectsAccountTypeBankAndCurrency() {
        let bank = Institution(userId: UUID(), companyId: UUID(), name: "Another bank", accounts: [
            InstitutionAccount(name: "Roth goal", type: "Savings", balance: 40),
            InstitutionAccount(name: "Savings goal", type: "Checking", balance: 75),
            InstitutionAccount(type: "Cash Management", balance: 35),
            InstitutionAccount(type: "403(b)", balance: 500),
            InstitutionAccount(name: "Roth IRA", type: "Other", balance: 250),
            InstitutionAccount(name: "Savings", type: "Other", balance: 20),
            InstitutionAccount(name: "Managed", type: "Investing", balance: 120),
            InstitutionAccount(name: "Miranda", type: "Other", balance: 100),
            InstitutionAccount(type: "IRA", balance: 90, currency: "CAD")
        ])
        let solo = Institution(userId: bank.userId, companyId: bank.companyId, name: "SoFi", accounts: [
            InstitutionAccount(type: "Cash Management", balance: 10)
        ])
        let report = DuoBriefingBalances(institutions: [bank, solo], cards: [], loans: [])
        XCTAssertEqual(report.position["USD"], [.cash: 120, .savings: 60, .retirement: 750, .investments: 120, .other: 100])
        XCTAssertEqual(report.position["CAD"], [.retirement: 90])
        XCTAssertEqual(report.assets, ["USD": 1150, "CAD": 90])
        XCTAssertEqual(report.accounts(at: bank.id, kind: .retirement, currency: "CAD").count, 1)
    }

    func testDuoDebtToCreditUsesKnownActiveRevolvingLimitsOnly() throws {
        let owner = UUID(), company = UUID()
        let card = FinancialCard(userId: owner, companyId: company, balance: 485)
        let cards = [
            card, FinancialCard(userId: owner, companyId: company, limit: 1000),
            FinancialCard(userId: owner, companyId: company, status: "Frozen", limit: 3000, balance: 900),
            FinancialCard(userId: owner, companyId: company, balance: 90)
        ]
        let bank = Institution(userId: owner, companyId: company, accounts: [
            InstitutionAccount(type: "Credit Card", balance: 485, limit: 8000, linkedCardId: card.id.uuidString),
            InstitutionAccount(type: "Line of Credit", balance: 515, limit: 1000),
            InstitutionAccount(type: "Credit Card", balance: 800, currency: "EUR", limit: 500),
            InstitutionAccount(type: "Credit Card", balance: 50, currency: "CAD"),
            InstitutionAccount(type: "Credit Card", balance: -50, currency: "GBP", limit: 450)
        ])
        let loan = Loan(userId: owner, companyId: company, remainingBalance: 15000)
        let report = DuoBriefingBalances(institutions: [bank], cards: cards, loans: [loan])
        let usd = try XCTUnwrap(report.revolving["USD"])
        XCTAssertEqual(usd.limit, 10000)
        XCTAssertEqual(usd.used, 1000)
        XCTAssertEqual(usd.debtToCredit, 0.1)
        XCTAssertTrue(usd.missingLimit)
        XCTAssertEqual(report.revolving["EUR"]?.debtToCredit, 1.6)
        XCTAssertNil(report.revolving["CAD"]?.debtToCredit)
        XCTAssertEqual(report.revolving["GBP"]?.debtToCredit, 0)
    }

    func testDuoDebtUsesOutstandingBorrowingAndExcludesReceivables() {
        let owner = UUID(), company = UUID()
        func loan(_ role: String, _ amount: Double, status: String = "Active") -> Loan {
            Loan(userId: owner, companyId: company, role: role, remainingBalance: amount, status: status)
        }
        let loans = [loan("Borrower", 300), loan("Bank Loan", 80, status: "Default"),
                     loan("Lender", 500), loan("I'm Lending", 240), loan("Borrower", 60, status: "Paid Off"),
                     loan("Borrower", 0)]
        let cards = [
            FinancialCard(userId: owner, companyId: company, status: "Frozen", limit: 1000, balance: 55),
            FinancialCard(userId: owner, companyId: company, type: "Debit", balance: 300),
            FinancialCard(userId: owner, companyId: company, balance: -10)
        ]
        let report = DuoBriefingBalances(institutions: [], cards: cards, loans: loans)
        XCTAssertEqual(report.owed(), ["USD": 435])
        XCTAssertEqual(report.owed(.loans), ["USD": 380])
        XCTAssertEqual(report.borrowed, ["USD": 380])
        XCTAssertEqual(report.receivables, ["USD": 740])
        XCTAssertEqual(report.debts.map(\.balance), [300, 80, 55])
        XCTAssertTrue(report.creditAvailable.isEmpty)
        XCTAssertTrue(report.assumesUSD)
    }

    @MainActor
    func testLenderTogglePreservesDetailsAndLedgerThroughSave() async throws {
        let state = AppState(), vm = AppViewModel()
        let owner = UUID(), company = Company(userId: owner, name: "Personal")
        state.portfolioUserID = owner
        state.companies = [company]
        var loan = Loan(userId: owner, companyId: company.id, lender: "Atlas Studio", name: "Bridge loan",
                        principalAmount: 12500, startDate: Date(timeIntervalSince1970: 1000), notes: "Retain these notes.")
        loan.payments = [LoanPayment(userId: owner, loanId: loan.id, date: loan.startDate, amount: 2500)]
        loan.recalculateBalance()
        let original = loan
        loan.setLending(true)
        XCTAssertNil(loan.lender)
        XCTAssertEqual(loan.borrower, "Atlas Studio")
        XCTAssertEqual(loan.role, "Lender")
        XCTAssertFalse(loan.countsAsDebt)
        let saved = try await vm.saveLoanConfirmed(loan, appState: state) { draft in
            let data = try JSONEncoder().encode(LoanSaveRequest(draft))
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let fields = try XCTUnwrap(payload["p_loan"] as? [String: Any])
            XCTAssertEqual(fields["role"] as? String, "Lender")
            XCTAssertEqual(fields["notes"] as? String, "[Borrower: Atlas Studio]\nRetain these notes.")
            // The RPC returns the loan and its payment ledger as separate fields.
            let response = ["loan": fields, "payments": try XCTUnwrap(payload["p_payments"])] as [String: Any]
            let wire = try JSONSerialization.data(withJSONObject: response)
            return try JSONDecoder().decode(LoanSnapshot.self, from: wire).value
        }
        XCTAssertEqual(saved, loan)
        let report = DuoBriefingBalances(institutions: [], cards: [], loans: state.loans)
        XCTAssertTrue(report.owed().isEmpty)
        XCTAssertEqual(report.receivables, ["USD": 10000])
        XCTAssertEqual(report.loanLines.first?.paid, 2500)
        loan.setLending(false)
        XCTAssertEqual(loan, original)
        XCTAssertEqual(vm.totalDebt(for: company, loans: [loan, saved], cards: []), 10000)
        XCTAssertEqual(EntityHomeViewModel(company: company, subscriptions: [], cards: [], institutions: [],
                                            loans: [loan, saved], documents: []).totalDebt, 10000)
    }

    func testLendingPreservesNamedPartiesAndExcludesClosedLoans() {
        var loan = Loan(userId: UUID(), companyId: UUID(), lender: "Owner", borrower: "Atlas",
                        principalAmount: 100, remainingBalance: 80)
        loan.setLending(true)
        XCTAssertEqual(loan.lender, "Owner")
        XCTAssertEqual(loan.counterparty, "Atlas")
        var closed = loan
        closed.id = UUID()
        closed.paidOffDate = Date()
        let report = DuoBriefingBalances(institutions: [], cards: [], loans: [loan, closed])
        XCTAssertEqual(report.receivables, ["USD": 80])
        XCTAssertTrue(report.owed().isEmpty)
        XCTAssertEqual(report.loanLines.first?.paid, 20)
        loan.setLending(false)
        XCTAssertEqual(loan.borrower, "Atlas")
        XCTAssertTrue(loan.countsAsDebt)
    }

    func testLendingKeepsLinkedCurrenciesAndDoesNotDoubleCountImportedLoans() {
        let owner = UUID(), company = UUID()
        let bank = Institution(userId: owner, companyId: company, name: "Bank", accounts: [
            InstitutionAccount(plaidAccountId: "matching", plaidAccountType: "loan", type: "Loan", balance: 300, currency: "EUR"),
            InstitutionAccount(type: "Line of Credit", balance: 200, currency: "CAD")
        ])
        let loans = [
            Loan(userId: owner, companyId: company, role: " LENDER ", remainingBalance: 300, plaidAccountId: "matching"),
            Loan(userId: owner, companyId: company, role: "I'm Lending", remainingBalance: 50),
            Loan(userId: owner, companyId: company, role: "Lender", remainingBalance: 70, status: "Paid Off"),
            Loan(userId: owner, companyId: company, role: "Bank Loan", remainingBalance: 100)
        ]
        let report = DuoBriefingBalances(institutions: [bank], cards: [], loans: loans)
        XCTAssertEqual(report.receivables, ["EUR": 300, "USD": 50])
        XCTAssertEqual(report.borrowed, ["CAD": 200, "USD": 100])
        XCTAssertEqual(report.owed(), report.borrowed)
        XCTAssertNil(report.loanLines.first?.paid)
    }

    func testDuoDebtResolvesCardAndLoanAliasesAndSeparatesCurrencies() {
        let owner = UUID(), company = UUID()
        let card = FinancialCard(userId: owner, companyId: company, limit: 1400, balance: 380)
        let loan = Loan(userId: owner, companyId: company, remainingBalance: 600, plaidAccountId: "loan-1")
        let bank = Institution(userId: owner, companyId: company, name: "Sample", accounts: [
            InstitutionAccount(name: "Cash", balance: 100, availableBalance: 50),
            InstitutionAccount(name: "Reserve", type: "Savings", balance: 320, currency: "EUR"),
            InstitutionAccount(type: "Credit Card", balance: 380, currency: "EUR", linkedCardId: card.id.uuidString),
            InstitutionAccount(plaidAccountId: "loan-1", plaidAccountType: "loan", type: "Auto",
                               balance: 600, currency: "CAD"),
            InstitutionAccount(type: "Credit Card", balance: 60)
        ])
        let report = DuoBriefingBalances(institutions: [bank], cards: [card], loans: [loan])
        XCTAssertEqual(report.assets, ["EUR": 320, "USD": 100])
        XCTAssertEqual(report.owed(), ["EUR": 380, "USD": 60, "CAD": 600])
        XCTAssertEqual(report.creditAvailable, ["EUR": 1020])
        XCTAssertEqual(report.debts.count, 3)
        XCTAssertEqual(report.bankRows[.accounts]?[bank.id]?.count, 2)
        XCTAssertEqual(report.bankRows[.cards]?[bank.id]?.count, 1)
        XCTAssertNil(report.bankRows[.loans]?[bank.id])
        XCTAssertFalse(report.assumesUSD)
        XCTAssertEqual(report.debts.first?.resourceID, loan.id)
        XCTAssertEqual(report.debts.last?.resourceID, bank.id)
    }

    func testDuoDebtIncludesBankOnlyBalancesAndDoesNotTreatCreditAsCash() {
        let bank = Institution(userId: UUID(), companyId: UUID(), accounts: [
            InstitutionAccount(type: "Line of Credit", balance: 1200),
            InstitutionAccount(type: "Checking", balance: -80),
            InstitutionAccount(type: "Credit Card", balance: -50),
            InstitutionAccount(type: "Debit Card", balance: 500),
            InstitutionAccount(type: "Mortgage", balance: 3000)
        ])
        let report = DuoBriefingBalances(institutions: [bank], cards: [], loans: [])
        XCTAssertEqual(report.assets, ["USD": -80])
        XCTAssertEqual(report.owed(.creditLines), ["USD": 1200])
        XCTAssertEqual(report.owed(.overdrafts), ["USD": 80])
        XCTAssertEqual(report.owed(), ["USD": 4280])
        XCTAssertTrue(DuoBriefingBalances(institutions: [], cards: [], loans: []).debts.isEmpty)
    }

    func testPhoneInvestmentTilesIncludeLegacyAndPlaidAccountsByCurrency() throws {
        let owner = UUID(), company = UUID()
        let bank = Institution(userId: owner, companyId: company, name: "SoFi", accounts: [
            InstitutionAccount(name: "Retirement", type: "Roth", balance: 390),
            InstitutionAccount(name: "SoFi Roth IRA", type: "Other", balance: 610),
            InstitutionAccount(plaidAccountType: "investment", name: "Managed portfolio", type: "Other", balance: 500),
            InstitutionAccount(name: "Work plan", type: "403(b)", balance: 200),
            InstitutionAccount(name: "Roth contribution fund", type: "Savings", balance: 90),
            InstitutionAccount(plaidAccountType: "depository", name: "Health", type: "HSA", balance: 70),
            InstitutionAccount(name: "Previous IRA", type: "IRA", balance: 800, status: "Closed")
        ])
        let other = Institution(userId: owner, companyId: company, name: "Second bank", accounts: [
            InstitutionAccount(name: "Investing", type: "Brokerage", balance: 300),
            InstitutionAccount(name: "Retirement plan", type: "RRSP", balance: 50, currency: "CAD")
        ])
        func totals(_ banks: [Institution]) -> [String: Double] {
            Dictionary(grouping: FinancialReportInstitutionAccount.investments(in: banks), by: \.currency)
                .mapValues { $0.reduce(0) { $0 + $1.account.balance } }
        }
        let decoded = try JSONDecoder().decode(Institution.self, from: JSONEncoder().encode(bank))
        XCTAssertEqual(totals([decoded]), ["USD": 1700])
        XCTAssertEqual(totals([decoded, other]), ["USD": 2000, "CAD": 50])
        XCTAssertEqual(FinancialReportInstitutionAccount.phoneCash(in: [decoded]).map(\.account.name), ["Roth contribution fund"])
    }

    #if compiler(>=6.4)
    func testDuoSideSwipeFollowsTheOpenPortraitAndCompactGutters() {
        let portraitPage = CGRect(x: 116, y: 0, width: 482, height: 850)
        let compactPage = CGRect(x: 0, y: 0, width: 392, height: 678)

        XCTAssertTrue(DuoSideSwipe.Layout.portrait.acceptsStart(x: 100, page: portraitPage, leftPanel: nil))
        XCTAssertFalse(DuoSideSwipe.Layout.portrait.acceptsStart(x: 117, page: portraitPage, leftPanel: nil))
        XCTAssertTrue(DuoSideSwipe.Layout.portrait.acceptsStart(x: 630, page: portraitPage, leftPanel: nil))
        XCTAssertTrue(DuoSideSwipe.Layout.compact.acceptsStart(x: 12, page: compactPage, leftPanel: nil))
        XCTAssertFalse(DuoSideSwipe.Layout.compact.acceptsStart(x: 22, page: compactPage, leftPanel: nil))
        let mirroredPage = CGRect(x: 74, y: 0, width: 392, height: 678)
        XCTAssertTrue(DuoSideSwipe.Layout.leftSplitPane.acceptsStart(x: 455, page: mirroredPage, leftPanel: nil))
        XCTAssertFalse(DuoSideSwipe.Layout.leftSplitPane.acceptsStart(x: 443, page: mirroredPage, leftPanel: nil))
    }

    func testStackedSideGesturesAcceptBothMarginsAndLeaveTheCardInteractive() {
        let page = CGRect(x: 28, y: 0, width: 567, height: 564)
        let layout = DuoSideSwipe.Layout.stacked
        for x: CGFloat in [12, 40, 584, 632] {
            XCTAssertTrue(layout.acceptsStart(x: x, page: page, leftPanel: nil))
        }
        for x: CGFloat in [50, page.midX, 572] {
            XCTAssertFalse(layout.acceptsStart(x: x, page: page, leftPanel: nil))
        }
    }

    func testDuoSideSwipeRespectsTheLandscapePaneAndDivider() {
        let page = CGRect(x: 450, y: 0, width: 410, height: 650)
        let panel = CGRect(x: 0, y: 0, width: 430, height: 650)
        let layout = DuoSideSwipe.Layout.split

        XCTAssertTrue(layout.acceptsStart(x: 12, page: page, leftPanel: panel))
        XCTAssertFalse(layout.acceptsStart(x: 25, page: page, leftPanel: panel))
        XCTAssertFalse(layout.acceptsStart(x: 440, page: page, leftPanel: panel))
        XCTAssertFalse(layout.acceptsStart(x: 12, page: page, leftPanel: nil))
        XCTAssertTrue(layout.acceptsStart(x: 902, page: page, leftPanel: panel))
    }

    func testDuoSideSwipeFollowsTheFingerOneTabAtATime() {
        XCTAssertEqual(DuoSideSwipe.tab(from: 1, count: 3, distance: -60, velocity: -100), 0)
        XCTAssertEqual(DuoSideSwipe.tab(from: 1, count: 3, distance: 60, velocity: 100), 2)
        XCTAssertEqual(DuoSideSwipe.tab(from: 0, count: 3, distance: 180, velocity: 900), 1)
        XCTAssertEqual(DuoSideSwipe.tab(from: 2, count: 3, distance: -180, velocity: -900), 1)
        XCTAssertNil(DuoSideSwipe.tab(from: 0, count: 3, distance: -60, velocity: -100))
        XCTAssertNil(DuoSideSwipe.tab(from: 2, count: 3, distance: 60, velocity: 100))
    }

    func testDuoSideSwipeDistinguishesFlicksFromSmallOrReversedDrags() {
        XCTAssertEqual(DuoSideSwipe.tab(from: 1, count: 3, distance: 15, velocity: 400), 2)
        XCTAssertEqual(DuoSideSwipe.tab(from: 1, count: 3, distance: -15, velocity: -400), 0)
        XCTAssertNil(DuoSideSwipe.tab(from: 1, count: 3, distance: 15, velocity: 150))
        XCTAssertNil(DuoSideSwipe.tab(from: 1, count: 3, distance: 15, velocity: -400))
        XCTAssertNil(DuoSideSwipe.tab(from: 1, count: 3, distance: 5, velocity: 600))
    }
    #endif

    func testDuoTabSliderGentleFlickMovesOneTabInEitherDirection() {
        XCTAssertEqual(DuoTabSliderMotion.targetIndex(
            from: 0, tabCount: 3, tabWidth: 135, translation: 18, predictedEndTranslation: 65
        ), 1)
        XCTAssertEqual(DuoTabSliderMotion.targetIndex(
            from: 2, tabCount: 3, tabWidth: 135, translation: -18, predictedEndTranslation: -65
        ), 1)
    }

    func testDuoTabSliderVeryShortFlickCannotSkipTheMiddleTab() {
        XCTAssertEqual(DuoTabSliderMotion.targetIndex(
            from: 0, tabCount: 3, tabWidth: 135, translation: 16, predictedEndTranslation: 400
        ), 1)
        XCTAssertEqual(DuoTabSliderMotion.targetIndex(
            from: 2, tabCount: 3, tabWidth: 135, translation: -16, predictedEndTranslation: -400
        ), 1)
    }

    func testDuoTabSliderHardFlickCarriesAcrossTwoTabsInEitherDirection() {
        for tabWidth: CGFloat in [72, 135, 190] {
            let translation = tabWidth * 0.33
            let projected = tabWidth * 1.8
            XCTAssertEqual(DuoTabSliderMotion.targetIndex(
                from: 0, tabCount: 3, tabWidth: tabWidth, translation: translation,
                predictedEndTranslation: projected
            ), 2)
            XCTAssertEqual(DuoTabSliderMotion.targetIndex(
                from: 2, tabCount: 3, tabWidth: tabWidth, translation: -translation,
                predictedEndTranslation: -projected
            ), 0)
        }
    }

    func testDuoTabSliderSettlesWhereLongDragEnded() {
        for projection: CGFloat in [120, 220, 300] {
            XCTAssertEqual(DuoTabSliderMotion.targetIndex(
                from: 0, tabCount: 3, tabWidth: 135, translation: 220, predictedEndTranslation: projection
            ), 2)
            XCTAssertEqual(DuoTabSliderMotion.targetIndex(
                from: 2, tabCount: 3, tabWidth: 135, translation: -220, predictedEndTranslation: -projection
            ), 0)
        }
    }

    func testDuoTabSliderSnapsSlowDragsToTheNearestSlotAndStopsAtEdges() {
        XCTAssertEqual(DuoTabSliderMotion.targetIndex(
            from: 1, tabCount: 3, tabWidth: 135, translation: 20, predictedEndTranslation: 20
        ), 1)
        XCTAssertEqual(DuoTabSliderMotion.targetIndex(
            from: 1, tabCount: 3, tabWidth: 135, translation: 80, predictedEndTranslation: 80
        ), 2)
        XCTAssertEqual(DuoTabSliderMotion.targetIndex(
            from: 0, tabCount: 3, tabWidth: 135, translation: -200, predictedEndTranslation: -500
        ), 0)
        XCTAssertEqual(DuoTabSliderMotion.targetIndex(
            from: 2, tabCount: 3, tabWidth: 135, translation: 200, predictedEndTranslation: 500
        ), 2)
    }

    func testDuoUsesClosedStyleOnEitherOuterEdgeInSplitView() {
        let display = CGRect(x: 0, y: 0, width: 951, height: 669)
        let left = CGRect(x: 0, y: 0, width: 468, height: 669)
        let right = CGRect(x: 483, y: 0, width: 468, height: 669)

        XCTAssertEqual(MiloomDuoLayoutState.splitPane(window: left, display: display), .left)
        XCTAssertEqual(MiloomDuoLayoutState.splitPane(window: right, display: display), .right)
        XCTAssertEqual(MiloomDuoLayoutState.splitPane(window: left, display: display, toolbarIsOnLeft: false), .right)
        XCTAssertEqual(MiloomDuoLayoutState.splitPane(window: display, display: display), .other)
        XCTAssertEqual(MiloomDuoLayoutState.splitPane(
            window: CGRect(x: 0, y: 10, width: 468, height: 640), display: display
        ), .other)

        let layout = MiloomDuoLayoutState()
        layout.splitPane = .left
        XCTAssertFalse(layout.usesLeftSplitToolbar)
        layout.isDuoDevice = true
        XCTAssertFalse(layout.usesLeftSplitToolbar)
        layout.isExpanded = true
        layout.windowSize = CGSize(width: 650, height: display.height)
        XCTAssertTrue(layout.usesClosedStyleLayout)
        XCTAssertTrue(layout.usesNativeSideToolbarGroups)
        XCTAssertTrue(layout.usesCompactLayout)
        XCTAssertTrue(layout.placesSplitControlsOnLeadingEdge(in: .leftToRight))
        XCTAssertFalse(layout.placesSplitControlsOnLeadingEdge(in: .rightToLeft))

        layout.splitPane = .right
        XCTAssertTrue(layout.usesClosedStyleLayout)
        XCTAssertTrue(layout.usesNativeSideToolbarGroups)
        XCTAssertTrue(layout.usesCompactLayout)
        XCTAssertFalse(layout.placesSplitControlsOnLeadingEdge(in: .leftToRight))
        XCTAssertTrue(layout.placesSplitControlsOnLeadingEdge(in: .rightToLeft))
    }

    func testDuoStackedWindowUsesOnePageAndRestoresExpandedLayouts() {
        let display = CGRect(x: 0, y: 0, width: 669, height: 951)
        let layout = MiloomDuoLayoutState()
        layout.isDuoDevice = true
        layout.isExpanded = true
        for frame in [CGRect(x: 0, y: 387, width: 669, height: 564),
                      CGRect(x: 0, y: 0, width: 669, height: 377)] {
            layout.windowSize = frame.size
            layout.splitPane = MiloomDuoLayoutState.splitPane(window: frame, display: display)
            XCTAssertTrue(layout.usesStackedLayout)
            XCTAssertFalse(layout.usesClosedStyleLayout)
            XCTAssertTrue(layout.usesCompactLayout)
            XCTAssertFalse(layout.usesExpandedLandscape)
            XCTAssertFalse(layout.usesExpandedPortrait)
            XCTAssertFalse(layout.usesLeftSplitToolbar)
        }
        layout.isDuoDevice = false
        XCTAssertFalse(layout.usesStackedLayout)
        layout.isDuoDevice = true
        layout.isExpanded = false
        XCTAssertFalse(layout.usesStackedLayout)
        layout.isExpanded = true
        layout.splitPane = MiloomDuoLayoutState.splitPane(window: display, display: display)
        layout.windowSize = display.size
        XCTAssertFalse(layout.usesStackedLayout)
        XCTAssertTrue(layout.usesExpandedPortrait)
        layout.windowSize = CGSize(width: 951, height: 669)
        XCTAssertTrue(layout.usesExpandedLandscape)
    }

    func testDuoExpandedLayoutsRequireRoomInTheAppWindow() {
        let layout = MiloomDuoLayoutState()
        layout.isDuoDevice = true
        layout.isExpanded = true

        layout.windowSize = CGSize(width: 475, height: 669)
        XCTAssertTrue(layout.usesCompactLayout)
        XCTAssertFalse(layout.usesExpandedPortrait)
        XCTAssertFalse(layout.usesExpandedLandscape)

        layout.windowSize = CGSize(width: 475, height: 320)
        XCTAssertTrue(layout.usesCompactLayout)
        XCTAssertFalse(layout.usesExpandedPortrait)
        XCTAssertFalse(layout.usesExpandedLandscape)

        layout.windowSize = CGSize(width: 669, height: 951)
        XCTAssertFalse(layout.usesCompactLayout)
        XCTAssertTrue(layout.usesExpandedPortrait)
        XCTAssertFalse(layout.usesExpandedLandscape)

        layout.windowSize = CGSize(width: 951, height: 669)
        XCTAssertFalse(layout.usesCompactLayout)
        XCTAssertFalse(layout.usesExpandedPortrait)
        XCTAssertTrue(layout.usesExpandedLandscape)

        layout.windowSize = CGSize(width: 475, height: 669)
        layout.isExpanded = false
        XCTAssertTrue(layout.usesCompactLayout)
        XCTAssertFalse(layout.usesExpandedLandscape)

        layout.isExpanded = true
        layout.isDuoDevice = false
        XCTAssertFalse(layout.usesCompactLayout)
        XCTAssertFalse(layout.usesExpandedLandscape)
    }

    func testDuoEntityPortraitUsesItsAvailableWidthAndKeepsContentRightOfCenter() {
        let size = CGSize(width: 700, height: 1000)
        let frames = DuoEntityPanelFrames.resolve(size: size, expanded: true, portrait: true)
        XCTAssertEqual(frames.page.width, size.width - 124, accuracy: 0.001)
        XCTAssertEqual(frames.page.minX, min(size.width - frames.page.width, (size.width - frames.page.width) / 2 + 44))
        XCTAssertEqual(frames.page.height, size.height)
        XCTAssertLessThan(frames.sections.maxX, frames.page.minX)
        XCTAssertGreaterThanOrEqual(frames.sections.width, 44)
        XCTAssertEqual(frames.sections.minX, 0)
        XCTAssertEqual(frames.panel, .zero)
        XCTAssertEqual(frames.divider, .zero)
    }

    func testDuoPortraitContentWidthIsIndependentOfHeightAndLandscapeDivision() {
        let size = CGSize(width: 587, height: 951)
        let frames = DuoEntityPanelFrames.resolve(size: size, expanded: true, portrait: true)
        let resized = DuoEntityPanelFrames.resolve(size: CGSize(width: size.width, height: 620),
            expanded: true, portrait: true, division: CGRect(x: 520, y: 0, width: 24, height: 620))

        XCTAssertEqual(frames.page.width, 463)
        XCTAssertEqual(resized.page.width, frames.page.width)
        XCTAssertEqual(resized.page.minX, frames.page.minX)
    }

    func testDuoEntityPortraitFilingFramesStayInBoundsForSmallWindows() {
        for size in [CGSize.zero, CGSize(width: 80, height: 30), CGSize(width: 320, height: 200), CGSize(width: 700, height: 1000)] {
            let frames = DuoEntityPanelFrames.resolve(size: size, expanded: true, portrait: true,
                division: CGRect(x: 0, y: size.height / 2, width: size.width, height: 40))
            XCTAssertGreaterThanOrEqual(frames.page.minX, 0)
            XCTAssertGreaterThanOrEqual(frames.page.width, 0)
            XCTAssertEqual(frames.page.minX, min(size.width - frames.page.width, (size.width - frames.page.width) / 2 + 44))
            XCTAssertEqual(frames.page.height, size.height)
            XCTAssertLessThanOrEqual(frames.sections.maxX, frames.page.minX)
            XCTAssertLessThanOrEqual(frames.sections.maxY, size.height)
            XCTAssertEqual(frames.panel, .zero)
        }
    }

    func testDuoBinderDrawerUsesNinetyPercentWidthAndLeavesDividersAtLeftEdge() {
        let size = CGSize(width: 700, height: 1000)
        for progress: CGFloat in [0, 0.25, 0.5, 0.75, 1] {
            let frames = DuoBinderDrawerFrames.resolve(size: size, progress: progress, tabIndex: 1)
            XCTAssertEqual(frames.sheet.width, 630)
            XCTAssertEqual(frames.tab.minX, 0)
            XCTAssertEqual(frames.sheet.minX, (progress - 1) * 630, accuracy: 0.001)
        }
        let open = DuoBinderDrawerFrames.resolve(size: size, progress: 1, tabIndex: 1)
        XCTAssertEqual(open.sheet.minX, 0)
        XCTAssertEqual(open.sheet.maxX, 630)
        let closed = DuoBinderDrawerFrames.resolve(size: size, progress: 0, tabIndex: 1)
        XCTAssertEqual(closed.sheet.maxX, 0)
    }

    func testDuoBinderDrawerClampsProgressAndFitsAllDividerTabs() {
        for size in [CGSize.zero, CGSize(width: 30, height: 20), CGSize(width: 700, height: 1000)] {
            for progress: CGFloat in [-1, 0, 1, 2, .nan] {
                for index in 0..<3 {
                    let frames = DuoBinderDrawerFrames.resolve(size: size, progress: progress, tabIndex: index)
                    XCTAssertGreaterThanOrEqual(frames.tab.minX, 0)
                    XCTAssertLessThanOrEqual(frames.tab.maxX, size.width)
                    XCTAssertGreaterThanOrEqual(frames.tab.minY, 0)
                    XCTAssertLessThanOrEqual(frames.tab.maxY, size.height)
                    XCTAssertTrue(frames.sheet.minX.isFinite)
                }
            }
        }
    }

    func testDuoReportPullResistsAndBoundsRightwardStretch() {
        XCTAssertEqual(DuoReportPull.stretch(translation: 40, sheetWidth: 630), 14, accuracy: 0.001)
        XCTAssertEqual(DuoReportPull.stretch(translation: 400, sheetWidth: 630), 48)
        XCTAssertEqual(DuoReportPull.stretch(translation: 400, sheetWidth: 90), 10)
        XCTAssertEqual(DuoReportPull.stretch(translation: -40, sheetWidth: 630), 0)
        XCTAssertEqual(DuoReportPull.stretch(translation: .nan, sheetWidth: 630), 0)
    }

    func testDuoReportPullDistinguishesGentleReleaseFromDeliberateClose() {
        XCTAssertFalse(DuoReportPull.shouldClose(translation: 24, predicted: 500))
        XCTAssertFalse(DuoReportPull.shouldClose(translation: 40, predicted: 45))
        XCTAssertTrue(DuoReportPull.shouldClose(translation: 65, predicted: 65))
        XCTAssertTrue(DuoReportPull.shouldClose(translation: 32, predicted: 200))
        XCTAssertTrue(DuoReportPull.shouldClose(translation: -45, predicted: -45))
        XCTAssertFalse(DuoReportPull.shouldClose(translation: .nan, predicted: 100))
    }

    func testHolographicSectorSelectionDoesNotTurnCreditsOrInvalidValuesIntoDebt() {
        let slices: [DuoReportSlice] = [
            .init(id: "credit", title: "Credit balance", value: -20, color: .white),
            .init(id: "invalid", title: "Invalid", value: .nan, color: .white),
            .init(id: "cards", title: "Cards", value: 200, color: .white),
            .init(id: "loans", title: "Loans", value: 300, color: .white)
        ]
        XCTAssertEqual(DuoReportSeries.selectedID(at: 0, in: slices), "cards")
        XCTAssertEqual(DuoReportSeries.selectedID(at: 199.9, in: slices), "cards")
        XCTAssertEqual(DuoReportSeries.selectedID(at: 200, in: slices), "loans")
        XCTAssertNil(DuoReportSeries.selectedID(at: 500, in: slices))
        XCTAssertNil(DuoReportSeries.selectedID(at: .nan, in: slices))
        XCTAssertNil(DuoReportSeries.selectedID(at: -1, in: slices))
        XCTAssertNil(DuoReportSeries.selectedID(at: nil, in: slices))
    }

    func testDuoEntityClosedAndLandscapePlacementRemainUnchanged() {
        let size = CGSize(width: 1000, height: 700)
        for portrait in [true, false] {
            let closed = DuoEntityPanelFrames.resolve(size: size, expanded: false, portrait: portrait)
            XCTAssertEqual(closed.page, CGRect(origin: .zero, size: size))
            XCTAssertEqual(closed.panel, .zero)
            XCTAssertEqual(closed.divider, .zero)
        }
        let division = CGRect(x: 480, y: 0, width: 40, height: 700)
        let original = DuoDashboardPanelFrames.resolve(size: size, expanded: true, division: division)
        let current = DuoEntityPanelFrames.resolve(size: size, expanded: true, portrait: false, division: division)
        XCTAssertEqual(current.page, original.cards)
        XCTAssertEqual(current.panel, original.receipt)
        XCTAssertEqual(current.divider, .zero)
    }

    func testDuoPartialFoldWidensRightPageAndPreservesLeftPanel() {
        let size = CGSize(width: 867, height: 669)
        let division = CGRect(x: 435.5, y: 0, width: 80, height: 669)
        let frames = DuoEntityPanelFrames.resolve(size: size, expanded: true, portrait: false, division: division)

        let partial = frames.wideningPartialFoldPage(division: division)
        let rightContent = partial.page.insetBy(dx: 20, dy: 0)

        XCTAssertEqual(partial.panel, frames.panel)
        XCTAssertGreaterThan(rightContent.width, frames.page.width - 40)
        XCTAssertEqual(rightContent.minX, division.maxX)
        XCTAssertEqual(rightContent.maxX, size.width - 8)
    }

    private let owner = UUID()
    private var now: Date { ISO8601DateFormatter().date(from: "2027-08-30T12:00:00Z")! }


    func testDuoLandscapePlacesReceiptLeftAndCardsRight() {
        let frames = DuoDashboardPanelFrames.resolve(size: CGSize(width: 1000, height: 700), expanded: true)
        XCTAssertEqual(frames.receipt.minX, 0)
        XCTAssertEqual(frames.cards.maxX, 1000)
        XCTAssertLessThan(frames.receipt.maxX, frames.cards.minX)
        XCTAssertEqual(frames.cards.height, 700)
        XCTAssertEqual(frames.receipt.height, 700)
    }

    func testDuoPortraitPlacesCardsAboveReceiptAndAvoidsDivision() {
        let frames = DuoDashboardPanelFrames.resolve(
            size: CGSize(width: 700, height: 1000), expanded: true,
            division: CGRect(x: 0, y: 480, width: 700, height: 40)
        )
        XCTAssertEqual(frames.cards.minY, 0)
        XCTAssertEqual(frames.cards.maxY, 480)
        XCTAssertEqual(frames.receipt.minY, 520)
        XCTAssertEqual(frames.receipt.maxY, 1000)
    }

    func testClosedDashboardKeepsCardsFullSizeWithoutReceipt() {
        let size = CGSize(width: 390, height: 844)
        let frames = DuoDashboardPanelFrames.resolve(size: size, expanded: false)
        XCTAssertEqual(frames.cards, CGRect(origin: .zero, size: size))
        XCTAssertEqual(frames.receipt, .zero)
    }

    func testDuoLandscapeChromeLeavesReceiptFullHeightAndAlignsSearchWithPlus() {
        let frames = DuoDashboardChromeFrames.resolve(
            size: CGSize(width: 1000, height: 700), expanded: true,
            division: CGRect(x: 480, y: 0, width: 40, height: 700),
            headerHeight: 62, footerHeight: 56, footerControlCenterY: 670
        )
        XCTAssertEqual(frames.receipt, CGRect(x: 0, y: 0, width: 480, height: 700))
        XCTAssertEqual(frames.header.minX, 520)
        XCTAssertEqual(frames.footer.minX, 520)
        XCTAssertEqual(frames.footer.maxX, 1000)
        XCTAssertEqual(frames.footer.minY + 22, 670)
        XCTAssertEqual(frames.cards.minY, frames.header.maxY)
        XCTAssertEqual(frames.cards.maxY, frames.receipt.maxY)
        XCTAssertGreaterThan(frames.cards.maxY, frames.footer.minY)
    }

    func testDuoPortraitChromeRemainsPageWideAndRespectsHinge() {
        let frames = DuoDashboardChromeFrames.resolve(
            size: CGSize(width: 700, height: 1000), expanded: true,
            division: CGRect(x: 0, y: 480, width: 700, height: 40),
            headerHeight: 62, footerHeight: 64, footerControlCenterY: 100
        )
        XCTAssertEqual(frames.header.width, 700)
        XCTAssertEqual(frames.footer.minY, 936)
        XCTAssertEqual(frames.cards.minY, 62)
        XCTAssertEqual(frames.cards.maxY, 480)
        XCTAssertEqual(frames.receipt.minY, 520)
        XCTAssertEqual(frames.receipt.maxY, 1000)
    }

    func testLandscapeSearchCanFollowPlusIntoBottomSafeArea() {
        let frames = DuoDashboardChromeFrames.resolve(
            size: CGSize(width: 1000, height: 700), expanded: true,
            headerHeight: 62, footerHeight: 56, footerControlCenterY: 685
        )
        XCTAssertEqual(frames.footer.minY + 22, 685)
        XCTAssertEqual(frames.receipt.maxY, 700)
    }

    func testClosedDuoChromeKeepsLegacyFullWidthRegions() {
        let frames = DuoDashboardChromeFrames.resolve(
            size: CGSize(width: 390, height: 844), expanded: false,
            headerHeight: 62, footerHeight: 56, footerControlCenterY: 100
        )
        XCTAssertEqual(frames.header, CGRect(x: 0, y: 0, width: 390, height: 62))
        XCTAssertEqual(frames.cards, CGRect(x: 0, y: 62, width: 390, height: 782))
        XCTAssertEqual(frames.footer, CGRect(x: 0, y: 788, width: 390, height: 56))
        XCTAssertEqual(frames.receipt, .zero)
    }

    @MainActor
    func testDuoWorkerUsesImmutableInputsAndRunsOffUIThread() async throws {
        let state = AppState()
        let company = Company(userId: owner, name: "Business", structure: "LLC")
        state.companies = [company]
        state.hasLoadedPortfolio = true
        state.portfolioUserID = owner
        state.transactions = (0..<1000).map { _ in transaction(company: company.id, amount: 20) }
        let input = SearchIndexSnapshot(state)
        let legacy = ExecutiveBriefingSnapshot(appState: state, scope: .business, now: now)
        let key = duoKey(state: state, scope: .business)
        state.transactions.removeAll()
        let report = try await DuoBriefingBuilder().build(input: input, key: key, now: now)
        XCTAssertFalse(report.builtOnMainThread)
        XCTAssertEqual(report.snapshot.records.count, 1000)
        XCTAssertEqual(report.financials.first?.insight.current.moneyOut, legacy.financials.first?.insight.current.moneyOut)
        XCTAssertTrue(state.transactions.isEmpty)
        XCTAssertEqual(state.companies, [company])
    }

    @MainActor
    func testDuoReportCacheReusesScopeAndMonthWithoutRebuilding() async {
        let state = AppState()
        state.companies = [Company(userId: owner, name: "Business", structure: "LLC")]
        state.hasLoadedPortfolio = true
        state.portfolioUserID = owner
        let input = SearchIndexSnapshot(state)
        let store = DuoBriefingStore()
        let business = duoKey(state: state, scope: .business)
        let personal = duoKey(state: state, scope: .personal)
        await store.prepare(input: input, key: business, now: now)
        await store.prepare(input: input, key: business, now: now)
        XCTAssertEqual(store.completedBuildCount, 1)
        await store.prepare(input: input, key: personal, now: now)
        XCTAssertEqual(store.completedBuildCount, 2)
        await store.prepare(input: input, key: business, now: now)
        XCTAssertEqual(store.completedBuildCount, 2)
        XCTAssertEqual(store.report?.key, business)
    }

    @MainActor
    func testDuoCancelledPreparationDoesNotPublishAndInvalidationClearsReceipt() async {
        let state = AppState()
        state.hasLoadedPortfolio = true
        state.portfolioUserID = owner
        let input = SearchIndexSnapshot(state)
        let key = duoKey(state: state, scope: .personal)
        let store = DuoBriefingStore()
        let cancelled = Task { await store.prepare(input: input, key: key, now: now) }
        cancelled.cancel()
        await cancelled.value
        XCTAssertNil(store.report)
        XCTAssertEqual(store.completedBuildCount, 0)
        await store.prepare(input: input, key: key, now: now)
        XCTAssertNotNil(store.report)
        store.invalidate()
        XCTAssertNil(store.report)
        XCTAssertFalse(store.isRefreshing)
    }

    @MainActor
    func testDuoPrivacyAndAccountKeysCannotKeepPreviousFiguresVisible() {
        let state = AppState()
        state.portfolioUserID = owner
        let key = duoKey(state: state, scope: .business)
        let otherUser = DuoBriefingKey(userID: UUID(), revision: key.revision,
            privacyRevision: key.privacyRevision, scope: key.scope, month: key.month,
            minute: key.minute, ignoredDataIssueIDs: [])
        let changedPermission = DuoBriefingKey(userID: owner, revision: key.revision,
            privacyRevision: key.privacyRevision + 1, scope: key.scope, month: key.month,
            minute: key.minute, ignoredDataIssueIDs: [])
        XCTAssertFalse(otherUser.canKeepVisible(key))
        XCTAssertFalse(changedPermission.canKeepVisible(key))
    }

    @MainActor
    private func duoKey(state: AppState, scope: OwnerBriefingScope) -> DuoBriefingKey {
        DuoBriefingKey(
            userID: state.portfolioUserID, revision: state.searchRevision,
            privacyRevision: state.resourceShares.hashValue, scope: scope,
            month: CashFlowMonth(containing: now), minute: Int(now.timeIntervalSince1970 / 60),
            ignoredDataIssueIDs: []
        )
    }

    func testScopeAndCompanyFilterPreserveInventoryAndConnections() {
        let state = AppState()
        let business = Company(userId: owner, name: "Business", structure: "LLC")
        let other = Company(userId: owner, name: "Other", structure: "LLC")
        let personal = Company(userId: owner, name: "Personal", structure: "Household")
        state.companies = [business, other, personal]
        state.hasLoadedPortfolio = true
        state.subscriptions = [business, other, personal].map { Subscription(userId: owner, companyId: $0.id, name: $0.name, cost: 10) }
        state.transactions = [business, other, personal].map { transaction(company: $0.id, amount: 20) }
        state.resourceConnections = [ResourceConnection(ownerUserId: owner,
            sourceType: .subscription, sourceId: state.subscriptions[0].id,
            targetType: .company, targetId: business.id, relationshipType: .dependsOn,
            origin: .manual, confidence: 1, state: .confirmed)]
        let before = state.subscriptions
        let connections = state.resourceConnections
        XCTAssertEqual(ExecutiveBriefingSnapshot(appState: state, scope: .business, now: now).activeSubscriptionCount, 2)
        XCTAssertEqual(ExecutiveBriefingSnapshot(appState: state, scope: .personal, now: now).activeSubscriptionCount, 1)
        let scoped = ExecutiveBriefingSnapshot(appState: state, scope: .business, companyID: business.id, now: now)
        XCTAssertEqual(scoped.companies.map(\.id), [business.id])
        XCTAssertEqual(scoped.financials.first?.insight.current.moneyOut, 20)
        XCTAssertEqual(state.subscriptions, before)
        XCTAssertEqual(state.resourceConnections, connections)
        XCTAssertEqual(state.transactions.count, 3)
    }

    func testCashFlowSeparatesRefundsCurrenciesAndExcludedTransactions() throws {
        let state = AppState()
        let company = Company(userId: owner, name: "Business", structure: "LLC")
        state.companies = [company]
        let income = transaction(company: company.id, amount: -400)
        let expense = transaction(company: company.id, amount: 100)
        let refund = transaction(company: company.id, amount: -25)
        let transfer = transaction(company: company.id, amount: 1000)
        let ignored = transaction(company: company.id, amount: 500)
        var pending = transaction(company: company.id, amount: 200)
        pending.pending = true
        var euro = transaction(company: company.id, amount: 70)
        euro.currency = "EUR"
        var old = transaction(company: company.id, amount: 10)
        old.date = "2027-07-10"
        state.transactions = [income, expense, refund, transfer, ignored, pending, euro, old]
        state.transactionOverrides = [(refund, TransactionFlowOverride.refund), (transfer, .transfer), (ignored, .ignored)].map { record, flow in
            TransactionOverride(userId: owner, transactionId: record.id, flowOverride: flow)
        }
        let snapshot = ExecutiveBriefingSnapshot(appState: state, scope: .business, now: now)
        let usd = try XCTUnwrap(snapshot.financials.first { $0.currency == "USD" })
        XCTAssertEqual(usd.income, 400)
        XCTAssertEqual(usd.refunds, 25)
        XCTAssertEqual(usd.insight.current.moneyOut, 100)
        XCTAssertEqual(usd.insight.current.net, 325)
        XCTAssertEqual(snapshot.financials.first { $0.currency == "EUR" }?.insight.current.net, -70)
    }

    func testDuoDailyCashFlowCarriesBalancesAndMatchesPostedTotals() throws {
        let state = AppState()
        let company = Company(userId: owner, name: "Business", structure: "LLC")
        state.companies = [company]
        var income = transaction(company: company.id, amount: -120)
        income.date = "2027-08-01"
        let expense = transaction(company: company.id, amount: 200)
        let refund = transaction(company: company.id, amount: -30)
        let transfer = transaction(company: company.id, amount: 900)
        var pending = transaction(company: company.id, amount: -600)
        pending.pending = true
        var other = transaction(company: company.id, amount: 150)
        other.currency = "EUR"
        state.transactions = [income, expense, refund, transfer, pending, other]
        state.transactionOverrides = [
            TransactionOverride(userId: owner, transactionId: refund.id, flowOverride: .refund),
            TransactionOverride(userId: owner, transactionId: transfer.id, flowOverride: .transfer)
        ]
        let snapshot = ExecutiveBriefingSnapshot(appState: state, scope: .business, now: now)
        let usd = try XCTUnwrap(snapshot.financials.first { $0.currency == "USD" })
        let days = DuoCashFlowDay.series(for: usd.insight, month: CashFlowMonth(containing: now), now: now)
        XCTAssertEqual(days.count, 30)
        XCTAssertEqual(days.first?.net, 120)
        XCTAssertEqual(days.first { $0.day == 19 }?.net, 120)
        XCTAssertEqual(days.first { $0.day == 20 }?.net, -50)
        XCTAssertEqual(days.last?.net, usd.insight.current.net)
        let daily = DuoSpendingPeriod.series(expenses: usd.insight.expenseRecords, dayCount: days.count, weekly: false)
        XCTAssertEqual(daily.count, 30)
        XCTAssertEqual(daily[19].amount, 200)
        XCTAssertEqual(daily[20].amount, 0)
        let weekly = DuoSpendingPeriod.series(expenses: usd.insight.expenseRecords, dayCount: days.count, weekly: true)
        XCTAssertEqual(weekly.map(\.amount), [0, 0, 200, 0, 0])
        XCTAssertEqual(weekly.last?.lastDay, 30)
        XCTAssertEqual(weekly.reduce(0) { $0 + $1.amount }, usd.insight.current.moneyOut)
    }

    func testDuoTrendCoversPastLeapMonthAndSkipsEmptyMonths() throws {
        let state = AppState()
        let company = Company(userId: owner, name: "Business", structure: "LLC")
        state.companies = [company]
        var expense = transaction(company: company.id, amount: 50)
        expense.date = "2024-02-29"
        state.transactions = [expense]
        let snapshot = ExecutiveBriefingSnapshot(appState: state, scope: .business, now: now)
        let month = CashFlowMonth(year: 2024, month: 2)
        let past = try XCTUnwrap(ExecutiveBriefingSnapshot.financials(records: snapshot.records, now: now, month: month).first)
        let days = DuoCashFlowDay.series(for: past.insight, month: month, now: now)
        XCTAssertEqual(days.count, 29)
        XCTAssertEqual(days.first?.net, 0)
        XCTAssertEqual(days.last?.net, -50)
        let current = try XCTUnwrap(snapshot.financials.first)
        XCTAssertTrue(DuoCashFlowDay.series(for: current.insight, month: CashFlowMonth(containing: now), now: now).isEmpty)
    }

    func testExecutiveSummaryUsesCalendarMonthAndSamePointLastMonth() throws {
        let state = AppState()
        let company = Company(userId: owner, name: "Business", structure: "LLC")
        state.companies = [company]

        var currentMonth = transaction(company: company.id, amount: 40)
        currentMonth.date = "2027-08-01"
        var comparablePreviousMonth = transaction(company: company.id, amount: 20)
        comparablePreviousMonth.date = "2027-07-30"
        var laterPreviousMonth = transaction(company: company.id, amount: 70)
        laterPreviousMonth.date = "2027-07-31"
        state.transactions = [currentMonth, comparablePreviousMonth, laterPreviousMonth]

        let summary = try XCTUnwrap(
            ExecutiveBriefingSnapshot(appState: state, scope: .business, now: now).financials.first
        )
        XCTAssertEqual(summary.insight.current.moneyOut, 40)
        XCTAssertEqual(summary.insight.previous.moneyOut, 20)
        XCTAssertEqual(summary.insight.records.map(\.id), [currentMonth.id])
    }

    func testRecurringCommitmentCountsOnlyActiveServicesAndAddonsOnce() {
        let state = AppState()
        let company = Company(userId: owner, name: "Business", structure: "LLC")
        state.companies = [company]
        var active = Subscription(userId: owner, companyId: company.id, name: "Software", cost: 120, billingCycle: "Yearly", serviceType: .subscription)
        active.subServices = [
            SubService(name: "Active monthly", cost: 5),
            SubService(name: "Active yearly", cost: 24, billingCycle: .yearly),
            SubService(name: "Cancelled", cost: 100, status: .cancelled),
            SubService(name: "Paused", cost: 100, status: .paused),
            SubService(name: "Pending", cost: 100, status: .pending)
        ]
        var cancelled = active
        cancelled.id = UUID(); cancelled.status = "Cancelled"
        state.subscriptions = [active, cancelled,
            Subscription(userId: owner, companyId: company.id, name: "Utility", cost: 20, serviceType: .bill),
            Subscription(userId: owner, companyId: company.id, name: "Euro service", cost: 8, currency: "EUR"),
            Subscription(userId: owner, companyId: company.id, name: "Unknown cycle", cost: 999, billingCycle: "Custom")]
        let result = ExecutiveBriefingSnapshot(appState: state, scope: .business)
        XCTAssertEqual(result.activeSubscriptionCount, 3)
        XCTAssertEqual(result.activeBillCount, 1)
        XCTAssertEqual(result.supplementalCount, 2)
        XCTAssertEqual(result.recurringCosts["USD"], 37)
        XCTAssertEqual(result.recurringCosts["EUR"], 8)
        XCTAssertEqual(result.unknownBillingCount, 1)
    }

    func testLocalAssignmentMovesBothResourceAndItsTransactionsWithoutSaving() {
        let state = AppState()
        let previous = state.localCompanyOverrides
        defer { state.localCompanyOverrides = previous }
        let business = Company(userId: owner, name: "Business", structure: "LLC")
        let personal = Company(userId: owner, name: "Personal", structure: "Individual")
        let bank = Institution(userId: owner, companyId: business.id, name: "Bank", accounts: [InstitutionAccount(id: "account")])
        state.companies = [business, personal]
        state.institutions = [bank]
        state.localCompanyOverrides[bank.id.uuidString] = personal.id
        var value = transaction(company: business.id, amount: 35)
        value.accountId = "account"; value.institutionId = bank.id
        state.transactions = [value]
        XCTAssertTrue(ExecutiveBriefingSnapshot(appState: state, scope: .business, now: now).records.isEmpty)
        XCTAssertEqual(ExecutiveBriefingSnapshot(appState: state, scope: .personal, now: now).financials.first?.insight.current.moneyOut, 35)
        XCTAssertEqual(state.institutions[0].companyId, business.id)
        XCTAssertEqual(state.transactions[0].companyId, business.id)
    }

    func testUrgentNoticesDeduplicateBrokenBankAndExcludeRoutineAndDeferredItems() {
        let state = AppState()
        let company = Company(userId: owner, name: "Business", structure: "LLC")
        let bank = Institution(userId: owner, companyId: company.id, name: "Bank", isDisconnected: true)
        state.companies = [company]; state.institutions = [bank]
        state.plaidItems = [PlaidItemSummary(id: UUID(), companyId: company.id, institutionId: bank.id, status: "requires_reauth")]
        let reconnect = obligation(bank: bank, kind: "bank_connection", severity: .urgent)
        let deadline = obligation(bank: bank, kind: "critical_deadline", severity: .urgent)
        let routine = obligation(bank: bank, kind: "routine", severity: .info)
        var deferred = obligation(bank: bank, kind: "deferred", severity: .urgent)
        deferred.state = .deferred
        state.obligations = [reconnect, deadline, deadline, routine, deferred]
        let result = ExecutiveUrgentNotice.notices(in: state)
        XCTAssertEqual(result.count, 2)
        XCTAssertEqual(result.filter { $0.obligation == nil }.count, 1)
        XCTAssertEqual(result.compactMap(\.obligation).map(\.id), [deadline.id])
        XCTAssertTrue(result.allSatisfy { $0.entityName == "Business · Business" })
        XCTAssertEqual(state.obligations.count, 5)
    }

    func testCoverageDoesNotTreatUnloadedOrFailedDataAsHealthy() {
        let state = AppState()
        XCTAssertEqual(ExecutiveBriefingSnapshot(appState: state, scope: .business).coverage, "Waiting for portfolio data")
        state.hasLoadedPortfolio = true; state.portfolioLoadIssue = "Unavailable"
        XCTAssertEqual(ExecutiveBriefingSnapshot(appState: state, scope: .business).coverage, "Some portfolio data is unavailable")
        XCTAssertTrue(ExecutiveBriefingSnapshot(appState: state, scope: .business).financials.isEmpty)
    }

    func testBusinessSummaryIsHiddenWhenThereAreNoBusinessProfiles() {
        let personal = Company(userId: owner, name: "Personal", structure: "Individual")
        XCTAssertEqual(ExecutiveBriefingLayout.visibleScopes(companies: [personal]), [.personal])

        let business = Company(userId: owner, name: "Studio", structure: "LLC")
        XCTAssertEqual(ExecutiveBriefingLayout.visibleScopes(companies: [personal, business]), [.business, .personal])
    }

    func testUrgentNoticesAreAssignedToTheirExecutiveSummary() {
        let state = AppState()
        let business = Company(userId: owner, name: "Studio", structure: "LLC")
        let personal = Company(userId: owner, name: "Personal", structure: "Individual")
        let businessBank = Institution(userId: owner, companyId: business.id, name: "Studio Bank", isDisconnected: true)
        let personalBank = Institution(userId: owner, companyId: personal.id, name: "Personal Bank", isDisconnected: true)
        state.companies = [business, personal]
        state.institutions = [businessBank, personalBank]

        let notices = ExecutiveUrgentNotice.notices(in: state)
        XCTAssertEqual(notices.filter { $0.belongs(to: .business, in: state) }.map(\.title), ["Reconnect Studio Bank"])
        XCTAssertEqual(notices.filter { $0.belongs(to: .personal, in: state) }.map(\.title), ["Reconnect Personal Bank"])
    }

    func testUnassignedUrgentNoticeRemainsVisibleWithoutBusinessProfile() {
        let state = AppState()
        state.companies = [Company(userId: owner, name: "Personal", structure: "Individual")]
        let notice = ExecutiveUrgentNotice(
            id: "unassigned", title: "Review connection", detail: "Action needed",
            entityName: "Unassigned", companyID: nil, sourceType: .collaborator,
            sourceID: UUID(), obligation: nil, dueAt: nil
        )

        XCTAssertTrue(notice.belongs(to: .personal, in: state))
        XCTAssertFalse(notice.belongs(to: .business, in: state))
    }

    func testHealthFilterAndRemindersFollowEffectiveAssignment() {
        let state = AppState()
        let previous = state.localCompanyOverrides
        defer { state.localCompanyOverrides = previous }
        let business = Company(userId: owner, name: "Business", structure: "LLC")
        let personal = Company(userId: owner, name: "Personal", structure: "Individual")
        let bank = Institution(userId: owner, companyId: business.id, name: "Moved bank", isDisconnected: true)
        state.companies = [business, personal]; state.institutions = [bank]
        state.localCompanyOverrides[bank.id.uuidString] = personal.id
        let notice = obligation(bank: bank, kind: "bank_connection", severity: .urgent)
        state.obligations = [notice]
        XCTAssertEqual(ExecutiveBriefingSnapshot.companyID(for: notice, in: state), personal.id)
        let businessHealth = OwnerHealthEngine.snapshot(appState: state, scope: .business, companyID: business.id)
        let personalHealth = OwnerHealthEngine.snapshot(appState: state, scope: .personal, companyID: personal.id)
        XCTAssertEqual(businessHealth.categories.first { $0.category == .institution }?.status, .notApplicable)
        XCTAssertEqual(personalHealth.categories.first { $0.category == .institution }?.status, .critical)
        XCTAssertEqual(ExecutiveUrgentNotice.notices(in: state).first?.entityName, "Personal · Personal")
    }

    func testUnassignedTransactionsAndMissingSyncRemainExplicit() {
        let state = AppState()
        let company = Company(userId: owner, name: "Business", structure: "LLC")
        state.companies = [company]; state.hasLoadedPortfolio = true
        var unassigned = transaction(company: company.id, amount: 100)
        unassigned.companyId = nil
        state.transactions = [unassigned]
        let snapshot = ExecutiveBriefingSnapshot(appState: state, scope: .business, now: now)
        XCTAssertEqual(snapshot.unassignedTransactionCount, 1)
        XCTAssertTrue(snapshot.financials.isEmpty)
        XCTAssertEqual(snapshot.coverage, "No transaction history available")
    }

    func testUnknownBillingDoesNotCreateAFalseZeroAndFreeAddonsAreIncluded() {
        let state = AppState()
        let company = Company(userId: owner, name: "Business", structure: "LLC")
        state.companies = [company]
        state.subscriptions = [Subscription(userId: owner, companyId: company.id, cost: 50, billingCycle: "Custom")]
        let unknown = ExecutiveBriefingSnapshot(appState: state, scope: .business)
        XCTAssertTrue(unknown.recurringCosts.isEmpty)
        XCTAssertEqual(unknown.unknownBillingCount, 1)
        XCTAssertEqual(unknown.activeSubscriptionCount, 1)
        state.subscriptions = [Subscription(userId: owner, companyId: company.id, cost: 500,
            subServices: [SubService(name: "Paid add-on", cost: 5)], pricingModel: "free")]
        XCTAssertEqual(ExecutiveBriefingSnapshot(appState: state, scope: .business).recurringCosts["USD"], 5)
    }

    func testUpcomingCoverageGroupsChargesBySavedBankAccountAndUsesAvailableBalance() throws {
        let institutionID = UUID()
        let account = InstitutionAccount(
            id: "checking", name: "Operating", type: "Checking", last4: "4242",
            balance: 140, availableBalance: 100, currency: "USD"
        )
        let institution = Institution(
            id: institutionID, userId: owner, companyId: UUID(), name: "Community Bank",
            accounts: [account]
        )
        let first = Subscription(
            userId: owner, companyId: institution.companyId, name: "Internet", cost: 60,
            paymentMethod: "Operating", paymentMethodId: institutionID,
            nextRenewalAt: now.addingTimeInterval(5 * 86_400), serviceType: .bill
        )
        let second = Subscription(
            userId: owner, companyId: institution.companyId, name: "Software", cost: 50,
            paymentMethod: "Operating", paymentMethodId: institutionID,
            nextRenewalAt: now.addingTimeInterval(12 * 86_400), serviceType: .subscription
        )

        let result = UpcomingCoverageEngine.project(
            subscriptions: [first, second], institutions: [institution], cards: [], plaidItems: [], now: now
        )
        let group = try XCTUnwrap(result.groups.first)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(group.charges.map(\.name), ["Internet", "Software"])
        XCTAssertEqual(group.totalDue, 110, accuracy: 0.001)
        XCTAssertEqual(group.availableAmount, 100)
        XCTAssertEqual(group.status, .atRisk)
        XCTAssertEqual(group.difference, -10)
        XCTAssertEqual(group.sourceName, "Operating ••••4242")
    }

    func testUpcomingCoverageMarksDisconnectedStaleAndUnlinkedSourcesUnknown() {
        let companyID = UUID()
        let institution = Institution(
            userId: owner, companyId: companyID, name: "Bank",
            accounts: [InstitutionAccount(id: "linked", plaidAccountId: "plaid-1", name: "Checking", balance: 500)],
            lastSyncedAt: now.addingTimeInterval(-10 * 86_400)
        )
        let stale = Subscription(
            userId: owner, companyId: companyID, name: "Rent", cost: 100,
            paymentMethod: "Checking", paymentMethodId: institution.id,
            nextRenewalAt: now.addingTimeInterval(2 * 86_400), serviceType: .bill,
            plaidAccountId: "plaid-1"
        )
        let unlinked = Subscription(
            userId: owner, companyId: companyID, name: "Membership", cost: 20,
            paymentMethod: "Old card", nextRenewalAt: now.addingTimeInterval(3 * 86_400)
        )

        let result = UpcomingCoverageEngine.project(
            subscriptions: [stale, unlinked], institutions: [institution], cards: [], plaidItems: [], now: now
        )
        XCTAssertEqual(result.unknownCount, 2)
        XCTAssertTrue(result.groups.allSatisfy { $0.status == .unknown })
        XCTAssertTrue(result.groups.contains { $0.reason == "Connected balance is out of date" })
        XCTAssertTrue(result.groups.contains { $0.reason == "Link its payment account to verify funds" })

        var disconnected = institution
        disconnected.isDisconnected = true
        disconnected.lastSyncedAt = now
        let brokenResult = UpcomingCoverageEngine.project(
            subscriptions: [stale], institutions: [disconnected], cards: [], plaidItems: [], now: now
        )
        XCTAssertEqual(brokenResult.groups.first?.reason, "Bank connection needs attention")
    }

    func testUpcomingCoverageUsesAvailableCreditAndAddonInheritsParentSource() throws {
        let companyID = UUID()
        let card = FinancialCard(
            userId: owner, companyId: companyID, name: "Rewards", last4: "9999",
            type: "Credit", limit: 1_000, balance: 200
        )
        let addon = SubService(
            name: "Extra seat", cost: 25, renewsOn: now.addingTimeInterval(4 * 86_400)
        )
        let service = Subscription(
            userId: owner, companyId: companyID, name: "Workspace", cost: 0,
            paymentMethod: "Rewards", paymentMethodId: card.id,
            subServices: [addon], pricingModel: "free"
        )

        let result = UpcomingCoverageEngine.project(
            subscriptions: [service], institutions: [], cards: [card], plaidItems: [], now: now
        )
        let group = try XCTUnwrap(result.groups.first)
        XCTAssertEqual(group.status, .covered)
        XCTAssertEqual(group.availableAmount, 800)
        XCTAssertEqual(group.totalDue, 25)
        XCTAssertEqual(group.charges.map(\.name), ["Extra seat"])
        XCTAssertEqual(result.unscheduledCount, 1)
    }

    func testUpcomingCoverageUsesLinkedBankAccountForCardAndCountsItsBalanceOnce() throws {
        let companyID = UUID()
        let card = FinancialCard(
            userId: owner, companyId: companyID, name: "Visa", last4: "9225",
            type: "Credit", limit: 10_000, balance: 100
        )
        let account = InstitutionAccount(
            id: "sofi-checking", name: "SoFi Checking", type: "Checking", last4: "5181",
            balance: 225, availableBalance: 200, currency: "USD",
            linkedCardId: card.id.uuidString
        )
        let institution = Institution(
            userId: owner, companyId: companyID, name: "SoFi", accounts: [account]
        )
        let cardPayment = Subscription(
            userId: owner, companyId: companyID, name: "Phone", cost: 150,
            paymentMethod: "Visa", paymentMethodId: card.id,
            nextRenewalAt: now.addingTimeInterval(2 * 86_400), serviceType: .bill
        )
        let directPayment = Subscription(
            userId: owner, companyId: companyID, name: "Internet", cost: 100,
            paymentMethod: "SoFi Checking", paymentMethodId: institution.id,
            nextRenewalAt: now.addingTimeInterval(3 * 86_400), serviceType: .bill
        )

        let result = UpcomingCoverageEngine.project(
            subscriptions: [cardPayment, directPayment], institutions: [institution],
            cards: [card], plaidItems: [], now: now
        )
        let group = try XCTUnwrap(result.groups.first)
        XCTAssertEqual(result.groups.count, 1)
        XCTAssertEqual(group.sourceName, "SoFi Checking ••••5181")
        XCTAssertEqual(group.paymentRoutes, ["Visa ••••9225"])
        XCTAssertEqual(group.availableAmount, 200)
        XCTAssertEqual(group.totalDue, 250)
        XCTAssertEqual(group.status, .atRisk)
        XCTAssertEqual(group.difference, -50)
    }

    func testCardBankCashExcludesInvestmentsCreditAndClosedAccounts() {
        let state = AppState()
        let company = Company(userId: owner, name: "Business", structure: "LLC")
        state.companies = [company]
        state.institutions = [Institution(userId: owner, companyId: company.id, accounts: [
            InstitutionAccount(id: "checking", type: "Checking", balance: 500, availableBalance: 100),
            InstitutionAccount(id: "savings", type: "Savings", balance: 200),
            InstitutionAccount(id: "investment", type: "Investing", balance: 9000),
            InstitutionAccount(id: "credit", type: "Credit Card", balance: 800),
            InstitutionAccount(id: "closed", type: "Checking", balance: 1000, status: "Closed"),
            InstitutionAccount(id: "euro", type: "Savings", balance: 50, currency: "EUR")
        ])]
        let metrics = ExecutiveCardMetrics(snapshot: ExecutiveBriefingSnapshot(appState: state, scope: .business, now: now), now: now)
        XCTAssertEqual(metrics.bankCash, ["USD": 700, "EUR": 50])
        XCTAssertTrue(ExecutiveCardMetrics(snapshot: ExecutiveBriefingSnapshot(appState: state, scope: .personal, now: now), now: now).bankCash.isEmpty)
        XCTAssertEqual(BriefingFormat.cardAmounts(metrics.bankCash, empty: "—"), "2 currencies")
        XCTAssertTrue(BriefingFormat.cardAmounts(["USD": 3100], empty: "—", signed: true).hasPrefix("+"))
        XCTAssertEqual(BriefingFormat.cardAmounts(["Unknown currency": 10], empty: "—"), "Unknown")
    }

    func testCardSevenDaysIncludesTodayAndDaySixButNotDaySeven() {
        let state = AppState()
        let company = Company(userId: owner, name: "Business", structure: "LLC")
        state.companies = [company]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        // Window crosses the spring daylight-saving change.
        let anchor = ISO8601DateFormatter().date(from: "2027-03-12T20:00:00Z")!
        let today = calendar.startOfDay(for: anchor)
        state.subscriptions = [0, 6, 7].map { day in
            Subscription(userId: owner, companyId: company.id, name: "Day \(day)", cost: 10,
                nextRenewalAt: calendar.date(byAdding: .day, value: day, to: today))
        }
        state.subscriptions.append(Subscription(userId: owner, companyId: company.id, name: "No date", cost: 20))
        state.subscriptions.append(Subscription(userId: owner, companyId: company.id, name: "Unsupported", cost: 50,
            billingCycle: "Weekly", nextRenewalAt: today))
        var cancelled = state.subscriptions[0]
        cancelled.id = UUID(); cancelled.status = "Cancelled"
        state.subscriptions.append(cancelled)
        let snapshot = ExecutiveBriefingSnapshot(appState: state, scope: .business, now: anchor)
        let metrics = ExecutiveCardMetrics(snapshot: snapshot, now: anchor, calendar: calendar)
        XCTAssertEqual(metrics.scheduledCosts, ["USD": 20])
        XCTAssertEqual(metrics.scheduleIncompleteCount, 2)
        XCTAssertEqual(state.subscriptions[0].nextRenewalAt, today)
    }

    func testCardDocumentDatesUseCalendarDaysAndUnknownIsNotHealthy() {
        let state = AppState()
        let company = Company(userId: owner, name: "Household", structure: "Household")
        state.companies = [company]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.startOfDay(for: now)
        state.documents = [-1, 0, 60, 61].map { offset in
            CompanyDocument(userId: owner, companyId: company.id, name: "Document \(offset)",
                expiresAt: calendar.date(byAdding: .day, value: offset, to: today))
        }
        state.documents.append(CompanyDocument(userId: owner, companyId: company.id, name: "Undated"))
        let snapshot = ExecutiveBriefingSnapshot(appState: state, scope: .personal, now: now)
        let metrics = ExecutiveCardMetrics(snapshot: snapshot, now: now, calendar: calendar)
        XCTAssertEqual(metrics.expiredDocuments.map(\.name), ["Document -1"])
        XCTAssertEqual(metrics.expiringDocuments.map(\.name), ["Document 0", "Document 60"])
        XCTAssertEqual(metrics.datedDocumentCount, 4)
        XCTAssertEqual(metrics.coverageNote(for: snapshot), "Loading tracked records")
        state.hasLoadedPortfolio = true
        state.portfolioLoadIssue = "Unavailable"
        XCTAssertEqual(metrics.coverageNote(for: ExecutiveBriefingSnapshot(appState: state, scope: .personal, now: now)),
            "Some data unavailable · totals incomplete")
    }

    func testCardAttentionPrioritizesDeadlinesOverConnectionsAndDoesNotDuplicateDocuments() {
        let state = AppState()
        let company = Company(userId: owner, name: "Acme", structure: "LLC")
        let personal = Company(userId: owner, name: "Home", structure: "Household")
        state.companies = [company, personal]
        state.institutions = [Institution(userId: owner, companyId: company.id, name: "Bank", isDisconnected: true)]
        let expired = CompanyDocument(userId: owner, companyId: company.id, name: "Insurance", expiresAt: now.addingTimeInterval(-86400))
        state.documents = [expired,
            CompanyDocument(userId: owner, companyId: company.id, name: "License", expiresAt: now.addingTimeInterval(30 * 86400)),
            CompanyDocument(userId: owner, companyId: personal.id, name: "Passport", expiresAt: now.addingTimeInterval(-86400))]
        let notices = ExecutiveUrgentNotice.cardNotices(in: state, scope: .business, now: now)
        XCTAssertEqual(notices.map(\.sourceType), [.document, .document, .institution])
        XCTAssertEqual(notices.first?.entityName, "Acme")
        var urgent = obligation(bank: state.institutions[0], kind: "document_expired", severity: .urgent)
        urgent.sourceType = .document; urgent.sourceId = expired.id; urgent.dueAt = expired.expiresAt
        state.obligations = [urgent]
        XCTAssertEqual(ExecutiveUrgentNotice.cardNotices(in: state, scope: .business, now: now).filter { $0.sourceID == expired.id }.count, 1)
    }

    func testCardFundingWarningRequiresKnownFundsAndSurfacesStaleData() {
        let state = AppState()
        let company = Company(userId: owner, name: "Acme", structure: "LLC")
        let bank = Institution(userId: owner, companyId: company.id, name: "Bank", accounts: [
            InstitutionAccount(id: "checking", plaidAccountId: "connected", name: "Operating", balance: 100, availableBalance: 100)
        ], lastSyncedAt: now)
        state.companies = [company]
        state.institutions = [bank]
        state.hasLoadedPortfolio = true
        state.subscriptions = [Subscription(userId: owner, companyId: company.id, name: "Rent", cost: 150,
            paymentMethod: "Operating", paymentMethodId: bank.id, nextRenewalAt: now.addingTimeInterval(2 * 86400),
            serviceType: .bill, plaidAccountId: "connected")]
        XCTAssertEqual(ExecutiveUrgentNotice.cardNotices(in: state, scope: .business, now: now).first?.title,
            "Scheduled payments may exceed funds")
        state.institutions[0].lastSyncedAt = now.addingTimeInterval(-10 * 86400)
        let snapshot = ExecutiveBriefingSnapshot(appState: state, scope: .business, now: now)
        let metrics = ExecutiveCardMetrics(snapshot: snapshot, now: now)
        XCTAssertTrue(metrics.hasStaleBankData)
        XCTAssertEqual(metrics.coverageNote(for: snapshot), "Bank balances out of date · review updates")
        XCTAssertFalse(ExecutiveUrgentNotice.cardNotices(in: state, scope: .business, now: now)
            .contains { $0.title == "Scheduled payments may exceed funds" })
    }

    @MainActor
    func testCashFlowPullRefreshStartsOneSyncForShortContent() async throws {
        var syncs = 0
        let host = UIHostingController(rootView: ScrollView {
            LazyVStack { Text("One transaction") }
                .background { CashFlowPullToRefresh { syncs += 1 } }
        })
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }

        func findScroll(in view: UIView) -> UIScrollView? {
            if let scroll = view as? UIScrollView, scroll.refreshControl != nil { return scroll }
            for child in view.subviews {
                if let scroll = findScroll(in: child) { return scroll }
            }
            return nil
        }

        for _ in 0..<50 {
            window.layoutIfNeeded()
            if findScroll(in: window) != nil { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        func hierarchy(_ view: UIView) -> String {
            String(describing: type(of: view)) + "(" + view.subviews.map(hierarchy).joined(separator: ", ") + ")"
        }
        let scroll = try XCTUnwrap(findScroll(in: window), hierarchy(window))
        let control = try XCTUnwrap(scroll.refreshControl)
        XCTAssertTrue(scroll.alwaysBounceVertical)
        XCTAssertEqual(control.tintColor, .clear)
        control.beginRefreshing()
        control.sendActions(for: .valueChanged)
        control.sendActions(for: .valueChanged)
        for _ in 0..<50 where control.isRefreshing {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(syncs, 1)
        XCTAssertFalse(control.isRefreshing)
    }

    private func transaction(company: UUID, amount: Double) -> Zifr.Transaction {
        var value = Zifr.Transaction()
        value.userId = owner; value.companyId = company; value.amount = amount
        value.date = "2027-08-20"; value.name = "Fixture"
        return value
    }

    private func obligation(bank: Institution, kind: String, severity: ObligationSeverity) -> PortfolioObligation {
        PortfolioObligation(id: UUID(), ownerUserId: owner, companyId: bank.companyId,
            sourceType: .institution, sourceId: bank.id, kind: kind, severity: severity,
            title: "Notice", summary: "Action needed", actionType: "open_source", state: .open,
            fingerprint: UUID().uuidString, createdAt: now, updatedAt: now)
    }
}

private extension ExecutiveBriefingTests {
    func incomeRecord(_ date: String, _ amount: Double = 2100, name: String = "Studio Payroll",
                      account: String = "checking", pending: Bool = false,
                      flow: TransactionFlowOverride? = nil) -> ResolvedTransaction {
        var tx = transaction(company: owner, amount: -amount)
        tx.date = date
        tx.name = name
        tx.accountId = account
        tx.pending = pending
        return ResolvedTransaction(transaction: tx, companyId: owner, companyName: "Studio",
                                   accountName: account, institutionName: "Bank",
                                   override: flow.map { TransactionOverride(userId: owner, transactionId: tx.id, flowOverride: $0) })
    }

    func forecast(_ records: [ResolvedTransaction], asOf: String = "2027-08-14",
                  month: Int = 8, rules: [String: DuoIncomeRule] = [:]) throws -> DuoIncomeProjection {
        let date = try XCTUnwrap(CashFlowInsightEngine.parseDate(asOf, calendar: Calendar(identifier: .gregorian)))
        let period = CashFlowMonth(year: 2027, month: month)
        let sources = DuoIncomeSource.group(records, month: period, now: date, owner: owner)
        return DuoIncomeProjection(sources: sources, rules: rules, month: period, now: date)
    }
}

extension ExecutiveBriefingTests {
    func testDuoIncomeExcludesRefundsTransfersDuplicatesAndPending() throws {
        let pay = incomeRecord("2027-08-13")
        let report = try forecast([incomeRecord("2027-07-16"), incomeRecord("2027-07-30"), pay, pay,
                                   incomeRecord("2027-08-10", 50, flow: .refund),
                                   incomeRecord("2027-08-10", 60, flow: .transfer),
                                   incomeRecord("2027-08-10", 70, pending: true),
                                   incomeRecord("2027-08-09", 80, flow: .ignored),
                                   incomeRecord("2027-08-07", 300, name: "Client payment")])
        XCTAssertEqual(report.received, 2400)
        XCTAssertEqual(report.projected, 4500)
        XCTAssertEqual(report.nextPaycheck?.source.detected, .biweekly)
        XCTAssertEqual(report.expected.count, 1)
        XCTAssertEqual(report.sources.map(\.total), [2100, 300])
    }

    func testDuoIncomeReplacesEstimateAndSeparatesNextMonth() throws {
        let records = ["2027-07-16","2027-07-30","2027-08-13","2027-08-27"].map { incomeRecord($0) }
        let report = try forecast(records, asOf: "2027-08-27")
        XCTAssertEqual(report.projected, 4200)
        XCTAssertTrue(report.expected.isEmpty)
        XCTAssertEqual(report.nextPaycheck.map { Calendar.current.component(.month, from: $0.date) }, 9)
        let past = try forecast(records, month: 7)
        XCTAssertEqual(past.received, 4200)
        XCTAssertNil(past.nextPaycheck)
        XCTAssertTrue(past.expected.isEmpty)
        let missed = try forecast(Array(records.dropLast()), asOf: "2027-08-30")
        XCTAssertNil(missed.nextPaycheck)
    }

    func testDuoIncomeWeeklyMedianAndManualSettings() throws {
        let records = [incomeRecord("2027-07-23"), incomeRecord("2027-07-30", 7000),
                       incomeRecord("2027-08-06"), incomeRecord("2027-08-13")]
        let result = try forecast(records)
        XCTAssertEqual(result.expected.map(\.amount), [2100, 2100])
        let id = try XCTUnwrap(result.sources.first?.id)
        let rules = [id: DuoIncomeRule(kind: .business, frequency: .biweekly)]
        let edited = try forecast(records, rules: DuoIncomeRule.read(JSONEncoder().encode(rules)))
        XCTAssertNil(edited.nextPaycheck)
        XCTAssertEqual(edited.remaining, 2100)
        let once = try forecast(records, rules: [id: DuoIncomeRule(kind: .once)])
        XCTAssertEqual(once.projected, once.received)
    }

    func testDuoIncomeRequiresStableHistoryPerAccount() throws {
        let split = try forecast([incomeRecord("2027-07-16", account: "other"),
                                  incomeRecord("2027-07-30"), incomeRecord("2027-08-13")])
        XCTAssertNil(split.nextPaycheck)
        let varying = try forecast([incomeRecord("2027-07-16", 100), incomeRecord("2027-07-30", 700),
                                    incomeRecord("2027-08-13", 5000)])
        XCTAssertEqual(varying.remaining, 0)
        XCTAssertNil(varying.nextPaycheck)
    }

    func testDuoIncomeCalendarSchedulesBeforeFirstPayment() throws {
        let twice = try forecast(["2027-06-15","2027-06-30","2027-07-15","2027-07-31"].map { incomeRecord($0) })
        XCTAssertEqual(twice.nextPaycheck?.source.detected, .twice)
        XCTAssertEqual(twice.expected.map { Calendar.current.component(.day, from: $0.date) }, [15,31])
        let monthly = try forecast(["2027-05-31","2027-06-30","2027-07-31"].map { incomeRecord($0) })
        XCTAssertEqual(monthly.nextPaycheck?.source.detected, .monthly)
        XCTAssertEqual(monthly.projected, 2100)
    }
}

extension ExecutiveBriefingTests {
    func testDuoIncomeSameDayDepositsHaveSeparateIdentities() throws {
        let result = try forecast([incomeRecord("2027-08-13", 120), incomeRecord("2027-08-13", 260)])
        XCTAssertEqual(Set(result.posted.map(\.id)).count, 2)
        XCTAssertEqual(result.projected, 380)
        XCTAssertTrue(result.expected.isEmpty)
    }

    func testDuoIncomeUnknownPayerNeedsManualSchedule() throws {
        let records = ["2027-07-16", "2027-07-30", "2027-08-13"].map { incomeRecord($0, name: "Direct deposit") }
        let result = try forecast(records)
        XCTAssertEqual(result.received, 2100)
        XCTAssertTrue(result.expected.isEmpty)
        let id = try XCTUnwrap(result.sources.first?.id)
        let edited = try forecast(records, rules: [id: DuoIncomeRule(kind: .paycheck, frequency: .biweekly)])
        XCTAssertEqual(edited.projected, 4200)
        XCTAssertEqual(edited.nextPaycheck?.amount, 2100)
    }
}

extension ExecutiveBriefingTests {
    func testDuoScrubUsesDistanceForLightTicksAndAccentsOnlyNewPoints() {
        var cadence = DuoScrubCadence()
        func move(_ x: CGFloat, point: Int?, at time: Double) -> DuoScrubCadence.Pulse? {
            cadence.advance(to: CGPoint(x: x, y: 0), point: point, time: time)
        }
        XCTAssertEqual(move(0, point: 0, at: 0), .point)
        XCTAssertNil(move(0, point: 0, at: 0.1))
        XCTAssertNil(move(4, point: 0, at: 0.2))
        XCTAssertEqual(move(5, point: 0, at: 0.3), .tick)
        XCTAssertEqual(move(10, point: 0, at: 0.4), .tick)
        XCTAssertEqual(move(11, point: 1, at: 0.45), .point)
        XCTAssertNil(move(11, point: 1, at: 0.5))
        XCTAssertEqual(move(6, point: 0, at: 0.55), .point)
    }

    func testDuoScrubLimitsRapidImpactsAndRearmsDepositAfterLeaving() {
        var cadence = DuoScrubCadence()
        XCTAssertNil(cadence.advance(to: .zero, point: nil, time: 0))
        XCTAssertEqual(cadence.advance(to: CGPoint(x: 6, y: 0), point: nil, time: 0.1), .tick)
        XCTAssertNil(cadence.advance(to: CGPoint(x: 12, y: 0), point: nil, time: 0.11))
        XCTAssertEqual(cadence.advance(to: CGPoint(x: 17, y: 0), point: 4, time: 0.15), .point)
        XCTAssertNil(cadence.advance(to: CGPoint(x: 18, y: 0), point: nil, time: 0.16))
        XCTAssertEqual(cadence.advance(to: CGPoint(x: 17, y: 0), point: 4, time: 0.26), .point)
    }
}

extension ExecutiveBriefingTests {
    func testDuoBiweeklyPaydaySurvivesEarlyPostingAndEmployerVariations() throws {
        let records = [
            incomeRecord("2027-07-02", name: "Northstar Inc Payroll"),
            incomeRecord("2027-07-16", 2570, name: "ACH Northstar Wages PPD"),
            incomeRecord("2027-07-30", name: "Northstar Payroll Ref 828371"),
            incomeRecord("2027-08-10", name: "Northstar Salary")
        ]
        let result = try forecast(records)
        XCTAssertEqual(result.sources.count, 1)
        XCTAssertEqual(result.nextPaycheck?.source.frequency, .biweekly)
        XCTAssertEqual(result.nextPaycheck?.amount, 2100)
        XCTAssertEqual(result.expected.map { Calendar.current.component(.day, from: $0.date) }, [27])
    }

    func testDuoThirdCheckAndSeparateEmployers() throws {
        let records = ["2027-06-18", "2027-07-02", "2027-07-16", "2027-07-30"].map { incomeRecord($0) }
            + ["2027-06-23", "2027-07-07", "2027-07-21"].map { incomeRecord($0, 900, name: "Harbor Payroll") }
        let result = try forecast(records, asOf: "2027-07-22", month: 7)
        XCTAssertEqual(result.sources.count, 2)
        XCTAssertEqual(result.received, 6000)
        XCTAssertEqual(result.expected.map(\.amount), [2100])
        XCTAssertEqual(result.projected, 8100)
    }

    func testDuoPayrollBonusAndOvertimeAreActualIncomeOnly() throws {
        let records = [incomeRecord("2027-07-02", 2070), incomeRecord("2027-07-16", 4250),
                       incomeRecord("2027-07-30", 2100), incomeRecord("2027-08-13", 2130),
                       incomeRecord("2027-08-14", 800, name: "Studio Payroll Bonus")]
        let result = try forecast(records)
        XCTAssertEqual(result.received, 2930)
        XCTAssertEqual(result.remaining, 2100)
        XCTAssertEqual(result.nextPaycheck.map { Calendar.current.component(.day, from: $0.date) }, 27)
        let unscheduled = try forecast(Array(records.dropLast()) + [incomeRecord("2027-08-14", 10000)])
        XCTAssertEqual(unscheduled.received, 12130)
        XCTAssertEqual(unscheduled.remaining, 2100)
    }

    func testDuoIncomeComparisonUsesPriorSixCalendarMonthsAndNoForecast() {
        let month = CashFlowMonth(year: 2027, month: 3)
        let last = incomeRecord("2027-02-28", 600)
        let records = [incomeRecord("2026-08-31", 9000), incomeRecord("2026-09-01", 100),
                       incomeRecord("2026-10-10", 200), incomeRecord("2026-11-02", 300),
                       incomeRecord("2026-12-02", 400), incomeRecord("2027-01-01", 500),
                       last, last, incomeRecord("2027-02-15", 1500, pending: true),
                       incomeRecord("2027-02-27", 120, flow: .transfer),
                       incomeRecord("2027-02-18", 140, flow: .refund),
                       incomeRecord("2027-03-01", 9999)]
        let comparison = DuoIncomeComparison(records: records, month: month)
        XCTAssertEqual(comparison.average, 350)
        XCTAssertEqual(comparison.previous, 600)
        XCTAssertEqual(comparison.annualized, 4200)
    }

    func testDuoIncomeComparisonDistinguishesMissingMonthAndZeroIncome() {
        let month = CashFlowMonth(year: 2027, month: 8)
        let records = ["2027-02-01", "2027-03-01", "2027-04-01", "2027-05-01", "2027-06-01"].map { incomeRecord($0, 600) }
        let missing = DuoIncomeComparison(records: records, month: month)
        XCTAssertNil(missing.previous)
        XCTAssertNil(missing.average)
        XCTAssertNil(missing.annualized)
        let zero = DuoIncomeComparison(records: records + [incomeRecord("2027-07-07", 100, flow: .expense)], month: month)
        XCTAssertEqual(zero.average, 500)
        XCTAssertEqual(zero.previous, 0)
    }
}

extension ExecutiveBriefingTests {
    func testDuoIncomeKeepsFirstAndFifteenthSeparateFromBiweekly() throws {
        let result = try forecast(["2027-07-01", "2027-07-15", "2027-08-01"].map { incomeRecord($0) })
        XCTAssertEqual(result.nextPaycheck?.source.frequency, .twice)
        XCTAssertEqual(result.expected.map { Calendar.current.component(.day, from: $0.date) }, [15])
    }

    func testDuoIncomeThreePaydaysAreCountedEvenBeforeFirstDeposit() throws {
        let history = ["2027-05-21", "2027-06-04", "2027-06-18"].map { incomeRecord($0) }
        let result = try forecast(history, asOf: "2027-07-01", month: 7)
        XCTAssertEqual(result.expected.map { Calendar.current.component(.day, from: $0.date) }, [2,16,30])
        XCTAssertEqual(result.projected, 6300)
    }
}

extension ExecutiveBriefingTests {
    @MainActor
    func testDuoReportSeparatesRetailCreditsFromUnlabeledBiweeklyPay() async throws {
        let company = Company(userId: owner, name: "Personal", structure: "Individual")
        let state = AppState()
        state.portfolioUserID = owner
        state.companies = [company]
        func item(_ date: String, _ name: String, _ amount: Double, _ category: String) -> Zifr.Transaction {
            var tx = transaction(company: company.id, amount: amount)
            tx.date = date
            tx.name = name
            tx.merchantName = name
            tx.accountId = "checking"
            tx.personalFinancePrimary = category
            return tx
        }
        let checks = ["2027-07-16", "2027-07-30", "2027-08-13", "2027-08-27"].map {
            item($0, "American Airlines", -6745.13, "INCOME")
        }
        state.transactions = checks + [
            item("2027-08-20", "Costco", -81.38, "GENERAL_MERCHANDISE"),
            item("2027-08-21", "The Home Depot", -75.74, "HOME_IMPROVEMENT"),
            item("2027-08-03", "Example shop", 400, "SHOPPING")
        ]
        let legacy = ExecutiveBriefingSnapshot(appState: state, scope: .personal, now: now)
        XCTAssertEqual(legacy.financials.first?.refunds, 0)
        let input = SearchIndexSnapshot(state)
        let report = try await DuoBriefingBuilder().build(input: input, key: duoKey(state: state, scope: .personal), now: now)
        let summary = try XCTUnwrap(report.financials.first)
        XCTAssertEqual(summary.income, 13490.26, accuracy: 0.01)
        XCTAssertEqual(summary.refunds, 157.12, accuracy: 0.01)
        XCTAssertEqual(summary.insight.current.moneyIn, 13647.38, accuracy: 0.01)
        XCTAssertEqual(summary.insight.current.net, 13247.38, accuracy: 0.01)
        XCTAssertEqual(summary.insight.current.net, try XCTUnwrap(legacy.financials.first?.insight.current.net), accuracy: 0.01)
        let sources = try XCTUnwrap(report.incomeSources["USD"])
        XCTAssertEqual(sources.map(\.name), ["American Airlines"])
        let projection = DuoIncomeProjection(sources: sources, rules: [:], month: report.key.month, now: now)
        XCTAssertEqual(projection.nextPaycheck?.source.kind, .paycheck)
        XCTAssertEqual(projection.nextPaycheck?.source.frequency, .biweekly)
        XCTAssertEqual(projection.nextPaycheck?.date, CashFlowInsightEngine.parseDate("2027-09-10", calendar: Calendar(identifier: .gregorian)))
        XCTAssertTrue(state.transactionOverrides.isEmpty)
    }

    func testDuoCreditMatchingRespectsAccountAndManualDecisions() {
        let purchase = incomeRecord("2027-08-01", -70, name: "Local Store")
        let matched = incomeRecord("2027-08-04", 70, name: "Local Store")
        let other = incomeRecord("2027-08-04", 70, name: "Local Store", account: "other")
        let corrected = incomeRecord("2027-08-04", 70, name: "Local Store", flow: .income)
        let refund = incomeRecord("2027-08-06", 20, name: "Merchant refund")
        let ignored = incomeRecord("2027-08-07", 20, name: "Merchant refund", flow: .ignored)
        let transfer = incomeRecord("2027-08-07", 20, name: "Payroll", flow: .transfer)
        let values = DuoCreditClassifier.classify([purchase, matched, other, corrected, refund, ignored, transfer])
        XCTAssertEqual(values.map { TransactionIntelligence.effectiveFlow(for: $0) },
                       [.expense, .refund, .income, .income, .refund, .ignored, .transfer])
    }

    func testDuoPayInferenceRequiresEvidenceAndHonorsCorrections() throws {
        let dates = ["2027-06-02", "2027-07-02", "2027-07-16", "2027-07-30", "2027-08-13"]
        let records = dates.map { incomeRecord($0, name: "Example Airways") }
        let result = try forecast(records)
        let pay = try XCTUnwrap(result.nextPaycheck)
        XCTAssertEqual(pay.source.detected, .biweekly)
        XCTAssertEqual(result.posted.count, 1)
        XCTAssertEqual(result.remaining, 2100)
        let business = try forecast(records, rules: [pay.source.id: DuoIncomeRule(kind: .business)])
        XCTAssertNil(business.nextPaycheck)
        XCTAssertNil(try forecast(Array(records.suffix(1))).nextPaycheck)
        XCTAssertNil(try forecast(dates.map { incomeRecord($0, name: "Client invoice") }).nextPaycheck)
    }

    func testDuoNetCashFlowSplitsAtExactZeroInBothDirections() {
        let days = [-300.0, 100, 0, -100, -200].enumerated().map { DuoCashFlowDay(day: $0.offset + 1, net: $0.element) }
        let points = DuoCashFlowDay.plotPoints(days)
        XCTAssertEqual(points.map(\.day), [1, 1.75, 1.75, 2, 3, 3, 4, 5])
        XCTAssertEqual(points.map(\.negative), [true, true, false, false, false, true, true, true])
        XCTAssertEqual(points.filter { $0.day == 1.75 }.map(\.value), [0,0])
        let downward = DuoCashFlowDay.plotPoints([.init(day: 1, net: 50), .init(day: 2, net: -150)])
        XCTAssertEqual(downward.map(\.day), [1,1.25,1.25,2])
        XCTAssertEqual(downward.map(\.negative), [false,false,true,true])
    }
}

extension ExecutiveBriefingTests {
    func testDuoVaultBriefingPrefersUrgentDatesThenNewestUploads() {
        func row(_ upload: String?, _ days: Int? = nil) -> DuoVaultRowData {
            let expiry = days.flatMap { Calendar.current.date(byAdding: .day, value: $0, to: now) }
            return DuoVaultRowData(document: CompanyDocument(userId: owner, companyId: owner, uploadDate: upload,
                                                            expiresAt: expiry), now: now)
        }
        let expired = row("2027-01-10", -1)
        let soon = row(nil, 60)
        let later = row("2027-08-27", 61)
        let undated = row("  ")
        let old = row("2027-04-01")
        XCTAssertTrue(expired.subtitle?.hasPrefix("Expired ") == true)
        XCTAssertTrue(soon.subtitle?.hasPrefix("Expires ") == true)
        XCTAssertTrue(later.subtitle?.hasPrefix("Added ") == true)
        let legacy = row("Jun 6, 2025")
        XCTAssertEqual(legacy.added, row("2025-06-06").added)
        XCTAssertEqual(legacy.subtitle, row("2025-06-06").subtitle)
        XCTAssertNil(undated.subtitle)
        let ordered = [later, old, undated, legacy, soon, expired].sorted(by: DuoVaultRowData.ordered)
        XCTAssertEqual(ordered.map(\.id), [expired, soon, later, old, legacy, undated].map(\.id))
    }

    func testDuoVaultHealthHonorsDocumentCategoryWithoutGuessingFromTitle() {
        let document = CompanyDocument(userId: owner, companyId: owner, name: "Coverage 2027", type: "Health")
        XCTAssertEqual(document.landscapeVaultType, "Health")
        XCTAssertEqual(CompanyDocument.icon(for: document.landscapeVaultType), "cross.case")
        var unrelated = document
        unrelated.type = "Legal"
        XCTAssertEqual(unrelated.landscapeVaultType, "Legal")
    }
}
