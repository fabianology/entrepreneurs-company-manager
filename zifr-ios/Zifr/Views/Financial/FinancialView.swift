import SwiftUI

struct FinancialView: View {
    let company: Company
    let cards: [FinancialCard]
    let institutions: [Institution]
    let loans: [Loan]
    @Bindable var vm: AppViewModel
    var hideActionBar: Bool = false
    var topContentInset: CGFloat?
    var canEdit: Bool = true
    var canAccessCredentials: Bool = true
    var phoneReportShare: AnyView?
    var isContextualReport = false
    var reportMonth: Binding<CashFlowMonth>?
    private var usesExpandedDuoFinance: Bool {
        showsPhoneFinancePanels && duoLayout.usesExpandedDuoDesign && !isContextualReport
    }
    
    @Environment(AppState.self) private var appState
    @Environment(AuthViewModel.self) private var authVM
    @Environment(OnboardingStateManager.self) private var onboardingState
    @Environment(MiloomDuoLayoutState.self) private var duoLayout
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private func canEditResource(_ type: String, _ id: UUID) -> Bool {
        AppViewModel.resourceAllowsEdit(
            appState.resourceShares, actorID: appState.portfolioUserID,
            ownerID: company.userId, companyID: company.id,
            resourceType: type, resourceID: id, ownerCanEdit: canEdit
        )
    }

    private var editableInstitutionIDs: Set<UUID> {
        Set(institutions.filter { canEditResource("institution", $0.id) }.map(\.id))
    }

    private func canCreate(_ type: String) -> Bool {
        AppViewModel.resourceAllowsCreation(
            appState.resourceShares, actorID: appState.portfolioUserID,
            ownerID: company.userId, companyID: company.id,
            resourceType: type, ownerCanEdit: canEdit
        )
    }

    private var canCreateFinancialItem: Bool {
        ["institution", "card", "loan"].contains { canCreate($0) }
    }

    private func beginInstitutionCreation() {
        guard canCreate("institution") else { return }
        let draft = Institution(userId: company.userId, companyId: company.id)
        if appState.portfolioUserID == company.userId { wizardInstitution = draft }
        else { newInst = draft }
    }

    private var editableCardIDs: Set<UUID> {
        Set(cards.filter { canEditResource("card", $0.id) }.map(\.id))
    }

    private var editableLoanIDs: Set<UUID> {
        Set(loans.filter { canEditResource("loan", $0.id) }.map(\.id))
    }

    private var canManageSharing: Bool {
        guard let userId = authVM.currentUser?.id else { return false }
        if company.userId == userId { return true }
        return appState.resourceShares.contains {
            $0.userId == userId && $0.resourceId == company.id
                && $0.resourceType == "company" && $0.role == "Admin"
        }
    }

    @State private var editingCard: FinancialCard? = nil
    @State private var editingInst: Institution? = nil
    @State private var editingLoan: Loan? = nil
    @State private var newCard: FinancialCard? = nil
    @State private var newInst: Institution? = nil
    @State private var newLoan: Loan? = nil
    @State private var wizardInstitution: Institution? = nil
    @State private var shareResourceId: UUID = UUID()
    @State private var shareResourceType: String = "all_financials"
    @State private var shareResourceTitle: String = "All Financials"
    @State private var showShareSheet = false
    @State private var poppedCardId: String? = nil
    let onSelectCard: (FinancialCard, WalletCardOrigin?) -> Void
    @State private var paymentLoan: Loan? = nil
    @State private var activeStandaloneLoansExpanded = false
    @State private var paidOffStandaloneLoansExpanded = false
    @State private var expandedDeckInstitutionID: UUID?
    @State private var phoneLoanID: UUID?
    @State private var phoneInstitution: PhoneInstitutionSelection?

    private struct PhoneInstitutionSelection {
        let id: UUID
        var returnsToDashboard = false
        var accountID: String?
        var fromInstitution = false
    }

    private var showsPhoneFinancePanels: Bool {
        duoLayout.usesV3Appearance && !onboardingState.isInFinancialTutorial
    }

    private var institutionRelationships: InstitutionRelationships {
        InstitutionRelationships(institutions: institutions, cards: cards, loans: loans,
            connections: appState.resourceConnections, companyOverrides: appState.localCompanyOverrides)
    }
    
    var body: some View {
        let overview = showsPhoneFinancePanels && !onboardingState.isTutorialActive
            ? institutions.first { $0.id == phoneInstitution?.id }
            : nil

        let selectedLoan = showsPhoneFinancePanels && !onboardingState.isTutorialActive
            ? loans.first { $0.id == phoneLoanID } : nil
        let showsReport = overview == nil && selectedLoan == nil

        ZStack(alignment: .top) {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        // ── Main Wallet Stack ──
                        VStack(spacing: 0) {
                            Spacer().frame(height: topContentInset ?? (hideActionBar ? 82 : 70))
                            if showsPhoneFinancePanels {
                                phoneFinanceSummary
                            }
                            if institutions.isEmpty && cards.isEmpty && loans.isEmpty && !isContextualReport {
                        // Empty State — dummy wallet
                        let dummyAmexId = UUID()
                        let dummyCard1Id = UUID()
                        let dummyCard2Id = UUID()

                        let dummyAmex = Institution(
                            id: UUID(),
                            userId: UUID(),
                            companyId: UUID(),
                            name: "American Express",
                            loginUrl: "americanexpress.com",
                            username: "founder@company.com",
                            password: "••••••••",
                            accounts: [
                                InstitutionAccount(name: "Amex Platinum", type: "Credit Card", last4: "1005", balance: 0, limit: 25000)
                            ]
                        )
                        let dummyCard1 = FinancialCard(
                            id: dummyCard1Id,
                            userId: UUID(),
                            companyId: UUID(),
                            name: "Amex Platinum",
                            institutionName: "American Express",
                            cardHolder: "Jane Founder",
                            last4: "1005",
                            expiry: "09/27",
                            network: "Amex",
                            type: "Credit",
                            limit: 25000,
                            autopay: "Yes",
                            apr: 29.99
                        )
                        let dummyCard2 = FinancialCard(
                            id: dummyCard2Id,
                            userId: UUID(),
                            companyId: UUID(),
                            name: "Chase Sapphire Reserve",
                            institutionName: "Chase Bank",
                            cardHolder: "Jane Founder",
                            last4: "4242",
                            expiry: "03/28",
                            network: "Visa",
                            type: "Credit",
                            limit: 10000,
                            autopay: "Yes",
                            apr: 22.99
                        )
                        let dummyChase = Institution(
                            id: UUID(),
                            userId: UUID(),
                            companyId: UUID(),
                            name: "Chase Bank",
                            loginUrl: "chase.com",
                            username: "founder@company.com",
                            password: "••••••••",
                            accounts: [
                                InstitutionAccount(name: "Sapphire Reserve", type: "Credit Card", last4: "4242", balance: 0, limit: 10000)
                            ]
                        )
                        let dummyLoan = Loan(
                            id: UUID(),
                            userId: UUID(),
                            companyId: UUID(),
                            role: "Bank Loan",
                            lender: "Chase Bank",
                            name: "SBA Startup Loan",
                            principalAmount: 50000,
                            remainingBalance: 38500,
                            interestRate: 6.5,
                            monthlyPayment: 825
                        )

                    if onboardingState.isInFinancialTutorial {
                            // Tutorial mode: show full dummy wallet un-blurred
                            VStack(spacing: 20) {
                                // Amex wallet stack
                                VStack(spacing: 0) {
                                    ZStack(alignment: .top) {
                                        let isPopped = poppedCardId == dummyCard1Id.uuidString
                                        FinancialCardVisual(card: dummyCard1, isPopped: isPopped)
                                            .frame(height: isPopped ? 210 : 110)
                                            .offset(y: isPopped ? 16 : -20)
                                            .zIndex(2)
                                            .animation(.spring(response: 0.55, dampingFraction: 0.78), value: isPopped)
                                        InstitutionCardView(
                                            institution: dummyAmex,
                                            totalMonthlyPayment: 0,
                                            cardCount: 1,
                                            loanCount: 0,
                                            loans: [],
                                            vm: vm,
                                            onEdit: {},
                                            onEditLoan: { _ in }
                                        )
                                        .zIndex(3)
                                    }
                                    .padding(.top, 20)
                                }
                                .background(
                                    GeometryReader { geo in
                                        Color.clear
                                            .onAppear {
                                                onboardingState.tutorialFinancialWalletFrame = geo.frame(in: .global)
                                            }
                                            .onChange(of: geo.frame(in: .global)) { _, newFrame in
                                                onboardingState.tutorialFinancialWalletFrame = newFrame
                                            }
                                    }
                                )

                                // Chase wallet stack with loan
                                VStack(spacing: 0) {
                                    ZStack(alignment: .top) {
                                        FinancialCardVisual(card: dummyCard2, isPopped: false)
                                            .frame(height: 110)
                                            .offset(y: -20)
                                            .zIndex(2)
                                        InstitutionCardView(
                                            institution: dummyChase,
                                            totalMonthlyPayment: dummyLoan.monthlyPayment,
                                            cardCount: 1,
                                            loanCount: 1,
                                            loans: [dummyLoan],
                                            vm: vm,
                                            onEdit: {},
                                            onEditLoan: { _ in }
                                        )
                                        .zIndex(3)
                                        .background(
                                            GeometryReader { geo in
                                                Color.clear
                                                    .onAppear {
                                                        onboardingState.tutorialFinancialInstitutionFrame = geo.frame(in: .global)
                                                    }
                                                    .onChange(of: geo.frame(in: .global)) { _, newFrame in
                                                        onboardingState.tutorialFinancialInstitutionFrame = newFrame
                                                    }
                                            }
                                        )
                                    }
                                    .padding(.top, 20)
                                }
                            }
                            .allowsHitTesting(false)
                            .padding(.top, 40)
                            .id("tutorialWallet")
                        } else if canCreate("institution") {
                            VStack(spacing: 0) {
                                Button {
                                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                    beginInstitutionCreation()
                                } label: {
                                    DynamicGlassCard(cornerRadius: 24, height: 215) {
                                        VStack(spacing: 16) {
                                            ZifrPlusCircle(size: 44, iconSize: 18)
                                            
                                            VStack(spacing: showsPhoneFinancePanels ? PhoneBentoSpacing.label : 6) {
                                                Text(appState.portfolioUserID == company.userId ? "CONNECT FINANCIAL INSTITUTION" : "ADD INSTITUTION MANUALLY")
                                                    .font(.system(size: 13, weight: .bold))
                                                    .textCase(.uppercase)
                                                    .tracking(2)
                                                    .foregroundStyle(.white)
                                                
                                                Text(appState.portfolioUserID == company.userId ? "Link accounts, credit cards and loans" : "Add a manual record within your shared access")
                                                    .font(.system(size: 13, weight: .medium))
                                                    .foregroundStyle(Color.white.opacity(0.6))
                                                    .tracking(0.5)
                                            }
                                        }
                                        .multilineTextAlignment(.center)
                                        .padding(.horizontal, 24)
                                    }
                                    .padding(.horizontal, showsPhoneFinancePanels ? 0 : 20)
                                }
                                .buttonStyle(.plain)
                                .padding(.top, showsPhoneFinancePanels ? PhoneBentoSpacing.section : 24)
                                .spotlightTarget(isActive: onboardingState.isSpotlightingBank)
                            }
                        } else {
                            readOnlyEmptyState
                        }
                    } else {
                        if !institutions.isEmpty && !showsPhoneFinancePanels {
                            institutionDeck
                                .modifier(PhoneCommandCenterContentWidth())
                        }
                        if !isContextualReport { standaloneAccounts }
                        if !showsPhoneFinancePanels {
                            // Keep the final item above the floating action controls.
                            Spacer().frame(height: 120)
                                .duoSideScrollTarget(.financial)
                        }
                    }
                    if showsPhoneFinancePanels {
                        PortfolioTransactionCenterView(vm: vm, embeddedCompanyID: company.id,
                            embeddedSection: .cashFlow, usesGlassSummaryStyle: true,
                            reportMonth: reportMonth, usesPhoneFinanceStyle: true)
                        .modifier(PhoneCommandCenterContentWidth())
                        .padding(.top, PhoneBentoSpacing.section)
                        if isContextualReport || usesExpandedDuoFinance {
                            FinancialReceiptView(company: company, institutions: institutions, cards: cards, loans: loans,
                                subscriptions: appState.subscriptions.filter { $0.companyId == company.id }, usesGlassSummaryStyle: true, detailsOnly: true)
                                .padding(PhoneBentoSpacing.panelInset)
                                .background { PhoneReportSectionGlass() }
                                .padding(.top, PhoneBentoSpacing.section)
                        }
                        Spacer().frame(height: isContextualReport ? PhoneBentoSpacing.section : 96)
                    }
                }
                .frame(
                    minWidth: duoLayout.isStandardIPhone || duoLayout.usesCompactLayout ? 0 : nil,
                    maxWidth: duoLayout.isStandardIPhone || duoLayout.usesCompactLayout ? .infinity : nil
                )
                .padding(.horizontal, isContextualReport ? 8 : PhoneCommandCenterContentWidth.sideInset)
                .duoSideScrollTarget(.financial)
            }
        }
        .scrollIndicators(.hidden)
        .accessibilityHidden(!showsReport)
        .onChange(of: onboardingState.currentStep) { _, step in
            // Scroll wallet into view for tutorial steps 11-13
            switch step {
            case .tutorialFinancialPage, .tutorialFinancialWallet,
                 .tutorialFinancialCardTap:
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                    withAnimation(.easeInOut(duration: 0.35)) {
                        proxy.scrollTo("tutorialWallet", anchor: .center)
                    }
                }
            default: break
            }
            // Auto-pop the first dummy card to illustrate expanded state
            if step == .tutorialFinancialCardTap {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    withAnimation(.spring(response: 0.55, dampingFraction: 0.78)) {
                        poppedCardId = "tutorial-popped"
                    }
                }
            } else if step != .tutorialFinancialWallet {
                poppedCardId = nil
            }
        }
        .sheet(isPresented: $showShareSheet) {
            ShareEntitySheet(resourceId: shareResourceId, resourceType: shareResourceType, resourceTitle: shareResourceTitle)
        }
        .sheet(item: $wizardInstitution) { inst in
            AddFinancialWizard(institution: inst, vm: vm, isCommandCenterContext: duoLayout.usesV3Appearance, allInstitutions: institutions)
        }
        .sheet(item: $newInst) { i in EditInstitutionSheet(institution: i, institutions: institutions, cards: cards, loans: loans, vm: vm, isNew: true) }
        .sheet(item: $editingInst) { i in EditInstitutionSheet(institution: i, institutions: institutions, cards: cards, loans: loans, vm: vm, isNew: false) }
        .sheet(item: $newCard) { c in EditCardSheet(card: c, vm: vm, institutions: institutions, cards: cards, isNew: true, offersCardPlacement: true) }
        .sheet(item: $editingCard) { c in EditCardSheet(card: c, vm: vm, institutions: institutions, cards: cards, isNew: false) }
        .sheet(item: $newLoan) { l in EditLoanSheet(loan: l, vm: vm, isNew: true, institutions: institutions, cards: cards) }
        .sheet(item: $editingLoan) { l in EditLoanSheet(loan: l, vm: vm, isNew: false, institutions: institutions, cards: cards) }
        .sheet(item: $paymentLoan) { pLoan in
            LoanPaymentHUD(
                draft: LoanPayment(userId: pLoan.userId, loanId: pLoan.id, source: ""),
                isNew: true,
                loanName: pLoan.name,
                institutions: institutions,
                cards: cards,
                onSave: { payment in
                    guard canEditResource("loan", pLoan.id) else { throw LoanSaveError.accessDenied }
                    _ = try await vm.saveLoanPaymentConfirmed(payment, for: pLoan, appState: appState)
                    paymentLoan = nil
                },
                onCancel: {
                    paymentLoan = nil
                }
            )
            .presentationDetents([.fraction(0.70), .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(24)
        }
        .onChange(of: vm.deepLinkModelId) { _, newValue in
            handleDeepLink(id: newValue, proxy: proxy)
        }
        .onAppear {
            handleDeepLink(id: vm.deepLinkModelId, proxy: proxy)
            // If we land on the financial tab during a wallet tutorial step, scroll into view
            let step = onboardingState.currentStep
            switch step {
            case .tutorialFinancialPage, .tutorialFinancialWallet, .tutorialFinancialCardTap:
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    withAnimation(.easeInOut(duration: 0.35)) {
                        proxy.scrollTo("tutorialWallet", anchor: .center)
                    }
                }
            default: break
            }
            }
        }
        .opacity(showsReport ? 1 : 0)
        .allowsHitTesting(showsReport)
        .accessibilityHidden(!showsReport)

            if let overview {
                let cashAccount = overview.accounts.first {
                    $0.id == phoneInstitution?.accountID && $0.hasPhoneCashDetail
                }
                let investment = FinancialReportInstitutionAccount.investments(in: [overview])
                    .first { $0.account.id == phoneInstitution?.accountID }
                let hasAccount = cashAccount != nil || investment != nil
                let fromInstitution = phoneInstitution?.fromInstitution == true
                if !hasAccount || fromInstitution {
                    phoneInstitutionOverview(overview)
                        .transformEnvironment(\.usesDuoSidebarBack) { if hasAccount { $0 = false } }
                        .opacity(hasAccount ? 0 : 1)
                        .allowsHitTesting(!hasAccount)
                        .accessibilityHidden(hasAccount)
                }
                if let investment {
                    DuoAccountTransactionDrillDown(institution: overview, account: investment.account,
                                                   companyName: company.name, canEdit: canEdit) { openTransaction in
                        PhoneInvestmentAccountView(institution: overview, account: investment.account,
                            onBack: closePhoneAccount, onOpenDetails: institutionEditor(overview),
                            backLabel: fromInstitution ? "Back to institution" : "Back to financial report",
                            onOpenTransaction: openTransaction)
                    }
                    .id(investment.id)
                } else if let cashAccount {
                    phoneCashAccount(cashAccount, in: overview)
                }
            } else if let selectedLoan {
                let editable = canEditResource("loan", selectedLoan.id)
                PhoneStandaloneLoanPage(loan: selectedLoan, isPaidOff: isLoanPaidOff(selectedLoan),
                                       onBack: { phoneLoanID = nil },
                                       onEdit: editable ? { editingLoan = selectedLoan } : nil,
                                       onAddPayment: editable ? { beginLoanPayment(selectedLoan) } : nil)
                    .id(selectedLoan.id)
            }

            if showsReport && !hideActionBar && (canCreateFinancialItem || canManageSharing) {
                financialActionBar
                    .zIndex(100)
            }
        }
        .frame(maxWidth: .infinity)
        .clipped()
        .background {
            if showsPhoneFinancePanels && !usesExpandedDuoFinance &&
                (duoLayout.isDuoDevice || showsReport || selectedLoan != nil) {
                PhoneReportLightLeak()
                    .ignoresSafeArea()
            }
        }
        .onChange(of: vm.phoneInstitutionFromDashboard, initial: true) { _, id in
            guard !isContextualReport, showsPhoneFinancePanels, let id, institutions.contains(where: { $0.id == id }) else { return }
            phoneLoanID = nil
            phoneInstitution = PhoneInstitutionSelection(id: id, returnsToDashboard: true)
            vm.phoneInstitutionFromDashboard = nil
        }
    }

    private var phoneFinanceSummary: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            PhoneReportHeader(title: "Financials", companyName: company.name, share: phoneReportShare)

            phoneFinancePanel {
                PhoneFinanceSummary(institutions: institutions, credit: FinancialCreditMetrics(cards: cards),
                                    isLoaded: appState.hasLoadedCompanyContent, openInstitution: openPhoneInstitution, openCard: { openCard($0) }) { item in
                    phoneInstitution = PhoneInstitutionSelection(id: item.bank.id, accountID: item.account.id)
                }
            }
        }
        .modifier(PhoneCommandCenterContentWidth())
    }

    private func institutionEditor(_ bank: Institution) -> (() -> Void)? {
        guard canEditResource("institution", bank.id) else { return nil }
        return { editingInst = bank }
    }

    private func openPhoneInstitution(_ institution: Institution) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if onboardingState.isTutorialActive {
            editingInst = institution
        } else {
            phoneInstitution = PhoneInstitutionSelection(id: institution.id)
        }
    }

    private func phoneInstitutionOverview(_ institution: Institution) -> some View {
        let relationships = institutionRelationships
        let relatedCards = cards.filter { relationships.banks(for: .card, id: $0.id).contains(institution.id) }
        let relatedLoans = loans.filter { relationships.banks(for: .loan, id: $0.id).contains(institution.id) }

        return PhoneInstitutionOverview(
            institution: institution,
            cards: relatedCards,
            loans: relatedLoans,
            canAccessCredentials: canAccessCredentials && institution.userId == appState.portfolioUserID,
            onBack: {
                let returnsToDashboard = phoneInstitution?.returnsToDashboard == true
                phoneInstitution = nil
                if returnsToDashboard { vm.returnToDashboard() }
            },
            onOpenAccount: { account in
                phoneInstitution?.fromInstitution = true
                phoneInstitution?.accountID = account.id
            },
            onOpenDetails: institutionEditor(institution),
            cardStack: { phoneStandaloneCardStack(relatedCards, institutionID: institution.id, showsBottomDivider: false) }
        )
        .id(institution.id)
    }

    private func phoneCashAccount(_ account: InstitutionAccount, in institution: Institution) -> some View {
        let linkedCard = account.linkedCardId.flatMap(UUID.init(uuidString:)).flatMap { id in
            cards.first {
                $0.id == id && $0.userId == institution.userId && $0.type.localizedCaseInsensitiveContains("debit")
            }
        }
        let fromBank = phoneInstitution?.fromInstitution == true
        return DuoAccountTransactionDrillDown(institution: institution, account: account,
                                              companyName: company.name, canEdit: canEdit) { openTransaction in
            PhoneCashAccountPage(
                institution: institution, account: account, companyName: company.name,
                canReadCredentials: canAccessCredentials && institution.userId == appState.portfolioUserID,
                backLabel: fromBank ? "Back to institution" : "Back to financial report",
                onBack: closePhoneAccount,
                onDetails: institutionEditor(institution),
                onOpenTransaction: openTransaction
            ) {
                if let linkedCard {
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                        Text("Linked debit card").phoneSectionHeading()
                        PhoneInstitutionCardSection {
                            phoneStandaloneCardStack([linkedCard], institutionID: institution.id)
                                .accessibilityIdentifier("finance.cash.linkedCard")
                        }
                    }
                }
            }
        }
        .id("\(institution.id):\(account.id)")
    }

    private func closePhoneAccount() {
        if phoneInstitution?.fromInstitution == true { phoneInstitution?.accountID = nil }
        else { phoneInstitution = nil }
    }

    private var institutionDeck: some View {
        StackedInstitutionDeckView(
            institutions: institutions,
            cards: cards,
            loans: loans,
            vm: vm,
            editableInstitutionIDs: editableInstitutionIDs,
            editableCardIDs: editableCardIDs,
            editableLoanIDs: editableLoanIDs,
            canAccessCredentials: canAccessCredentials,
            fitsCompactWidth: duoLayout.isStandardIPhone || duoLayout.usesCompactLayout,
            onSelectCard: openCard,
            onEditInst: { if canEditResource("institution", $0.id) { editingInst = $0 } },
            onEditCard: { if canEditResource("card", $0.id) { editingCard = $0 } },
            onEditLoan: { if canEditResource("loan", $0.id) { editingLoan = $0 } },
            expandedInstId: $expandedDeckInstitutionID
        )
    }

    @ViewBuilder
    private var standaloneAccounts: some View {
        let relationships = institutionRelationships
        let standaloneCards = cards.filter { relationships.banks(for: .card, id: $0.id).isEmpty }
        let standaloneLoans = loans.filter { relationships.banks(for: .loan, id: $0.id).isEmpty }
        let activeLoans = standaloneLoans.filter { !isLoanPaidOff($0) }
            .sorted { ($0.maturityDate ?? .distantFuture) < ($1.maturityDate ?? .distantFuture) }
        let paidOffLoans = standaloneLoans.filter { isLoanPaidOff($0) }
            .sorted { ($0.paidOffDate ?? .distantPast) > ($1.paidOffDate ?? .distantPast) }
        if !standaloneCards.isEmpty || !standaloneLoans.isEmpty {
            if showsPhoneFinancePanels {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    Text("Standalone accounts").phoneSectionHeading()
                    phoneFinancePanel {
                        standaloneContents(standaloneCards, activeLoans: activeLoans, paidOffLoans: paidOffLoans)
                    }
                }
                .modifier(PhoneCommandCenterContentWidth())
                .padding(.top, PhoneBentoSpacing.section)
            } else {
                standaloneContents(standaloneCards, activeLoans: activeLoans, paidOffLoans: paidOffLoans)
                    .modifier(PhoneCommandCenterContentWidth())
            }
        }
    }

    private func standaloneContents(_ cards: [FinancialCard], activeLoans: [Loan], paidOffLoans: [Loan]) -> some View {
        VStack(alignment: .leading, spacing: showsPhoneFinancePanels ? PhoneBentoSpacing.item : 16) {
            if !cards.isEmpty {
                if showsPhoneFinancePanels {
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                        Text("Cards").phoneSectionHeading(panelProvidesInset: true)
                        phoneStandaloneCardStack(cards, showsBottomDivider: !activeLoans.isEmpty || !paidOffLoans.isEmpty)
                    }
                } else {
                    standaloneSectionHeading("Standalone Cards", topPadding: 10)
                    standaloneWalletStack(cards: cards)
                }
            }

            if !activeLoans.isEmpty || !paidOffLoans.isEmpty {
                if showsPhoneFinancePanels {
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                        Text("Loans").phoneSectionHeading(panelProvidesInset: true)
                        phoneStandaloneLoans(active: activeLoans, paidOff: paidOffLoans)
                    }
                } else {
                    standaloneSectionHeading("Standalone Loans", topPadding: cards.isEmpty ? 10 : 0)
                    standaloneLoanDeck(activeLoans: activeLoans, paidOffLoans: paidOffLoans)
                }
            }
        }
    }

    private func phoneStandaloneCardStack(
        _ cards: [FinancialCard], institutionID: UUID? = nil, showsBottomDivider: Bool = true
    ) -> some View {
        let tuckedFront = institutionID != nil
        let frontHeight: CGFloat = 56
        let peek: CGFloat = 36
        let stackHeight = frontHeight + CGFloat(cards.count - 1) * peek

        return ZStack(alignment: .top) {
            ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                let visibleHeight = frontHeight + CGFloat(index) * peek
                let exposedHeight = index == 0 ? frontHeight : peek
                let shade = tuckedFront ? min(Double(index) * 0.27, 0.38) : 0
                FinancialCardVisual(card: card, isPopped: false, canAccessCredentials: canAccessCredentials,
                                    surfaceShade: shade)
                    .frame(maxWidth: .infinity)
                    .frame(height: 210)
                    .frame(height: visibleHeight, alignment: .top)
                    .clipped()
                    .background {
                        if tuckedFront && index < cards.count - 1 {
                            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                                .fill(.black)
                                .shadow(color: .black.opacity(0.48), radius: 4, y: -2)
                                .allowsHitTesting(false)
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if tuckedFront && index == 0 {
                            LinearGradient(colors: [.clear, .black.opacity(0.52)],
                                           startPoint: .top, endPoint: .bottom)
                                .frame(height: 12)
                                .allowsHitTesting(false)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(height: exposedHeight, alignment: .top)
                    .contentShape(Rectangle())
                    .accessibilityElement(children: .combine)
                    .modifier(WalletCardTapSource(id: card.id, institutionID: institutionID, exposedHeight: exposedHeight,
                                                  cutoff: .flat, surfaceShade: shade) {
                        openCard(card, from: $0)
                    })
                    .onLongPressGesture {
                        if canEditResource("card", card.id) { editingCard = card }
                    }
                    .padding(.top, stackHeight - visibleHeight)
                    .zIndex(Double(cards.count - index))
            }
        }
        .frame(height: stackHeight, alignment: .top)
        .clipped()
        .padding(.horizontal, institutionID == nil ? 0 : PhoneBentoSpacing.panelInset)
        .overlay(alignment: .bottom) {
            if showsBottomDivider {
                Rectangle().fill(.black).frame(height: 1).allowsHitTesting(false)
            }
        }
    }

    private func phoneFinancePanel<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .padding(PhoneBentoSpacing.panelInset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { PhoneReportSectionGlass() }
            .foregroundStyle(.white)
    }

    private func openCard(_ card: FinancialCard, from origin: WalletCardOrigin? = nil) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        onSelectCard(card, origin)
    }

    private func handleDeepLink(id: UUID?, proxy: ScrollViewProxy) {
        guard !isContextualReport, let id else { return }
        if let c = cards.first(where: { $0.id == id }) {
            openCard(c)
            vm.deepLinkModelId = nil
        } else if let i = institutions.first(where: { $0.id == id }) {
            if showsPhoneFinancePanels {
                if duoLayout.isDuoDevice { openPhoneInstitution(i) } else { editingInst = i }
            } else {
                if duoLayout.isDuoDevice { expandedDeckInstitutionID = i.id }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
                        proxy.scrollTo(i.id, anchor: .center)
                    }
                }
            }
            vm.deepLinkModelId = nil
        } else if let l = loans.first(where: { $0.id == id }) {
            if showsPhoneFinancePanels && duoLayout.isDuoDevice {
                phoneLoanID = l.id
                vm.deepLinkModelId = nil
                return
            }
            if isLoanPaidOff(l) {
                paidOffStandaloneLoansExpanded = true
            } else {
                activeStandaloneLoansExpanded = true
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) {
                    proxy.scrollTo(l.id, anchor: .center)
                }
            }
            vm.deepLinkModelId = nil
        }
    }

    private func isLoanPaidOff(_ loan: Loan) -> Bool {
        loan.status == "Paid Off"
            || (loan.principalAmount > 0 && loan.remainingBalance <= 0.005)
    }
    
    private func actionButton(icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            action()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundStyle(Color.white.opacity(0.4))
                Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
            }
            .padding(.horizontal, 18)
            .frame(height: 36)
            .background(Color(hex: "#1C1C1E"))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
        }
    }
    
    @ViewBuilder
    private func standaloneWalletStack(cards: [FinancialCard]) -> some View {
        let peekOffset: CGFloat = 36
        let fullCardH: CGFloat = 210
        
        if !cards.isEmpty {
            ZStack(alignment: .bottom) {
                ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                    FinancialCardVisual(card: card, isPopped: false, canAccessCredentials: canAccessCredentials)
                        .frame(maxWidth: .infinity)
                        .frame(height: fullCardH)
                        .scaleEffect(max(0.88, 1 - CGFloat(index) * 0.03), anchor: .bottom)
                        .rotation3DEffect(.degrees(-3 - Double(index)), axis: (x: 1, y: 0, z: 0),
                                          anchor: .bottom, perspective: 0.3)
                        .modifier(WalletCardTapSource(id: card.id, exposedHeight: index == 0 ? fullCardH - 120 : peekOffset,
                                                      cutoff: index == 0 ? .slantedSleeve : .rounded) {
                            openCard(card, from: $0)
                        })
                        .onLongPressGesture {
                            if canEditResource("card", card.id) { editingCard = card }
                        }
                        .offset(y: -CGFloat(index) * peekOffset)
                        .zIndex(Double(cards.count - index))
                }
                
                // Front Leather Sleeve
                WalletSleeveView()
                    .zIndex(100)
                    .allowsHitTesting(false)
            }
            .padding(.top, CGFloat(max(0, cards.count - 1)) * peekOffset + 4)
            .padding(.bottom, 16)
        }
    }

    private func beginLoanPayment(_ loan: Loan) {
        guard canEditResource("loan", loan.id) else { return }
        paymentLoan = loan
    }

    private func standaloneLoanGroup(
        loans: [Loan],
        isPaidOff: Bool,
        isExpanded: Binding<Bool>
    ) -> StandaloneLoanGroupCard {
        StandaloneLoanGroupCard(
            loans: loans,
            isPaidOff: isPaidOff,
            isExpanded: isExpanded,
            editableLoanIDs: editableLoanIDs,
            onEdit: { if canEditResource("loan", $0.id) { editingLoan = $0 } },
            onOpenPhoneLoan: !onboardingState.isTutorialActive ? { phoneLoanID = $0.id } : nil,
            onAddPayment: beginLoanPayment,
            onTogglePaid: { loan in
                guard canEditResource("loan", loan.id) else { return }
                var updatedLoan = loan
                if updatedLoan.status == "Paid Off" {
                    updatedLoan.status = "Active"
                    updatedLoan.remainingBalance = updatedLoan.principalAmount
                    updatedLoan.paidOffDate = nil
                } else {
                    updatedLoan.status = "Paid Off"
                    updatedLoan.remainingBalance = 0
                    updatedLoan.paidOffDate = Date()
                }
                vm.saveLoan(updatedLoan, appState: appState)
            }
        )
    }

    private func phoneStandaloneLoans(active: [Loan], paidOff: [Loan]) -> some View {
        let paidOffGroup = standaloneLoanGroup(loans: paidOff, isPaidOff: true,
                                               isExpanded: $paidOffStandaloneLoansExpanded)
        let activeGroup = standaloneLoanGroup(loans: active, isPaidOff: false,
                                              isExpanded: $activeStandaloneLoansExpanded)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: PhoneBentoSpacing.item))
            : AnyLayout(HStackLayout(alignment: .top, spacing: PhoneBentoSpacing.item))

        return VStack(spacing: PhoneBentoSpacing.item) {
            layout {
                paidOffGroup.phoneTile
                activeGroup.phoneTile
            }
            paidOffGroup.phoneDetails
            activeGroup.phoneDetails
        }
    }

    private var readOnlyEmptyState: some View {
        DynamicGlassCard(cornerRadius: 24, height: 190) {
            VStack(spacing: 14) {
                Image(systemName: "building.columns")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(Color(hex: "#C1AA78"))

                VStack(spacing: showsPhoneFinancePanels ? PhoneBentoSpacing.label : 6) {
                    Text("NO FINANCIAL ACCOUNTS SHARED")
                        .font(.system(size: 13, weight: .bold))
                        .tracking(1.5)
                        .foregroundStyle(.white)
                    Text("You can view accounts here when the owner adds them.")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                }
            }
            .padding(.horizontal, 28)
        }
        .padding(.horizontal, showsPhoneFinancePanels ? 0 : 20)
        .padding(.top, showsPhoneFinancePanels ? PhoneBentoSpacing.section : 24)
        .accessibilityElement(children: .combine)
    }

    private func standaloneSectionHeading(
        _ title: String,
        topPadding: CGFloat
    ) -> some View {
        Text(title)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(Color.white.opacity(0.3))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, topPadding)
    }

    private func standaloneLoanDeck(
        activeLoans: [Loan],
        paidOffLoans: [Loan]
    ) -> some View {
        VStack(spacing: paidOffStandaloneLoansExpanded ? 8 : -60) {
            standaloneLoanGroup(
                loans: paidOffLoans,
                isPaidOff: true,
                isExpanded: $paidOffStandaloneLoansExpanded
            )
            .zIndex(1)

            standaloneLoanGroup(
                loans: activeLoans,
                isPaidOff: false,
                isExpanded: $activeStandaloneLoansExpanded
            )
            .zIndex(2)
            .shadow(color: .black.opacity(0.28), radius: 10, y: 6)
        }
        .animation(
            .spring(response: 0.42, dampingFraction: 0.84),
            value: activeStandaloneLoansExpanded
        )
        .animation(
            .spring(response: 0.42, dampingFraction: 0.84),
            value: paidOffStandaloneLoansExpanded
        )
    }

    // Extracted to reduce body complexity for the Swift type-checker
    @ViewBuilder
    private var financialActionBar: some View {
        HStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "dollarsign.bank.building")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color(hex: "#A2A2A2"))
                Text("Financial")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(hex: "#A2A2A2"))
            }
            .padding(.leading, 16)

            Spacer()

            if canManageSharing {
            Menu {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    shareResourceId = company.id
                    shareResourceType = "all_financials"
                    shareResourceTitle = "All Financials"
                    showShareSheet = true
                } label: {
                    Label("All Financials", systemImage: "folder.badge.person.crop")
                }
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    shareResourceId = company.id
                    shareResourceType = "all_institutions"
                    shareResourceTitle = "All Institutions"
                    showShareSheet = true
                } label: {
                    Label("All Institutions", systemImage: "building.columns")
                }
                if !institutions.isEmpty {
                    Section("Institutions") {
                        ForEach(institutions) { inst in
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                shareResourceId = inst.id
                                shareResourceType = "institution"
                                shareResourceTitle = inst.name.isEmpty ? "Institution" : inst.name
                                showShareSheet = true
                            } label: {
                                Label(inst.name.isEmpty ? "Unnamed" : inst.name, systemImage: "person.crop.circle.badge.plus")
                            }
                        }
                    }
                }
                if !cards.isEmpty {
                    Section("Cards") {
                        ForEach(cards) { card in
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                shareResourceId = card.id
                                shareResourceType = "card"
                                shareResourceTitle = card.name.isEmpty ? "Card" : card.name
                                showShareSheet = true
                            } label: {
                                let cardName: String = card.name.isEmpty ? "Unnamed" : card.name
                                Label(cardName, systemImage: "person.crop.circle.badge.plus")
                            }
                        }
                    }
                }
                if !loans.isEmpty {
                    Section("Loans") {
                        ForEach(loans) { loan in
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                shareResourceId = loan.id
                                shareResourceType = "loan"
                                shareResourceTitle = loan.name.isEmpty ? "Loan" : loan.name
                                showShareSheet = true
                            } label: {
                                let loanName: String = loan.name.isEmpty ? "Unnamed" : loan.name
                                Label(loanName, systemImage: "person.crop.circle.badge.plus")
                            }
                        }
                    }
                }
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Color(hex: "#A2A2A2"))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            }

            if canCreateFinancialItem {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(width: 1, height: 20)

            Menu {
                if canCreate("loan") {
                    Button {
                        guard canCreate("loan") else { return }
                        newLoan = vm.addLoan(appState: appState, userId: company.userId, companyId: company.id)
                    } label: {
                        Label("Add Loan", systemImage: "dollarsign.circle")
                    }
                }
                if canCreate("card") {
                    Button {
                        guard canCreate("card") else { return }
                        newCard = vm.addCard(appState: appState, userId: company.userId, companyId: company.id)
                    } label: {
                        Label("Add Card", systemImage: "creditcard")
                    }
                }
                if canCreate("institution") {
                    Button {
                        beginInstitutionCreation()
                    } label: {
                        Label(appState.portfolioUserID == company.userId ? "Add Account" : "Add Institution Manually", systemImage: "building.columns")
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text("ADD FINANCIAL ITEM").font(.system(size: 13, weight: .bold)).tracking(1).foregroundStyle(.white)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(Color.white.opacity(0.5))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            }
        }
        .premiumDarkBar(cornerRadius: 12)
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 16)
        .background(actionBarFrameCapture)
    }

    // Extracted to help the Swift type-checker on the deeply-nested action bar expression
    @ViewBuilder
    private var actionBarFrameCapture: some View {
        GeometryReader { geo in
            Color.clear.preference(
                key: TutorialFrameKey.self,
                value: ["financialActionBar": geo.frame(in: .global)]
            )
        }
    }
}


private struct PhoneFinanceSummary: View {
    private enum Metric: String {
        case cash, cardBalances, investments

        var title: LocalizedStringKey {
            switch self {
            case .cash: "Cash on hand"
            case .cardBalances: "Card balances"
            case .investments: "Investments"
            }
        }

        var heading: LocalizedStringKey {
            switch self {
            case .cash: "Cash on hand by account"
            case .cardBalances: "Card balances by card"
            case .investments: "Investment accounts"
            }
        }
    }

    private struct AccountBalances {
        let currencies: [String]
        let currency: String
        let accounts: [FinancialReportInstitutionAccount]

        init(_ accounts: [FinancialReportInstitutionAccount], selectedCurrency: String?) {
            let currencies = Set(accounts.map(\.currency)).sorted()
            let currency = selectedCurrency.flatMap { currencies.contains($0) ? $0 : nil }
                ?? (currencies.contains("USD") ? "USD" : currencies.first ?? "USD")
            self.currencies = currencies
            self.currency = currency
            self.accounts = accounts.filter { $0.currency == currency }
        }

        var total: String {
            accounts.isEmpty ? "—" : DuoGlassReportStyle.amount(
                accounts.reduce(0) { $0 + $1.account.balance }, currency: currency
            )
        }
    }

    let institutions: [Institution]
    let credit: FinancialCreditMetrics
    let isLoaded: Bool
    let openInstitution: (Institution) -> Void
    let openCard: (FinancialCard) -> Void
    let openAccount: (FinancialReportInstitutionAccount) -> Void
    @State private var selectedMetric: Metric = .cash
    @State private var selectedCashCurrency: String?
    @State private var selectedInvestmentCurrency: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let cash = AccountBalances(
            FinancialReportInstitutionAccount.phoneCash(in: institutions), selectedCurrency: selectedCashCurrency
        )
        let investments = AccountBalances(
            FinancialReportInstitutionAccount.investments(in: institutions), selectedCurrency: selectedInvestmentCurrency
        )
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            metricButton(.cash, amount: cash.total, prominent: true)
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: PhoneBentoSpacing.item) { secondaryMetrics(investments) }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: PhoneBentoSpacing.item) { secondaryMetrics(investments) }
                    VStack(spacing: PhoneBentoSpacing.item) { secondaryMetrics(investments) }
                }
            }

            if !institutions.isEmpty {
                InstitutionLogoStrip(institutions: institutions, accessibilityPrefix: "finance.institution",
                                     logoSize: PhoneBentoStyle.reportLogoSize, onOpen: openInstitution)
                    .padding(.vertical, PhoneBentoSpacing.tileInset)
            }

            HStack {
                Text(selectedMetric.heading)
                    .phoneSectionHeading(panelProvidesInset: true)
                Spacer(minLength: 0)
                switch selectedMetric {
                case .cash:
                    currencyPicker(cash, selection: $selectedCashCurrency, label: "Cash currency")
                case .cardBalances:
                    EmptyView()
                case .investments:
                    currencyPicker(investments, selection: $selectedInvestmentCurrency, label: "Investment currency")
                }
            }

            VStack(spacing: PhoneBentoSpacing.item) {
                switch selectedMetric {
                case .cash:
                    accountRows(cash, emptyMessage: "No active checking or savings accounts.")
                case .cardBalances:
                    let cardsWithBalances = credit.cards.filter { $0.balance != 0 }
                    if cardsWithBalances.isEmpty {
                        empty(credit.cards.isEmpty ? "No credit cards." : "All card balances are zero.")
                    }
                    ForEach(cardsWithBalances) { card in
                        Button { openCard(card) } label: {
                            balanceRow(card.name.isEmpty ? "Credit card" : card.name,
                                subtitle: accountLabel(card.institutionName ?? "", last4: card.last4 ?? ""),
                                amount: DuoGlassReportStyle.amount(card.balance), navigates: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("finance.summary.card.\(card.id)")
                    }
                case .investments:
                    accountRows(investments, emptyMessage: "No active investment accounts.")
                }
            }
        }
    }

    @ViewBuilder private func secondaryMetrics(_ investments: AccountBalances) -> some View {
        metricButton(.cardBalances, amount: credit.cards.isEmpty ? "—" : DuoGlassReportStyle.amount(credit.balances))
        metricButton(.investments, amount: investments.total)
    }

    private func metricButton(_ metric: Metric, amount: String, prominent: Bool = false) -> some View {
        Button {
            selectedMetric = metric
        } label: {
            PhoneFinanceMetricTile(metric.title, value: amount, prominent: prominent, emphasized: selectedMetric == metric)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selectedMetric == metric ? .isSelected : [])
        .accessibilityIdentifier("finance.summary.\(metric.rawValue)")
    }

    @ViewBuilder
    private func currencyPicker(_ balances: AccountBalances, selection: Binding<String?>, label: String) -> some View {
        if balances.currencies.count > 1 {
            Menu {
                ForEach(balances.currencies, id: \.self) { code in
                    Button { selection.wrappedValue = code } label: {
                        if code == balances.currency { Label(code, systemImage: "checkmark") }
                        else { Text(code) }
                    }
                }
            } label: {
                Label(balances.currency, systemImage: "chevron.up.chevron.down")
                    .font(.caption.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
            }
            .accessibilityLabel("\(label), \(balances.currency)")
            .tint(.zifrGold)
        }
    }

    @ViewBuilder
    private func accountRows(_ balances: AccountBalances, emptyMessage: LocalizedStringKey) -> some View {
        if balances.accounts.isEmpty { empty(emptyMessage) }
        ForEach(balances.accounts) { item in
            let row = balanceRow(item.account.name.isEmpty ? item.account.type : item.account.name,
                subtitle: accountLabel(item.bank.name, last4: item.account.last4),
                amount: DuoGlassReportStyle.amount(item.account.balance, currency: balances.currency),
                bank: item.bank, navigates: true)
            Button { openAccount(item) } label: { row }
                .buttonStyle(.plain)
                .accessibilityIdentifier("finance.summary.\(selectedMetric == .investments ? "investment" : "account").\(item.account.id)")
        }
    }

    private func balanceRow(_ title: String, subtitle: String, amount: String, bank: Institution? = nil, navigates: Bool = false) -> some View {
        let label = HStack(spacing: PhoneBentoSpacing.item) {
            if let bank {
                FaviconImage(website: bank.loginUrl ?? "", size: 24,
                             fallbackInitial: bank.name.first.map { String($0).uppercased() })
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text(title).font(PhoneBentoStyle.rowTitle)
                if !subtitle.isEmpty {
                    Text(subtitle).font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
            }
        }
        let balance = HStack(spacing: PhoneBentoSpacing.item) {
            Text(amount).font(PhoneBentoStyle.rowTitle).monospacedDigit()
            if navigates {
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: PhoneBentoSpacing.item) {
                label.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                balance.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                label
                balance
            }
        }
        .padding(.horizontal, PhoneBentoSpacing.tileInset)
        .padding(.vertical, PhoneBentoSpacing.item)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }

    private func accountLabel(_ bank: String, last4: String) -> String {
        [bank, last4.isEmpty ? "" : "••\(last4)"].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func empty(_ message: LocalizedStringKey) -> some View {
        Text(isLoaded ? message : "Loading accounts…")
            .font(.subheadline)
            .foregroundStyle(.white.opacity(0.60))
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PhoneFinanceMetricTile: View {
    let title: LocalizedStringKey
    let value: String
    var prominent: Bool
    var emphasized: Bool?
    var footer: String?

    init(_ title: LocalizedStringKey, value: String, prominent: Bool = false, emphasized: Bool? = nil,
         footer: String? = nil) {
        self.title = title
        self.value = value
        self.prominent = prominent
        self.emphasized = emphasized
        self.footer = footer
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            Text(title)
                .font(PhoneBentoStyle.metricCaption)
                .foregroundStyle(emphasized == nil ? Color.white.opacity(0.66) : Color.white.opacity(emphasized == true ? 1 : 0.88))
            Text(value)
                .font(prominent ? PhoneBentoStyle.primaryAmount : PhoneBentoStyle.tileAmount)
                .foregroundStyle(emphasized == false ? PhoneBentoStyle.inactiveReportAmount : .white)
                .monospacedDigit()
                .minimumScaleFactor(0.65)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: prominent ? .center : .leading)
            if let footer {
                Divider().overlay(Color.white.opacity(0.12)).padding(.top, PhoneBentoSpacing.label)
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.66))
                    .padding(.top, PhoneBentoSpacing.label)
            }
        }
        .padding(PhoneBentoSpacing.tileInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(PhoneReportTileSurface(selected: emphasized, cornerRadius: prominent ? 13 : 11))
        .accessibilityElement(children: .combine)
    }
}
