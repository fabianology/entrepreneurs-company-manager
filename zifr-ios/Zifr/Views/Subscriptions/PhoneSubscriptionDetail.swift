import SwiftUI

struct PhoneSubscriptionDetail: View {
    let sub: Subscription
    let subscriptions: [Subscription]
    let institutions: [Institution]
    let cards: [FinancialCard]
    let vm: AppViewModel
    let canAccessCredentials: Bool
    let onEdit: (() -> Void)?
    let onOpenSource: (UUID) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var openServiceID: String?
    @State private var openEmailID: String?
    @State private var revealsPassword = false

    private var name: String { sub.name.isEmpty ? "Unnamed service" : sub.name }
    private var currency: String { DuoGlassReportStyle.currency(sub.currency) }
    private var columns: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: PhoneBentoSpacing.item))
            : AnyLayout(HStackLayout(alignment: .top, spacing: PhoneBentoSpacing.item))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                header
                billing
                section("Credentials") { credentials }
                if sub.showSubServicesTab {
                    section("Supplemental services", hasRows: !sub.subServices.isEmpty) { supplementalServices }
                }
                if sub.showLinkedEmailsTab {
                    section("Linked emails", hasRows: !sub.linkedEmails.isEmpty) { linkedEmails }
                }
                section("Posted charges") { PhoneServiceChargeHistory(sub: sub) }
            }
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.top, PhoneBentoSpacing.item)
            .padding(.bottom, 104)
        }
        .scrollIndicators(.hidden)
        .background(PhoneBentoStyle.canvas)
        .foregroundStyle(.white)
        .accessibilityAction(.escape) { dismiss() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { revealsPassword = false } }
        .onChange(of: canAccessCredentials) { _, allowed in if !allowed { revealsPassword = false } }
        .onDisappear { revealsPassword = false }
    }

    private var header: some View {
        PhoneDetailHeader(backLabel: "Back to Services", editLabel: "Edit service",
                          onBack: { dismiss() }, onEdit: onEdit,
                          logoWebsite: sub.website ?? "", logoInitial: String(name.prefix(1)).uppercased()) {
            Text(name)
        } subtitle: {
            Text(sub.resolvedServiceType.title)
        }
    }

    private var billing: some View {
        let ledger = SubscriptionReceiptSummary(subscriptions: [sub], institutions: institutions, cards: cards)
        let base = ledger.charges.filter { $0.addonID == nil }.reduce(0) { $0 + $1.annualAmount } / 12
        let extra = ledger.charges.filter { $0.addonID != nil }.reduce(0) { $0 + $1.annualAmount } / 12
        let yearly = ledger.total(.yearly, currency: currency)
        let renewal = SubscriptionRenewalScheduler.normalized(sub).nextRenewalAt?.formatted(date: .abbreviated, time: .omitted)
            ?? sub.nextRenewal.flatMap { $0.isEmpty ? nil : $0 } ?? "—"
        return VStack(spacing: PhoneBentoSpacing.item) {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text("Monthly equivalent").font(PhoneBentoStyle.metricCaption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                Text(money(base + extra)).font(PhoneBentoStyle.primaryAmount).monospacedDigit()
                    .minimumScaleFactor(0.65).lineLimit(1).frame(maxWidth: .infinity)
                Text("Base plan \(money(base)) · Supplemental \(money(extra))")
                    .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                if yearly != 0 {
                    let monthly = ledger.total(.monthly, currency: currency)
                    let scheduled = monthly == 0 ? money(yearly) + "/yr" : money(monthly) + "/mo · " + money(yearly) + "/yr"
                    Text("Scheduled charges · \(scheduled)")
                        .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                }
                if sub.status != "Active" || sub.isFree {
                    Text([sub.status != "Active" ? sub.status : "", sub.isFree ? "Free plan" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            .padding(PhoneBentoSpacing.tileInset)
            .overlay {
                RoundedRectangle(cornerRadius: 13).strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.12), Color.miloomGold.opacity(0.7)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.75)
            }
            .accessibilityElement(children: .combine)
            columns {
                PhoneFinanceMetricTile("Renews on", value: renewal)
                PhoneFinanceMetricTile("Billing cycle", value: sub.billingCycle)
            }
            paidFrom
        }
        .padding(PhoneBentoSpacing.panelInset)
        .background(PhoneBentoStyle.panel, in: RoundedRectangle(cornerRadius: PhoneBentoStyle.panelRadius))
    }

    @ViewBuilder private var paidFrom: some View {
        let source = PaymentSourceResolver.display(paymentMethod: sub.paymentMethod, paymentMethodId: sub.paymentMethodId,
                                                   plaidAccountId: sub.plaidAccountId, institutions: institutions, cards: cards)
        let label = source.map { $0.bank == "Paid From" ? $0.account : "\($0.bank) · \($0.account)" } ?? "—"
        let content = columns {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text("Paid from").font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                Text(label).font(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: PhoneBentoSpacing.label) {
                Text(sub.isAutoRenew ? "Autopay on" : "Autopay off").font(.caption)
                if source?.modelId != nil { Image(systemName: "chevron.forward").font(.caption).accessibilityHidden(true) }
            }
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        if let id = source?.modelId {
            Button { onOpenSource(id) } label: { content }.buttonStyle(.plain).accessibilityIdentifier("services.detail.source")
        } else { content }
    }

    @ViewBuilder private var credentials: some View {
        if canAccessCredentials {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                columns {
                    credential("Login ID", value: sub.loginId ?? "", isPassword: false)
                    credential("Password", value: sub.password ?? "", isPassword: true)
                }
                if scenePhase == .active {
                    DynamicLoginLabelView(loginId: sub.loginId ?? "", ignoreSubscriptionId: sub.id.uuidString, vm: vm)
                }
            }
            .proContextMenu(enabled: scenePhase == .active, password: sub.password, loginId: sub.loginId, last4: nil,
                            credentialRecordID: "subscription:\(sub.id.uuidString)")
        } else {
            Label("Credentials are owner-only", systemImage: "lock.shield").font(.subheadline)
        }
    }

    private func credential(_ label: String, value: String, isPassword: Bool) -> some View {
        let locked = SecurityService.isLockedValue(value)
        let available = !value.isEmpty && !locked && scenePhase == .active
        return PhoneCredentialCopyField(label: label, value: available ? value : nil,
                                        placeholder: scenePhase == .active && locked ? SecurityService.lockedValueLabel : "—",
                                        identifier: "services.detail.copy.\(label)",
                                        passwordVisibility: isPassword ? $revealsPassword : nil, copyHaptic: true)
    }

    private func section<Content: View>(_ title: LocalizedStringKey, hasRows: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Text(title).phoneSectionHeading()
            VStack(alignment: .leading, spacing: 0, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
                .padding(.vertical, hasRows ? 0 : PhoneBentoSpacing.panelInset)
                .background(PhoneBentoStyle.panel, in: RoundedRectangle(cornerRadius: PhoneBentoStyle.panelRadius))
        }
    }

    @ViewBuilder private var supplementalServices: some View {
        if sub.subServices.isEmpty { empty("No supplemental services") }
        ForEach(sub.subServices) { item in
            if item.id != sub.subServices.first?.id { Divider() }
            expandableRow(item.name.isEmpty ? "Unnamed service" : item.name,
                          value: money(item.cost), unit: item.billingCycle == .monthly ? "/mo" : "/yr",
                          expanded: openServiceID == item.id) {
                openServiceID = openServiceID == item.id ? nil : item.id
            }
            if openServiceID == item.id {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    if !item.purpose.isEmpty { Text(item.purpose) }
                    let source = SubscriptionReceiptSummary.source(paymentMethod: item.paymentMethod, paymentMethodId: item.paymentMethodId,
                                                                   plaidAccountId: nil, institutions: institutions, cards: cards)
                    Text("Paid from · \(source.label)")
                    Text("\(item.status.rawValue) · \(item.autoPay == .auto ? "Autopay on" : "Autopay off")")
                    if let date = item.renewsOn { Text("Renews \(date.formatted(date: .abbreviated, time: .omitted))") }
                }
                .font(.subheadline).foregroundStyle(.secondary).padding(.bottom, PhoneBentoSpacing.item)
            }
        }
    }

    @ViewBuilder private var linkedEmails: some View {
        if sub.linkedEmails.isEmpty { empty("No linked emails") }
        ForEach(sub.linkedEmails) { email in
            if email.id != sub.linkedEmails.first?.id { Divider() }
            expandableRow(email.email.isEmpty ? "No address" : email.email, expanded: openEmailID == email.id) {
                openEmailID = openEmailID == email.id ? nil : email.id
            }
            if openEmailID == email.id {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text(email.usedFor.isEmpty ? "Unassigned" : email.usedFor)
                    if !email.provider.isEmpty { LabeledContent("Provider", value: email.provider) }
                    if !email.forwarding.isEmpty { LabeledContent("Forwarding", value: email.forwarding) }
                    if !email.accessMethod.isEmpty { LabeledContent("Access method", value: email.accessMethod) }
                    LinkedEmailUsageLabel(email: email, allSubscriptions: subscriptions)
                    if !email.notes.isEmpty { Text(email.notes.joined(separator: "\n")) }
                }
                .font(.subheadline).foregroundStyle(.secondary).padding(.bottom, PhoneBentoSpacing.item)
            }
        }
    }

    private func expandableRow(_ title: String, value: String? = nil, unit: String? = nil, expanded: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: PhoneBentoSpacing.item) {
                Text(title).frame(maxWidth: .infinity, alignment: .leading)
                if let value {
                    HStack(alignment: .firstTextBaseline, spacing: 0) {
                        Text(value).monospacedDigit()
                        if let unit { Text(unit).font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk) }
                    }
                }
                DisclosureStateChevron(isExpanded: expanded).font(.caption).foregroundStyle(.secondary)
            }
            .font(PhoneBentoStyle.rowTitle).frame(minHeight: 50).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityValue(expanded ? "Expanded" : "Collapsed")
    }

    private func money(_ amount: Double) -> String { DuoGlassReportStyle.amount(amount, currency: currency) }

    private func empty(_ title: LocalizedStringKey) -> some View {
        Text(title).font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
    }
}

private struct PhoneServiceChargeHistory: View {
    let sub: Subscription
    @Environment(AppState.self) private var appState
    @State private var records: [SearchRecord]?
    @State private var unavailable = false
    @State private var showsAll = false

    private struct Request: Hashable {
        let user: UUID?
        let revision: UInt64
    }

    var body: some View {
        let request = Request(user: appState.portfolioUserID, revision: appState.searchRevision)
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            if let records {
                if records.isEmpty { Text("No posted charges").foregroundStyle(.secondary) }
                ForEach(showsAll ? records[...] : records.prefix(4)) { record in
                    HStack {
                        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                            Text(record.title).font(PhoneBentoStyle.rowTitle)
                            if let date = record.date {
                                Text(date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(SearchText.money(record.amount ?? 0, currency: record.currency)).font(PhoneBentoStyle.rowTitle).monospacedDigit()
                    }
                }
                if records.count > 4 {
                    Button(showsAll ? "View less" : "View all") { showsAll.toggle() }.frame(maxWidth: .infinity, minHeight: 44)
                }
            } else if unavailable { Text("Charge history unavailable").foregroundStyle(.secondary) }
            else { ProgressView("Loading charges") }
        }
        .font(.subheadline)
        .task(id: request) {
            records = nil
            unavailable = false
            guard let user = request.user, let index = try? await appState.searchIndexInBackground(for: user) else {
                if !Task.isCancelled { unavailable = true }
                return
            }
            let root = "subscription:\(sub.id.uuidString)"
            let ids = [root] + sub.subServices.map { root + ":addon:" + $0.id }
            let posted = await Task.detached(priority: .utility) {
                var seen = Set<String>()
                return ids.flatMap { index.postedServiceCharges(serviceID: $0) }
                    .filter { seen.insert($0.id).inserted }
                    .sorted { ($0.date ?? .distantPast, $0.id) > ($1.date ?? .distantPast, $1.id) }
            }.value
            if !Task.isCancelled, user == appState.portfolioUserID { records = posted }
        }
    }
}
