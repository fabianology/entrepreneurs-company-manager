import SwiftUI

extension InstitutionAccount {
    // The institution can also show closed accounts excluded from the cash-on-hand totals.
    var hasPhoneCashDetail: Bool {
        ["checking", "savings"].contains(type.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) && !isPhoneReportInvestment
    }
}

struct PhoneAccountDetailBackdropKey: PreferenceKey {
    static let defaultValue = false

    static func reduce(value: inout Bool, nextValue: () -> Bool) {
        value = nextValue() || value
    }
}

enum CashAccountNumber {
    static func copyable(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !SecurityService.isLockedValue(value),
              value.filter({ $0.isLetter || $0.isNumber }).count > 4,
              value.contains(where: \.isNumber),
              value.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == " " || $0 == "-") }),
              !value.lowercased().contains("xx") else { return nil }
        return value
    }
}

struct PhoneCashAccountPage<CardSection: View>: View {
    let institution: Institution
    let account: InstitutionAccount
    let companyName: String
    let canReadCredentials: Bool
    let backLabel: LocalizedStringKey
    let onBack: () -> Void
    let onDetails: (() -> Void)?
    let onOpenTransaction: ((Transaction) -> Void)?
    @ViewBuilder let cardSection: () -> CardSection

    @Environment(AppState.self) private var appState
    @Environment(\.scenePhase) private var scenePhase
    @State private var legacyCredentials = false

    private var name: String {
        let clean = account.name.cleanAccountName
        return clean.isEmpty ? account.type : clean
    }

    private var routing: String {
        guard canReadCredentials, scenePhase == .active else { return "••••" }
        guard legacyCredentials else { return "Unavailable" }
        if SecurityService.isLockedValue(account.routingNumber) { return SecurityService.lockedValueLabel }
        return account.routingNumber.flatMap { $0.isEmpty ? nil : $0 } ?? "Not on file"
    }

    private var numbersAvailable: Bool {
        canReadCredentials && scenePhase == .active && legacyCredentials
    }

    private var maskedAccountNumber: String {
        let suffix = account.last4.isEmpty && numbersAvailable
            ? CashAccountNumber.copyable(account.accountNumber).map { String($0.suffix(4)) } ?? ""
            : String(account.last4.suffix(4))
        return suffix.isEmpty ? "Not on file" : "•••• " + suffix
    }

    private var activity: [Transaction] {
        let ids = Set([account.id, account.plaidAccountId].compactMap { $0 }.filter { !$0.isEmpty })
        return appState.transactionsForAnalysis.filter { tx in
            tx.userId == institution.userId &&
                (tx.companyId == nil || tx.companyId == institution.companyId) &&
                (tx.institutionId == nil || tx.institutionId == institution.id) &&
                [tx.accountId, tx.sourceAccountId, tx.canonicalAccountId].compactMap { $0 }.contains(where: ids.contains)
        }.sorted {
            $0.date == $1.date ? $0.id.uuidString < $1.id.uuidString : $0.date > $1.date
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                PhoneDetailHeader(backLabel: backLabel, editLabel: "Institution details",
                                  onBack: onBack, onEdit: onDetails, logoWebsite: institution.loginUrl ?? "",
                                  logoInitial: String(institution.name.prefix(1))) {
                    Text(name).multilineTextAlignment(.center)
                } subtitle: { Text([institution.name, companyName].filter { !$0.isEmpty }.joined(separator: " · ")) }

                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text(account.availableBalance == nil ? "Recorded balance" : "Available balance")
                        .font(PhoneBentoStyle.metricCaption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    Text(DuoGlassReportStyle.amount(account.availableBalance ?? account.balance,
                                                    currency: DuoGlassReportStyle.currency(account.currency)))
                        .font(PhoneBentoStyle.primaryAmount).monospacedDigit()
                }
                .modifier(CashAccountPanelSurface())
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("finance.cash.balance")

                panel("Account details") {
                    detailRow("Account type", account.type)
                    Divider()
                    numberRow("Account number", display: maskedAccountNumber, raw: account.accountNumber)
                    Divider()
                    numberRow("Routing number", display: routing, raw: account.routingNumber)
                    if let apy = account.apy, apy.isFinite {
                        Divider()
                        detailRow("Annual percentage yield", (apy / 100).formatted(.percent.precision(.fractionLength(0...3))))
                    }
                }
                cardSection()
                panel("Recent activity") {
                    PhoneAccountActivityRows(transactions: activity, hasLoaded: appState.hasLoadedCompanyContent,
                                             onOpenTransaction: onOpenTransaction)
                }
            }
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.top, PhoneBentoSpacing.item)
            .padding(.bottom, 104)
        }
        .scrollIndicators(.hidden)
        .accessibilityIdentifier("finance.cash.account")
        .foregroundStyle(.white)
        .preference(key: PhoneAccountDetailBackdropKey.self, value: true)
        .accessibilityAction(.escape, onBack)
        .task(id: canReadCredentials && scenePhase == .active) {
            legacyCredentials = false
            guard canReadCredentials, scenePhase == .active else { return }
            let allowed: Bool
            do {
                let status = try await VaultService.shared.resourceSecretAccessStatus(type: "institution", id: institution.id)
                allowed = status == "legacy" || status == "not_ready"
            } catch {
                allowed = error.localizedDescription.contains("PGRST202")
            }
            if !Task.isCancelled { legacyCredentials = allowed }
        }
    }

    private func panel<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Text(title).phoneSectionHeading()
            VStack(alignment: .leading, spacing: 0, content: content)
                .modifier(CashAccountPanelSurface())
        }
    }

    @ViewBuilder
    private func numberRow(_ title: String, display: String, raw: String?) -> some View {
        if numbersAvailable, CashAccountNumber.copyable(raw) != nil {
            CashAccountCopyButton(title: title) {
                guard numbersAvailable, let value = CashAccountNumber.copyable(raw) else { return false }
                SearchCredentialAccess.copy(value)
                return true
            } content: { copied in
                detailRow(LocalizedStringKey(title), display, copied: copied)
            }
            .privacySensitive()
        } else {
            detailRow(LocalizedStringKey(title), display).privacySensitive()
        }
    }

    private func detailRow(_ title: LocalizedStringKey, _ value: String, copied: Bool? = nil) -> some View {
        let label = HStack(spacing: 7) {
            Text(title).font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
            if let copied {
                Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                    .font(.caption)
                    .foregroundStyle(copied ? Color.green : PhoneBentoStyle.secondaryInk)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        let detail = Text(value).font(PhoneBentoStyle.rowTitle).monospacedDigit()
        return ViewThatFits(in: .horizontal) {
            HStack {
                label.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                detail.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) { label; detail }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

}

private struct CashAccountCopyButton<Content: View>: View {
    let title: String
    let copy: () -> Bool
    @ViewBuilder let content: (Bool) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmation: UUID?

    var body: some View {
        Button {
            guard copy() else { return }
            confirmation = UUID()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            UIAccessibility.post(notification: .announcement, argument: title + " copied")
        } label: {
            content(confirmation != nil)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Copy " + title)
        .accessibilityValue(confirmation == nil ? "" : "Copied")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: confirmation != nil)
        .task(id: confirmation) {
            guard confirmation != nil else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { confirmation = nil }
        }
    }
}

struct PhoneAccountActivityRows: View {
    let transactions: [Transaction]
    let hasLoaded: Bool
    var onOpenTransaction: ((Transaction) -> Void)?
    @State private var showAll = false

    @ViewBuilder var body: some View {
        if transactions.isEmpty {
            Text(hasLoaded ? "No transactions linked to this account." : "Loading transactions…")
                .font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                .padding(.vertical, PhoneBentoSpacing.item)
        } else {
            ForEach(transactions.prefix(showAll ? transactions.count : 5)) { tx in
                if tx.id != transactions.first?.id { Divider() }
                let title = [tx.merchantName, tx.name].compactMap { $0 }.first { !$0.isEmpty } ?? "Transaction"
                let date = SearchText.date(tx.date)?.formatted(date: .abbreviated, time: .omitted) ?? tx.date
                let description = [date, tx.pending == true ? "Pending" : nil].compactMap { $0 }.joined(separator: " · ")
                let labels = VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text(title).font(PhoneBentoStyle.rowTitle)
                    Text(description).font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
                let amount = Text(tx.amount.map {
                    ($0 < 0 ? "+" : "") + DuoGlassReportStyle.amount(-$0, currency: DuoGlassReportStyle.currency(tx.currency))
                } ?? "—").font(PhoneBentoStyle.rowTitle).monospacedDigit()
                let details = ViewThatFits(in: .horizontal) {
                    HStack {
                        labels.fixedSize(horizontal: true, vertical: false)
                        Spacer(minLength: 8)
                        amount.fixedSize()
                    }
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) { labels; amount }
                }
                .padding(.vertical, PhoneBentoSpacing.item)
                if let onOpenTransaction {
                    Button { onOpenTransaction(tx) } label: {
                        HStack(spacing: PhoneBentoSpacing.item) {
                            details
                            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold))
                                .foregroundStyle(PhoneBentoStyle.secondaryInk).accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("finance.account.transaction.\(tx.id)")
                } else {
                    details.accessibilityElement(children: .combine)
                }
            }
            if transactions.count > 5 {
                Button(showAll ? "Show fewer" : "View all transactions") { showAll.toggle() }
                    .font(.subheadline).foregroundStyle(Color.miloomGold).frame(minHeight: 44)
            }
        }
    }
}

/// Keep the account scroll view and its expanded activity list alive behind the Duo detail pane.
struct DuoAccountTransactionDrillDown<AccountPage: View>: View {
    @Environment(AppState.self) private var appState
    @Environment(MiloomDuoLayoutState.self) private var layout
    @State private var selectedTransaction: Transaction?

    let institution: Institution
    let account: InstitutionAccount
    let companyName: String
    let canEdit: Bool
    @ViewBuilder let accountPage: (((Transaction) -> Void)?) -> AccountPage

    var body: some View {
        let showsTransaction = selectedTransaction != nil
        accountPage(layout.isDuoDevice ? { selectedTransaction = $0 } : nil)
            .transformEnvironment(\.usesDuoSidebarBack) { if showsTransaction { $0 = false } }
            .opacity(showsTransaction ? 0 : 1)
            .allowsHitTesting(!showsTransaction)
            .accessibilityHidden(showsTransaction)
            .overlay {
                if let transaction = selectedTransaction {
                    let record = resolve(transaction)
                    TransactionDetailSheet(
                        record: record,
                        duplicateMatch: nil,
                        onDismissMatch: { _ in },
                        onSave: { try await appState.saveTransactionOverride($0, for: record) },
                        onReset: { try await appState.resetTransactionOverride(for: record) },
                        onBack: { selectedTransaction = nil },
                        canEdit: canEdit && transaction.userId == appState.portfolioUserID
                    )
                    .id(record.id)
                }
            }
    }

    private func resolve(_ transaction: Transaction) -> ResolvedTransaction {
        let companyID = transaction.companyId ?? institution.companyId
        let scopeKey = TransactionCategoryRule.scopeKey(companyId: companyID)
        let merchantKey = SubscriptionDetector.normalize(TransactionIntelligence.displayName(for: transaction))
        return ResolvedTransaction(
            transaction: transaction,
            companyId: companyID,
            companyName: companyName,
            accountName: account.name.cleanAccountName.isEmpty ? account.type : account.name.cleanAccountName,
            institutionName: institution.name,
            override: appState.transactionOverrides.first { $0.transactionId == transaction.id },
            categoryRule: appState.transactionCategoryRules.first {
                !merchantKey.isEmpty && $0.scopeKey == scopeKey && $0.merchantKey == merchantKey
            }
        )
    }
}

private struct CashAccountPanelSurface: ViewModifier {
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(PhoneBentoSpacing.panelInset)
            .background { PhoneReportSectionGlass() }
    }
}
