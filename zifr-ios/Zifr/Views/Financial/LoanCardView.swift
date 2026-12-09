import SwiftUI
import SwiftData

// MARK: - Standalone Loan Group Card
struct StandaloneLoanGroupCard: View {
    let loans: [Loan]
    let isPaidOff: Bool
    @Binding var isExpanded: Bool
    var editableLoanIDs: Set<UUID> = []
    let onEdit: (Loan) -> Void
    var onOpenPhoneLoan: ((Loan) -> Void)?
    let onAddPayment: (Loan) -> Void
    let onTogglePaid: (Loan) -> Void

    private var title: String {
        isPaidOff ? "Paid Off Loans" : "Active Loans"
    }

    private var totalAmount: Double {
        loans.reduce(0) {
            $0 + (isPaidOff ? $1.principalAmount : $1.remainingBalance)
        }
    }

    private var totalLabel: String {
        isPaidOff ? "Paid" : "Remaining"
    }

    private var emptyMessage: LocalizedStringKey {
        isPaidOff ? "Paid off loans will appear here." : "Active loans will appear here."
    }

    var phoneTile: some View {
        let shape = RoundedRectangle(cornerRadius: 12)
        return Button(action: toggleExpanded) {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                HStack(spacing: PhoneBentoSpacing.label) {
                    Image(systemName: isPaidOff ? "checkmark.circle" : "banknote")
                        .foregroundStyle(isPaidOff ? Color.miloomGold : Color.zifrGreen)
                        .accessibilityHidden(true)
                    Text(title)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(isExpanded ? Color.miloomGold : .white.opacity(0.60))
                        .accessibilityHidden(true)
                }
                .font(.caption.weight(.semibold))

                Text(totalAmount.currencyString)
                    .font(.headline.weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.65)
                    .foregroundStyle(isExpanded ? Color.miloomGold : .white)
                Text("\(loans.count) \(loans.count == 1 ? "loan" : "loans") · \(totalLabel)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.65))
            }
            .padding(PhoneBentoSpacing.tileInset)
            .frame(maxWidth: .infinity, minHeight: 94, alignment: .topLeading)
            .foregroundStyle(.white)
            .background(isExpanded ? PhoneBentoStyle.panel : PhoneBentoStyle.financialTile, in: shape)
            .overlay {
                if isExpanded {
                    shape.strokeBorder(Color.miloomGold.opacity(0.55))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(shape)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
        .accessibilityHint(isExpanded ? "Collapses loan details" : "Expands loan details")
        .accessibilityIdentifier(isPaidOff ? "finance.standalone.loans.paidOff" : "finance.standalone.loans.active")
    }

    @ViewBuilder
    var phoneDetails: some View {
        if isExpanded {
            if loans.isEmpty {
                Text(emptyMessage)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.65))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(PhoneBentoSpacing.tileInset)
                    .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 12))
            } else {
                VStack(spacing: PhoneBentoSpacing.item) { loanCards(usesPhoneStandaloneStyle: true) }
            }
        }
    }

    private func toggleExpanded() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
            isExpanded.toggle()
        }
    }

    private func loanCards(usesPhoneStandaloneStyle: Bool = false) -> some View {
        ForEach(loans) { loan in
            let canEdit = editableLoanIDs.contains(loan.id)
            let open: (() -> Void)?
            if usesPhoneStandaloneStyle, let onOpenPhoneLoan {
                open = { onOpenPhoneLoan(loan) }
            } else {
                open = canEdit ? { onEdit(loan) } : nil
            }
            return LoanCardView(
                loan: loan,
                onEdit: open,
                onAddPayment: canEdit && !isPaidOff ? { onAddPayment(loan) } : nil,
                onMarkPaid: canEdit ? { onTogglePaid(loan) } : nil,
                usesPhoneStandaloneStyle: usesPhoneStandaloneStyle
            )
            .id(loan.id)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: toggleExpanded) {
                HStack(spacing: 16) {
                    Image(systemName: isPaidOff ? "checkmark.circle.fill" : "banknote.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(
                            isPaidOff
                                ? Color(hex: "#C1AA78").opacity(0.75)
                                : Color.zifrGreen
                        )
                        .frame(width: 56, height: 56)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(title)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.white)

                        HStack(spacing: 6) {
                            Text("\(loans.count)")
                                .foregroundStyle(.white)
                            Text(loans.count == 1 ? "Loan" : "Loans")
                                .foregroundStyle(Color(hex: "#C1AA78"))

                            Circle()
                                .fill(Color.white.opacity(0.2))
                                .frame(width: 3, height: 3)

                            Text(totalAmount.currencyString)
                                .foregroundStyle(.white)
                                .monospacedDigit()
                            Text(totalLabel)
                                .foregroundStyle(Color(hex: "#C1AA78"))
                        }
                        .font(.system(size: 12, weight: .medium))
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(PremiumButtonStyle())
            .background(
                UnevenRoundedRectangle(
                    topLeadingRadius: 24,
                    bottomLeadingRadius: 0,
                    bottomTrailingRadius: 0,
                    topTrailingRadius: 24
                )
                .fill(Color.black.opacity(0.70))
                .overlay(
                    UnevenRoundedRectangle(
                        topLeadingRadius: 24,
                        bottomLeadingRadius: 0,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: 24
                    )
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
                )
            )

            Rectangle()
                .fill(Color.white.opacity(0.06))
                .frame(height: 1)

            Button(action: toggleExpanded) {
                HStack {
                    Text(isExpanded ? "Hide Loans" : "Show Loans")
                        .font(.system(size: 14, weight: .semibold))
                        .tracking(0.2)
                        .foregroundStyle(Color.white.opacity(0.5))
                    Text("(\(loans.count))")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.2))
                    Spacer()
                }
                .padding(.horizontal, 24)
                .frame(height: 47)
                .contentShape(Rectangle())
            }
            .buttonStyle(PremiumButtonStyle())

            if isExpanded {
                VStack(spacing: 12) {
                    if loans.isEmpty {
                        Text(emptyMessage)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.4))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                    } else {
                        loanCards()
                    }
                }
                .padding(12)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(Color(hex: "#1C1C1E").opacity(0.40))
        )
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay(
            RoundedRectangle(cornerRadius: 24)
                .stroke(.financialCardOutline, lineWidth: 1.5)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title), \(loans.count) \(loans.count == 1 ? "loan" : "loans")")
    }
}

// MARK: - Loan Card View
struct LoanCardView: View {
    let loan: Loan
    let onEdit: (() -> Void)?
    var onAddPayment: (() -> Void)? = nil
    var onMarkPaid: (() -> Void)? = nil
    var usesPhoneStandaloneStyle = false

    var body: some View {
        Button(action: {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onEdit?()
        }) {
            if usesPhoneStandaloneStyle {
                phoneCard
            } else {
                legacyCard
            }
        }
        .buttonStyle(PremiumButtonStyle())
        .contextMenu {
            if let onAddPayment = onAddPayment {
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    onAddPayment()
                } label: {
                    Label("Add Payment", systemImage: "plus.circle")
                }
            }
            
            if let onMarkPaid = onMarkPaid {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onMarkPaid()
                } label: {
                    Label(loan.status == "Paid Off" ? "Mark as Active" : "Mark as Paid", systemImage: loan.status == "Paid Off" ? "arrow.counterclockwise" : "checkmark.circle.fill")
                }
            }
        }
    }

    private var counterparty: String {
        if let borrower = loan.borrower, !borrower.isEmpty { return borrower }
        return loan.lender ?? ""
    }

    private var phoneCard: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                HStack(spacing: PhoneBentoSpacing.item) {
                    Text(loan.name.isEmpty ? "Loan" : loan.name)
                        .font(PhoneBentoStyle.rowTitle)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if onEdit != nil {
                        Image(systemName: "chevron.forward")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.60))
                            .accessibilityHidden(true)
                    }
                }
                if !counterparty.isEmpty {
                    Text(counterparty)
                        .font(PhoneBentoStyle.rowSubtitle)
                        .foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
            }

            let principal = loan.amortization.totalPrincipal.currencyString
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: PhoneBentoSpacing.item) {
                    phoneBalance("Remaining", amount: loan.remainingBalance.currencyString,
                                 emphasized: true, keepsIdealWidth: true)
                    phoneBalance("Loan amount", amount: principal, keepsIdealWidth: true)
                }
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    phoneBalance("Remaining", amount: loan.remainingBalance.currencyString, emphasized: true)
                    phoneBalance("Loan amount", amount: principal)
                }
            }

            VStack(alignment: .trailing, spacing: PhoneBentoSpacing.label) {
                payoffTrack(height: 5)
                    .accessibilityHidden(true)
                Text("\(loan.progressPercent.formatted(.percent.precision(.fractionLength(0)))) paid off")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.miloomGold)
            }
        }
        .padding(PhoneBentoSpacing.tileInset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(.white)
        .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .combine)
    }

    private func phoneBalance(_ label: LocalizedStringKey, amount: String, emphasized: Bool = false,
                              keepsIdealWidth: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            Text(label)
                .font(PhoneBentoStyle.metricCaption)
                .foregroundStyle(.white.opacity(0.65))
            Text(amount)
                .font(.headline)
                .foregroundStyle(emphasized ? Color.miloomGold : .white)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .fixedSize(horizontal: keepsIdealWidth, vertical: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func payoffTrack(height: CGFloat) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(hex: "#166A4E"))
                Capsule()
                    .fill(Color(hex: "#C1AA78"))
                    .frame(width: max(0, min(geometry.size.width, geometry.size.width * loan.progressPercent)))
            }
        }
        .frame(height: height)
    }

    private var legacyCard: some View {
        let amort = loan.amortization
        return VStack(alignment: .leading, spacing: 12) {
            // ── HEADER: Hero Identity & Key Balance ───────────────
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    // Loan Name
                    Text(loan.name.isEmpty ? "Loan" : loan.name)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    // Counterparty (Borrower)
                    HStack(spacing: 4) {
                        Text("BORROWER")
                            .zifrLabel()
                            .foregroundStyle(Color(hex: "#C1AA78"))

                        Text(counterparty.isEmpty ? "—" : counterparty)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.75))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 12)

                // Right: Prominent Balance Display with LOAN AMOUNT & numerical value
                VStack(alignment: .trailing, spacing: 2) {
                    Text(loan.remainingBalance.currencyString)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Color(hex: "#C1AA78"))
                        .monospacedDigit()

                    HStack(spacing: 4) {
                        Text("LOAN AMOUNT")
                            .zifrLabel()
                        Text(amort.totalPrincipal.currencyString)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.75))
                    }
                }
            }

            // ── PROGRESS TELEMETRY: Status Bar & Payoff % ──────────
            VStack(spacing: 6) {
                // Payoff Track: App Background Green (#166A4E) & Luminous Solid Gold (#C1AA78)
                payoffTrack(height: 7)

                // Micro-Telemetry Labels
                HStack {
                    Spacer()
                    let pctText = String(format: "%.0f%% PAID OFF", loan.progressPercent * 100)
                    Text(pctText)
                        .font(.system(size: 9, weight: .heavy))
                        .tracking(1)
                        .foregroundStyle(Color(hex: "#C1AA78"))
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(Color.zifrTabBarFill.opacity(0.70))
        )
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24))
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay(
            RoundedRectangle(cornerRadius: 24)
                .stroke(.financialCardOutline, lineWidth: 1.5)
        )
    }
}












