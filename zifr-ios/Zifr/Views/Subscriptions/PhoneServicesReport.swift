import SwiftUI

struct PhoneServicesReport: View {
    let company: Company
    let subscriptions: [Subscription]
    let institutions: [Institution]
    let cards: [FinancialCard]
    let share: AnyView
    let topInset: CGFloat
    let onOpen: (Subscription) -> Void

    @State private var selectedType: RecurringServiceType?
    @State private var selectedCycle: SubService.BillingCycle = .monthly
    @State private var selectedCurrency: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var listTitle: String {
        switch selectedType {
        case .bill: "Bills"
        case .subscription: "Subscriptions"
        default: "All services"
        }
    }

    var body: some View {
        let summary = SubscriptionReceiptSummary(subscriptions: subscriptions, institutions: institutions, cards: cards)
        let currencies = Set(subscriptions.map(currencyCode)).sorted()
        let currency = selectedCurrency.flatMap { currencies.contains($0) ? $0 : nil } ?? currencies.first ?? "USD"
        let cycleCharges = summary.charges.filter { $0.currency == currency && $0.cycle == selectedCycle }
        let cycleIDs = Set(cycleCharges.map(\.subscriptionId))
        let cycleServices = subscriptions.filter { cycleIDs.contains($0.id) }
        let listCharges = cycleCharges.filter { selectedType == nil || $0.serviceType == selectedType }
        let grouped = Dictionary(grouping: listCharges, by: \.subscriptionId)
        let visible = cycleServices.filter { grouped[$0.id] != nil }

        ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    PhoneReportHeader(title: "Services", companyName: company.name, share: share)
                    VStack(spacing: PhoneBentoSpacing.item) {
                        if currencies.count > 1 {
                            Menu(currency) {
                                ForEach(currencies, id: \.self) { code in
                                    Button(code) { selectedCurrency = code }
                                }
                            }
                            .foregroundStyle(Color.zifrGold)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
                            .accessibilityLabel("Report currency, \(currency)")
                        }
                        metric(selectedCycle == .monthly ? "Monthly total" : "Yearly total",
                               amount: summary.total(selectedCycle, currency: currency),
                               currency: currency, type: nil)
                        if typeSize.isAccessibilitySize {
                            VStack(spacing: PhoneBentoSpacing.item) { categoryMetrics(summary, currency: currency) }
                        } else {
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: PhoneBentoSpacing.item) { categoryMetrics(summary, currency: currency) }
                                VStack(spacing: PhoneBentoSpacing.item) { categoryMetrics(summary, currency: currency) }
                            }
                        }
                        if !cycleServices.isEmpty {
                            serviceLogos(cycleServices)
                        }
                        PhoneReportPillPicker(options: SubService.BillingCycle.allCases, selection: $selectedCycle) { cycle in
                            Text(cycle == .monthly ? "Monthly" : "Yearly")
                        }
                        .accessibilityLabel("Billing cycle")
                        .accessibilityIdentifier("services.billingCycle")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .padding(PhoneBentoSpacing.panelInset)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background { PhoneReportSectionGlass() }
                }
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    Text(listTitle).phoneSectionHeading()
                    VStack(spacing: 0) {
                        if visible.isEmpty {
                            let kind = selectedType == nil ? "services" : listTitle.lowercased()
                            Text("No \(kind) billed \(selectedCycle.rawValue.lowercased())")
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 60)
                        }
                        ForEach(visible) { sub in
                            if sub.id != visible.first?.id { Divider() }
                            if let charges = grouped[sub.id], let first = charges.first {
                                serviceRow(sub, charges: charges, first: first)
                            }
                        }
                    }
                    .padding(.horizontal, PhoneBentoSpacing.panelInset)
                    .background { PhoneReportSectionGlass() }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.top, topInset)
            .padding(.bottom, 96)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { PhoneReportLightLeak().ignoresSafeArea() }
        .scrollIndicators(.hidden)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    private func serviceLogos(_ services: [Subscription]) -> some View {
        CommandCenterLogoStrip(items: services, previousLabel: "Previous services", nextLabel: "More services") { sub in
            Button { onOpen(sub) } label: {
                logo(sub, size: PhoneBentoStyle.reportLogoSize)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(serviceName(sub))
            .accessibilityHint("Opens service details")
            .accessibilityIdentifier("services.logo.\(sub.id)")
        }
        .padding(.vertical, PhoneBentoSpacing.tileInset)
    }

    @ViewBuilder
    private func categoryMetrics(_ summary: SubscriptionReceiptSummary, currency: String) -> some View {
        ForEach([RecurringServiceType.subscription, .bill]) { type in
            let title: LocalizedStringKey = type == .bill
                ? (selectedCycle == .monthly ? "Monthly bills" : "Yearly bills")
                : (selectedCycle == .monthly ? "Monthly subscriptions" : "Yearly subscriptions")
            metric(title, amount: summary.total(selectedCycle, currency: currency, serviceType: type),
                   currency: currency, type: type)
        }
    }

    private func metric(_ title: LocalizedStringKey, amount: Double, currency: String, type: RecurringServiceType?) -> some View {
        let selected = type == selectedType
        return Button {
            selectedType = type
        } label: {
            PhoneFinanceMetricTile(title, value: DuoGlassReportStyle.amount(amount, currency: currency),
                                   prominent: type == nil, emphasized: selected)
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("services.metric.\(type?.rawValue ?? "all")")
    }

    private func serviceRow(_ sub: Subscription, charges: [SubscriptionReceiptSummary.Charge],
                            first: SubscriptionReceiptSummary.Charge) -> some View {
        let amount = charges.reduce(0) { $0 + $1.amount }
        let source = first.source
        let title = charges.count == 1 && first.addonID != nil ? first.name : serviceName(sub)
        let paymentLabel: String
        if charges.contains(where: { $0.source.id != source.id }) {
            paymentLabel = "Multiple payment sources"
        } else if source.id.hasPrefix("card:"), source.label.hasPrefix("Paid From • ") {
            paymentLabel = String(source.label.dropFirst("Paid From • ".count))
        } else {
            paymentLabel = source.label
        }
        return Button { onOpen(sub) } label: {
            HStack(spacing: PhoneBentoSpacing.item) {
                logo(sub, size: 28)
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: PhoneBentoSpacing.item))
                    layout {
                        Text(title).font(PhoneBentoStyle.rowTitle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HStack(alignment: .firstTextBaseline, spacing: 1) {
                            Text(amount, format: .currency(code: first.currency)).font(PhoneBentoStyle.rowTitle)
                            Text(selectedCycle == .yearly ? "/yr" : "/mo").font(.caption).foregroundStyle(.secondary)
                        }.fixedSize()
                    }
                    Text("\(selectedCycle.rawValue) · \(paymentLabel)")
                        .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
            }
            .padding(.vertical, PhoneBentoSpacing.item)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityHint("Opens service details")
        .accessibilityIdentifier("services.row.\(sub.id)")
    }

    private func logo(_ sub: Subscription, size: CGFloat) -> some View {
        FaviconImage(website: sub.website ?? "", size: size,
                     fallbackInitial: String(serviceName(sub).prefix(1)).uppercased())
            .accessibilityHidden(true)
    }

    private func serviceName(_ sub: Subscription) -> String { sub.name.isEmpty ? "Unnamed service" : sub.name }

    private func currencyCode(_ sub: Subscription) -> String {
        let code = sub.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return code.isEmpty ? "USD" : code
    }
}
