import SwiftUI
import SwiftData

// MARK: - Edit Institution Sheet
struct EditInstitutionSheet: View {
    @State var institution: Institution
    let institutions: [Institution]
    let cards: [FinancialCard]
    let loans: [Loan]
    @Bindable var vm: AppViewModel
    let isNew: Bool
    @Environment(MiloomDuoLayoutState.self) private var layout
    @State private var showsCards = true
    @State private var showsLoans = false
    private var phoneStyle: Bool { layout.isStandardIPhone && !isNew }

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var resourceCredentialStatus = "checking"
    @State private var isSaving = false
    @State private var saveError: String?

    private var allSubscriptions: [Subscription] { appState.subscriptions }

    private var isViewer: Bool {
        !AppViewModel.resourceAllowsEdit(
            appState.resourceShares, actorID: appState.portfolioUserID,
            ownerID: institution.userId, companyID: institution.companyId,
            resourceType: "institution", resourceID: institution.id
        )
    }

    private var canManageSharing: Bool {
        AppViewModel.resourceAllowsSharing(
            appState.resourceShares, actorID: appState.portfolioUserID,
            ownerID: institution.userId, companyID: institution.companyId
        )
    }

    private func canEditResource(_ type: String, _ id: UUID) -> Bool {
        AppViewModel.resourceAllowsEdit(
            appState.resourceShares, actorID: appState.portfolioUserID,
            ownerID: institution.userId, companyID: institution.companyId,
            resourceType: type, resourceID: id
        )
    }

    // Keep creation separate from editing an existing institution or child.
    private func canAddRelatedItem(_ type: String) -> Bool {
        !isNew && AppViewModel.resourceAllowsCreation(
            appState.resourceShares, actorID: appState.portfolioUserID,
            ownerID: institution.userId, companyID: institution.companyId, resourceType: type
        )
    }

    private var canAccessCredentials: Bool {
        guard let currentUserId = appState.portfolioUserID else { return false }
        return institution.userId == currentUserId &&
            (isNew || resourceCredentialStatus == "not_ready" || resourceCredentialStatus == "legacy")
    }

    @State private var showDeleteConfirm = false
    @State private var showPassword = false
    @State private var showShareSheet = false

    @State private var isSyncing = false
    @State private var syncSuccess = false
    @State private var syncErrorMsg: String?

    struct Snapshot: Equatable {
        var name, loginUrl, username, email, password, twoFactor: String
    }
    @State private var snapshot: Snapshot?

    private var currentSnapshot: Snapshot {
        Snapshot(name: institution.name ?? "", loginUrl: institution.loginUrl ?? "", username: institution.username ?? "", email: institution.email ?? "", password: institution.password ?? "", twoFactor: institution.twoFactor ?? "")
    }

    private var isDirty: Bool {
        guard let snap = snapshot else { return isNew && !institution.name.trimmingCharacters(in: .whitespaces).isEmpty }
        return snap != currentSnapshot
    }

    private var institutionRelationships: InstitutionRelationships {
        InstitutionRelationships(institutions: institutions, cards: cards, loans: loans,
            connections: appState.resourceConnections, companyOverrides: appState.localCompanyOverrides)
    }

    private var instCards: [FinancialCard] {
        let relationships = institutionRelationships
        return cards.filter { relationships.banks(for: .card, id: $0.id).contains(institution.id) }
    }
    private var instLoans: [Loan] {
        let relationships = institutionRelationships
        return loans.filter { relationships.banks(for: .loan, id: $0.id).contains(institution.id) }
    }

    private struct SyncHealthPresentation {
        let title: String
        let detail: String
        let icon: String
        let color: Color
    }

    private var plaidItem: PlaidItemSummary? {
        let visibleItems = appState.plaidItems.filter {
            !["archived", "deleted"].contains($0.status)
        }
        if let exact = visibleItems.first(where: { $0.institutionId == institution.id }) {
            return exact
        }
        return visibleItems.first(where: {
            $0.companyId == institution.companyId &&
            ($0.institutionName ?? "").caseInsensitiveCompare(institution.name) == .orderedSame
        })
    }

    private var institutionTransactionCount: Int {
        appState.transactions.filter { $0.institutionId == institution.id }.count
    }

    private var syncHealth: SyncHealthPresentation? {
        guard let item = plaidItem else {
            if institution.isDisconnected {
                return SyncHealthPresentation(
                    title: "Reconnect required",
                    detail: "Plaid access needs attention",
                    icon: "exclamationmark.triangle.fill",
                    color: .red
                )
            }
            return nil
        }

        let countText = institutionTransactionCount == 1
            ? "1 transaction"
            : "\(institutionTransactionCount) transactions"
        if institution.isDisconnected || item.requiresReconnect {
            return SyncHealthPresentation(
                title: "Reconnect required",
                detail: item.errorCode ?? "Plaid access needs attention",
                icon: "exclamationmark.triangle.fill",
                color: .red
            )
        }
        if item.status == "pending_link" {
            return SyncHealthPresentation(
                title: "Finishing connection",
                detail: "Account data will appear after setup completes",
                icon: "clock.fill",
                color: .orange
            )
        }
        if let errorCode = item.errorCode, !errorCode.isEmpty {
            return SyncHealthPresentation(
                title: "Sync needs attention",
                detail: errorCode.replacingOccurrences(of: "_", with: " ").capitalized,
                icon: "exclamationmark.circle.fill",
                color: .orange
            )
        }

        // Transaction imports and account snapshot retrieval have separate clocks.
        let lastSync = item.lastSyncedAt
        guard let lastSync else {
            return SyncHealthPresentation(
                title: "Waiting for first sync",
                detail: countText,
                icon: "clock.arrow.circlepath",
                color: .orange
            )
        }
        let relative = RelativeDateTimeFormatter()
        relative.unitsStyle = .abbreviated
        let updated = "Transactions synced \(relative.localizedString(for: lastSync, relativeTo: Date()))"
        if item.isStale() {
            return SyncHealthPresentation(
                title: "Sync delayed",
                detail: "\(updated) • \(countText)",
                icon: "clock.badge.exclamationmark.fill",
                color: .orange
            )
        }
        return SyncHealthPresentation(
            title: "Connected to Plaid",
            detail: "\(updated) • \(countText)",
            icon: "checkmark.circle.fill",
            color: .zifrGreen
        )
    }

    private var balanceRetrievalDetail: String {
        guard let retrievedAt = institution.lastSyncedAt else {
            return "Balances reflect the latest available bank data. Bank updates may be delayed."
        }
        let relative = RelativeDateTimeFormatter()
        relative.unitsStyle = .abbreviated
        return "Balances retrieved \(relative.localizedString(for: retrievedAt, relativeTo: Date())). Bank updates may be delayed."
    }

    @State private var showAccountHUD = false
    @State private var accountDraft = InstitutionAccount()
    @State private var accountDraftIndex: Int? = nil

    @State private var showCardHUD = false
    @State private var cardDraft: FinancialCard? = nil

    @State private var showLoanHUD = false
    @State private var loanDraft: Loan? = nil

    var body: some View {
        NavigationStack {
            Group {
                if phoneStyle { phoneEditor } else { legacyEditor }
            }
            .disabled(isSaving)
            .onAppear {
                if snapshot == nil || !phoneStyle { snapshot = currentSnapshot }
            }
            .navigationTitle(institution.name.isEmpty ? "Institution" : institution.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(institution.name.isEmpty ? "Institution" : institution.name)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color(hex: "#C1AA78"))
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        // The form owns a value-type draft, not a saved row.
                        dismiss()
                    }
                    .disabled(isSaving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if !isViewer {
                        Button(isSaving ? "Saving…" : "Save") {
                            saveInstitution()
                        }
                        .disabled(isSaving)
                        .fontWeight(.semibold)
                        .tint(isDirty ? .green : nil)
                    }
                }
            }
            .toolbar(phoneStyle ? .hidden : .automatic, for: .navigationBar)
            .interactiveDismissDisabled(isNew || isSaving)
            .alert("Bank Not Saved", isPresented: Binding(
                get: { saveError != nil }, set: { if !$0 { saveError = nil } }
            )) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
            .sheet(isPresented: $showShareSheet) {
                ShareEntitySheet(resourceId: institution.id, resourceType: "institution", resourceTitle: institution.name.isEmpty ? "Institution" : institution.name)
            }
            .sheet(isPresented: $showAccountHUD) {
                InstitutionAccountHUD(
                    draft: $accountDraft,
                    isNew: accountDraftIndex == nil,
                    institutionName: institution.name.isEmpty ? "Institution" : institution.name,
                    institutionId: institution.id,
                    availableCards: appState.cards.filter { $0.companyId == institution.companyId },
                    companyId: institution.companyId,
                    vm: vm,
                    onSave: {
                        var accs = institution.accounts
                        if let idx = accountDraftIndex {
                            accs[idx] = accountDraft
                        } else {
                            accs.append(accountDraft)
                        }
                        institution.accounts = accs
                        if !isNew {
                            vm.saveInstitution(institution, appState: appState)
                        }
                        showAccountHUD = false
                    },
                    onCancel: { showAccountHUD = false },
                    onDelete: {
                        if let idx = accountDraftIndex {
                            let acc = institution.accounts[idx]
                            var updatedInstitution = institution
                            updatedInstitution.accounts.remove(at: idx)
                            if !isNew {
                                Task {
                                    do {
                                        try await vm.saveFinancialInstitutionCascade(
                                            institution: updatedInstitution,
                                            cards: [],
                                            loans: [],
                                            appState: appState
                                        )
                                        institution = updatedInstitution
                                        vm.cleanUpCustomPaymentMethod(name: acc.name.isEmpty ? acc.type : acc.name)
                                        showAccountHUD = false
                                    } catch {
                                        appState.error = "The account could not be deleted. Please try again."
                                    }
                                }
                            } else {
                                institution = updatedInstitution
                                vm.cleanUpCustomPaymentMethod(name: acc.name.isEmpty ? acc.type : acc.name)
                                showAccountHUD = false
                            }
                        }
                    }
                )
                .presentationDetents([.fraction(0.70), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(24)
            }
            .sheet(item: $cardDraft, onDismiss: {
                cardDraft = nil
            }) { cd in
                EditCardSheet(card: cd, vm: vm, institutions: institutions, cards: cards, isNew: (cd.name ?? "").isEmpty && (cd.last4 ?? "").isEmpty, isInstitutionContext: true)
            }
            .sheet(item: $loanDraft, onDismiss: {
                loanDraft = nil
            }) { ld in
                EditLoanSheet(loan: ld, vm: vm, isNew: ld.name.isEmpty && ld.monthlyPayment == 0, institutions: institutions, cards: cards, isInstitutionContext: true)
            }
            .alert("Sync Failed", isPresented: Binding(
                get: { syncErrorMsg != nil },
                set: { if !$0 { syncErrorMsg = nil } }
            )) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(syncErrorMsg ?? "An unknown error occurred.")
            }
        }
    }

    private var legacyEditor: some View {
        ScrollView {
            VStack(spacing: 20) {
                SharedItemOverrideBanner(resourceId: institution.id, defaultCompanyId: institution.companyId)

                if !isNew {
                    ResourceConnectionsSection(
                        reference: ResourceReference(kind: .institution, resourceId: institution.id)
                    )
                    ResourceCredentialAccessCard(
                        resourceType: "institution", resourceID: institution.id,
                        ownerUserID: institution.userId,
                        onStatusChange: { resourceCredentialStatus = $0 }
                    )
                }

                Group {
                    // ── Card 1: Bank Identity & Login ──────────────
                    ZifrSheetCard(title: "LOGIN & IDENTITY", icon: "lock.shield") {
                        VStack(spacing: 16) {
                            HStack(spacing: 12) {
                                ZifrField(
                                    label: "INSTITUTION",
                                    placeholder: "e.g. Chase",
                                    text: Binding(get: { institution.name }, set: { institution.name = $0 })
                                )
                                ZifrField(
                                    label: "WEBSITE",
                                    placeholder: "chase.com",
                                    text: Binding(get: { institution.loginUrl ?? "" }, set: { institution.loginUrl = $0 }),
                                    keyboardType: .URL,
                                    textContentType: .URL
                                )
                                .textInputAutocapitalization(.never)
                            }

                            if canAccessCredentials {
                            legacyCredentialFields
                            } else {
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
                        }
                    }

                    // ── Card 2: Accounts ───────────────────────────
                    if canAccessCredentials {
                    accountsSection
                    }

                    // ── Card 3: Cards ──────────────────────────────
                    cardsSection

                    // ── Card 4: Loans ──────────────────────────────
                    loansSection

                    // ── Card 5: Actions ────────────────────────────
                    if !isNew {
                        if canManageSharing {
                            ZifrSheetCard(title: "ACTIONS", icon: "slider.horizontal.3") {
                                VStack(spacing: 12) {
                                    // Share Institution
                                    if canManageSharing {
                                        Button {
                                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                            showShareSheet = true
                                        } label: {
                                            VStack(spacing: 4) {
                                                HStack(spacing: 6) {
                                                    Image(systemName: "person.crop.circle.badge.plus")
                                                    Text("Share Institution")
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

                                    // Sync Latest Data
                                    if institution.userId == appState.portfolioUserID {
                                        VStack(spacing: 6) {
                                            Button {
                                                syncInstitution()
                                            } label: {
                                                VStack(spacing: 4) {
                                                    HStack(spacing: 6) {
                                                        if isSyncing {
                                                            ProgressView()
                                                                .tint(.white)
                                                                .scaleEffect(0.8)
                                                            Text("Syncing...")
                                                        } else if syncSuccess {
                                                            Image(systemName: "checkmark.circle.fill")
                                                                .foregroundStyle(Color.zifrGreen)
                                                            Text("Sync Complete")
                                                                .foregroundStyle(Color.zifrGreen)
                                                        } else {
                                                            Image(systemName: "arrow.triangle.2.circlepath")
                                                            Text("Sync Available Data")
                                                        }
                                                    }
                                                    .font(.system(size: 13, weight: .semibold))
                                                    Text("Get the latest data available from Plaid")
                                                        .font(.system(size: 10, weight: .regular))
                                                        .foregroundStyle(Color.white.opacity(0.6))
                                                }
                                                .frame(maxWidth: .infinity)
                                                .padding(.vertical, 10)
                                            }
                                            .buttonStyle(MiloomSecondaryButtonStyle())

                                            Text(balanceRetrievalDetail)
                                                .font(.system(size: 10, weight: .regular))
                                                .foregroundStyle(Color.white.opacity(0.6))
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .fixedSize(horizontal: false, vertical: true)

                                            if let syncHealth {
                                                HStack(alignment: .top, spacing: 8) {
                                                    Image(systemName: syncHealth.icon)
                                                        .font(.system(size: 12, weight: .bold))
                                                        .foregroundStyle(syncHealth.color)
                                                        .padding(.top, 1)

                                                    VStack(alignment: .leading, spacing: 2) {
                                                        Text(syncHealth.title)
                                                            .font(.system(size: 12, weight: .semibold))
                                                            .foregroundStyle(syncHealth.color)
                                                        Text(syncHealth.detail)
                                                            .font(.system(size: 10, weight: .medium))
                                                            .foregroundStyle(Color.white.opacity(0.48))
                                                    }

                                                    Spacer(minLength: 0)
                                                }
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 10)
                                                .background(syncHealth.color.opacity(0.08))
                                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 10)
                                                        .stroke(syncHealth.color.opacity(0.2), lineWidth: 1)
                                                )
                                            }
                                        }
                                    }
                                }
                            }

                        }
                        // ── Unencapsulated Bottom Delete Button ─────
                        // Unlinking a bank also affects its Plaid connection and children.
                        if institution.userId == appState.portfolioUserID {
                            Button(role: .destructive) {
                                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                                showDeleteConfirm = true
                            } label: {
                                HStack {
                                    Spacer()
                                    Image(systemName: "trash")
                                    Text("Delete \(institution.name.isEmpty ? "Institution" : institution.name)")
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
                                "Delete Bank?",
                                isPresented: $showDeleteConfirm,
                                titleVisibility: .visible
                            ) {
                                Button("Delete Bank", role: .destructive) {
                                    vm.deleteInstitution(institution, appState: appState)
                                    dismiss()
                                }
                                Button("Cancel", role: .cancel) {}
                            }
                        }
                    }
                }
                .disabled(isViewer)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(hex: "#1C1C1E"))
    }

    private var accountsSection: some View {
        InstitutionAccountsSection(
            institution: institution,
            vm: vm,
            onAdd: {
                accountDraft = InstitutionAccount()
                accountDraftIndex = nil
                showAccountHUD = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            },
            onEdit: { idx, acc in
                accountDraft = acc
                accountDraftIndex = idx
                showAccountHUD = true
            }
        )
    }

    private var cardsSection: some View {
        InstitutionCardsSection(
            cards: instCards,
            phoneRows: phoneStyle,
            canAdd: canAddRelatedItem("card"),
            editableCardIDs: Set(instCards.filter { canEditResource("card", $0.id) }.map(\.id)),
            onAdd: {
                guard canAddRelatedItem("card") else { return }
                cardDraft = vm.addCard(appState: appState, userId: institution.userId, companyId: institution.companyId)
                cardDraft?.institutionName = institution.name
                showCardHUD = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            },
            onEdit: { card in
                guard canEditResource("card", card.id) else { return }
                cardDraft = card
                showCardHUD = true
            },
            onDelete: { card in
                guard canEditResource("card", card.id) else { return }
                vm.deleteCard(card, appState: appState)
            }
        )
    }

    private var loansSection: some View {
        InstitutionLoansSection(
            loans: instLoans,
            phoneRows: phoneStyle,
            canAdd: canAddRelatedItem("loan"),
            editableLoanIDs: Set(instLoans.filter { canEditResource("loan", $0.id) }.map(\.id)),
            onAdd: {
                guard canAddRelatedItem("loan") else { return }
                loanDraft = vm.addLoan(appState: appState, userId: institution.userId, companyId: institution.companyId)
                loanDraft?.lender = institution.name
                showLoanHUD = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            },
            onEdit: { loan in
                guard canEditResource("loan", loan.id) else { return }
                loanDraft = loan
                showLoanHUD = true
            },
            onDelete: { loan in
                guard canEditResource("loan", loan.id) else { return }
                vm.deleteLoan(loan, appState: appState)
            }
        )
    }

    @ViewBuilder
    private var legacyCredentialFields: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ZifrAutocompleteField(
                    label: "LOGIN ID",
                    placeholder: "username",
                    text: Binding(
                        get: { (institution.username ?? "").isEmpty ? (institution.email ?? "") : (institution.username ?? "") },
                        set: { newValue in
                            let old = institution.username
                            institution.username = newValue
                            if newValue.contains("@") && ((institution.email ?? "").isEmpty || institution.email == old) {
                                institution.email = newValue
                            }
                        }
                    ),
                    keyboardType: .emailAddress
                )

                ZStack(alignment: .bottomTrailing) {
                    ZifrField(
                        label: "PASSWORD",
                        placeholder: "••••••••",
                        text: Binding(get: { SecurityService.editableValue(institution.password) }, set: { institution.password = $0 }),
                        isSecure: !showPassword,
                        textContentType: .password
                    )
                    .textInputAutocapitalization(.never)

                    SecretVisibilityToggle(isVisible: $showPassword)
                    .padding(.bottom, 2)
                }
                if SecurityService.isLockedValue(institution.password) {
                    Image(systemName: "lock.trianglebadge.exclamationmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.gray)
                        .accessibilityLabel("Password locked on this device")
                }
            }

            let loginValue = (institution.username ?? "").isEmpty ? (institution.email ?? "") : (institution.username ?? "")
            DynamicLoginLabelView(loginId: loginValue, ignoreInstitutionId: institution.id.uuidString)
        }

        HStack(spacing: 12) {
            ZifrField(
                label: "EMAIL",
                placeholder: "name@company.com",
                text: Binding(get: { institution.email ?? "" }, set: { institution.email = $0 }),
                keyboardType: .emailAddress,
                textContentType: .emailAddress
            )
            .textInputAutocapitalization(.never)

            ZifrField(
                label: "2FA",
                placeholder: "Phone or App",
                text: Binding(get: { institution.twoFactor ?? "" }, set: { institution.twoFactor = $0 })
            )
        }
    }

    private func saveInstitution() {
        guard !isSaving else { return }
        isSaving = true
        Task { @MainActor in
            defer { isSaving = false }
            do {
                try await vm.saveInstitutionConfirmed(institution, appState: appState)
                dismiss()
            } catch {
                saveError = ResourceSaveFailure.message(for: error, resource: "bank")
            }
        }
    }

    private func syncInstitution() {
        guard !isSyncing else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        isSyncing = true
        syncSuccess = false
        Task {
            do {
                try await PlaidService.shared.syncLatestAvailableData(institutionId: institution.id)
                await DataRepository.shared.fetchAllData(appState: appState)
                if let updatedInst = appState.institutions.first(where: { $0.id == institution.id }) {
                    self.institution = updatedInst
                }
                isSyncing = false
                syncSuccess = true
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                syncSuccess = false
            } catch {
                isSyncing = false
                syncErrorMsg = error.localizedDescription
                AppDiagnostics.failure("plaid", "sync_institution", error: error)
            }
        }
    }

    private var phoneEditor: some View {
        PhoneReviewSheet(title: "Edit Institution", subtitle: snapshot?.name ?? institution.name) {
            HStack(spacing: 6) {
                Button("Cancel") { dismiss() }
                    .buttonStyle(PhoneReviewButtonStyle(compact: true))
                if !isViewer {
                    Button(action: saveInstitution) {
                        Text(isSaving ? "Saving…" : "Save")
                            .font(PhoneBentoStyle.rowTitle)
                            .padding(.horizontal, 14).frame(minHeight: 34)
                            .background(isDirty ? Color.zifrBG : Color.white.opacity(0.10), in: Capsule())
                            .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).disabled(!isDirty)
                }
            }
        } content: {
            SharedItemOverrideBanner(resourceId: institution.id, defaultCompanyId: institution.companyId)
            PhoneReviewPanel(title: Text("Institution details")) {
                PhoneReviewField("Institution name") {
                    TextField("Institution name", text: $institution.name)
                }
                PhoneReviewField("Website") {
                    TextField("Website", text: Binding(get: { institution.loginUrl ?? "" }, set: { institution.loginUrl = $0 }))
                        .keyboardType(.URL).textContentType(.URL)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
            }
            .disabled(isViewer)
            ResourceCredentialAccessCard(resourceType: "institution", resourceID: institution.id,
                ownerUserID: institution.userId, usesPhonePanel: true,
                onStatusChange: { resourceCredentialStatus = $0 })
            if canAccessCredentials {
                PhoneReviewPanel(title: Text("Login details")) { legacyCredentialFields }
                    .disabled(isViewer)
                accountsSection.disabled(isViewer)
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                Text("Linked to this institution").phoneSectionHeading()
                VStack(spacing: PhoneBentoSpacing.item) {
                    linkedSection("Cards", count: instCards.count, expanded: $showsCards) { cardsSection }
                    linkedSection("Loans", count: instLoans.count, expanded: $showsLoans) { loansSection }
                }
                .padding(PhoneBentoSpacing.item)
                .background { PhoneReportSectionGlass() }
            }
            ResourceConnectionsSection(reference: ResourceReference(kind: .institution, resourceId: institution.id),
                                       phoneDisclosure: true)
            if canManageSharing {
                PhoneReviewPanel(title: Text("Actions")) {
                    Button("Share institution") { showShareSheet = true }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    if institution.userId == appState.portfolioUserID {
                        Divider()
                        Button(action: syncInstitution) {
                            HStack {
                                Text(isSyncing ? "Syncing…" : syncSuccess ? "Sync complete" : "Sync available data")
                                if isSyncing { ProgressView() }
                            }
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .disabled(isSyncing)
                        Text(balanceRetrievalDetail).font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        if let syncHealth {
                            Label(syncHealth.title, systemImage: syncHealth.icon).foregroundStyle(syncHealth.color)
                            Text(syncHealth.detail).font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        }
                    }
                }
                .font(PhoneBentoStyle.rowTitle).buttonStyle(.plain).disabled(isViewer)
            }
            if institution.userId == appState.portfolioUserID {
                Button {
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    showDeleteConfirm = true
                } label: {
                    Text("Delete bank").font(PhoneBentoStyle.rowTitle)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(PhoneBentoStyle.red, in: RoundedRectangle(cornerRadius: 16))
                }
                .buttonStyle(.plain).disabled(isViewer)
                .confirmationDialog("Delete Bank?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                    Button("Delete Bank", role: .destructive) {
                        vm.deleteInstitution(institution, appState: appState)
                        dismiss()
                    }
                    Button("Cancel", role: .cancel) {}
                }
            }
        }
    }

    private func linkedSection<Content: View>(_ title: LocalizedStringKey, count: Int, expanded: Binding<Bool>,
                                              @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 0) {
            Button {
                expanded.wrappedValue.toggle()
            } label: {
                HStack(spacing: PhoneBentoSpacing.item) {
                    Text(title).font(PhoneBentoStyle.rowTitle)
                    Text(count.formatted()).font(.subheadline).foregroundStyle(PhoneBentoStyle.inactiveReportAmount)
                    Spacer()
                    Image(systemName: expanded.wrappedValue ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.semibold)).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
                .frame(minHeight: 44)
                .background(PhoneBentoStyle.inactiveReportTile, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded.wrappedValue ? "Expanded" : "Collapsed")
            if expanded.wrappedValue {
                content().padding(.horizontal, PhoneBentoSpacing.panelInset).disabled(isViewer)
            }
        }
    }
}

struct PhoneInstitutionLinkedRows<Item: Identifiable, Row: View>: View where Item.ID == UUID {
    let items: [Item]
    let editableIDs: Set<UUID>
    let addTitle: LocalizedStringKey
    let deleteTitle: LocalizedStringKey
    let canAdd: Bool
    let onAdd: () -> Void
    let onEdit: (Item) -> Void
    let onDelete: (Item) -> Void
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                Button { onEdit(item) } label: {
                    row(item)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.vertical, 4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if editableIDs.contains(item.id) {
                        Button(deleteTitle, role: .destructive) { onDelete(item) }
                    }
                }
                .disabled(!editableIDs.contains(item.id))
                Divider()
            }
            if canAdd {
                Button(action: onAdd) {
                    Label(addTitle, systemImage: "plus").font(PhoneBentoStyle.rowTitle)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}
