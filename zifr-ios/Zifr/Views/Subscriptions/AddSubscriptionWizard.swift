import SwiftUI

struct AddSubscriptionWizard: View {
    @State var sub: Subscription
    let institutions: [Institution]
    let cards: [FinancialCard]
    @Bindable var vm: AppViewModel
    
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState

    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var furthestStep = 1
    @State private var currentStep: Int = 1
    @State private var completedSteps: Set<Int> = []
    @State private var isSaving = false
    @State private var saveError: String?
    
    // HUD states
    @State private var showSubServiceHUD = false
    @State private var subDraft = SubService()
    @State private var subDraftID: String? = nil
    @State private var isNewSubService = false

    @State private var showEmailHUD = false
    @State private var emailDraft = LinkedEmail()
    @State private var emailDraftIndex: Int? = nil
    @State private var isNewEmail = false
    @State private var hasSkippedEmail = false
    @State private var hasManuallyEditedWebsite = false

    @MainActor
    private func save() {
        guard !isSaving else { return }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            do {
                sub = try await vm.saveSubscriptionConfirmed(sub, appState: appState)
                dismiss()
            } catch {
                saveError = ResourceSaveFailure.message(for: error, resource: "service")
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if layout.isStandardIPhone { phoneContent } else { legacyContent }
            }
            .disabled(isSaving)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        dismiss()
                    }
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.65))
                    .disabled(isSaving)
                }
                
                ToolbarItem(placement: .topBarTrailing) {
                    let canSave = layout.isStandardIPhone ? currentStep > 1 && hasServiceName : completedSteps.contains(1)
                    Button(isSaving ? "Saving…" : "Save") {
                        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                        save()
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(canSave ? Color(hex: layout.isStandardIPhone ? "#65A78D" : "#30D158") : Color.white.opacity(0.3))
                    .disabled(!canSave || isSaving)
                }
            }
            .interactiveDismissDisabled(isSaving)
            .alert("Service Not Saved", isPresented: Binding(
                get: { saveError != nil }, set: { if !$0 { saveError = nil } }
            )) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
            // HUDs
            .sheet(isPresented: $showSubServiceHUD) {
                SubServiceHUD(
                    draft: $subDraft,
                    isNew: isNewSubService,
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
                .presentationDetents([.fraction(0.70), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(24)
            }
            .sheet(isPresented: $showEmailHUD) {
                LinkedEmailHUD(
                    draft: $emailDraft,
                    isNew: isNewEmail,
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
                        if let idx = emailDraftIndex {
                            sub.linkedEmails.remove(at: idx)
                        }
                        showEmailHUD = false
                    }
                )
                .presentationDetents([.fraction(0.70), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(24)
            }
        }
    }

    private var legacyContent: some View {
        ZStack {
            Color(hex: "#1C1C1E").ignoresSafeArea()
                .onTapGesture {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }

            ScrollView {
                VStack(spacing: 24) {
                    if !completedSteps.isEmpty {
                        collapsedStepsView
                            .padding(.horizontal, 24)
                    }

                    headerView

                    VStack(spacing: 16) {
                        stepOneLogin
                        stepTwoBilling
                        stepThreeSupplemental
                        stepFourEmails

                        if currentStep >= 4 {
                            let canSubmit = !sub.name.isEmpty && (!sub.linkedEmails.isEmpty || hasSkippedEmail)
                            Button {
                                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                                save()
                            } label: {
                                Text(isSaving ? "Saving…" : "Done")
                                    .font(.system(size: 16, weight: .bold))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 54)
                            }
                            .disabled(!canSubmit || isSaving)
                            .buttonStyle(MiloomPrimaryButtonStyle())
                            .padding(.top, 16)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 60)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
            .scrollDismissesKeyboard(.interactively)
        }
    }

    // MARK: - Bindings
    private var dayBinding: Binding<Int> {
        Binding(
            get: { Int(sub.nextRenewal ?? "") ?? 1 },
            set: {
                sub.nextRenewal = "\($0)"
                sub.nextRenewalAt = SubscriptionRenewalScheduler.nextDueDate(monthlyDay: $0)
            }
        )
    }

    private var serviceTypeBinding: Binding<String> {
        Binding(
            get: { sub.serviceType.rawValue },
            set: { sub.serviceType = RecurringServiceType(rawValue: $0) ?? .automatic }
        )
    }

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
    
    private func ordinal(_ n: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .ordinal
        return formatter.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    private var nameBinding: Binding<String> {
        Binding(get: {
            sub.name
        }, set: { newName in
            sub.name = newName
            if !hasManuallyEditedWebsite {
                let cleanName = newName.lowercased().replacingOccurrences(of: " ", with: "")
                sub.website = cleanName.isEmpty ? "" : cleanName + ".com"
            }
        })
    }

    private var websiteBinding: Binding<String> {
        Binding(get: {
            sub.website ?? ""
        }, set: { newWebsite in
            sub.website = newWebsite
            hasManuallyEditedWebsite = true
        })
    }

    private var cycleBinding: Binding<String> {
        Binding(
            get: { sub.billingCycle },
            set: { newCycle in
                guard newCycle != sub.billingCycle else { return }
                sub.billingCycle = newCycle
                if newCycle == "Monthly" {
                    sub.nextRenewal = "1"
                    sub.nextRenewalAt = SubscriptionRenewalScheduler.nextDueDate(monthlyDay: 1)
                } else {
                    let nextDue = SubscriptionRenewalScheduler.nextDueDate(from: Date(), cycle: .yearly)
                    sub.nextRenewalAt = nextDue
                    sub.nextRenewal = SubscriptionRenewalScheduler.yearlyDisplayDate(nextDue)
                }
            }
        )
    }

    // MARK: - Navigation Logic
    private func advanceToStep(_ step: Int) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        completedSteps.insert(currentStep)
        
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            currentStep = step
        }
    }
    
    private func expandStep(_ step: Int) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // Focus mode: collapse everything after
        withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
            currentStep = step
            // remove completed status for steps >= current
            completedSteps = completedSteps.filter { $0 < step }
        }
    }

    // MARK: - Header
    private var headerView: some View {
        VStack(spacing: 8) {
            let title: String = {
                switch currentStep {
                case 1: return "Add a subscription"
                case 2: return "Billing information"
                case 3: return "Connect a secondary service"
                case 4: return "What emails do you use"
                default: return "Ready to save \(sub.name.isEmpty ? "subscription" : sub.name)"
                }
            }()
            let subtitle: String = {
                switch currentStep {
                case 1: return "Rich deep context across your org"
                case 2: return "Track costs, renewals, and payment methods"
                case 3: return "if you have a subscription within a subscription"
                case 4: return "Reasons and use for the emails"
                default: return "Tap Done to save this service."
                }
            }()
            
            HStack(spacing: 8) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .id("headerTitle-\(currentStep)")
                    .transition(.opacity)
                
            }
                
            Text(subtitle)
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.65))
                .id("headerSubtitle-\(currentStep)")
                .transition(.opacity)
                
            HStack(spacing: 8) {
                ForEach(1...4, id: \.self) { step in
                    Capsule()
                        .fill(step <= currentStep ? Color(hex: "#2F5051") : Color.white.opacity(0.1))
                        .frame(width: step == currentStep ? 24 : 8, height: 8)
                        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: currentStep)
                }
            }
            .padding(.top, 8)
        }
    }
    
    // MARK: - Collapsed Bars
    
    @ViewBuilder
    private var collapsedStepsView: some View {
        VStack(spacing: 12) {
            if completedSteps.contains(1) {
                CollapsedSectionBar(
                    icon: "📋",
                    label: "Login",
                    summary: "\(sub.name.isEmpty ? "Unnamed" : sub.name) · \(sub.loginId?.isEmpty == false ? sub.loginId! : "No ID")",
                    onExpand: { expandStep(1) }
                )
                .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)), removal: .opacity.combined(with: .scale(scale: 0.9))))
            }
            if completedSteps.contains(2) {
                CollapsedSectionBar(
                    icon: "💰",
                    label: "Billing",
                    summary: "$\(String(format: "%.2f", sub.cost)) · \(sub.billingCycle)",
                    onExpand: { expandStep(2) }
                )
                .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)), removal: .opacity.combined(with: .scale(scale: 0.9))))
            }
            if completedSteps.contains(3) {
                CollapsedSectionBar(
                    icon: "💾",
                    label: "Supplemental",
                    summary: sub.subServices.isEmpty ? "None added" : "\(sub.subServices.count) services",
                    onExpand: { expandStep(3) }
                )
                .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)), removal: .opacity.combined(with: .scale(scale: 0.9))))
            }
            if completedSteps.contains(4) {
                CollapsedSectionBar(
                    icon: "✉️",
                    label: "Emails",
                    summary: sub.linkedEmails.isEmpty ? "Skipped" : "\(sub.linkedEmails.count) emails",
                    onExpand: { expandStep(4) }
                )
                .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .top)), removal: .opacity.combined(with: .scale(scale: 0.9))))
            }
        }
    }
    
    // MARK: - Steps
    
    @ViewBuilder
    private var stepOneLogin: some View {
        if currentStep == 1 {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    ZifrField(label: "SERVICE NAME", placeholder: "e.g. Shopify", text: nameBinding)
                    ZifrField(label: "WEBSITE", placeholder: "e.g. shopify.com", text: websiteBinding, keyboardType: .URL)
                }
                
                HStack(spacing: 12) {
                    ZifrAutocompleteField(
                        label: "LOGIN ID",
                        placeholder: "email or username",
                        text: Binding(get: { sub.loginId ?? "" }, set: { sub.loginId = $0 }),
                        keyboardType: .emailAddress,
                        textContentType: .username,
                        suggestions: Array(Set(appState.subscriptions.compactMap(\.loginId))).sorted()
                    )
                    ZifrField(
                        label: "PASSWORD",
                        placeholder: "••••••••",
                        text: Binding(get: { sub.password ?? "" }, set: { sub.password = $0 }),
                        isSecure: true,
                        textContentType: .password
                    )
                }
                
                DynamicLoginLabelView(loginId: sub.loginId ?? "", ignoreSubscriptionId: sub.id.uuidString)
                    .padding(.top, 4)
                    .padding(.bottom, 12)
                
                PremiumInputField(label: "PURPOSE & NOTES", placeholder: "e.g. Design tool used by marketing...", text: Binding(get: { sub.notes ?? "" }, set: { sub.notes = $0 }))
                
                nextButton(disabled: sub.name.isEmpty) { advanceToStep(2) }
            }
            .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .bottom)), removal: .opacity.combined(with: .scale(scale: 0.9))))
        }
    }
    
    @ViewBuilder
    private var stepTwoBilling: some View {
        if currentStep == 2 {
            VStack(spacing: 20) {
                HStack(alignment: .top, spacing: 12) {
                    CompactPickerField(
                        title: "PRICING",
                        options: ["paid", "free"],
                        selection: $sub.pricingModel
                    )

                    CompactPickerField(
                        title: "SERVICE TYPE",
                        options: RecurringServiceType.allCases.map(\.rawValue),
                        selection: serviceTypeBinding,
                        displayName: serviceTypePickerTitle
                    )
                }

                if sub.pricingModel == "paid" {
                    PremiumRow {
                        PremiumDoubleField(label: "COST", placeholder: "0.00", currency: sub.currency, value: $sub.cost)
                    } right: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("AUTO PAY")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.45))
                            
                            HStack {
                                Text(sub.renew == "Auto" ? "Yes" : "No")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                                Spacer()
                                Toggle("", isOn: Binding(get: { sub.renew == "Auto" }, set: { sub.renew = $0 ? "Auto" : "Manual" }))
                                    .labelsHidden()
                                    .toggleStyle(PremiumToggleStyle())
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .background(Color(hex: "#2C2C2E"))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.06), lineWidth: 1))
                        }
                    }
                    
                    VStack(alignment: .leading, spacing: 8) {
                        Text("BILLING CYCLE")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.45))
                        
                        CustomSegmentedControl(options: ["Monthly", "Yearly"], selection: cycleBinding)
                    }
                    
                    PremiumRow {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("RENEWS ON")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.45))
                            
                            HStack {
                                if sub.billingCycle == "Monthly" {
                                    Picker("", selection: dayBinding) {
                                        ForEach(1...31, id: \.self) { day in
                                            Text(ordinal(day)).tag(day)
                                        }
                                    }
                                    .labelsHidden()
                                    .padding(.leading, 6)
                                } else {
                                    DatePicker("", selection: renewalDateBinding, displayedComponents: .date)
                                        .labelsHidden()
                                        .datePickerStyle(.compact)
                                        .padding(.leading, 10)
                                }
                                Spacer()
                            }
                            .frame(height: 44)
                            .background(Color(hex: "#2C2C2E"))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.06), lineWidth: 1))
                        }
                    } right: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("STATUS")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.white.opacity(0.45))
                            
                            HStack {
                                HStack(spacing: 6) {
                                    Circle().fill(sub.status == "Active" ? Color(hex: "#30D158") : Color.gray)
                                        .frame(width: 8, height: 8)
                                    Text(sub.status)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(sub.status == "Active" ? Color(hex: "#30D158") : Color.white.opacity(0.65))
                                }
                                Spacer()
                                Toggle("", isOn: Binding(get: { sub.status == "Active" }, set: { sub.status = $0 ? "Active" : "Paused" }))
                                    .labelsHidden()
                                    .toggleStyle(PremiumToggleStyle())
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .background(Color(hex: "#2C2C2E"))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.06), lineWidth: 1))
                        }
                    }
                    
                    VStack(alignment: .leading, spacing: 8) {
                        Text("PAID FROM")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.45))
                        
                        NavigationLink {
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
                        } label: {
                            HStack {
                                Image(systemName: "creditcard.fill").foregroundStyle(Color.white.opacity(0.45))
                                Text(sub.paymentMethod?.isEmpty == false ? paymentMethodWithInstitution : "Select Payment Method")
                                    .font(.system(size: 14, weight: .regular))
                                    .foregroundStyle(sub.paymentMethod?.isEmpty == false ? .white : Color.white.opacity(0.45))
                                Spacer()
                                Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Color.white.opacity(0.3))
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .background(Color(hex: "#2C2C2E"))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.06), lineWidth: 1))
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("STATUS")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.45))
                        
                        HStack {
                            HStack(spacing: 6) {
                                Circle().fill(sub.status == "Active" ? Color(hex: "#30D158") : Color.gray)
                                    .frame(width: 8, height: 8)
                                Text(sub.status)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(sub.status == "Active" ? Color(hex: "#30D158") : Color.white.opacity(0.65))
                            }
                            Spacer()
                            Toggle("", isOn: Binding(get: { sub.status == "Active" }, set: { sub.status = $0 ? "Active" : "Paused" }))
                                .labelsHidden()
                                .toggleStyle(PremiumToggleStyle())
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(Color(hex: "#2C2C2E"))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.06), lineWidth: 1))
                    }
                }
                nextButton(disabled: false) { advanceToStep(3) }
            }
            .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .bottom)), removal: .opacity.combined(with: .scale(scale: 0.9))))
        }
    }
    
    @ViewBuilder
    private var stepThreeSupplemental: some View {
        if currentStep == 3 {
            VStack(spacing: 12) {
                Button {
                    openSupplement(nil)
                } label: {
                    HStack(spacing: 8) {
                        Text("💾").font(.system(size: 14))
                        Text("Add Supplemental Service")
                            .font(.system(size: 14, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                }
                .buttonStyle(MiloomSecondaryButtonStyle())
                
                ForEach(sub.subServices) { ss in
                    Button {
                        openSupplement(ss)
                    } label: {
                        HStack {
                            Text(ss.name.isEmpty ? "Unnamed" : ss.name)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                            Spacer()
                            Text("$\(String(format: "%.0f", ss.cost))")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 14)
                        .background(Color(hex: "#111111"))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.05), lineWidth: 1))
                    }
                }
                
                nextButton(disabled: false) { advanceToStep(4) }
                
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    advanceToStep(4)
                } label: {
                    Text("Skip")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.4))
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                }
            }
            .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .bottom)), removal: .opacity.combined(with: .scale(scale: 0.9))))
        }
    }
    
    @ViewBuilder
    private var stepFourEmails: some View {
        if currentStep == 4 {
            VStack(spacing: 12) {
                Button {
                    openEmail(nil)
                } label: {
                    HStack(spacing: 8) {
                        Text("✉️").font(.system(size: 14))
                        Text("Add Linked Email")
                            .font(.system(size: 14, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                }
                .buttonStyle(MiloomSecondaryButtonStyle())
                
                ForEach(sub.linkedEmails.indices, id: \.self) { i in
                    let email = sub.linkedEmails[i]
                    Button {
                        openEmail(i)
                    } label: {
                        HStack {
                            Text(email.email.isEmpty ? "No Address" : email.email)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.white)
                            Spacer()
                            Text(email.usedFor.isEmpty ? "Unassigned" : email.usedFor)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.6))
                        }
                        .padding(.horizontal, 16).padding(.vertical, 14)
                        .background(Color(hex: "#111111"))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.05), lineWidth: 1))
                    }
                }
                
                if !sub.linkedEmails.isEmpty {
                    nextButton(disabled: false) { advanceToStep(5) }
                } else if sub.linkedEmails.isEmpty && !hasSkippedEmail {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            hasSkippedEmail = true
                            advanceToStep(5)
                        }
                    } label: {
                        Text("Skip")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.4))
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                    }
                }
            }
            .transition(.asymmetric(insertion: .opacity.combined(with: .move(edge: .bottom)), removal: .opacity.combined(with: .scale(scale: 0.9))))
        }
    }
    
    // MARK: - Helpers
    private func nextButton(disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text("Next")
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 50)
        }
        .disabled(disabled)
        .buttonStyle(MiloomPrimaryButtonStyle())
        .padding(.top, 8)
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

    private func serviceTypePickerTitle(_ value: String) -> String {
        value == RecurringServiceType.subscription.rawValue ? "Subs" : value.capitalized
    }
}

private extension AddSubscriptionWizard {
    var hasServiceName: Bool { !sub.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var fieldColumns: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) :
            AnyLayout(HStackLayout(alignment: .top, spacing: 8))
    }

    var phoneContent: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(spacing: PhoneBentoSpacing.item) {
                    if currentStep == 5 { phoneHeader }
                    ForEach(1..<currentStep, id: \.self) { step in
                        Button { visit(step) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color(hex: "#65A78D"))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(stepLabel(step)).font(PhoneBentoStyle.rowTitle)
                                    Text(summary(step)).font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                                }
                                Spacer()
                                Image(systemName: "chevron.down").font(.caption)
                            }
                            .padding(PhoneBentoSpacing.panelInset)
                            .background { PhoneReportSectionGlass() }
                        }.buttonStyle(.plain)
                    }
                    if currentStep < 5 {
                        phoneHeader
                        GeometryReader { geometry in
                            HStack(spacing: 6) {
                                ForEach(1...4, id: \.self) { step in
                                    Button { visit(step) } label: {
                                        Capsule().fill(Color(hex: step == currentStep ? "#497676" : "#394044"))
                                            .frame(height: 6)
                                            .frame(maxHeight: .infinity)
                                            .contentShape(Rectangle())
                                    }
                                    .frame(width: max(0, geometry.size.width * 0.60 - 18) * (step == currentStep ? 0.5 : 1.0 / 6))
                                    .buttonStyle(.plain)
                                    .disabled(step > furthestStep || (step > 1 && !hasServiceName))
                                    .accessibilityLabel(stepLabel(step))
                                    .accessibilityAddTraits(step == currentStep ? .isSelected : [])
                                }
                            }.frame(maxWidth: .infinity)
                        }.frame(height: 44)
                        VStack(alignment: .leading, spacing: 12) {
                            switch currentStep {
                            case 1: detailsFields
                            case 2: billingFields
                            case 3: supplementalFields
                            default: emailFields
                            }
                        }
                        .padding(PhoneBentoSpacing.panelInset)
                        .background { PhoneReportSectionGlass() }
                    }
                    HStack(spacing: 8) {
                        if currentStep > 1 {
                            Button("Back") { visit(currentStep - 1) }.buttonStyle(PhoneReviewButtonStyle(compact: true))
                        }
                        if currentStep == 3 || (currentStep == 4 && sub.linkedEmails.isEmpty) {
                            Button("Skip") { visit(currentStep + 1) }.buttonStyle(PhoneReviewButtonStyle(compact: true))
                        }
                        if currentStep == 5 {
                            Button(action: save) {
                                Text(isSaving ? "Saving…" : "Save").font(.headline)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .background(Color(hex: "#166A4E"), in: RoundedRectangle(cornerRadius: 13))
                            }.buttonStyle(.plain).disabled(!hasServiceName).accessibilityIdentifier("service.add.save")
                        } else {
                            Button("Next") { visit(currentStep + 1) }
                                .buttonStyle(PhoneWizardActionStyle())
                                .disabled(!hasServiceName || (currentStep == 4 && sub.linkedEmails.isEmpty))
                        }
                    }
                }
                .id("service.wizard.top")
                .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
                .padding(.vertical, PhoneBentoSpacing.item)
            }
            .onChange(of: currentStep) { _, _ in scroll.scrollTo("service.wizard.top", anchor: .top) }
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .foregroundStyle(.white)
        .background { PhoneReportLightLeak().ignoresSafeArea() }
        .presentationDragIndicator(.visible)
    }

    func visit(_ step: Int) {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        furthestStep = max(furthestStep, step)
        currentStep = step
    }

    func stepLabel(_ step: Int) -> LocalizedStringKey {
        switch step {
        case 1: "Service details"
        case 2: "Billing"
        case 3: "Supplemental services"
        default: "Linked emails"
        }
    }

    func summary(_ step: Int) -> String {
        switch step {
        case 1: return sub.name
        case 2:
            if sub.isFree { return String(localized: "Free") }
            return DuoGlassReportStyle.amount(sub.cost, currency: DuoGlassReportStyle.currency(sub.currency)) + " · " + sub.billingCycle
        case 3: return sub.subServices.isEmpty ? String(localized: "None added") : sub.subServices.map(\.name).joined(separator: ", ")
        default: return sub.linkedEmails.isEmpty ? String(localized: "Skipped") : sub.linkedEmails.map(\.email).joined(separator: ", ")
        }
    }

    var phoneHeader: some View {
        let title: LocalizedStringKey = switch currentStep {
        case 1: "Add a Service"
        case 2: "Billing information"
        case 3: "Supplemental services"
        case 4: "Linked emails"
        default: "Ready to save"
        }
        let subtitle: LocalizedStringKey = switch currentStep {
        case 1: "Enter the service name and login details."
        case 2: "Set the cost, renewal, and payment method."
        case 3: "Add any services billed with this plan."
        default: "Add the email addresses used for this service."
        }
        return VStack(spacing: 6) {
            Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if currentStep != 5 { Text(subtitle).font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk) }
        }.multilineTextAlignment(.center).padding(.top, PhoneBentoSpacing.item)
    }

    var detailsFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZifrField(label: "Service name", placeholder: "e.g. Shopify", text: nameBinding)
            ZifrField(label: "Website", placeholder: "Website address", text: websiteBinding, keyboardType: .URL)
            fieldColumns {
                ZifrAutocompleteField(label: "Login ID", placeholder: "Email or username", text: Binding(get: { sub.loginId ?? "" }, set: { sub.loginId = $0 }),
                                      keyboardType: .emailAddress, textContentType: .username,
                                      suggestions: Array(Set(appState.subscriptions.compactMap(\.loginId))).sorted())
                ZifrField(label: "Password", placeholder: "••••••••", text: Binding(get: { sub.password ?? "" }, set: { sub.password = $0 }),
                          isSecure: true, textContentType: .password)
            }
            DynamicLoginLabelView(loginId: sub.loginId ?? "", ignoreSubscriptionId: sub.id.uuidString)
            ZifrField(label: "Purpose & notes", placeholder: "What do you use this service for?", text: Binding(get: { sub.notes ?? "" }, set: { sub.notes = $0 }))
        }
    }

    @ViewBuilder var billingFields: some View {
        fieldColumns {
            CompactPickerField(title: "Pricing", options: ["paid", "free"], selection: $sub.pricingModel)
                .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
            CompactPickerField(title: "Service type", options: RecurringServiceType.allCases.map(\.rawValue), selection: serviceTypeBinding)
        }
        if !sub.isFree {
            fieldColumns {
                PhoneReviewField("Base plan cost") {
                    HStack { Text(sub.currency).font(.caption); DoubleField(placeholder: "0.00", value: $sub.cost) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Autopay").font(.footnote).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    Toggle("Autopay", isOn: Binding(get: { sub.renew == "Auto" }, set: { sub.renew = $0 ? "Auto" : "Manual" }))
                        .labelsHidden().tint(.zifrBG).frame(minHeight: 44)
                }
            }
            Text("Billing cycle").font(.footnote).foregroundStyle(PhoneBentoStyle.secondaryInk)
            PhoneReportPillPicker(options: ["Monthly", "Yearly"], selection: cycleBinding) { Text($0) }
            PhoneReviewField("Renews on") {
                if sub.billingCycle == "Monthly" {
                    Picker("Renews on", selection: dayBinding) {
                        ForEach(1...31, id: \.self) { Text(ordinal($0)).tag($0) }
                    }.labelsHidden()
                } else {
                    DatePicker("Renews on", selection: renewalDateBinding, displayedComponents: .date).labelsHidden()
                }
            }
        }
        Toggle("Active", isOn: Binding(get: { sub.status == "Active" }, set: { sub.status = $0 ? "Active" : "Paused" })).tint(.zifrBG)
        if !sub.isFree {
            PhoneReviewField("Paid from") {
                NavigationLink {
                    PaymentMethodPickerView(currentMethod: sub.paymentMethod ?? "", currentMethodId: sub.paymentMethodId,
                                            companyId: sub.companyId, institutions: institutions, cards: cards, sourceName: sub.name) { id, name in
                        sub.paymentMethodId = id
                        sub.paymentMethod = name
                    }
                } label: {
                    HStack { Text(paymentMethodWithInstitution.isEmpty ? "Select payment method" : paymentMethodWithInstitution); Spacer(); Image(systemName: "chevron.forward").font(.caption) }
                }
            }
        }
    }

    @ViewBuilder var supplementalFields: some View {
        Button("Add supplemental service") { openSupplement(nil) }.buttonStyle(PhoneWizardActionStyle())
        ForEach(sub.subServices) { service in
            Button { openSupplement(service) } label: {
                HStack {
                    Text(service.name); Spacer()
                    Text(DuoGlassReportStyle.amount(service.cost, currency: DuoGlassReportStyle.currency(sub.currency)))
                    Image(systemName: "chevron.forward").font(.caption)
                }.frame(minHeight: 44)
            }.buttonStyle(.plain)
        }
    }

    @ViewBuilder var emailFields: some View {
        Button("Add linked email") { openEmail(nil) }.buttonStyle(PhoneWizardActionStyle())
        ForEach(sub.linkedEmails.indices, id: \.self) { index in
            Button { openEmail(index) } label: {
                HStack {
                    Text(sub.linkedEmails[index].email); Spacer()
                    Text(sub.linkedEmails[index].usedFor).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    Image(systemName: "chevron.forward").font(.caption)
                }.frame(minHeight: 44)
            }.buttonStyle(.plain)
        }
    }

    func openSupplement(_ service: SubService?) {
        subDraft = service ?? SubService()
        subDraftID = service?.id
        isNewSubService = service == nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        showSubServiceHUD = true
    }

    func openEmail(_ index: Int?) {
        emailDraft = index.map { sub.linkedEmails[$0] } ?? LinkedEmail()
        emailDraftIndex = index
        isNewEmail = index == nil
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        showEmailHUD = true
    }
}

struct CollapsedSectionBar: View {
    let icon: String
    let label: String
    let summary: String
    let onExpand: () -> Void
    
    var body: some View {
        Button(action: onExpand) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(Color(hex: "#2F5051"))
                
                Text(icon)
                    .font(.system(size: 14))
                
                HStack(spacing: 4) {
                    Text(label)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("·")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.4))
                    Text(summary)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.6))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "pencil")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.3))
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            .background(Color(hex: "#050505"))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: "#2F5051"), lineWidth: 1))
            .opacity(0.7)
        }
        .buttonStyle(.plain)
    }
}
