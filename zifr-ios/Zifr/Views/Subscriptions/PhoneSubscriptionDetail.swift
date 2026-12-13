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
    var onBack: (() -> Void)? = nil

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @State private var openServiceID: String?
    @State private var openEmailID: String?
    @State private var selectedCycle: SubService.BillingCycle? = .monthly
    @State private var revealsPassword = false
    @State private var showsNewSubservice = false
    @State private var showsNewEmail = false
    @State private var subserviceDraft = SubService()
    @State private var emailDraft = LinkedEmail()
    @State private var isSavingAddition = false
    @State private var showsAdditionError = false

    private var canAddDetails: Bool { onEdit != nil }

    private func goBack() {
        if let onBack { onBack() } else { dismiss() }
    }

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
                if canAddDetails || (sub.showSubServicesTab && !sub.subServices.isEmpty) {
                    section("Supplemental services", hasRows: true) { supplementalServices }
                }
                section("Credentials") { credentials }
                if canAddDetails || sub.showLinkedEmailsTab {
                    section("Linked emails", hasRows: canAddDetails || !sub.linkedEmails.isEmpty) { linkedEmails }
                }
                section("Posted charges") { PhoneServiceChargeHistory(sub: sub) }
            }
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.top, PhoneBentoSpacing.item)
            .padding(.bottom, 104)
        }
        .scrollIndicators(.hidden)
        .environment(\.phoneMetricFill, PhoneBentoStyle.financialTile)
        .background { EntityReportBackdrop() }
        .foregroundStyle(.white)
        .accessibilityAction(.escape, goBack)
        .onChange(of: scenePhase) { _, phase in if phase != .active { revealsPassword = false } }
        .onChange(of: canAccessCredentials) { _, allowed in if !allowed { revealsPassword = false } }
        .onDisappear { revealsPassword = false }
        .serviceEditorHUD(isPresented: $showsNewSubservice) {
            SubServiceHUD(draft: $subserviceDraft, isNew: true, parentServiceName: name, companyId: sub.companyId,
                institutions: institutions, cards: cards, onSave: addSubservice,
                onCancel: { showsNewSubservice = false }, isSaving: isSavingAddition)
                .alert("Subservice not added", isPresented: $showsAdditionError) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("Your draft is still open. Try adding it again.")
                }
        }
        .serviceEditorHUD(isPresented: $showsNewEmail) {
            LinkedEmailHUD(draft: $emailDraft, isNew: true, parentServiceName: name, onSave: addEmail,
                onCancel: { showsNewEmail = false }, isSaving: isSavingAddition)
                .alert("Linked email not added", isPresented: $showsAdditionError) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("Your draft is still open. Try adding it again.")
                }
        }
    }

    private func addSubservice() {
        let item = subserviceDraft
        saveAddition {
            if !$0.subServices.contains(where: { $0.id == item.id }) {
                $0.subServices.append(item)
            }
            $0.showSubServicesTab = true
        } onSuccess: {
            showsNewSubservice = false
        }
    }

    private func addEmail() {
        let email = emailDraft
        saveAddition {
            if !$0.linkedEmails.contains(where: { $0.id == email.id }) {
                $0.linkedEmails.append(email)
            }
            $0.showLinkedEmailsTab = true
        } onSuccess: {
            showsNewEmail = false
        }
    }

    private func saveAddition(_ update: @escaping (inout Subscription) -> Void, onSuccess: @escaping () -> Void) {
        guard !isSavingAddition else { return }
        isSavingAddition = true
        Task {
            defer { isSavingAddition = false }
            guard canAddDetails, var current = appState.subscriptions.first(where: { $0.id == sub.id }) else {
                showsAdditionError = true
                return
            }
            update(&current)
            do {
                _ = try await vm.saveSubscriptionConfirmed(current, appState: appState)
                onSuccess()
            } catch {
                showsAdditionError = true
            }
        }
    }

    private var header: some View {
        PhoneDetailHeader(backLabel: "Back to Services", editLabel: "Edit service",
                          onBack: goBack, onEdit: onEdit,
                          logoWebsite: sub.website ?? "", logoInitial: String(name.prefix(1)).uppercased()) {
            Text(name)
        } subtitle: {
            Text(sub.resolvedServiceType.title)
        }
    }

    private var billing: some View {
        let normalized = SubscriptionRenewalScheduler.normalized(sub)
        let ledger = SubscriptionReceiptSummary(subscriptions: [normalized], institutions: institutions, cards: cards)
        let baseCycle = SubService.BillingCycle(rawValue: sub.billingCycle) ?? .monthly
        let cycles = SubService.BillingCycle.allCases.filter { cycle in ledger.charges.contains { $0.cycle == cycle } }
        let mixed = cycles.count > 1
        let cycle = mixed ? selectedCycle : (cycles.first ?? baseCycle)
        let visible = ledger.charges.filter { cycle == nil || $0.cycle == cycle }
        let value = cycle.map { ledger.total($0, currency: currency) } ?? ledger.annualTotal(currency: currency) / 12
        let title = cycle.map { $0 == .monthly ? "Monthly total" : "Yearly total" } ?? "Monthly equivalent"
        return VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text(title).font(PhoneBentoStyle.metricCaption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                Text(money(value)).font(PhoneBentoStyle.primaryAmount).monospacedDigit()
                    .minimumScaleFactor(0.65).lineLimit(1).frame(maxWidth: .infinity)
                if cycle == nil {
                    billingNote("\(money(ledger.total(.monthly, currency: currency)))/mo + \(money(ledger.total(.yearly, currency: currency)))/yr")
                } else if !sub.subServices.isEmpty, !visible.isEmpty {
                    let base = visible.filter { $0.addonID == nil }
                    let extras = visible.filter { $0.addonID != nil }
                    let parts = [base.isEmpty ? nil : "Base plan \(money(base[0].amount))",
                                 extras.isEmpty ? nil : "Supplemental \(money(extras.reduce(0) { $0 + $1.amount }))"]
                    billingNote(parts.compactMap { $0 }.joined(separator: " · "))
                }
                if sub.status != "Active" || sub.isFree {
                    Text([sub.status != "Active" ? sub.status : "", sub.isFree ? "Free plan" : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            .padding(PhoneBentoSpacing.tileInset)
            .modifier(PhoneReportTileSurface(selected: nil, cornerRadius: 13))
            .accessibilityElement(children: .combine)
            if mixed {
                Text("Billing cycle").font(PhoneBentoStyle.metricCaption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                PhoneReportPillPicker(options: [nil, .monthly, .yearly], selection: $selectedCycle) { option in
                    Text(option?.rawValue ?? "All")
                }
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text("Renews on").font(PhoneBentoStyle.metricCaption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    ForEach(cycles.filter { cycle == nil || cycle == $0 }, id: \.self) { period in
                        let date = renewalText(visible.filter { $0.cycle == period }, base: normalized)
                        if cycle == nil { LabeledContent(period.rawValue, value: date) }
                        else { Text(date) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(PhoneBentoSpacing.tileInset)
                .modifier(PhoneReportTileSurface(selected: nil, cornerRadius: 13))
            } else {
                columns {
                    PhoneFinanceMetricTile("Renews on", value: renewalText(visible, base: normalized))
                    PhoneFinanceMetricTile("Billing cycle", value: (cycle ?? baseCycle).rawValue)
                }
            }
            let sources = paymentRows(visible, showCycle: cycle == nil)
            ForEach(sources, id: \.self) { row in paidFrom(row) }
        }
        .padding(PhoneBentoSpacing.panelInset)
        .background { PhoneReportSectionGlass() }
    }

    private func billingNote(_ text: String) -> some View {
        Text(text).font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
            .multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    private func renewalText(_ charges: [SubscriptionReceiptSummary.Charge], base: Subscription) -> String {
        let baseDate = base.nextRenewalAt?.formatted(date: .abbreviated, time: .omitted) ?? base.nextRenewal
        if charges.isEmpty { return baseDate.flatMap { $0.isEmpty ? nil : $0 } ?? "—" }
        var seen = Set<String>()
        return charges.map { charge in
            charge.renewal?.formatted(date: .abbreviated, time: .omitted) ?? (charge.addonID == nil ? baseDate : nil) ?? "—"
        }.filter { seen.insert($0).inserted }.joined(separator: " · ")
    }

    private struct PaymentRow: Hashable {
        let cycle: SubService.BillingCycle?
        let label: String
        let destination: UUID?
        let autopay: Bool
    }

    private func paymentRows(_ charges: [SubscriptionReceiptSummary.Charge], showCycle: Bool) -> [PaymentRow] {
        func row(_ addon: SubService?, cycle: SubService.BillingCycle?) -> PaymentRow {
            let source = PaymentSourceResolver.display(paymentMethod: addon.map(\.paymentMethod) ?? sub.paymentMethod,
                paymentMethodId: addon == nil ? sub.paymentMethodId : addon?.paymentMethodId,
                plaidAccountId: addon == nil ? sub.plaidAccountId : nil, institutions: institutions, cards: cards)
            let label = source.map { $0.bank == "Paid From" ? $0.account : "\($0.bank) · \($0.account)" } ?? "—"
            return PaymentRow(cycle: showCycle ? cycle : nil, label: label, destination: source?.modelId,
                              autopay: addon.map { $0.autoPay == .auto } ?? sub.isAutoRenew)
        }
        if charges.isEmpty { return [row(nil, cycle: nil)] }
        var seen = Set<PaymentRow>()
        return charges.map { charge in
            row(charge.addonID.flatMap { id in sub.subServices.first { $0.id == id } }, cycle: charge.cycle)
        }.filter { seen.insert($0).inserted }
    }

    @ViewBuilder private func paidFrom(_ row: PaymentRow) -> some View {
        let content = columns {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text(row.cycle.map { "Paid from · \($0.rawValue)" } ?? "Paid from").font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                Text(row.label).font(.subheadline)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: PhoneBentoSpacing.label) {
                Text(row.autopay ? "Autopay on" : "Autopay off").font(.caption)
                if row.destination != nil { Image(systemName: "chevron.forward").font(.caption).accessibilityHidden(true) }
            }
            .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        if let id = row.destination {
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
                .background { PhoneReportSectionGlass() }
        }
    }

    @ViewBuilder private var supplementalServices: some View {
        if sub.subServices.isEmpty && !canAddDetails { empty("No supplemental services") }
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
        if canAddDetails {
            if !sub.subServices.isEmpty { Divider() }
            addDetailButton("Add subservice", identifier: "services.detail.add-subservice") {
                revealsPassword = false
                subserviceDraft = SubService()
                showsNewSubservice = true
            }
        }
    }

    @ViewBuilder private var linkedEmails: some View {
        if sub.linkedEmails.isEmpty && !canAddDetails { empty("No linked emails") }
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
        if canAddDetails {
            if !sub.linkedEmails.isEmpty { Divider() }
            addDetailButton("Add linked email", identifier: "services.detail.add-linked-email") {
                revealsPassword = false
                emailDraft = LinkedEmail()
                showsNewEmail = true
            }
        }
    }

    private func addDetailButton(_ title: LocalizedStringKey, identifier: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: "plus")
                .font(PhoneBentoStyle.rowTitle)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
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
            .font(PhoneBentoStyle.rowTitle).frame(minHeight: 52).contentShape(Rectangle())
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
                    if record.id != records.first?.id { Divider() }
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
                    .frame(minHeight: 44)
                }
                if records.count > 4 {
                    Button(showsAll ? "View less" : "View all") { showsAll.toggle() }.frame(maxWidth: .infinity, minHeight: 44)
                }
            } else if unavailable { Text("Charge history unavailable").foregroundStyle(.secondary) }
            else { MiloomLoadingIndicator("Loading charges") }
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
