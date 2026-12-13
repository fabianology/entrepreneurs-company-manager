import SwiftUI

// MARK: - Edit Subscription Sheet

struct EditSubscriptionSheet: View {
    @State var sub: Subscription
    let institutions: [Institution]
    let cards: [FinancialCard]
    @Bindable var vm: AppViewModel
    let isNew: Bool
    var onSave: (() -> Void)? = nil

    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var initialPhoneDraft: Subscription?
    private var phoneEditor: Bool { !isNew && layout.usesV3Appearance }
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var resourceCredentialStatus = "checking"
    @State private var isSaving = false
    @State private var saveError: String?
    @State private var showDelete = false
    @State private var showShareSheet = false

    private var allSubscriptions: [Subscription] { appState.subscriptions }

    private var isViewer: Bool {
        guard let actorID = appState.portfolioUserID else { return true }
        if sub.userId == actorID { return false }
        return !AppViewModel.shareAllowsEdit(
            appState.resourceShares, actorID: actorID, companyID: sub.companyId,
            resourceType: "subscription", resourceID: sub.id
        )
    }

    private var canManageSharing: Bool {
        guard let actorID = appState.portfolioUserID else { return false }
        return sub.userId == actorID || appState.resourceShares.contains {
            $0.userId == actorID && $0.resourceType == "company"
                && $0.resourceId == sub.companyId && $0.role == "Admin"
        }
    }

    private var canAccessCredentials: Bool {
        guard let currentUserId = appState.portfolioUserID else { return false }
        return sub.userId == currentUserId &&
            (isNew || resourceCredentialStatus == "not_ready" || resourceCredentialStatus == "legacy")
    }

    @State private var showDeleteConfirm = false
    @State private var showPassword = false
    @State private var showSecurity = false

    // Sub-service HUD state — lifted here to avoid nested-sheet dismissal bug
    @State private var showSubServiceHUD = false
    @State private var subDraft = SubService()
    @State private var subDraftID: String? = nil

    // Linked email HUD state — also lifted to NavigationStack level
    @State private var showEmailHUD = false
    @State private var emailDraft = LinkedEmail()
    @State private var emailDraftIndex: Int? = nil


    @State private var showPaymentPicker = false

    // Removed user preference for form density

    struct Snapshot: Equatable {
        var name, website, pricingModel, serviceType, status, billingCycle, nextRenewal, paymentMethod, renew, loginId, password, twoFactorAuth, recoveryMethod, notes: String
        var cost: Double
        var showSubServicesTab: Bool
        var showLinkedEmailsTab: Bool
    }

    @State private var snapshot: Snapshot?

    private var currentSnapshot: Snapshot {
        Snapshot(
            name: sub.name, website: sub.website ?? "", pricingModel: sub.pricingModel ?? "", serviceType: sub.serviceType.rawValue, status: sub.status ?? "",
            billingCycle: sub.billingCycle ?? "", nextRenewal: sub.nextRenewal ?? "", paymentMethod: sub.paymentMethod ?? "",
            renew: sub.renew, loginId: sub.loginId ?? "", password: sub.password ?? "",
            twoFactorAuth: sub.twoFactorAuth ?? "", recoveryMethod: sub.recoveryMethod ?? "", notes: sub.notes ?? "",
            cost: sub.cost, showSubServicesTab: sub.showSubServicesTab, showLinkedEmailsTab: sub.showLinkedEmailsTab
        )
    }

    private var isDirty: Bool {
        if phoneEditor { return initialPhoneDraft.map { $0 != sub } ?? false }
        guard let snap = snapshot else { return isNew && !sub.name.isEmpty }
        return snap != currentSnapshot
    }

    // Flat list of payable accounts from all passed institutions
    private var payableAccounts: [InstitutionAccount] {
        institutions.flatMap { $0.accounts }
    }

    // Derived binding: "Auto" / "Manual" → Bool Toggle
    private var autoPayBinding: Binding<Bool> {
        Binding(
            get: { sub.renew == "Auto" },
            set: { sub.renew = $0 ? "Auto" : "Manual" }
        )
    }

    private var serviceTypeBinding: Binding<String> {
        Binding(
            get: { sub.serviceType.rawValue },
            set: { sub.serviceType = RecurringServiceType(rawValue: $0) ?? .automatic }
        )
    }

    private func serviceTypePickerTitle(_ value: String) -> String {
        value == RecurringServiceType.subscription.rawValue ? "Subs" : value.capitalized
    }

    private let twoFAOptions = ["None", "Authenticator", "SMS", "Email", "Hardware Key", "Backup Codes"]

    // Ordinal formatter: 1 → "1st", 15 → "15th", etc.
    private let ordinalFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .ordinal
        return f
    }()

    private func ordinal(_ n: Int) -> String {
        ordinalFormatter.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    // Binding: Int day (1–31) ↔ String stored in nextRenewal
    private var dayBinding: Binding<Int> {
        Binding(
            get: { Int(sub.nextRenewal ?? "") ?? 1 },
            set: {
                sub.nextRenewal = "\($0)"
                sub.nextRenewalAt = SubscriptionRenewalScheduler.nextDueDate(monthlyDay: $0)
            }
        )
    }

    // Binding: Date ↔ "MMM d" string stored in nextRenewal (yearly)
    private var renewalDateBinding: Binding<Date> {
        let df = DateFormatter()
        df.dateFormat = "MMM d, yyyy"
        return Binding(
            get: {
                if let nextRenewalAt = sub.nextRenewalAt { return nextRenewalAt }
                let parsed = df.date(from: sub.nextRenewal ?? "") ?? Date()
                let currentYear = Calendar.current.component(.year, from: Date())
                var comps = Calendar.current.dateComponents([.month, .day, .hour, .minute], from: parsed)
                comps.year = currentYear
                return Calendar.current.date(from: comps) ?? Date()
            },
            set: {
                let nextDue = SubscriptionRenewalScheduler.nextDueDate(from: $0, cycle: .yearly)
                sub.nextRenewalAt = nextDue
                sub.nextRenewal = SubscriptionRenewalScheduler.yearlyDisplayDate(nextDue)
            }
        )
    }






    private var costCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("COST")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.45))
            HStack(spacing: 4) {
                Text("$")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.5))
                DoubleField(placeholder: "0.00", value: Binding(
                    get: { sub.cost },
                    set: { (val: Double) in sub.cost = val }
                ))
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 44)
            .background(Color(hex: "#2C2C2E"))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.06), lineWidth: 1))
        }
    }

    private var autoPayCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("AUTO PAY")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.45))
            HStack {
                Text(autoPayBinding.wrappedValue ? "Enabled" : "Manual")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Color.white)
                Spacer()
                Toggle("", isOn: autoPayBinding)
                    .labelsHidden()
                    .tint(.green)
                    .scaleEffect(0.8)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(Color(hex: "#2C2C2E"))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.06), lineWidth: 1))
        }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("STATUS")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.45))
            HStack {
                StatusDot(isGreen: sub.status == "Active")
                Text(sub.status == "Active" ? "Active" : "Paused")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                Spacer()
                Toggle("", isOn: Binding(
                    get: { sub.status == "Active" },
                    set: { sub.status = $0 ? "Active" : "Paused" }
                ))
                .labelsHidden()
                .tint(.green)
                .scaleEffect(0.8)
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .frame(height: 44)
            .background(Color(hex: "#2C2C2E"))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.06), lineWidth: 1))
        }
    }

    private var billingCycleBinding: Binding<String> {
        Binding(
            get: { sub.billingCycle },
            set: { (newCycle: String) in
                if newCycle != sub.billingCycle {
                    if newCycle == "Monthly" {
                        sub.nextRenewal = "1"
                        sub.nextRenewalAt = SubscriptionRenewalScheduler.nextDueDate(monthlyDay: 1)
                    } else {
                        let nextDue = SubscriptionRenewalScheduler.nextDueDate(from: Date(), cycle: .yearly)
                        sub.nextRenewalAt = nextDue
                        sub.nextRenewal = SubscriptionRenewalScheduler.yearlyDisplayDate(nextDue)
                    }
                }
                sub.billingCycle = newCycle
            }
        )
    }

    private var billingCycleCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("BILLING CYCLE")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.45))
            CustomSegmentedControl(options: ["Monthly", "Yearly"], selection: billingCycleBinding)
        }
    }

    @ViewBuilder
    private var renewalCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("RENEWS ON")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.45))
            if sub.billingCycle == "Monthly" {
                Picker("", selection: dayBinding) {
                    ForEach(1...31, id: \.self) { day in
                        Text(ordinal(day)).tag(day)
                }
                }
                .labelsHidden()
                .padding(.leading, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 44)
                .background(Color(hex: "#2C2C2E"))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.06), lineWidth: 1))
            } else {
                DatePicker("", selection: renewalDateBinding, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
                    .padding(.leading, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(height: 44)
                    .background(Color(hex: "#2C2C2E"))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.06), lineWidth: 1))
            }
        }
    }

    private var paidFromCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("PAID FROM")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.45))

            Button {
                showPaymentPicker = true
            } label: {
                HStack {
                    Text((sub.paymentMethod ?? "").isEmpty ? "N/A" : paymentMethodWithInstitution)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle((sub.paymentMethod ?? "").isEmpty ? Color.white.opacity(0.4) : .white)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.3))
                }
                .padding(.horizontal, 16)
                .frame(height: 44)
                .background(Color(hex: "#2C2C2E"))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.06), lineWidth: 1))
            }
            .buttonStyle(.borderless)
        }
    }

    private var credentialFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ZifrAutocompleteField(
                    label: "LOGIN ID",
                    placeholder: "username or email",
                    text: Binding(get: { sub.loginId ?? "" }, set: { sub.loginId = $0 }),
                    keyboardType: .emailAddress,
                    textContentType: .username,
                    suggestions: allSubscriptions.compactMap { $0.loginId }.filter { !$0.isEmpty } + institutions.compactMap { $0.username }.filter { !$0.isEmpty } + institutions.compactMap { $0.email }.filter { !$0.isEmpty }
                )

                ZStack(alignment: .bottomTrailing) {
                    ZifrField(
                        label: "PASSWORD",
                        placeholder: "••••••••",
                        text: Binding(get: { SecurityService.editableValue(sub.password) }, set: { sub.password = $0 }),
                        isSecure: !showPassword,
                        textContentType: .password
                    )
                    .textInputAutocapitalization(.never)

                    SecretVisibilityToggle(isVisible: $showPassword)
                        .padding(.bottom, 2)
                }
                if SecurityService.isLockedValue(sub.password) {
                    Image(systemName: "lock.trianglebadge.exclamationmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.gray)
                        .accessibilityLabel("Password locked on this device")
                }
            }

            DynamicLoginLabelView(loginId: sub.loginId ?? "", ignoreSubscriptionId: sub.id.uuidString)
        }
    }

    private var phoneContent: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
            SharedItemOverrideBanner(resourceId: sub.id, defaultCompanyId: sub.companyId)
            HStack(spacing: PhoneBentoSpacing.item) {
                FaviconImage(website: sub.website ?? "", size: 36, fallbackInitial: String(sub.name.prefix(1)).uppercased())
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text(sub.name.isEmpty ? "Unnamed service" : sub.name).font(PhoneBentoStyle.detailTitle)
                    Text(sub.resolvedServiceType.title).font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
            }
            PhoneReviewPanel(title: Text("Service details")) {
                PhoneReviewField("Service name") {
                    TextField("Service name", text: $sub.name).accessibilityIdentifier("service.edit.name")
                }
                PhoneReviewField("Website") {
                    TextField("Website address", text: Binding(get: { sub.website ?? "" }, set: { sub.website = $0 }))
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                phoneColumns {
                    phoneMenu("Pricing", values: ["paid", "free"], selection: $sub.pricingModel)
                        .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
                    phoneMenu("Service type", values: RecurringServiceType.allCases.map(\.rawValue), selection: serviceTypeBinding)
                }
            }
            .disabled(isViewer)
            ResourceCredentialAccessCard(resourceType: "subscription", resourceID: sub.id, ownerUserID: sub.userId,
                                         usesPhonePanel: true, onStatusChange: { resourceCredentialStatus = $0 })
            if canAccessCredentials {
                PhoneReviewPanel(title: Text("Credentials")) { credentialFields }.disabled(isViewer)
            } else if resourceCredentialStatus == "unavailable" || resourceCredentialStatus == "not_ready" {
                PhoneReviewPanel(title: Text("Credentials")) { ownerOnlyCredentialNotice }
            }
            Group {
                if !sub.isFree { phoneBilling }
                PhoneReviewPanel(title: Text("Supplemental services")) {
                    ForEach(sub.subServices) { item in
                        Button {
                            subDraft = item
                            subDraftID = item.id
                            showSubServiceHUD = true
                        } label: {
                            HStack {
                                Text(item.name.isEmpty ? "Unnamed service" : item.name)
                                Spacer()
                                Text(DuoGlassReportStyle.amount(item.cost, currency: DuoGlassReportStyle.currency(sub.currency)))
                                    + Text(item.billingCycle == .monthly ? "/mo" : "/yr").font(.caption)
                                Image(systemName: "chevron.forward").font(.caption)
                            }.frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .contextMenu {
                            Button("Delete supplemental service", role: .destructive) {
                                sub.subServices.removeAll { $0.id == item.id }
                            }
                        }
                        Divider()
                    }
                    Button { subDraft = SubService(); subDraftID = nil; showSubServiceHUD = true } label: {
                        Label("Add supplemental service", systemImage: "plus").frame(minHeight: 44)
                    }
                }
                PhoneReviewPanel(title: Text("Security & recovery")) {
                    phoneMenu("Two-factor authentication", values: twoFAOptions, selection: $sub.twoFactorAuth)
                    PhoneReviewField("Recovery method") {
                        TextField("Phone or email", text: Binding(get: { sub.recoveryMethod ?? "" }, set: { sub.recoveryMethod = $0 }))
                            .autocorrectionDisabled()
                    }
                }
                PhoneReviewPanel(title: Text("Linked emails")) {
                    ForEach(Array(sub.linkedEmails.enumerated()), id: \.element.id) { index, email in
                        Button {
                            emailDraft = email; emailDraftIndex = index; showEmailHUD = true
                        } label: {
                            HStack { Text(email.email); Spacer(); Image(systemName: "chevron.forward").font(.caption) }
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .contextMenu {
                            Button("Delete linked email", role: .destructive) { sub.linkedEmails.removeAll { $0.id == email.id } }
                        }
                        Divider()
                    }
                    Button { emailDraft = LinkedEmail(); emailDraftIndex = nil; showEmailHUD = true } label: {
                        Label("Add linked email", systemImage: "plus").frame(minHeight: 44)
                    }
                }
                PhoneReviewPanel(title: Text("Purpose & notes")) {
                    PhoneReviewField {
                        TextField("Add a note", text: Binding(get: { sub.notes ?? "" }, set: { sub.notes = $0 }), axis: .vertical)
                            .lineLimit(2...6)
                    }
                }
            }.disabled(isViewer)
            ResourceConnectionsSection(reference: ResourceReference(kind: .subscription, resourceId: sub.id), phoneDisclosure: true)
            Group {
                if canManageSharing {
                    PhoneReviewPanel(title: Text("Sharing")) {
                        Button { showShareSheet = true } label: {
                            Label("Share service", systemImage: "person.crop.circle.badge.plus").frame(minHeight: 44)
                        }
                    }
                }
                Button(role: .destructive) { showDeleteConfirm = true } label: {
                    Label("Delete \(sub.name.isEmpty ? "service" : sub.name)", systemImage: "trash")
                        .font(PhoneBentoStyle.rowTitle).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(PhoneBentoStyle.red, in: RoundedRectangle(cornerRadius: 13))
                }.buttonStyle(.plain)
                .confirmationDialog("Delete \"\(sub.name.isEmpty ? "this service" : sub.name)\"?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                    Button("Delete Service", role: .destructive) { vm.deleteSub(sub, appState: appState); dismiss() }
                    Button("Cancel", role: .cancel) {}
                } message: { Text("This will permanently delete this service and all associated data. This action cannot be undone.") }
            }.disabled(isViewer)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
        .padding(.vertical, PhoneBentoSpacing.section)
    }

    private var phoneColumns: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: PhoneBentoSpacing.item))
            : AnyLayout(HStackLayout(alignment: .top, spacing: PhoneBentoSpacing.item))
    }

    private func phoneMenu(_ title: LocalizedStringKey, values: [String], selection: Binding<String>) -> some View {
        PhoneReviewField(title) {
            Picker(title, selection: selection) {
                ForEach(values, id: \.self) { Text($0.prefix(1).uppercased() + String($0.dropFirst())).tag($0) }
            }.labelsHidden().pickerStyle(.menu).tint(.white)
        }
    }

    private var phoneBilling: some View {
        PhoneReviewPanel(title: Text("Billing & renewal")) {
            phoneColumns {
                PhoneReviewField("Base plan cost") {
                    HStack(spacing: 4) {
                        Text(DuoGlassReportStyle.currency(sub.currency)).font(.caption).foregroundStyle(.secondary)
                        DoubleField(placeholder: "0.00", value: $sub.cost).accessibilityIdentifier("service.edit.cost")
                    }
                }
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text("Autopay").font(.footnote).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    Toggle("Autopay", isOn: autoPayBinding).labelsHidden().tint(.zifrBG)
                        .accessibilityIdentifier("service.edit.autopay")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
            Text("Billing cycle").font(.footnote).foregroundStyle(PhoneBentoStyle.secondaryInk)
            PhoneReportPillPicker(options: ["Monthly", "Yearly"], selection: billingCycleBinding) { Text($0) }
            phoneColumns {
                PhoneReviewField("Renews on") {
                    if sub.billingCycle == "Monthly" {
                        Picker("Renews on", selection: dayBinding) {
                            ForEach(1...31, id: \.self) { Text(ordinal($0)).tag($0) }
                        }.labelsHidden().tint(.white)
                    } else {
                        DatePicker("Renews on", selection: renewalDateBinding, displayedComponents: .date)
                            .labelsHidden().datePickerStyle(.compact)
                    }
                }
                phoneMenu("Status", values: ["Active", "Paused"], selection: $sub.status)
            }
            PhoneReviewField("Paid from") {
                Button { showPaymentPicker = true } label: {
                    HStack { Text(paymentMethodWithInstitution.isEmpty ? "Select account or card" : paymentMethodWithInstitution); Spacer(); Image(systemName: "chevron.forward").font(.caption) }
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var legacyContent: some View {
        VStack(spacing: 20) {
            SharedItemOverrideBanner(resourceId: sub.id, defaultCompanyId: sub.companyId)

            if !isNew {
                ResourceConnectionsSection(
                    reference: ResourceReference(kind: .subscription, resourceId: sub.id)
                )
                ResourceCredentialAccessCard(
                    resourceType: "subscription", resourceID: sub.id,
                    ownerUserID: sub.userId,
                    onStatusChange: { resourceCredentialStatus = $0 }
                )
            }

            Group {
                // MARK: – Identity & Service Details Card
                ZifrSheetCard(title: "SERVICE DETAILS", icon: "lock.shield") {
                    VStack(spacing: 16) {
                        HStack(alignment: .top, spacing: 12) {
                            CompactPickerField(
                                title: "PRICING",
                                options: ["paid", "free"],
                                selection: Binding(get: { sub.pricingModel }, set: { sub.pricingModel = $0 })
                            )

                            CompactPickerField(
                                title: "SERVICE TYPE",
                                options: RecurringServiceType.allCases.map(\.rawValue),
                                selection: serviceTypeBinding,
                                displayName: serviceTypePickerTitle
                            )
                        }

                        HStack(spacing: 12) {
                            ZifrField(
                                label: "SERVICE NAME",
                                placeholder: "e.g. Shopify",
                                text: Binding(get: { sub.name }, set: { sub.name = $0 })
                            )
                            ZifrField(
                                label: "WEBSITE",
                                placeholder: "shopify.com",
                                text: Binding(get: { sub.website ?? "" }, set: { sub.website = $0 }),
                                keyboardType: .URL,
                                textContentType: .URL
                            )
                            .textInputAutocapitalization(.never)
                        }

                        if canAccessCredentials {
                            credentialFields
                        } else {
                            ownerOnlyCredentialNotice
                        }
                    }
                }

                // MARK: – Billing (Paid only)
                if !sub.isFree {
                    ZifrSheetCard(title: "BILLING & RENEWAL", icon: "creditcard") {
                        VStack(spacing: 16) {
                            HStack(spacing: 12) {
                                costCard
                                autoPayCard
                            }
                            billingCycleCard
                            HStack(spacing: 12) {
                                renewalCard
                                statusCard
                            }
                            paidFromCard
                        }
                    }
                }

                // MARK: – Notes
                ZifrSheetCard(title: "PURPOSE & NOTES", icon: "note.text") {
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("e.g. Design tool used by marketing...",
                                  text: Binding(get: { sub.notes ?? "" }, set: { sub.notes = $0 }),
                                  axis: .vertical)
                            .lineLimit(3...6)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(14)
                            .background(Color(hex: "#2C2C2E"))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                    }
                }

                // MARK: – Security & Recovery
                ZifrSheetCard(title: "SECURITY & RECOVERY", icon: "shield.lefthalf.filled") {
                    HStack(spacing: 12) {
                        // 2FA Picker card
                        VStack(alignment: .leading, spacing: 4) {
                            Text("2FA")
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(Color.white.opacity(0.45))
                            Picker("", selection: Binding(get: { sub.twoFactorAuth }, set: { sub.twoFactorAuth = $0 })) {
                                ForEach(twoFAOptions, id: \.self) { opt in
                                    Text(opt).tag(opt)
                                }
                            }
                            .labelsHidden()
                            .padding(.leading, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: 44)
                            .background(Color(hex: "#2C2C2E"))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                        }

                        // Recovery TextField card
                        ZifrField(
                            label: "RECOVERY",
                            placeholder: "Phone, email…",
                            text: Binding(get: { sub.recoveryMethod ?? "" }, set: { sub.recoveryMethod = $0 })
                        )
                        .autocorrectionDisabled()
                    }
                }

                // MARK: – Supplemental Services
                SubServicesSection(
                    sub: $sub,
                    onAdd: {
                        subDraft = SubService()
                        subDraftID = nil
                        showSubServiceHUD = true
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    },
                    onEdit: { service in
                        subDraft = service
                        subDraftID = service.id
                        showSubServiceHUD = true
                    }
                )

                // MARK: – Linked Emails
                LinkedEmailsSection(
                    sub: sub,
                    onAdd: {
                        emailDraft = LinkedEmail()
                        emailDraftIndex = nil
                        showEmailHUD = true
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    },
                    onEdit: { idx, email in
                        emailDraft = email
                        emailDraftIndex = idx
                        showEmailHUD = true
                    }
                )

                // MARK: – Actions
                if !isNew {
                    if canManageSharing {
                        ZifrSheetCard(title: "ACTIONS", icon: "slider.horizontal.3") {
                            VStack(spacing: 12) {
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    showShareSheet = true
                                } label: {
                                    VStack(spacing: 4) {
                                        HStack(spacing: 6) {
                                            Image(systemName: "person.crop.circle.badge.plus")
                                            Text("Share Service")
                                        }
                                        .font(.system(size: 13, weight: .semibold))
                                        Text("Generate a share link for collaborators")
                                            .font(.system(size: 10, weight: .regular))
                                            .foregroundStyle(Color.white.opacity(0.6))
                                    }
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                }
                                .buttonStyle(MiloomSecondaryButtonStyle())
                            }
                        }
                    }

                    // ── Unencapsulated Bottom Delete Button ─────
                    Button(role: .destructive) {
                        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                        showDeleteConfirm = true
                    } label: {
                        HStack {
                            Spacer()
                            Image(systemName: "trash")
                            Text("Delete \(sub.name.isEmpty ? "Service" : sub.name)")
                            Spacer()
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.red)
                        .padding(.vertical, 14)
                        .background(Color.white.opacity(0.05))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .confirmationDialog(
                        "Delete \"\(sub.name.isEmpty ? "this service" : sub.name)\"?",
                        isPresented: $showDeleteConfirm,
                        titleVisibility: .visible
                    ) {
                        Button("Delete Service", role: .destructive) {
                            vm.deleteSub(sub, appState: appState)
                            dismiss()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("This will permanently delete this service and all associated data. This action cannot be undone.")
                    }
                }
            } // End Group
            .disabled(isViewer)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 40)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if phoneEditor { phoneContent } else { legacyContent }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(phoneEditor ? .hidden : .automatic)
            .background {
                if phoneEditor { PhoneReportLightLeak().ignoresSafeArea() }
                else { Color(hex: "#1C1C1E") }
            }
            .disabled(isSaving)
            .onAppear {
                if phoneEditor, initialPhoneDraft != nil { return }
                if phoneEditor, let date = sub.nextRenewalAt, (sub.nextRenewal ?? "").isEmpty {
                    sub.nextRenewal = sub.billingCycle == "Monthly" ? String(Calendar.current.component(.day, from: date))
                        : SubscriptionRenewalScheduler.yearlyDisplayDate(date)
                }
                if (sub.nextRenewal ?? "").isEmpty {
                    if sub.billingCycle == "Monthly" {
                        sub.nextRenewal = "1"
                    } else {
                        let df = DateFormatter()
                        df.dateFormat = "MMM d"
                        sub.nextRenewal = df.string(from: Date())
                    }
                }
                if phoneEditor { initialPhoneDraft = sub }
                snapshot = currentSnapshot
                if sub.twoFactorAuth != "None" || !(sub.recoveryMethod ?? "").isEmpty {
                    showSecurity = true
                }
            }
            .navigationTitle(sub.name.isEmpty ? "New Service" : sub.name)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $showPaymentPicker) {
                PaymentMethodPickerView(
                    currentMethod: sub.paymentMethod ?? "",
                    currentMethodId: sub.paymentMethodId,
                    companyId: sub.companyId,
                    institutions: institutions,
                    cards: cards,
                    sourceName: sub.name,
                    onSelect: { id, name in
                        sub.paymentMethodId = id
                        sub.paymentMethod = name
                    }
                )
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(phoneEditor ? "Edit Service" : (sub.name.isEmpty ? "New Service" : sub.name))
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(phoneEditor ? Color.white : Color(hex: "#C1AA78"))
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        // Cancel discards this value-type draft without a DELETE.
                        dismiss()
                    }
                    .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if !isViewer {
                        if phoneEditor {
                            let valid = isDirty && !sub.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            Button(action: saveService) {
                                Text(isSaving ? "Saving…" : "Save")
                                    .font(PhoneBentoStyle.rowTitle).foregroundStyle(.white)
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                    .background(valid ? Color.zifrBG : Color.white.opacity(0.10), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(!valid || isSaving)
                        } else {
                            Button(isSaving ? "Saving…" : "Save", action: saveService)
                                .fontWeight(.semibold)
                                .tint(isDirty ? .green : nil)
                                .disabled(isSaving || sub.name.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                    }
                }
            }
            .interactiveDismissDisabled(isNew || isSaving)
            .alert("Service Not Saved", isPresented: Binding(
                get: { saveError != nil }, set: { if !$0 { saveError = nil } }
            )) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
            .sheet(isPresented: $showShareSheet) {
                ShareEntitySheet(resourceId: sub.id, resourceType: "subscription", resourceTitle: sub.name.isEmpty ? "Subscription" : sub.name)
            }
        }
        .serviceEditorHUD(isPresented: $showSubServiceHUD, centersInEditor: true) {
            SubServiceHUD(
                draft: $subDraft,
                isNew: subDraftID == nil,
                parentServiceName: sub.name,
                companyId: sub.companyId,
                institutions: institutions,
                cards: cards,
                onSave: {
                    var services = sub.subServices
                    if let subDraftID {
                        guard let idx = services.firstIndex(where: { $0.id == subDraftID }) else {
                            showSubServiceHUD = false
                            return
                        }
                        services[idx] = subDraft
                    } else {
                        services.append(subDraft)
                    }
                    sub.subServices = services
                    showSubServiceHUD = false
                },
                onCancel: { showSubServiceHUD = false },
                onDelete: {
                    if let subDraftID {
                        sub.subServices.removeAll { $0.id == subDraftID }
                    }
                    showSubServiceHUD = false
                }
            )
        }
        .serviceEditorHUD(isPresented: $showEmailHUD, centersInEditor: true) {
            LinkedEmailHUD(
                draft: $emailDraft,
                isNew: emailDraftIndex == nil,
                parentServiceName: sub.name,
                onSave: {
                    var emails = sub.linkedEmails
                    if let idx = emailDraftIndex {
                        emails[idx] = emailDraft
                    } else {
                        emails.append(emailDraft)
                    }
                    sub.linkedEmails = emails
                    showEmailHUD = false
                },
                onCancel: { showEmailHUD = false },
                onDelete: {
                    if let idx = emailDraftIndex { sub.linkedEmails.remove(at: idx) }
                    showEmailHUD = false
                }
            )
        }
    }

    private func saveService() {
        guard !isSaving else { return }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            do {
                sub = try await vm.saveSubscriptionConfirmed(sub, appState: appState)
                onSave?()
                dismiss()
            } catch {
                saveError = ResourceSaveFailure.message(for: error, resource: "service")
            }
        }
    }

    private var ownerOnlyCredentialNotice: some View {
        Label {
            Text("Use Secure Credentials above when available. Access is specific to this resource and device.")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.6))
        } icon: {
            Image(systemName: "lock.shield")
                .foregroundStyle(Color(hex: "#C1AA78"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var paymentMethodWithInstitution: String {
        guard let source = PaymentSourceResolver.display(
            paymentMethod: sub.paymentMethod,
            paymentMethodId: sub.paymentMethodId,
            plaidAccountId: sub.plaidAccountId,
            institutions: appState.institutions,
            cards: appState.cards
        ) else { return "" }
        return "\(source.bank) · \(source.account)"
    }
}

// MARK: – Supplemental Services Section

struct SubServicesSection: View {
    @Binding var sub: Subscription
    let onAdd: () -> Void
    let onEdit: (SubService) -> Void

    var body: some View {
        ZifrSheetCard(
            title: "SUB-SERVICES",
            icon: "square.grid.3x3.fill",
            subtitle: "addons · extra licenses · premium tiers",
            badgeCount: sub.subServices.count
        ) {
            if !sub.subServices.isEmpty {
                VStack(spacing: 8) {
                    ForEach(sub.subServices) { ss in
                        Button { 
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onEdit(ss)
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(ss.name.isEmpty ? "Unnamed Service" : ss.name)
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(.white)
                                    HStack(spacing: 6) {
                                        if ss.cost > 0 {
                                            Text("$\(ss.cost, specifier: "%.2f")")
                                                .font(.system(size: 11, weight: .medium))
                                                .foregroundStyle(Color.white.opacity(0.45))
                                            Text("·").font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.2))
                                        }
                                        Text(ss.billingCycle.rawValue)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(Color.white.opacity(0.45))
                                        Text("·").font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.2))
                                        Text(ss.autoPay == .auto ? "Auto" : "Manual")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(Color.white.opacity(ss.autoPay == .auto ? 0.8 : 0.3))
                                    }
                                }
                                Spacer()
                                // Status pill
                                Text(ss.status.rawValue.uppercased())
                                    .font(.system(size: 9, weight: .black))
                                    .tracking(0.5)
                                    .foregroundStyle(ss.status == .active ? Color.green : Color.orange)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background((ss.status == .active ? Color.green : Color.orange).opacity(0.12))
                                    .clipShape(Capsule())
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color.white.opacity(0.2))
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(Color(hex: "#2C2C2E"))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                        }
                        .buttonStyle(PremiumButtonStyle())
                        .contextMenu {
                            Button(role: .destructive) {
                                withAnimation {
                                    sub.subServices.removeAll { $0.id == ss.id }
                                }
                            } label: {
                                Label("Delete Sub-Service", systemImage: "trash")
                            }
                        }
                    }
                }
            }

            Button { 
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onAdd() 
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                    Text("Add Sub-Service")
                }
                .font(.system(size: 13, weight: .bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(MiloomSecondaryButtonStyle())
        }
    }
}



extension View {
    func serviceEditorHUD<HUD: View>(isPresented: Binding<Bool>,
                                     centersInEditor: Bool = false,
                                     @ViewBuilder content: @escaping () -> HUD) -> some View {
        modifier(ServiceEditorHUDPresentation(isPresented: isPresented, centersInEditor: centersInEditor, hud: content))
    }
}

private struct ServiceEditorHUDPresentation<HUD: View>: ViewModifier {
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Binding var isPresented: Bool
    let centersInEditor: Bool
    @ViewBuilder let hud: () -> HUD

    private var usesInlineHUD: Bool {
        layout.usesExpandedLandscape || (centersInEditor && layout.usesV3Appearance)
    }

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(usesInlineHUD && isPresented)
            .allowsHitTesting(!usesInlineHUD || !isPresented)
            .overlay {
                if usesInlineHUD && isPresented {
                    GeometryReader { geometry in
                        let inset = PhoneBentoSpacing.tileInset
                        let availableWidth = max(0, geometry.size.width - 2 * inset)
                        let width = centersInEditor ? availableWidth : min(max(350, geometry.size.width * 0.49), availableWidth)
                        let height = centersInEditor
                            ? min(geometry.size.height * 0.80, 560)
                            : max(0, geometry.size.height - 2 * inset)
                        ZStack(alignment: centersInEditor ? .center : .trailing) {
                            Color.black.opacity(0.24)
                                .ignoresSafeArea()
                                .accessibilityHidden(true)
                            hud()
                                .frame(width: width, height: height)
                                .clipShape(RoundedRectangle(cornerRadius: PhoneBentoStyle.panelRadius))
                                .overlay {
                                    RoundedRectangle(cornerRadius: PhoneBentoStyle.panelRadius)
                                        .strokeBorder(.white.opacity(0.17))
                                        .allowsHitTesting(false)
                                }
                                .shadow(color: .black.opacity(0.4), radius: 16)
                                .padding(inset)
                                .accessibilityElement(children: .contain)
                                .accessibilityAddTraits(.isModal)
                        }
                    }
                }
            }
            .sheet(isPresented: Binding(
                get: { isPresented && !usesInlineHUD },
                set: { if !usesInlineHUD { isPresented = $0 } }
            )) {
                hud()
                    .presentationDetents([.fraction(0.70), .large])
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(PhoneBentoStyle.panelRadius)
            }
    }
}

private struct V3ServiceHUD<Content: View>: View {
    let title: LocalizedStringKey
    let parentServiceName: String
    let isNew: Bool
    let canSave: Bool
    let showsProminentSave: Bool
    var isSaving = false
    let onSave: () -> Void
    let onCancel: () -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: PhoneBentoSpacing.item) {
                    header.fixedSize(horizontal: true, vertical: false)
                    Spacer(minLength: PhoneBentoSpacing.item)
                    actions
                }
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    header
                    actions.frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.top, PhoneBentoSpacing.tileInset)
            .padding(.bottom, PhoneBentoSpacing.item)

            ScrollView {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.section, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
                    .padding(.top, PhoneBentoSpacing.item)
                    .padding(.bottom, PhoneBentoSpacing.section)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .disabled(isSaving)
        }
        .foregroundStyle(.white)
        .background { PhoneReportLightLeak() }
        .interactiveDismissDisabled(isSaving)
        .accessibilityAction(.escape) { if !isSaving { onCancel() } }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            Text(title)
                .font(PhoneBentoStyle.detailTitle)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("service.hud.title")
            if !parentServiceName.isEmpty {
                Text(parentServiceName)
                    .font(.caption)
                    .foregroundStyle(Color.zifrGold)
                    .lineLimit(1)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: PhoneBentoSpacing.item) {
            Button("Cancel", action: onCancel)
                .font(PhoneBentoStyle.rowTitle)
                .padding(.horizontal, PhoneBentoSpacing.tileInset)
                .frame(minHeight: 44)
                .background {
                    if #available(iOS 26.0, *) {
                        Color.clear.miloomControlGlass(.clear.interactive(), in: Capsule(), duoTintOpacity: 0.40)
                    } else {
                        Capsule().fill(.white.opacity(0.10))
                    }
                }
                .disabled(isSaving)
                .accessibilityIdentifier("service.hud.cancel")
            Button(isSaving ? "Adding…" : (isNew ? "Add" : "Save"), action: onSave)
                .font(PhoneBentoStyle.rowTitle)
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
                .frame(minWidth: 44, minHeight: 44)
                .background(canSave && showsProminentSave ? Color.zifrBG : .white.opacity(0.10), in: Capsule())
                .disabled(!canSave || isSaving)
                .accessibilityIdentifier("service.hud.confirm")
        }
        .buttonStyle(.plain)
    }
}

private struct V3ServiceHUDColumns<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: () -> Content

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: PhoneBentoSpacing.item))
            : AnyLayout(HStackLayout(alignment: .top, spacing: PhoneBentoSpacing.item))
        layout { content() }
    }
}

// MARK: – Sub Service HUD

struct SubServiceHUD: View {
    @Binding var draft: SubService
    let isNew: Bool
    var parentServiceName = ""
    let companyId: UUID
    let institutions: [Institution]
    let cards: [FinancialCard]
    let onSave: () -> Void
    let onCancel: () -> Void
    var onDelete: (() -> Void)? = nil
    var isSaving = false

    @Environment(MiloomDuoLayoutState.self) private var layout
    @State private var initialDraft: SubService? = nil
    @State private var showPaymentPicker = false

    private var isDirty: Bool {
        guard let initial = initialDraft else { return isNew && !draft.name.isEmpty }
        return draft.name != initial.name ||
               draft.paymentMethod != initial.paymentMethod ||
               draft.paymentMethodId != initial.paymentMethodId ||
               draft.cost != initial.cost ||
               draft.billingCycle != initial.billingCycle ||
               draft.renewsOn != initial.renewsOn ||
               draft.autoPay != initial.autoPay ||
               draft.status != initial.status ||
               draft.purpose != initial.purpose ||
               draft.serviceType != initial.serviceType
    }

    private var renewsOnBinding: Binding<Date> {
        Binding(
            get: { draft.renewsOn ?? Date() },
            set: {
                draft.renewsOn = SubscriptionRenewalScheduler.nextDueDate(
                    from: $0,
                    cycle: draft.billingCycle == .yearly ? .yearly : .monthly
                )
            }
        )
    }



    var body: some View {
        Group {
            if layout.usesV3Appearance { v3Editor }
            else { legacyEditor }
        }
        .onAppear { if initialDraft == nil { initialDraft = draft } }
        .sheet(isPresented: $showPaymentPicker) {
            PaymentMethodPickerView(
                currentMethod: draft.paymentMethod,
                currentMethodId: draft.paymentMethodId,
                companyId: companyId,
                institutions: institutions,
                cards: cards,
                sourceName: draft.name,
                onSelect: { id, name in
                    draft.paymentMethodId = id
                    draft.paymentMethod = name
                }
            )
            .presentationDetents([.fraction(0.70), .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(PhoneBentoStyle.panelRadius)
        }
    }

    private var billingCycle: Binding<SubService.BillingCycle> {
        Binding(get: { draft.billingCycle }, set: { cycle in
            draft.billingCycle = cycle
            if let renewsOn = draft.renewsOn {
                draft.renewsOn = SubscriptionRenewalScheduler.nextDueDate(
                    from: renewsOn, cycle: cycle == .yearly ? .yearly : .monthly
                )
            }
        })
    }

    private var v3Editor: some View {
        V3ServiceHUD(title: isNew ? "New subservice" : "Edit subservice",
            parentServiceName: parentServiceName, isNew: isNew,
            canSave: !draft.name.trimmingCharacters(in: .whitespaces).isEmpty,
            showsProminentSave: isNew || isDirty, isSaving: isSaving, onSave: onSave, onCancel: onCancel) {
            PhoneReviewPanel(title: Text("Service details")) {
                PhoneReviewField("Name") {
                    TextField("e.g. Video archive", text: $draft.name)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("service.hud.name")
                }
                PhoneReviewField("Service type") {
                    Menu {
                        Picker("Service type", selection: $draft.serviceType) {
                            ForEach(RecurringServiceType.allCases) { type in
                                Text(serviceTypeLabel(type)).tag(type)
                            }
                        }
                    } label: {
                        fieldChoice(serviceTypeLabel(draft.serviceType), symbol: "chevron.up.chevron.down")
                    }
                    .accessibilityLabel("Service type")
                    .accessibilityValue(Text(serviceTypeLabel(draft.serviceType)))
                }
            }
            PhoneReviewPanel(title: Text("Billing")) {
                PhoneReviewField("Paid from") {
                    Button { showPaymentPicker = true } label: {
                        fieldChoice(draft.paymentMethod.isEmpty ? "Choose a payment source" : paymentMethodWithInstitution(for: draft),
                                    symbol: "chevron.forward")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("service.hud.payment-source")
                }
                V3ServiceHUDColumns {
                    PhoneReviewField("Cost") {
                        HStack(spacing: PhoneBentoSpacing.label) {
                            Text("$").foregroundStyle(PhoneBentoStyle.secondaryInk)
                            DoubleField(placeholder: "0.00", value: $draft.cost)
                                .accessibilityIdentifier("service.hud.cost")
                        }
                    }
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                        Text("Cycle").font(.footnote).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        PhoneReportPillPicker(options: SubService.BillingCycle.allCases, selection: billingCycle) {
                            Text($0.rawValue)
                        }
                        .accessibilityLabel("Billing cycle")
                    }
                }
                PhoneReviewField("Renews on") {
                    DatePicker("Renews on", selection: renewsOnBinding, displayedComponents: .date)
                        .labelsHidden()
                        .datePickerStyle(.compact)
                        .tint(.zifrGold)
                }
                PhoneReviewField {
                    Toggle("Autopay", isOn: Binding(
                        get: { draft.autoPay == .auto },
                        set: { draft.autoPay = $0 ? .auto : .manual }
                    ))
                    .tint(.zifrBG)
                }
            }
            PhoneReviewPanel(title: Text("Status & purpose")) {
                PhoneReviewField {
                    Toggle(isOn: Binding(
                        get: { draft.status == .active },
                        set: { draft.status = $0 ? .active : .paused }
                    )) {
                        Text(draft.status.rawValue)
                    }
                    .tint(.zifrBG)
                    .accessibilityLabel("Service active")
                }
                PhoneReviewField("Purpose") {
                    TextField("What is this service for?", text: $draft.purpose, axis: .vertical)
                        .lineLimit(2...4)
                        .autocorrectionDisabled()
                        .padding(.vertical, PhoneBentoSpacing.item)
                }
            }
            if !isNew, let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Label("Delete subservice", systemImage: "trash")
                        .font(PhoneBentoStyle.rowTitle)
                        .foregroundStyle(.white)
                        .padding(.horizontal, PhoneBentoSpacing.panelInset)
                        .frame(minHeight: 44)
                        .background(PhoneBentoStyle.red, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func serviceTypeLabel(_ type: RecurringServiceType) -> String {
        type == .automatic ? "Automatic · \(draft.resolvedServiceType.title)" : type.title
    }

    private func fieldChoice(_ title: String, symbol: String) -> some View {
        HStack {
            Text(title).lineLimit(1)
            Spacer(minLength: PhoneBentoSpacing.label)
            Image(systemName: symbol)
                .font(.caption)
                .foregroundStyle(PhoneBentoStyle.secondaryInk)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .foregroundStyle(.white)
    }

    private var legacyEditor: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ZifrSheetCard(title: "SERVICE DETAILS", icon: "square.grid.3x3.fill") {
                        VStack(spacing: 14) {
                            // Row 1: Name + Paid From
                            HStack(spacing: 12) {
                                ZifrField(
                                    label: "NAME",
                                    placeholder: "e.g. Premium Plan",
                                    text: $draft.name
                                )
                                .autocorrectionDisabled()

                                // Paid From card
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("PAID FROM")
                                        .font(.system(size: 12, weight: .regular))
                                        .foregroundStyle(Color.white.opacity(0.45))

                                    Button {
                                        showPaymentPicker = true
                                    } label: {
                                        HStack {
                                            Text(draft.paymentMethod.isEmpty ? "N/A" : paymentMethodWithInstitution(for: draft))
                                                .font(.system(size: 14, weight: .bold))
                                                .foregroundStyle(draft.paymentMethod.isEmpty ? Color.white.opacity(0.4) : .white)
                                                .lineLimit(1)
                                            Spacer(minLength: 8)
                                            Image(systemName: "chevron.right")
                                                .font(.system(size: 12, weight: .bold))
                                                .foregroundStyle(Color.white.opacity(0.3))
                                        }
                                        .padding(.horizontal, 16)
                                        .frame(height: 44)
                                        .background(Color(hex: "#2C2C2E"))
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }

                            // Row 2: Cost + Billing Cycle
                            HStack(spacing: 12) {
                                // Cost card
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("COST")
                                        .font(.system(size: 12, weight: .regular))
                                        .foregroundStyle(Color.white.opacity(0.45))
                                    HStack(spacing: 4) {
                                        Text("$")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(Color.white.opacity(0.5))
                                        DoubleField(placeholder: "0.00", value: $draft.cost)
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(.white)
                                    }
                                    .padding(.horizontal, 16)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .frame(height: 44)
                                    .background(Color(hex: "#2C2C2E"))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                                }

                                // Billing Cycle card
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("CYCLE")
                                        .font(.system(size: 12, weight: .regular))
                                        .foregroundStyle(Color.white.opacity(0.45))
                                    CustomSegmentedControl(options: ["Monthly", "Yearly"], selection: Binding(
                                        get: { draft.billingCycle == .monthly ? "Monthly" : "Yearly" },
                                        set: {
                                            draft.billingCycle = $0 == "Monthly" ? .monthly : .yearly
                                            if let renewsOn = draft.renewsOn {
                                                draft.renewsOn = SubscriptionRenewalScheduler.nextDueDate(
                                                    from: renewsOn,
                                                    cycle: draft.billingCycle == .yearly ? .yearly : .monthly
                                                )
                                            }
                                        }
                                    ))
                                }
                            }

                            // Row 3: Renewal date + Service Type
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("RENEWS ON")
                                        .font(.system(size: 12, weight: .regular))
                                        .foregroundStyle(Color.white.opacity(0.45))
                                    DatePicker(
                                        "Renews on",
                                        selection: renewsOnBinding,
                                        displayedComponents: .date
                                    )
                                    .labelsHidden()
                                    .datePickerStyle(.compact)
                                    .tint(.zifrBlue)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 8)
                                    .frame(height: 48)
                                    .background(Color(hex: "#2C2C2E"))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                                }

                                CompactPickerField(
                                    title: "SERVICE TYPE",
                                    options: RecurringServiceType.allCases.map(\.rawValue),
                                    selection: Binding(
                                        get: { draft.serviceType.rawValue },
                                        set: { draft.serviceType = RecurringServiceType(rawValue: $0) ?? .automatic }
                                    ),
                                    displayName: { value in
                                        if value == RecurringServiceType.automatic.rawValue {
                                            return "Auto · \(draft.resolvedServiceType == .bill ? "Bill" : "Subs")"
                                        }
                                        return value == RecurringServiceType.subscription.rawValue ? "Subs" : value.capitalized
                                    }
                                )
                            }

                            // Row 4: Auto Pay + Status
                            HStack(spacing: 12) {
                                // Auto Pay card
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("AUTO PAY")
                                        .font(.system(size: 12, weight: .regular))
                                        .foregroundStyle(Color.white.opacity(0.45))
                                    HStack {
                                        Text(draft.autoPay == .auto ? "Enabled" : "Manual")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(Color.white)
                                        Spacer()
                                        Toggle("", isOn: Binding(
                                            get: { draft.autoPay == .auto },
                                            set: { draft.autoPay = $0 ? .auto : .manual }
                                        ))
                                        .labelsHidden()
                                        .tint(.green)
                                        .scaleEffect(0.8)
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .background(Color(hex: "#2C2C2E"))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                                }

                                // Status card
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("STATUS")
                                        .font(.system(size: 12, weight: .regular))
                                        .foregroundStyle(Color.white.opacity(0.45))
                                    HStack {
                                        StatusDot(isGreen: draft.status == .active)
                                        Text(draft.status == .active ? "Active" : "Paused")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(.white)
                                        Spacer()
                                        Toggle("", isOn: Binding(
                                            get: { draft.status == .active },
                                            set: { draft.status = $0 ? .active : .paused }
                                        ))
                                        .labelsHidden()
                                        .tint(.green)
                                        .scaleEffect(0.8)
                                    }
                                    .padding(.horizontal, 12)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .background(Color(hex: "#2C2C2E"))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                                }
                            }

                            // Row 5: Purpose (full width)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("PURPOSE")
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(Color.white.opacity(0.45))
                                TextField("What is this service for?",
                                          text: $draft.purpose,
                                          axis: .vertical)
                                    .lineLimit(2...4)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(.white)
                                    .autocorrectionDisabled()
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .background(Color(hex: "#2C2C2E"))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                            }
                        }
                    }

                    if !isNew {
                        Button(role: .destructive) {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            onDelete?()
                        } label: {
                            HStack {
                                Spacer()
                                Image(systemName: "trash")
                                Text("Delete Service")
                                Spacer()
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.red)
                            .padding(.vertical, 14)
                            .background(Color.white.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(hex: "#1C1C1E"))
            .navigationTitle(draft.name.isEmpty ? "New Service" : draft.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(draft.name.isEmpty ? "New Service" : draft.name)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color(hex: "#C1AA78"))
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Save", action: onSave)
                        .fontWeight(.semibold)
                        .tint(isDirty ? .green : nil)
                        .disabled(draft.name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func paymentMethodWithInstitution(for service: SubService) -> String {
        guard let source = PaymentSourceResolver.display(
            paymentMethod: service.paymentMethod,
            paymentMethodId: service.paymentMethodId,
            plaidAccountId: nil,
            institutions: institutions,
            cards: cards
        ) else { return service.paymentMethod }
        return "\(source.bank) · \(source.account)"
    }
}

// MARK: – Linked Email Helpers

struct UsedInEmailService: Hashable {
    let name: String
    let role: Role
    enum Role { case primary, linked }
}

struct LinkedEmailCardView: View {
    let em: LinkedEmail
    let allSubscriptions: [Subscription]
    let onEdit: () -> Void



    private var computedServices: [UsedInEmailService] {
        let normalizedEmail = em.email.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedEmail.isEmpty else { return [] }

        var results: [UsedInEmailService] = []
        var seen = Set<String>()

        for sub in allSubscriptions {
            let isPrimary = (sub.loginId ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == normalizedEmail
            let isLinked = sub.linkedEmails.contains { $0.email.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == normalizedEmail }

            let sName = sub.name.isEmpty ? "Unnamed Service" : sub.name

            if isPrimary || isLinked {
                if !seen.contains(sName) {
                    results.append(UsedInEmailService(name: sName, role: isPrimary ? .primary : .linked))
                    seen.insert(sName)
                }
            }
        }
        return results
    }

    private var legacyTags: [String] {
        let computed = computedServices
        return em.usedIn.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { tag in 
                !tag.isEmpty && !computed.contains { $0.name.lowercased() == tag.lowercased() }
            }
    }

    var body: some View {
        Button { onEdit() } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(em.email.isEmpty ? "No address" : em.email)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: 6) {
                        if !em.provider.isEmpty {
                            Text(em.provider)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.45))
                            Text("·").font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.2))
                        }
                        if !em.usedFor.isEmpty {
                            Text(em.usedFor)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.45))
                        }
                    }

                    if !computedServices.isEmpty || !legacyTags.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(computedServices, id: \.self) { svc in
                                    HStack(spacing: 4) {
                                        Text(svc.role == .primary ? "🔑" : "🔗")
                                            .font(.system(size: 9))
                                        Text("\(svc.name)\(svc.role == .primary ? " (Login)" : "")")
                                            .font(.system(size: 9, weight: .bold))
                                            .textCase(.uppercase)
                                    }
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 4)
                                    .background {
                                        if svc.role == .primary {
                                            Color.green.opacity(0.15)
                                        } else {
                                            Color.blue.opacity(0.15)
                                        }
                                    }
                                    .foregroundStyle(svc.role == .primary ? Color.green : Color.blue)
                                    .clipShape(Capsule())
                                    .overlay(Capsule().stroke(svc.role == .primary ? Color.green.opacity(0.2) : Color.blue.opacity(0.2), lineWidth: 1))
                                }

                                ForEach(legacyTags, id: \.self) { tag in
                                    Text(tag)
                                        .font(.system(size: 9, weight: .bold))
                                        .textCase(.uppercase)
                                        .tracking(0.5)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 4)
                                        .background(Color.white.opacity(0.05))
                                        .foregroundStyle(Color.white.opacity(0.5))
                                        .clipShape(Capsule())
                                        .overlay(Capsule().stroke(Color.white.opacity(0.06), lineWidth: 1))
                                }
                            }
                        }
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.2))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Color(hex: "#2C2C2E"))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.06), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: – Linked Emails Section

struct LinkedEmailsSection: View {
    @State var sub: Subscription
    let onAdd: () -> Void
    let onEdit: (Int, LinkedEmail) -> Void

    @Environment(AppState.self) private var appState
    private var allSubscriptions: [Subscription] { appState.subscriptions }

    var body: some View {
        ZifrSheetCard(
            title: "LINKED EMAILS",
            icon: "envelope.fill",
            subtitle: "aliases · forwards · external accounts",
            badgeCount: sub.linkedEmails.count
        ) {
            if !sub.linkedEmails.isEmpty {
                VStack(spacing: 8) {
                    ForEach(sub.linkedEmails.indices, id: \.self) { i in
                        let em = sub.linkedEmails[i]
                        LinkedEmailCardView(em: em, allSubscriptions: allSubscriptions, onEdit: { 
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onEdit(i, em) 
                        })
                        .contextMenu {
                            Button(role: .destructive) {
                                withAnimation {
                                    var emails = sub.linkedEmails
                                    emails.remove(at: i)
                                    sub.linkedEmails = emails
                                }
                            } label: {
                                Label("Delete Linked Email", systemImage: "trash")
                            }
                        }
                    }
                }
            }

            Button { 
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onAdd() 
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                    Text("Add Linked Email")
                }
                .font(.system(size: 13, weight: .bold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(MiloomSecondaryButtonStyle())
        }
    }
}

// MARK: – Linked Email HUD

struct LinkedEmailHUD: View {
    @Binding var draft: LinkedEmail
    let isNew: Bool
    var parentServiceName = ""

    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(AppState.self) private var appState
    private var allInstitutions: [Institution] { appState.institutions }

    private var allLogins: [String] {
        let subLogins = allSubscriptions.compactMap { $0.loginId }
        let instUsers = allInstitutions.compactMap { $0.username }
        let instEmails = allInstitutions.compactMap { $0.email }
        return (subLogins + instUsers + instEmails).compactMap { $0 }.filter { !$0.isEmpty }
    }
    let onSave: () -> Void
    let onCancel: () -> Void
    var onDelete: (() -> Void)? = nil
    var isSaving = false

    @State private var initialDraft: LinkedEmail? = nil

    private var allSubscriptions: [Subscription] { appState.subscriptions }

    struct UsedInService: Hashable {
        let name: String
        let role: Role
        enum Role { case primary, linked }
    }

    private var computedServices: [UsedInService] {
        let normalizedEmail = draft.email.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedEmail.isEmpty else { return [] }

        var results: [UsedInService] = []
        var seen = Set<String>()

        for sub in allSubscriptions {
            let isPrimary = (sub.loginId ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == normalizedEmail
            let isLinked = sub.linkedEmails.contains { $0.email.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == normalizedEmail }

            let sName = sub.name.isEmpty ? "Unnamed Service" : sub.name

            if isPrimary || isLinked {
                if !seen.contains(sName) {
                    results.append(UsedInService(name: sName, role: isPrimary ? .primary : .linked))
                    seen.insert(sName)
                }
            }
        }
        return results
    }

    private var legacyTags: [String] {
        let computed = computedServices
        return draft.usedIn.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { tag in 
                !tag.isEmpty && !computed.contains { $0.name.lowercased() == tag.lowercased() }
            }
    }

    private var isDirty: Bool {
        guard let initial = initialDraft else { return isNew && !draft.email.isEmpty }
        return draft.email != initial.email ||
               draft.provider != initial.provider ||
               draft.usedFor != initial.usedFor ||
               draft.accessMethod != initial.accessMethod ||
               draft.notes != initial.notes
    }

    // notes stored as [String]; bind as a single multiline string
    private var notesBinding: Binding<String> {
        Binding(
            get: { draft.notes.joined(separator: "\n") },
            set: { draft.notes = $0.components(separatedBy: "\n").compactMap { $0 }.filter { !$0.isEmpty } }
        )
    }

    private var usedInCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("USED IN")
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.45))

            if computedServices.isEmpty && legacyTags.isEmpty {
                HStack {
                    Text("Auto-generates when linked to services...")
                        .font(.system(size: 11, weight: .medium, design: .serif).italic())
                        .foregroundStyle(Color.white.opacity(0.3))
                    Spacer()
                }
                .padding(.horizontal, 16)
                .frame(height: 44)
                .background(Color(hex: "#2C2C2E"))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.06), lineWidth: 1))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(computedServices, id: \.self) { svc in
                            HStack(spacing: 4) {
                                Text(svc.role == .primary ? "🔑" : "🔗")
                                    .font(.system(size: 10))
                                Text("\(svc.name)\(svc.role == .primary ? " (Login)" : "")")
                                    .font(.system(size: 10, weight: .bold))
                                    .textCase(.uppercase)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .background {
                                if svc.role == .primary {
                                    Color.green.opacity(0.15)
                                } else {
                                    Color.blue.opacity(0.15)
                                }
                            }
                            .foregroundStyle(svc.role == .primary ? Color.green : Color.blue)
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(svc.role == .primary ? Color.green.opacity(0.2) : Color.blue.opacity(0.2), lineWidth: 1))
                        }

                        ForEach(legacyTags, id: \.self) { tag in
                            Text(tag)
                                .font(.system(size: 10, weight: .bold))
                                .textCase(.uppercase)
                                .tracking(0.5)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .background(Color.white.opacity(0.05))
                                .foregroundStyle(Color.white.opacity(0.5))
                                .clipShape(Capsule())
                                .overlay(Capsule().stroke(Color.white.opacity(0.06), lineWidth: 1))
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 44)
                .background(Color(hex: "#2C2C2E"))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.06), lineWidth: 1))
            }
        }
    }


    var body: some View {
        Group {
            if layout.usesV3Appearance { v3Editor }
            else { legacyEditor }
        }
        .onAppear { if initialDraft == nil { initialDraft = draft } }
    }

    private var v3Editor: some View {
        V3ServiceHUD(title: isNew ? "Linked email" : "Edit linked email",
            parentServiceName: parentServiceName, isNew: isNew,
            canSave: !draft.email.trimmingCharacters(in: .whitespaces).isEmpty,
            showsProminentSave: isNew || isDirty, isSaving: isSaving, onSave: onSave, onCancel: onCancel) {
            PhoneReviewPanel(title: Text("Access")) {
                ZifrAutocompleteField(label: "Email address", placeholder: "name@example.com",
                    text: $draft.email, keyboardType: .emailAddress, textContentType: .emailAddress,
                    suggestions: allLogins, usesV3Appearance: true)
                V3ServiceHUDColumns {
                    PhoneReviewField("Provider") {
                        TextField("Gmail, iCloud…", text: $draft.provider).autocorrectionDisabled()
                    }
                    PhoneReviewField("Access method") {
                        TextField("Google SSO, Password…", text: $draft.accessMethod).autocorrectionDisabled()
                    }
                }
            }
            PhoneReviewPanel(title: Text("Usage")) {
                PhoneReviewField("Used for") {
                    TextField("Billing, admin…", text: $draft.usedFor).autocorrectionDisabled()
                }
                v3Usage
                PhoneReviewField("Notes") {
                    TextField("Add notes…", text: notesBinding, axis: .vertical)
                        .lineLimit(2...4)
                        .autocorrectionDisabled()
                        .padding(.vertical, PhoneBentoSpacing.item)
                }
            }
            if !isNew, let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Label("Delete email", systemImage: "trash")
                        .font(PhoneBentoStyle.rowTitle)
                        .foregroundStyle(.white)
                        .padding(.horizontal, PhoneBentoSpacing.panelInset)
                        .frame(minHeight: 44)
                        .background(PhoneBentoStyle.red, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var v3Usage: some View {
        let services = computedServices
        let existingTags = legacyTags
        return PhoneReviewField("Used in") {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                if services.isEmpty && existingTags.isEmpty {
                    Text("Appears when this address is used by a service.")
                        .foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
                ForEach(services, id: \.self) { service in
                    LabeledContent(service.name) {
                        Text(service.role == .primary ? "Login" : "Linked")
                            .foregroundStyle(Color.zifrGold)
                    }
                }
                ForEach(Array(existingTags.enumerated()), id: \.offset) { _, service in
                    Text(service).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
            }
            .font(.footnote)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, PhoneBentoSpacing.item)
        }
    }

    private var legacyEditor: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ZifrSheetCard(title: "LINKED EMAIL DETAILS", icon: "envelope.fill") {
                        VStack(spacing: 14) {
                            // Row 1: Address (full width)
                            ZifrAutocompleteField(
                                label: "EMAIL ADDRESS",
                                placeholder: "name@example.com",
                                text: $draft.email,
                                keyboardType: .emailAddress,
                                suggestions: allLogins
                            )

                            // Row 2: Provider + Access Method
                            HStack(spacing: 12) {
                                ZifrField(
                                    label: "PROVIDER",
                                    placeholder: "Gmail, iCloud…",
                                    text: $draft.provider
                                )
                                .autocorrectionDisabled()

                                ZifrField(
                                    label: "ACCESS METHOD",
                                    placeholder: "Google SSO, Password…",
                                    text: $draft.accessMethod
                                )
                                .autocorrectionDisabled()
                            }

                            // Row 3: Used For (full width)
                            ZifrField(
                                label: "USED FOR",
                                placeholder: "Billing, Admin…",
                                text: $draft.usedFor
                            )
                            .autocorrectionDisabled()

                            // Row 4: Used In (Auto-computed)
                            usedInCard

                            // Row 5: Notes (full width)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("NOTES")
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(Color.white.opacity(0.45))
                                TextField("Add notes…", text: notesBinding, axis: .vertical)
                                    .lineLimit(2...4)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(.white)
                                    .autocorrectionDisabled()
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .background(Color(hex: "#2C2C2E"))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                            }
                        }
                    }

                    if !isNew {
                        Button(role: .destructive) {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            onDelete?()
                        } label: {
                            HStack {
                                Spacer()
                                Image(systemName: "trash")
                                Text("Delete Email")
                                Spacer()
                            }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.red)
                            .padding(.vertical, 14)
                            .background(Color.white.opacity(0.05))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color(hex: "#1C1C1E"))
            .navigationTitle(draft.email.isEmpty ? "New Email" : draft.email)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(draft.email.isEmpty ? "New Email" : draft.email)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color(hex: "#C1AA78"))
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isNew ? "Add" : "Save", action: onSave)
                        .fontWeight(.semibold)
                        .tint(isDirty ? .green : nil)
                        .disabled(draft.email.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

// MARK: - Payment Method Picker View

struct PaymentMethodPickerView: View {
    let currentMethod: String
    let currentMethodId: UUID?
    let companyId: UUID
    let institutions: [Institution]
    let cards: [FinancialCard]
    let sourceName: String
    @Environment(MiloomDuoLayoutState.self) private var layout
    let onSelect: (UUID?, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    private var allCompanies: [Company] { appState.companies }

    private var allInstitutions: [Institution] { appState.institutions }

    private var allCards: [FinancialCard] { appState.cards }

    @State private var searchText = ""
    @AppStorage("userCustomPaymentMethods") private var storedCustomMethods: String = ""

    @State private var itemToEdit: String? = nil
    @State private var editedItemName: String = ""
    @State private var showEditAlert = false

    @State private var selectedScope: String = "current"

    struct AccountDisplay: Identifiable {
        var id: String { institutionId.uuidString + "/" + account.id }
        var name: String { account.name.isEmpty ? account.type : account.name }
        let institutionId: UUID
        let instName: String
        let companyId: UUID
        let account: InstitutionAccount
    }

    private var currentCompanyName: String {
        allCompanies.first { $0.id == companyId }?.name ?? "Current Entity"
    }

    private var effectiveInstitutions: [Institution] {
        selectedScope == "all" ? allInstitutions : institutions
    }

    private var effectiveCards: [FinancialCard] {
        selectedScope == "all" ? allCards : cards
    }

    var accountDisplays: [AccountDisplay] {
        effectiveInstitutions.flatMap { inst in
            inst.accounts.map {
                AccountDisplay(
                    institutionId: inst.id,
                    instName: inst.name,
                    companyId: inst.companyId,
                    account: $0
                )
            }
        }
    }

    var filteredAccounts: [AccountDisplay] {
        if searchText.isEmpty { return accountDisplays }
        return accountDisplays.filter { ($0.account.name + $0.account.type + ($0.account.last4 ?? "") + $0.instName).localizedCaseInsensitiveContains(searchText) }
    }

    var filteredCards: [FinancialCard] {
        if searchText.isEmpty { return effectiveCards }
        return effectiveCards.filter { ($0.name + $0.type + ($0.last4 ?? "") + ($0.institutionName ?? "")).localizedCaseInsensitiveContains(searchText) }
    }

    var allCustomMethods: [String] {
        let stored = storedCustomMethods.split(separator: ",").map(String.init)
        let predefinedAccounts = Set(accountDisplays.map { $0.account.name.isEmpty ? $0.account.type : $0.account.name })
        let predefinedCards = Set(effectiveCards.map(\.name))
        let allPredefined = predefinedAccounts.union(predefinedCards)

        return Array(Set(stored).subtracting(allPredefined)).sorted()
    }

    var filteredCustomMethods: [String] {
        if searchText.isEmpty { return allCustomMethods }
        return allCustomMethods.filter { $0.localizedCaseInsensitiveContains(searchText) }
    }

    var exactMatchExists: Bool {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return true }
        if accountDisplays.contains(where: { ($0.account.name.isEmpty ? $0.account.type : $0.account.name).lowercased() == q }) { return true }
        if effectiveCards.contains(where: { $0.name.lowercased() == q }) { return true }
        if allCustomMethods.contains(where: { $0.lowercased() == q }) { return true }
        return false
    }

    private func selectCustom(_ method: String) {
        if !method.isEmpty {
            var methods = storedCustomMethods.split(separator: ",").map(String.init)
            if !methods.contains(method) {
                methods.append(method)
                storedCustomMethods = methods.joined(separator: ",")
            }
        }
        onSelect(nil, method)
        dismiss()
    }

    private func selectStandard(id: UUID?, name: String) {
        onSelect(id, name)
        dismiss()
    }

    private func deleteCustom(_ method: String) {
        var methods = storedCustomMethods.split(separator: ",").map(String.init)
        if let idx = methods.firstIndex(of: method) {
            methods.remove(at: idx)
            storedCustomMethods = methods.joined(separator: ",")
            if currentMethod == method {
                onSelect(nil, "")
            }
        }
    }

    private func updateCustom(oldName: String, newName: String) {
        let trimmedNewName = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedNewName.isEmpty, trimmedNewName != oldName else { return }

        var methods = storedCustomMethods.split(separator: ",").map(String.init)
        if let idx = methods.firstIndex(of: oldName) {
            if !methods.contains(trimmedNewName) {
                methods[idx] = trimmedNewName
            } else {
                methods.remove(at: idx)
            }
            storedCustomMethods = methods.joined(separator: ",")
            if currentMethod == oldName {
                onSelect(nil, trimmedNewName)
            }
        }
    }

    var body: some View {
        Group {
            if layout.usesV3Appearance { phonePicker } else { legacyPicker }
        }
        .alert("Edit Custom Entry", isPresented: $showEditAlert) {
            TextField("Entry Name", text: $editedItemName)
            Button("Cancel", role: .cancel) {
                itemToEdit = nil
            }
            Button("Save") {
                if let oldName = itemToEdit {
                    updateCustom(oldName: oldName, newName: editedItemName)
                }
                itemToEdit = nil
            }
        }
    }

    private var phonePicker: some View {
        VStack(spacing: PhoneBentoSpacing.panelInset) {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.panelInset) {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text("Paid from").textCase(.uppercase).font(.callout.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text(sourceName.isEmpty ? currentCompanyName : sourceName)
                        .font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
                PhoneReviewField {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("Search or enter a custom name", text: $searchText)
                            .autocorrectionDisabled()
                        if !searchText.isEmpty {
                            Button { searchText = "" } label: { Image(systemName: "xmark.circle.fill") }
                                .buttonStyle(.plain).accessibilityLabel("Clear search")
                        }
                    }
                }
                PhoneReportPillPicker(options: ["current", "all"], selection: $selectedScope) {
                    Text($0 == "current" ? currentCompanyName : "All entities")
                }
            }
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.top, PhoneBentoSpacing.section)
            phoneSourceList
        }
        .background { PhoneReportLightLeak().ignoresSafeArea() }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .presentationDragIndicator(.visible)
    }

    private var phoneSourceList: some View {
        List {
            Section {
                phoneRow("N/A", selected: currentMethod.isEmpty) {
                    selectStandard(id: nil, name: "")
                }
            }
            let customName = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !customName.isEmpty && !exactMatchExists {
                Section {
                    phoneRow("Use “\(customName)”", detail: "Custom payment source") { selectCustom(customName) }
                }
            }
            if !filteredCustomMethods.isEmpty {
                Section {
                    ForEach(filteredCustomMethods, id: \.self) { method in
                        phoneRow(method, selected: currentMethodId == nil && currentMethod == method) { selectCustom(method) }
                            .swipeActions(edge: .leading) {
                                Button {
                                    itemToEdit = method
                                    editedItemName = method
                                    showEditAlert = true
                                } label: { Label("Edit", systemImage: "pencil") }
                                .tint(PhoneBentoStyle.activeReportTile)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { deleteCustom(method) } label: { Label("Delete", systemImage: "trash") }
                                    .tint(PhoneBentoStyle.red)
                            }
                    }
                } header: { phoneHeading("Custom entries") }
            }
            let uniqueName = currentMethodId == nil && !currentMethod.isEmpty &&
                (accountDisplays.filter { $0.name == currentMethod }.count + effectiveCards.filter { $0.name == currentMethod }.count == 1)
            if !filteredAccounts.isEmpty {
                Section {
                    ForEach(filteredAccounts) { entry in
                        phoneRow(entry.name, last4: entry.account.last4,
                                 detail: phoneDetail([entry.instName, entry.account.type], company: entry.companyId),
                                 selected: currentMethod == entry.name && (currentMethodId == entry.institutionId || uniqueName)) {
                            selectStandard(id: entry.institutionId, name: entry.name)
                        }
                    }
                } header: { phoneHeading("Bank accounts") }
            }
            if !filteredCards.isEmpty {
                Section {
                    ForEach(filteredCards) { card in
                        phoneRow(card.name, last4: card.last4 ?? "",
                                 detail: phoneDetail([card.institutionName ?? "", card.type, card.cardHolderType], company: card.companyId),
                                 selected: currentMethodId == card.id || (uniqueName && currentMethod == card.name)) {
                            selectStandard(id: card.id, name: card.name)
                        }
                    }
                } header: { phoneHeading("Cards") }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.horizontal, PhoneCommandCenterContentWidth.sideInset, for: .scrollContent)
        .listSectionSpacing(PhoneBentoSpacing.panelInset)
        .scrollContentBackground(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .contentMargins(.top, 0, for: .scrollContent)
        .accessibilityIdentifier("payment.source.picker")
    }

    private func phoneDetail(_ parts: [String], company: UUID) -> String {
        let entity = selectedScope == "all" ? allCompanies.first { $0.id == company }?.name : nil
        return (parts + [entity ?? ""]).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func phoneHeading(_ title: LocalizedStringKey) -> some View {
        Text(title).phoneSectionHeading(panelProvidesInset: true).textCase(nil)
    }

    private func phoneRow(_ title: String, last4: String = "", detail: String = "", selected: Bool = false,
                          action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    Text(title + (last4.isEmpty ? "" : "  •• " + last4)).font(PhoneBentoStyle.rowTitle)
                    if !detail.isEmpty {
                        Text(detail).font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    }
                }
                Spacer()
                if selected {
                    Image(systemName: "checkmark").font(.subheadline.bold()).foregroundStyle(Color.zifrGold)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .listRowInsets(EdgeInsets(top: 4, leading: PhoneBentoSpacing.panelInset, bottom: 4, trailing: PhoneBentoSpacing.panelInset))
        .listRowBackground(Color.black.opacity(0.60))
    }

    private var legacyPicker: some View {
        VStack(spacing: 0) {
            // Search bar
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
                TextField("Enter custom or Search", text: $searchText)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.primary)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .liquidGlass(cornerRadius: 14)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)

            CustomSegmentedControl(options: [currentCompanyName, "All Entities"], selection: Binding(
                get: { selectedScope == "current" ? currentCompanyName : "All Entities" },
                set: { selectedScope = $0 == currentCompanyName ? "current" : "all" }
            ))
            .padding(.horizontal, 20)
            .padding(.bottom, 8)

            List {
            Section {
                Button {
                    selectStandard(id: nil, name: "")
                } label: {
                    HStack {
                        Text("N/A")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.5))
                        Spacer()
                        if currentMethod.isEmpty {
                            Image(systemName: "checkmark")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Color.zifrGreen)
                        }
                    }
                }
                .listRowBackground(Color(hex: "#2C2C2E"))
            }

            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !exactMatchExists {
                Section {
                    Button {
                        selectCustom(searchText.trimmingCharacters(in: .whitespacesAndNewlines))
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(Color(hex: "#2070BD").opacity(0.15))
                                    .frame(width: 32, height: 32)
                                Image(systemName: "plus")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundStyle(Color(hex: "#2070BD"))
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Use \"\(searchText)\"")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.white)
                                Text("Add as custom entry")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.white.opacity(0.4))
                            }
                        }
                    }
                    .listRowBackground(Color(hex: "#2C2C2E"))
                }
            }

            if !filteredCustomMethods.isEmpty {
                Section("Custom Entries") {
                    ForEach(filteredCustomMethods, id: \.self) { customMethod in
                        Button {
                            selectCustom(customMethod)
                        } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color.white.opacity(0.05))
                                        .frame(width: 32, height: 32)
                                    Image(systemName: "text.quote")
                                        .font(.system(size: 14))
                                        .foregroundStyle(Color.white.opacity(0.5))
                                }
                                Text(customMethod)
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.white)
                                Spacer()
                                if currentMethod == customMethod {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(Color.zifrGreen)
                                }
                            }
                        }
                        .listRowBackground(Color(hex: "#2C2C2E"))
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                deleteCustom(customMethod)
                                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                            } label: {
                                Image(systemName: "trash")
                            }
                            .tint(.red)
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                itemToEdit = customMethod
                                editedItemName = customMethod
                                showEditAlert = true
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .tint(.blue)
                        }
                    }
                }
            }

            if !filteredAccounts.isEmpty {
                Section("Bank Accounts") {
                    ForEach(filteredAccounts) { display in
                        let acc = display.account
                        let name = acc.name.isEmpty ? acc.type : acc.name
                        Button {
                            // Plaid account IDs are opaque strings, not UUIDs. Store
                            // the owning institution UUID so this selection survives
                            // syncs and cannot fall back to a same-named account.
                            selectStandard(id: display.institutionId, name: name)
                        } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color.white.opacity(0.05))
                                        .frame(width: 32, height: 32)
                                    Image(systemName: "building.columns.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(Color.white.opacity(0.5))
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(name)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(.white)
                                        if !acc.last4.isEmpty {
                                            Text("•• \(acc.last4)")
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(Color.white.opacity(0.5))
                                        }
                                    }
                                    HStack(spacing: 4) {
                                        Text(display.instName)
                                            .foregroundStyle(Color.white.opacity(0.5))
                                        Text("•")
                                            .foregroundStyle(Color.white.opacity(0.2))
                                        Text(acc.type)
                                            .foregroundStyle(Color.white.opacity(0.5))
                                    }
                                    .font(.system(size: 12))
                                }
                                Spacer()

                                VStack(alignment: .trailing, spacing: 4) {
                                    if currentMethodId == display.institutionId && currentMethod == name {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(Color.zifrGreen)
                                    }

                                    let compId = display.companyId
                                    if let company = allCompanies.first(where: { $0.id == compId }) {
                                        Text(company.name.isEmpty ? "" : company.name.uppercased())
                                            .font(.system(size: 10, weight: .semibold))
                                            .tracking(0.3)
                                            .foregroundStyle(Color(hex: "#2070BD"))
                                            .lineLimit(2)
                                            .multilineTextAlignment(.trailing)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                        .listRowBackground(Color(hex: "#2C2C2E"))
                    }
                }
            }

            if !filteredCards.isEmpty {
                Section("Cards") {
                    ForEach(filteredCards) { card in
                        Button {
                            selectStandard(id: card.id, name: card.name)
                        } label: {
                            HStack(spacing: 12) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(Color.white.opacity(0.05))
                                        .frame(width: 32, height: 32)
                                    Image(systemName: "creditcard.fill")
                                        .font(.system(size: 14))
                                        .foregroundStyle(Color.white.opacity(0.5))
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(card.name)
                                            .font(.system(size: 15, weight: .medium))
                                            .foregroundStyle(.white)
                                        if !(card.last4 ?? "").isEmpty {
                                            Text("•• \(card.last4 ?? "")")
                                                .font(.system(size: 13, weight: .medium))
                                                .foregroundStyle(Color.white.opacity(0.5))
                                        }
                                    }
                                    HStack(spacing: 4) {
                                        Text(card.institutionName ?? "")
                                            .foregroundStyle(Color.white.opacity(0.5))
                                        Text("•")
                                            .foregroundStyle(Color.white.opacity(0.2))
                                        Text(card.type)
                                            .foregroundStyle(Color.white.opacity(0.5))
                                        Text("•")
                                            .foregroundStyle(Color.white.opacity(0.2))
                                        Text(card.cardHolderType)
                                            .foregroundStyle(Color.white.opacity(0.5))
                                    }
                                    .font(.system(size: 12))
                                }
                                Spacer()

                                VStack(alignment: .trailing, spacing: 4) {
                                    if currentMethodId == card.id || (currentMethodId == nil && currentMethod == card.name) {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(Color.zifrGreen)
                                    }

                                    if let company = allCompanies.first(where: { $0.id == card.companyId }) {
                                        Text(company.name.isEmpty ? "" : company.name.uppercased())
                                            .font(.system(size: 10, weight: .semibold))
                                            .tracking(0.3)
                                            .foregroundStyle(Color(hex: "#2070BD"))
                                            .lineLimit(2)
                                            .multilineTextAlignment(.trailing)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                            }
                        }
                        .listRowBackground(Color(hex: "#2C2C2E"))
                    }
                }
            }
            }
            .scrollContentBackground(.hidden)
        }
        .background(Color(hex: "#1C1C1E"))
        .navigationTitle("Paid From")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Paid From")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Color(hex: "#C1AA78"))
            }
        }
    }
}
