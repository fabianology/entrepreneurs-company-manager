import SwiftUI

struct PhoneStandaloneLoanPage: View {
    let loan: Loan
    let isPaidOff: Bool
    let onBack: () -> Void
    let onEdit: (() -> Void)?
    let onAddPayment: (() -> Void)?

    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var scheduleExpanded = false

    var body: some View {
        let amortization = loan.amortization
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                header
                balance
                if !isPaidOff { nextPayment(amortization) }
                terms(amortization)
                paymentHistory
            }
            .modifier(PhoneCommandCenterContentWidth())
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.top, PhoneBentoSpacing.item)
            .padding(.bottom, 104)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .foregroundStyle(.white)
        .accessibilityAction(.escape, onBack)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: PhoneBentoSpacing.label) {
            DuoBackSlot(title: "Back to Financials", action: onBack) {
                headerButton("Back to financial report", symbol: "arrow.backward", action: onBack)
            }
            VStack(spacing: PhoneBentoSpacing.label) {
                Text(loan.name.isEmpty ? "Loan" : loan.name)
                    .font(PhoneBentoStyle.detailTitle).accessibilityAddTraits(.isHeader)
                let party = [loan.borrower, loan.lender].compactMap { $0 }.first { !$0.isEmpty }
                if let party { Text(party).font(.subheadline).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 44)
            if let onEdit {
                headerButton("Edit loan details", symbol: "ellipsis", action: onEdit)
            } else {
                Color.clear.frame(width: 44, height: 1).accessibilityHidden(true)
            }
        }
    }

    private func headerButton(_ label: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(Text(label))
    }

    private var balance: some View {
        panel {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                caption("Remaining balance")
                Text(loan.remainingBalance.currencyString)
                    .font(PhoneBentoStyle.primaryAmount).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
                ProgressView(value: loan.progressPercent)
                    .tint(.miloomGold).accessibilityHidden(true)
                    .padding(.top, PhoneBentoSpacing.item)
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                    : AnyLayout(HStackLayout(spacing: 8))
                layout {
                    Text(isPaidOff ? "Paid off" : "\(loan.progressPercent.formatted(.percent.precision(.fractionLength(0)))) paid off")
                        .foregroundStyle(Color.miloomGold).fontWeight(.semibold)
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Text("Original loan  \(loan.principalAmount.currencyString)").foregroundStyle(.secondary)
                }
                .font(.caption).padding(.top, PhoneBentoSpacing.label)
            }
        }
    }

    private func nextPayment(_ amortization: Loan.AmortizationResult) -> some View {
        section("Next payment") {
            panel {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: PhoneBentoSpacing.item))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: PhoneBentoSpacing.item))
                layout {
                    let frequency = loan.scheduleFrequency
                    tile(frequency == "N/A" ? "Payment" : "\(frequency) payment",
                         value: frequency == "N/A" ? "N/A" : amortization.monthlyPayment.currencyString)
                    tile("Due on", value: date(loan.nextPaymentAt))
                }
                if let onAddPayment {
                    Button(action: onAddPayment) {
                        Label("Add payment", systemImage: "plus")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(Color(hex: "#166A4E"), in: RoundedRectangle(cornerRadius: 14))
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("finance.loan.addPayment")
                }
            }
        }
    }

    private func terms(_ amortization: Loan.AmortizationResult) -> some View {
        let months = loan.termYears * 12 + loan.termMonths
        return section("Loan terms") {
            panel {
                VStack(spacing: 0) {
                    let fixed = loan.interestType == "Fixed"
                    detailRow(fixed ? "Fixed interest" : "Interest rate", value: fixed ? loan.interestRate.currencyString :
                        (loan.interestRate / 100).formatted(.percent.precision(.fractionLength(0...2))))
                    Divider()
                    detailRow("Term", value: months > 0 ? "\(months) \(months == 1 ? "month" : "months")" : loan.term)
                    Divider()
                    detailRow("Start date", value: date(loan.startDate))
                    Divider()
                    detailRow("Maturity date", value: date(loan.maturityDate))
                    if !amortization.schedule.isEmpty {
                        Divider()
                        Button { scheduleExpanded.toggle() } label: {
                            HStack {
                                Text("Amortization schedule").font(.subheadline.weight(.medium))
                                Spacer()
                                DisclosureStateChevron(isExpanded: scheduleExpanded).foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(scheduleExpanded ? "Expanded" : "Collapsed")
                    }
                    if scheduleExpanded || amortization.schedule.isEmpty {
                        detailRow("Total interest", value: amortization.totalInterest.currencyString)
                        detailRow("Total cost", value: amortization.totalCost.currencyString)
                        if !amortization.schedule.isEmpty { PhoneLoanSchedule(rows: amortization.schedule, frequency: loan.scheduleFrequency) }
                    }
                }
            }
        }
    }

    private var paymentHistory: some View {
        section("Payment history") {
            panel {
                if let payments = loan.payments, !payments.isEmpty {
                    ForEach(payments.sorted { $0.date < $1.date }) { payment in
                        HStack {
                            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                                Text(date(payment.date)).font(PhoneBentoStyle.rowTitle)
                                if let source = payment.source, !source.isEmpty {
                                    Text(source).font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                                }
                            }
                            Spacer()
                            Text(payment.amount.currencyString).font(PhoneBentoStyle.rowTitle).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                        Divider()
                    }
                    detailRow("Total payments", value: loan.totalPayments.currencyString)
                } else {
                    Text(loan.payments == nil ? "Payment history unavailable." : "No payments recorded yet.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func date(_ value: Date?) -> String {
        value?.formatted(date: .abbreviated, time: .omitted) ?? "—"
    }

    private func caption(_ title: String) -> some View {
        Text(title).font(PhoneBentoStyle.metricCaption).foregroundStyle(PhoneBentoStyle.inactiveReportAmount)
    }

    private func tile(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            caption(title)
            Text(value).font(PhoneBentoStyle.tileAmount).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PhoneBentoSpacing.tileInset)
        .background(PhoneBentoStyle.inactiveReportTile, in: RoundedRectangle(cornerRadius: 13))
        .accessibilityElement(children: .combine)
    }

    private func detailRow(_ title: String, value: String) -> some View {
        LabeledContent { Text(value).font(.subheadline).foregroundStyle(.white) } label: { caption(title) }
            .frame(minHeight: 41).accessibilityElement(children: .combine)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Text(title).phoneSectionHeading()
            content()
        }
    }

    private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(PhoneBentoSpacing.panelInset)
            .background { PhoneReportSectionGlass() }
    }
}

struct PhoneLoanSchedule: View {
    let rows: [Loan.AmortizationRow]
    let frequency: String

    var body: some View {
        let period = frequency == "Weekly" ? "Week" : frequency == "Yearly" ? "Year" : "Month"
        return ScrollView(.horizontal) {
            Grid(alignment: .trailing, horizontalSpacing: PhoneBentoSpacing.item, verticalSpacing: PhoneBentoSpacing.item) {
                GridRow {
                    Text(period)
                    Text("Payment")
                    Text("Principal")
                    Text("Interest")
                    Text("Balance")
                }
                .fontWeight(.semibold).foregroundStyle(.secondary)
                ForEach(rows) { row in
                    GridRow {
                        Text(row.month, format: .number)
                        Text(row.payment.currencyString)
                        Text(row.principal.currencyString)
                        Text(row.interest.currencyString)
                        Text(row.balance.currencyString)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("\(period) \(row.month), payment \(row.payment.currencyString), principal \(row.principal.currencyString), interest \(row.interest.currencyString), balance \(row.balance.currencyString)")
                }
            }
            .font(.caption).monospacedDigit().fixedSize(horizontal: true, vertical: false)
            .padding(.vertical, PhoneBentoSpacing.item)
        }
        .scrollIndicators(.hidden)
    }
}
