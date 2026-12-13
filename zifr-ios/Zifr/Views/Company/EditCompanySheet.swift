import SwiftUI
import PhotosUI
import Supabase

private enum NewEntityFlowStep: Int, CaseIterable {
    case identity
    case connect
    case review

    var title: String {
        switch self {
        case .identity: return "Entity"
        case .connect: return "Accounts"
        case .review: return "Review"
        }
    }

    var icon: String {
        switch self {
        case .identity: return "building.2"
        case .connect: return "link"
        case .review: return "checkmark"
        }
    }
}

private enum NewEntityIdentityDestination {
    case finish
    case accounts
    case setupLaterReview
}

private enum NewEntityReviewMode {
    case plaidAccounts
    case setupLater
}

struct NewEntitySheet: View {
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(AppState.self) private var appState
    @Environment(AuthViewModel.self) private var authViewModel
    @Environment(AccessController.self) private var accessController
    @Environment(\.dismiss) private var dismiss

    @Bindable var vm: AppViewModel
    var company: Company? = nil
    var onComplete: (Company) -> Void

    @State private var step: NewEntityFlowStep = .identity
    @State private var reviewMode: NewEntityReviewMode = .plaidAccounts
    @State private var name = ""
    @State private var category = "Business"
    @State private var structure = "LLC"
    @State private var colorHex = "#000000"
    @State private var website = ""
    @State private var logoData: Data?
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var createdCompany: Company?
    @State private var newCompanyIsPersisted = false
    @State private var provisionalNewCompanyIsPersisted = false

    @State private var plaidInstitutionName = ""
    @State private var plaidAccounts: [PlaidService.PlaidAccount] = []
    @State private var plaidItemId: String?
    @State private var selectedPlaidAccountIDs: Set<String> = []
    @State private var institutionID = UUID()

    @State private var isSavingEntity = false
    @State private var isFinalizing = false
    @State private var errorMessage: String?
    @State private var showingAbandonConnectionConfirmation = false
    @State private var showingDeleteConfirmation = false
    @State private var showingPremiumUpgrade = false
    @State private var didPrefillIdentity = false
    @FocusState private var isNameFocused: Bool

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedWebsite: String {
        website.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isBusy: Bool {
        isSavingEntity || isFinalizing
    }

    private var selectedAccounts: [PlaidService.PlaidAccount] {
        plaidAccounts.filter { selectedPlaidAccountIDs.contains($0.account_id) }
    }

    private var businessStructures: [String] {
        Company.structures.filter { !["Household", "Individual"].contains($0) }
    }

    private var baselineCompany: Company? {
        company
    }

    private var hasIdentityChanges: Bool {
        guard let baselineCompany else {
            return !trimmedName.isEmpty || !trimmedWebsite.isEmpty || logoData != nil
        }

        let baselineCategory = ["Individual", "Household"].contains(baselineCompany.structure) ? "Personal" : "Business"
        return trimmedName != baselineCompany.name.trimmingCharacters(in: .whitespacesAndNewlines) ||
            structure != baselineCompany.structure ||
            category != baselineCategory ||
            colorHex.caseInsensitiveCompare(baselineCompany.colorHex) != .orderedSame ||
            trimmedWebsite != (baselineCompany.website ?? "").trimmingCharacters(in: .whitespacesAndNewlines) ||
            logoData != baselineCompany.logoData
    }

    private var canSaveIdentity: Bool {
        !trimmedName.isEmpty && hasIdentityChanges && !isBusy
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if layout.usesV3Appearance { PhoneReportLightLeak().ignoresSafeArea().contentShape(Rectangle()).onTapGesture { isNameFocused = false } }
                else { newEntityBackground }

                VStack(spacing: 0) {
                    if company == nil || !layout.usesV3Appearance {
                        Group {
                            if layout.usesV3Appearance { phoneProgress }
                            else { flowProgress }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 12)
                        .padding(.bottom, 20)
                    }

                    ScrollView {
                        Group {
                            switch step {
                            case .identity:
                                if layout.usesV3Appearance { phoneIdentityStep }
                                else { identityStep }
                            case .connect:
                                connectStep
                            case .review:
                                reviewStep
                            }
                        }
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .move(edge: .trailing)),
                            removal: .opacity.combined(with: .move(edge: .leading))
                        ))
                        .padding(.horizontal, 20)
                        .padding(.top, layout.usesV3Appearance && company != nil ? PhoneBentoSpacing.panelInset : 0)
                        .padding(.bottom, 28)
                    }
                    .scrollIndicators(layout.usesV3Appearance ? .hidden : .automatic)
                    .scrollDismissesKeyboard(.interactively)
                }
            }
            .navigationTitle(company == nil ? "New Entity" : "Edit Entity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if layout.usesV3Appearance {
                    ToolbarItem(placement: .principal) {
                        Text(company == nil ? "NEW ENTITY" : "EDIT ENTITY")
                            .font(.callout.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                    }
                }
                if step != .identity {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            goBackOneStep()
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .accessibilityLabel("Back")
                        .disabled(isBusy)
                    }

                    if #available(iOS 26.0, *) {
                        ToolbarSpacer(.fixed, placement: .topBarLeading)
                    }
                }

                ToolbarItem(placement: .topBarLeading) {
                    Button(step == .identity ? "Cancel" : "Close") {
                        if step == .identity {
                            dismiss()
                        } else {
                            closeTapped()
                        }
                    }
                    .disabled(isBusy)
                }

                ToolbarItem(placement: .confirmationAction) {
                    if step == .identity {
                        Button("Save") {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            saveIdentity(destination: .finish)
                        }
                        .fontWeight(.semibold)
                        .tint(canSaveIdentity ? (layout.usesV3Appearance ? PhoneBentoStyle.activeReportTile : .green) : nil)
                        .disabled(!canSaveIdentity)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.fraction(0.84)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(hex: "#1C1C1E"))
        .presentationContentInteraction(.resizes)
        .onAppear { prefillIdentityIfNeeded() }
        .interactiveDismissDisabled(isBusy || createdCompany != nil || !trimmedName.isEmpty || !trimmedWebsite.isEmpty || logoData != nil)
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    await MainActor.run { logoData = data }
                }
            }
        }
        .alert("Couldn’t continue", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            if let errorMessage { Text(errorMessage) }
        }
        .confirmationDialog(
            "Stop setting up this connection?",
            isPresented: $showingAbandonConnectionConfirmation,
            titleVisibility: .visible
        ) {
            Button("Stop account setup", role: .destructive) { completeFlow() }
            Button("Keep reviewing", role: .cancel) {}
        } message: {
            Text("The entity is already saved, but this bank and its accounts won’t be added. You can connect again from the Financial tab.")
        }
        .confirmationDialog(
            company?.userId == authViewModel.currentUser?.id ? "Delete this account?" : "Leave this account?",
            isPresented: $showingDeleteConfirmation,
            titleVisibility: .visible
        ) {
            Button(existingAccountAction, role: .destructive) {
                deleteExistingAccount()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            if company?.userId == authViewModel.currentUser?.id {
                Text("This permanently deletes the entity and its associated data. This action cannot be undone.")
            } else {
                Text("This removes the shared entity from your account without deleting it for the owner.")
            }
        }
        .sheet(isPresented: $showingPremiumUpgrade) {
            PremiumUpgradeView(gate: accessController.pendingGate)
        }
    }

    private var newEntityBackground: some View {
        Color(hex: "#1C1C1E")
            .ignoresSafeArea()
            .onTapGesture { isNameFocused = false }
    }

    private var flowProgress: some View {
        HStack(spacing: 0) {
            ForEach(Array(NewEntityFlowStep.allCases.enumerated()), id: \.element.rawValue) { index, item in
                VStack(spacing: 7) {
                    ZStack {
                        Circle()
                            .fill(item.rawValue <= step.rawValue ? Color.miloomGold : Color.white.opacity(0.08))
                            .frame(width: 34, height: 34)

                        Image(systemName: item.icon)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(item.rawValue <= step.rawValue ? Color(hex: "#121212") : Color.white.opacity(0.45))
                    }

                    Text(item.title)
                        .font(.caption2.weight(item == step ? .semibold : .regular))
                        .foregroundStyle(item == step ? Color.white : Color.white.opacity(0.45))
                }
                .frame(width: 62)

                if index < NewEntityFlowStep.allCases.count - 1 {
                    Capsule()
                        .fill(item.rawValue < step.rawValue ? Color.miloomGold.opacity(0.8) : Color.white.opacity(0.1))
                        .frame(maxWidth: .infinity)
                        .frame(height: 2)
                        .offset(y: -10)
                }
            }
        }
        .padding(.horizontal, 12)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step.rawValue + 1) of 3, \(step.title)")
    }

    private var existingAccountAction: String {
        company?.userId == authViewModel.currentUser?.id ? "Delete Account" : "Leave Account"
    }

    private var logoPicker: some View {
        PhotosPicker(selection: $selectedPhoto, matching: .images) {
            entityMark
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "camera.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(hex: "#121212"))
                        .frame(width: layout.usesV3Appearance ? 21 : 28, height: layout.usesV3Appearance ? 21 : 28)
                        .background(Color.miloomGold, in: Circle())
                        .overlay(Circle().stroke(Color.black.opacity(0.45), lineWidth: 1))
                        .offset(x: 4, y: 4)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(logoData == nil ? "Choose entity logo" : "Change entity logo")
    }

    private var nameField: some View {
        TextField(category == "Business" ? "Acme Holdings LLC" : "Personal finances", text: $name)
            .textContentType(.organizationName)
            .textInputAutocapitalization(.words)
            .submitLabel(.done)
            .focused($isNameFocused)
    }

    private var websiteField: some View {
        TextField(category == "Business" ? "acme.com" : "yourname.com", text: $website)
            .keyboardType(.URL)
            .textContentType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }

    private var structureOptions: some View {
        ForEach(category == "Business" ? businessStructures : ["Individual", "Household"], id: \.self) { option in
            Button {
                structure = option
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                if structure == option {
                    Label(option, systemImage: "checkmark")
                } else {
                    Text(option)
                }
            }
        }
    }

    private var iconColor: Color {
        get { Color(hex: colorHex) }
        nonmutating set {
            let color = newValue.resolve(in: EnvironmentValues())
            func byte(_ component: Float) -> Int {
                Int((min(1, max(0, component)) * 255).rounded())
            }
            colorHex = String(format: "#%02x%02x%02x", byte(color.red), byte(color.green), byte(color.blue))
        }
    }

    private var phoneIdentityStep: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
            phoneSection("Entity identity") {
                HStack(spacing: PhoneBentoSpacing.tileInset) {
                    logoPicker
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                        Text(category == "Business" ? "Business name" : "Entity name")
                            .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        nameField
                            .font(.headline)
                            .accessibilityLabel(category == "Business" ? "Business name" : "Entity name")
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { isNameFocused = true }
                }
                .padding(.horizontal, PhoneBentoSpacing.tileInset)
                .padding(.vertical, PhoneBentoSpacing.tileInset)
                .background { PhoneDashboardHeaderGlass() }

                VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Website")
                        Spacer()
                        Text("Used to find your logo").font(.caption2)
                    }
                    .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    websiteField
                        .font(.body)
                        .accessibilityLabel("Website")
                        .padding(.horizontal, PhoneBentoSpacing.tileInset)
                        .frame(minHeight: 44)
                        .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 11))
                }

                if trimmedWebsite.isEmpty && logoData == nil {
                    ColorPicker("Icon color", selection: Binding(get: { iconColor }, set: { iconColor = $0 }), supportsOpacity: false)
                        .font(.subheadline)
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("entity.iconColor")
                }
            }

            phoneSection("Category") {
                HStack(spacing: 0) {
                    ForEach(["Personal", "Business"], id: \.self) { option in
                        let selected = category == option
                        Button {
                            if category != option {
                                category = option
                                structure = option == "Business" ? "LLC" : "Individual"
                            }
                        } label: {
                            Text(option)
                                .font(.subheadline.weight(selected ? .semibold : .regular))
                                .foregroundStyle(selected ? .white : PhoneBentoStyle.inactiveReportAmount)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(PhoneBentoStyle.activeReportTile)
                                            .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(PhoneBentoStyle.selectedReportOutline) }
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(4)
                .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 14))

                Menu {
                    structureOptions
                } label: {
                    HStack {
                        Text(category == "Business" ? "Business type" : "Profile type")
                        Spacer()
                        Text(structure).fontWeight(.medium)
                        Image(systemName: "chevron.up.chevron.down").font(.caption)
                            .foregroundStyle(PhoneBentoStyle.secondaryInk)
                    }
                    .font(.subheadline)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
            }

            VStack(spacing: PhoneBentoSpacing.label) {
                Button { saveIdentity(destination: .accounts) } label: {
                    ZStack(alignment: .trailing) {
                        Group {
                            if isSavingEntity { MiloomLoadingIndicator() }
                            else { Text("Add Accounts").font(PhoneBentoStyle.rowTitle) }
                        }
                        .frame(maxWidth: .infinity)
                        Image(systemName: "chevron.forward").font(.caption.weight(.semibold))
                            .padding(.trailing, PhoneBentoSpacing.panelInset)
                    }
                    .frame(minHeight: 46)
                    .foregroundStyle(trimmedName.isEmpty ? PhoneBentoStyle.secondaryInk : .white)
                    .background(trimmedName.isEmpty ? PhoneBentoStyle.inactiveReportTile.opacity(0.65) : PhoneBentoStyle.activeReportTile,
                                in: RoundedRectangle(cornerRadius: 13))
                }
                .disabled(trimmedName.isEmpty || isSavingEntity)
                if company != nil {
                    Button(role: .destructive) { showingDeleteConfirmation = true } label: {
                        Text(existingAccountAction)
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(.red)
                    }
                    .accessibilityHint("Requires confirmation")
                }
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
    }

    private var phoneProgress: some View {
        HStack(spacing: 10) {
            ForEach(NewEntityFlowStep.allCases, id: \.rawValue) { item in
                if item != .identity {
                    Rectangle().fill(.white.opacity(0.16)).frame(height: 1)
                }
                Text(item.title)
                    .font(.caption.weight(item == step ? .semibold : .regular))
                    .foregroundStyle(item == step ? Color.miloomGold : PhoneBentoStyle.secondaryInk)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, PhoneBentoSpacing.panelInset)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(step.rawValue + 1) of 3, \(step.title)")
    }

    private var identityStep: some View {
        VStack(spacing: 20) {
            contentCard {
                VStack(spacing: 18) {
                    HStack(alignment: .bottom, spacing: 14) {
                        logoPicker

                        VStack(alignment: .leading, spacing: 6) {
                            Text(category == "Business" ? "BUSINESS NAME" : "ENTITY NAME")
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(Color.white.opacity(0.45))

                            nameField
                                .font(.system(size: 14, weight: .regular))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12)
                                .frame(height: 44)
                                .background(Color(hex: "#2C2C2E"), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .stroke(isNameFocused ? Color.miloomGold.opacity(0.9) : Color.white.opacity(0.06), lineWidth: 1)
                                )
                        }
                        .frame(maxWidth: .infinity)
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("WEBSITE")
                                .font(.system(size: 12, weight: .regular))
                                .foregroundStyle(Color.white.opacity(0.45))
                            Text("logo auto populates")
                                .font(.system(size: 11, weight: .regular).italic())
                                .foregroundStyle(Color.white.opacity(0.35))
                        }

                        websiteField
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 44)
                            .background(Color(hex: "#2C2C2E"), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.06), lineWidth: 1))
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("CATEGORY")
                            .font(.system(size: 12, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.45))

                        CustomSegmentedControl(options: ["Personal", "Business"], selection: $category)
                        .onChange(of: category) { _, value in
                            structure = value == "Personal" ? "Individual" : "LLC"
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text(category == "Business" ? "BUSINESS TYPE" : "PROFILE TYPE")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        Menu {
                            structureOptions
                        } label: {
                            HStack {
                                Label(structure, systemImage: category == "Business" ? "building.2" : "person.crop.circle")
                                    .font(.body.weight(.medium))
                                Spacer()
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .frame(height: 52)
                            .background(Color(hex: "#2C2C2E"), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.white.opacity(0.06), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                    }

                }
            }

            Button { saveIdentity(destination: .accounts) } label: {
                HStack(spacing: 8) {
                    if isSavingEntity {
                        MiloomLoadingIndicator()
                    } else {
                        Text("Add Accounts")
                        Image(systemName: "arrow.right")
                    }
                }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 52)
            }
            .disabled(trimmedName.isEmpty || isSavingEntity)
            .buttonStyle(NewEntityPrimaryButtonStyle(
                enabledBackground: Color.zifrGreen,
                enabledForeground: .white
            ))

            if company != nil {
                Button(role: .destructive) {
                    showingDeleteConfirmation = true
                } label: {
                    Label(
                        existingAccountAction,
                        systemImage: company?.userId == authViewModel.currentUser?.id ? "trash" : "rectangle.portrait.and.arrow.right"
                    )
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 44)
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .accessibilityHint("Requires confirmation")
            }
        }
    }

    private var entityMark: some View {
        let size: CGFloat = layout.usesV3Appearance ? 48 : 70
        let shape = RoundedRectangle(cornerRadius: layout.usesV3Appearance ? 13 : 18, style: .continuous)
        return ZStack {
            RoundedRectangle(cornerRadius: layout.usesV3Appearance ? 13 : 22, style: .continuous)
                .fill(Color(hex: colorHex))

            if let logoData, let image = UIImage(data: logoData) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if !trimmedWebsite.isEmpty {
                FaviconImage(
                    website: trimmedWebsite,
                    size: size,
                    fallbackInitial: trimmedName.isEmpty ? nil : String(trimmedName.prefix(1)).uppercased()
                )
            } else if trimmedName.isEmpty {
                Image(systemName: category == "Business" ? "building.2.fill" : "person.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(.white)
            } else {
                Text(String(trimmedName.prefix(1)).uppercased())
                    .font(.system(size: 28, weight: .black))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.stroke(Color.white.opacity(0.1), lineWidth: 1))
    }

    private var connectStep: some View {
        VStack(spacing: 20) {
            contentCard {
                VStack(spacing: 22) {
                    Image(systemName: "building.columns.fill")
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundStyle(Color.miloomGold)

                    VStack(spacing: 8) {
                        Text("Connect your first account")
                            .font(.title3.weight(.bold))
                        Text("For best experience we recommend linking a checking account or credit card with lots of activity and history.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let company = createdCompany {
                        PlaidLinkButton(
                            companyId: company.id,
                            buttonText: "Connect via Plaid",
                            accentColor: Color.zifrGreen,
                            foregroundColor: .white,
                            iconAssetName: "plaid_mark",
                            prepareForExchange: {
                                try await prepareDraftForPlaidExchange()
                            },
                            onExchangeFailure: {
                                await rollbackProvisionalCompany()
                            }
                        ) { institutionName, accounts, itemId in
                            commitIdentityAfterPlaidConnection()
                            plaidInstitutionName = institutionName
                            plaidAccounts = accounts
                            plaidItemId = itemId
                            selectedPlaidAccountIDs = Set(accounts.map(\.account_id))
                            reviewMode = .plaidAccounts
                            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                                step = .review
                            }
                        }
                    }

                    HStack(alignment: .center, spacing: 10) {
                        Image(systemName: "lock.shield.fill")
                            .foregroundStyle(Color.zifrGreen)
                        Text("Your data is encrypted in transit with TLS and protected at rest using AES-256 encryption.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                }
            }

            Button("Set Up Later") { saveIdentity(destination: .setupLaterReview) }
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Color.black, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .disabled(isBusy)
                .accessibilityHint("Saves the entity and continues to demo account options")
        }
    }

    @ViewBuilder
    private var reviewStep: some View {
        switch reviewMode {
        case .plaidAccounts:
            plaidAccountsReview
        case .setupLater:
            setupLaterReview
        }
    }

    private var plaidAccountsReview: some View {
        VStack(spacing: 20) {
            contentCard {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        FaviconImage(
                            website: inferredInstitutionURL(plaidInstitutionName) ?? "",
                            size: 40,
                            fallbackInitial: plaidInstitutionName.first.map(String.init)
                        )
                        .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(plaidInstitutionName.isEmpty ? "Connected institution" : plaidInstitutionName)
                                .font(.headline)
                            Text("\(selectedAccounts.count) of \(plaidAccounts.count) selected")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.bottom, 14)

                    Divider().overlay(Color.white.opacity(0.08))

                    ForEach(Array(plaidAccounts.enumerated()), id: \.element.account_id) { index, account in
                        accountSelectionRow(account)
                        if index < plaidAccounts.count - 1 {
                            Divider()
                                .overlay(Color.white.opacity(0.07))
                                .padding(.leading, 48)
                        }
                    }
                }
            }

            Button { saveSelectedAccounts() } label: {
                HStack(spacing: 8) {
                    if isFinalizing {
                        MiloomLoadingIndicator()
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                        Text("Add \(selectedAccounts.count) account\(selectedAccounts.count == 1 ? "" : "s")")
                    }
                }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 52)
            }
            .disabled(selectedAccounts.isEmpty || isFinalizing)
            .buttonStyle(NewEntityPrimaryButtonStyle(
                enabledBackground: Color.zifrGreen,
                enabledForeground: .white
            ))

            if selectedPlaidAccountIDs.isEmpty {
                Label("Select at least one account to finish connecting this bank.", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(Color.miloomGold)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var setupLaterReview: some View {
        VStack(spacing: 20) {
            contentCard {
                VStack(spacing: 20) {
                    Image(systemName: "play.rectangle.on.rectangle.fill")
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundStyle(Color.miloomGold)

                    VStack(spacing: 10) {
                        Text("Explore with a Demo Account")
                            .font(.title3.weight(.bold))
                            .multilineTextAlignment(.center)

                        Text("Turn on Demo Account to explore Miloom with sample banks, cards, services, and activity before connecting your own data.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("You can always add a real account later from this entity’s Financial tab.")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Color.white.opacity(0.78))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Divider().overlay(Color.white.opacity(0.08))

                    Toggle(isOn: Binding(
                        get: { isDemoAccountEnabled },
                        set: { setDemoAccountEnabled($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Demo Account")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("Adds sample financial data across the app")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .tint(Color.zifrGreen)
                    .frame(minHeight: 52)
                    .accessibilityHint("Adds or removes local sample data")
                }
            }

            Button { completeFlow() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                    Text("Finish Setup")
                }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 52)
            }
            .buttonStyle(NewEntityPrimaryButtonStyle(
                enabledBackground: Color.zifrGreen,
                enabledForeground: .white
            ))
        }
    }

    private var isDemoAccountEnabled: Bool {
        appState.companies.contains { $0.id == DummyDataSeeder.dummyCompanyId }
    }

    private func setDemoAccountEnabled(_ enabled: Bool) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if enabled {
            let userID = authViewModel.currentUser?.id ?? UUID()
            DummyDataSeeder.seed(appState: appState, userId: userID, force: true)
        } else {
            DummyDataSeeder.purge(appState: appState)
        }
    }

    private func accountSelectionRow(_ account: PlaidService.PlaidAccount) -> some View {
        let selected = selectedPlaidAccountIDs.contains(account.account_id)
        let currency = account.balances.iso_currency_code ?? account.balances.unofficial_currency_code ?? "USD"
        let balance = account.balances.current ?? account.balances.available

        return Button {
            if selected {
                selectedPlaidAccountIDs.remove(account.account_id)
            } else {
                selectedPlaidAccountIDs.insert(account.account_id)
            }
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 23))
                    .foregroundStyle(selected ? Color.zifrGreen : Color.white.opacity(0.28))

                VStack(alignment: .leading, spacing: 3) {
                    Text(account.official_name ?? account.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text([account.subtype?.capitalized ?? account.type.capitalized, account.mask.map { "••\($0)" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if let balance {
                    Text(balance, format: .currency(code: currency))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(account.official_name ?? account.name), \(selected ? "selected" : "not selected")")
    }

    private func contentCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(20)
            .frame(maxWidth: .infinity)
            .background(Color.black.opacity(0.70), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func closeTapped() {
        if reviewMode == .setupLater {
            completeFlow()
        } else if step == .review || plaidItemId != nil {
            showingAbandonConnectionConfirmation = true
        } else {
            dismiss()
        }
    }

    private func deleteExistingAccount() {
        guard let company else { return }
        UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        vm.deleteCompany(company, appState: appState, currentUserId: authViewModel.currentUser?.id)
        dismiss()
    }

    private func goBackOneStep() {
        guard !isBusy else { return }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
            switch step {
            case .identity:
                break
            case .connect:
                step = .identity
            case .review:
                step = .connect
            }
        }
    }

    private func prefillIdentityIfNeeded() {
        guard !didPrefillIdentity else { return }
        didPrefillIdentity = true
        guard let company, createdCompany == nil else { return }
        name = company.name
        structure = company.structure
        category = ["Individual", "Household"].contains(company.structure) ? "Personal" : "Business"
        colorHex = company.colorHex.isEmpty ? "#000000" : company.colorHex.lowercased()
        website = company.website ?? ""
        logoData = company.logoData
    }

    private func saveIdentity(destination: NewEntityIdentityDestination) {
        guard !trimmedName.isEmpty, !isSavingEntity else { return }
        isNameFocused = false

        guard let draftCompany = makeIdentityDraft() else { return }
        createdCompany = draftCompany

        if destination == .accounts {
            finishIdentitySave(draftCompany, destination: destination)
            return
        }

        if company != nil || newCompanyIsPersisted {
            if hasIdentityChanges {
                vm.updateCompany(draftCompany, appState: appState)
            }
            finishIdentitySave(draftCompany, destination: destination)
            return
        }

        isSavingEntity = true
        Task { @MainActor in
            do {
                try await DataRepository.shared.insertCompany(draftCompany)
                DummyDataSeeder.purge(appState: appState)
                appState.companies.append(draftCompany)
                newCompanyIsPersisted = true
                isSavingEntity = false
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                finishIdentitySave(draftCompany, destination: destination)
            } catch {
                isSavingEntity = false
                errorMessage = "The entity couldn’t be created. Check your connection and try again."
            }
        }
    }

    private func makeIdentityDraft() -> Company? {
        if var draftCompany = createdCompany ?? company {
            draftCompany.name = trimmedName
            draftCompany.structure = structure
            draftCompany.colorHex = colorHex.lowercased()
            draftCompany.logoData = logoData
            draftCompany.website = trimmedWebsite.isEmpty ? nil : trimmedWebsite
            return draftCompany
        }

        guard accessController.request(
            .additionalCompany,
            source: "new_entity_sheet",
            appState: appState,
            userId: authViewModel.currentUser?.id
        ) else {
            showingPremiumUpgrade = true
            return nil
        }

        guard let userID = authViewModel.currentUser?.id else {
            errorMessage = "Your session is no longer available. Please sign in again before creating an entity."
            return nil
        }

        return Company(
            userId: userID,
            name: trimmedName,
            structure: structure,
            colorHex: colorHex.lowercased(),
            logoData: logoData,
            website: trimmedWebsite.isEmpty ? nil : trimmedWebsite
        )
    }

    @MainActor
    private func prepareDraftForPlaidExchange() async throws {
        guard company == nil,
              !newCompanyIsPersisted,
              let draftCompany = createdCompany else { return }

        try await DataRepository.shared.insertCompany(draftCompany)
        DummyDataSeeder.purge(appState: appState)
        if !appState.companies.contains(where: { $0.id == draftCompany.id }) {
            appState.companies.append(draftCompany)
        }
        newCompanyIsPersisted = true
        provisionalNewCompanyIsPersisted = true
    }

    @MainActor
    private func rollbackProvisionalCompany() async {
        guard provisionalNewCompanyIsPersisted,
              let draftCompany = createdCompany else { return }

        do {
            try await DataRepository.shared.deleteCompany(draftCompany.id)
            appState.companies.removeAll { $0.id == draftCompany.id }
            newCompanyIsPersisted = false
            provisionalNewCompanyIsPersisted = false
        } catch {
            errorMessage = "The bank connection failed, and the temporary entity could not be removed. You can delete it from the entity sheet."
        }
    }

    private func commitIdentityAfterPlaidConnection() {
        guard let draftCompany = createdCompany else { return }

        if company != nil, hasIdentityChanges {
            vm.updateCompany(draftCompany, appState: appState)
        }
        provisionalNewCompanyIsPersisted = false
    }

    private func finishIdentitySave(_ company: Company, destination: NewEntityIdentityDestination) {
        switch destination {
        case .finish:
            dismiss()
            onComplete(company)
        case .accounts:
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                step = .connect
            }
        case .setupLaterReview:
            reviewMode = .setupLater
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                step = .review
            }
        }
    }

    private func saveSelectedAccounts() {
        guard let company = createdCompany,
              let userID = authViewModel.currentUser?.id,
              !selectedAccounts.isEmpty,
              !isFinalizing else { return }

        var institution = Institution(
            id: institutionID,
            userId: userID,
            companyId: company.id,
            name: plaidInstitutionName,
            loginUrl: inferredInstitutionURL(plaidInstitutionName),
            accounts: selectedAccounts.filter { $0.type != "credit" && $0.type != "loan" }.map(makeInstitutionAccount)
        )
        institution.isDisconnected = false

        let cards = selectedAccounts.filter { $0.type == "credit" }.map {
            makeCard($0, userID: userID, companyID: company.id)
        }
        let loans = selectedAccounts.filter { $0.type == "loan" }.map {
            makeLoan($0, userID: userID, companyID: company.id)
        }

        isFinalizing = true
        Task { @MainActor in
            do {
                try await vm.saveFinancialInstitutionCascade(
                    institution: institution,
                    cards: cards,
                    loans: loans,
                    appState: appState
                )

                if let plaidItemId {
                    struct LinkRequest: Encodable {
                        let item_id: String
                        let institution_id: String
                    }
                    let request = LinkRequest(item_id: plaidItemId, institution_id: institution.id.uuidString)
                    let options = FunctionInvokeOptions(body: try JSONEncoder().encode(request))
                    try await SupabaseService.shared.client.functions.invoke("link-plaid-institution", options: options)
                    try? await PlaidService.shared.syncLatestAvailableData(institutionId: institution.id)
                }

                isFinalizing = false
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                completeFlow()
            } catch {
                isFinalizing = false
                errorMessage = "Your entity is safe, but the selected accounts couldn’t be added. Try again to finish the connection."
            }
        }
    }

    private func makeInstitutionAccount(_ account: PlaidService.PlaidAccount) -> InstitutionAccount {
        InstitutionAccount(
            id: account.account_id,
            plaidAccountId: account.account_id,
            plaidAccountType: layout.isStandardIPhone ? account.type : nil,
            name: account.official_name ?? account.name,
            type: (account.subtype ?? account.type).capitalized,
            last4: account.mask ?? String(account.account_id.suffix(4)),
            accountNumber: account.account_number,
            routingNumber: account.routing_number,
            wireRoutingNumber: account.wire_routing_number,
            isTokenizedAccountNumber: account.is_tokenized_account_number,
            balance: account.balances.current ?? account.balances.available ?? 0,
            availableBalance: account.balances.available,
            currency: account.balances.iso_currency_code ?? account.balances.unofficial_currency_code ?? "USD",
            apy: account.apy,
            ownershipType: account.ownership_type,
            verificationStatus: account.verification_status,
            persistentAccountId: account.persistent_account_id
        )
    }

    private func makeCard(_ account: PlaidService.PlaidAccount, userID: UUID, companyID: UUID) -> FinancialCard {
        let dueDate = plaidDate(account.liability_details?.next_payment_due_date)
        return FinancialCard(
            userId: userID,
            companyId: companyID,
            name: account.name,
            institutionName: plaidInstitutionName,
            last4: account.mask ?? String(account.account_id.suffix(4)),
            type: "Credit",
            limit: account.balances.limit ?? 0,
            paidOn: dueDate.map { String(Calendar.current.component(.day, from: $0)) },
            balance: account.balances.current ?? account.balances.available ?? 0,
            moPayment: account.liability_details?.effectiveMinimumPayment ?? 0,
            apr: account.liability_details?.effectiveAPR ?? 0,
            plaidAccountId: account.account_id
        )
    }

    private func makeLoan(_ account: PlaidService.PlaidAccount, userID: UUID, companyID: UUID) -> Loan {
        let details = account.liability_details
        let balance = account.balances.current ?? account.balances.available ?? 0
        let term = details?.loan_term ?? "0 months"
        let parsedTerm = plaidTerm(term)
        return Loan(
            userId: userID,
            companyId: companyID,
            lender: plaidInstitutionName,
            name: details?.loan_name ?? account.name,
            principalAmount: details?.origination_principal_amount ?? balance,
            remainingBalance: balance,
            interestRate: details?.effectiveAPR ?? 0,
            term: term,
            termYears: parsedTerm.years,
            termMonths: parsedTerm.months,
            monthlyPayment: details?.effectiveMinimumPayment ?? 0,
            startDate: plaidDate(details?.origination_date) ?? Date(),
            maturityDate: plaidDate(details?.maturity_date ?? details?.expected_payoff_date),
            nextPaymentAt: plaidDate(details?.next_payment_due_date),
            plaidAccountId: account.account_id
        )
    }

    private func inferredInstitutionURL(_ value: String) -> String? {
        let cleaned = value.lowercased().filter { $0.isLetter || $0.isNumber }
        return cleaned.isEmpty ? nil : cleaned + ".com"
    }

    private func plaidDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: value)
    }

    private func plaidTerm(_ value: String) -> (years: Int, months: Int) {
        let number = Int(value.split(separator: " ").first ?? "") ?? 0
        if value.lowercased().contains("year") { return (number, 0) }
        return (number / 12, number % 12)
    }

    private func completeFlow() {
        guard let createdCompany else { return }
        dismiss()
        onComplete(createdCompany)
    }
}

private struct NewEntityPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var enabledBackground: Color = .miloomGold
    var enabledForeground: Color = Color(hex: "#121212")

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? enabledForeground : Color.white.opacity(0.34))
            .background(
                isEnabled ? enabledBackground : Color.white.opacity(0.07),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.16), value: configuration.isPressed)
    }
}

struct EditCompanySheet: View {
    @Environment(AppState.self) private var appState
    @Environment(AuthViewModel.self) private var authViewModel
    @Environment(AccessController.self) private var accessController
    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStateManager.self) private var onboardingState
    @Bindable var vm: AppViewModel
    var company: Company?

    @State private var name: String = ""
    @State private var structure: String = "Individual"
    @State private var entityCategory: String = "Personal"
    @State private var colorHex: String = "#000000"
    @State private var website: String = ""
    @State private var logoData: Data? = nil
    @State private var selectedPhoto: PhotosPickerItem? = nil
    @State private var showDeleteConfirm = false
    @State private var showShareSheet = false
    @State private var showPremiumUpgrade = false

    var isEditing: Bool { company != nil }

    private var isViewer: Bool {
        shareRole == "Viewer"
    }

    private var shareRole: String? {
        guard let cId = company?.id, let userId = authViewModel.currentUser?.id else { return nil }
        return appState.resourceShares.first(where: {
            $0.resourceId == cId && $0.resourceType == "company" && $0.userId == userId
        })?.role
    }

    private var sharedBy: String? {
        guard let cId = company?.id, let userId = authViewModel.currentUser?.id else { return nil }
        return appState.resourceShares.first(where: {
            $0.resourceId == cId && $0.resourceType == "company" && $0.userId == userId
        })?.senderEmail
    }

    private var isSharedWithMe: Bool {
        guard let company = company, let currentUserId = authViewModel.currentUser?.id else { return false }
        return company.userId != currentUserId
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if isSharedWithMe {
                        HStack(spacing: 8) {
                            Image(systemName: "person.2.fill")
                            Text("Shared with you • \(shareRole ?? "Viewer")")
                            Spacer()
                            if let sender = sharedBy {
                                Text(sender)
                                    .lineLimit(1)
                                    .foregroundStyle(Color.white.opacity(0.6))
                            }
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color(hex: "#818cf8"))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Color(hex: "#4f46e5").opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color(hex: "#818cf8").opacity(0.3), lineWidth: 1))
                    }

                    if let company {
                        ResourceConnectionsSection(
                            reference: ResourceReference(kind: .company, resourceId: company.id)
                        )
                    }

                    Group {
                        // MARK: - Business Identity Card
                        ZifrSheetCard(title: "BUSINESS IDENTITY", icon: "building.2.fill") {
                            VStack(spacing: 14) {
                                // Entity Name Row
                                HStack(spacing: 14) {
                                    ZStack {
                                        if let data = logoData, let ui = UIImage(data: data) {
                                            Image(uiImage: ui)
                                                .resizable()
                                                .scaledToFill()
                                        } else {
                                            ZStack {
                                                Color(hex: colorHex)
                                                Text(name.isEmpty ? "?" : String(name.prefix(1)).uppercased())
                                                    .font(.system(size: 28, weight: .black, design: .rounded))
                                                    .foregroundStyle(.white)
                                            }
                                        }
                                        
                                        if logoData != nil {
                                            Button { logoData = nil } label: {
                                                Image(systemName: "xmark.circle.fill")
                                                    .foregroundStyle(.red, .white)
                                                    .font(.system(size: 20))
                                            }
                                            .padding(4)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                            .offset(x: 8, y: -8)
                                        }
                                    }
                                    .frame(width: 70, height: 70)
                                    .clipShape(RoundedRectangle(cornerRadius: 18))
                                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.1), lineWidth: 1))
                                    .onTapGesture {
                                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                        let colors = Company.brandColors
                                        if let currentIndex = colors.firstIndex(where: { $0.caseInsensitiveCompare(colorHex) == .orderedSame }) {
                                            let nextIndex = (currentIndex + 1) % colors.count
                                            withAnimation(.spring(response: 0.3)) {
                                                colorHex = colors[nextIndex]
                                            }
                                        } else {
                                            colorHex = colors.first ?? "#4f46e5"
                                        }
                                        logoData = nil // tapping color box clears logo to show color
                                    }
                                    
                                    formSection {
                                        PremiumInputField(label: "BUSINESS NAME", placeholder: "Acme Holdings LLC", text: $name, textContentType: .organizationName)
                                    }
                                }

                                // Website Row
                                HStack(spacing: 12) {
                                    formSection {
                                        PremiumInputField(label: "WEBSITE", placeholder: "acme.com", text: $website, keyboardType: .URL, textContentType: .URL)
                                    }
                                    
                                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                                        VStack(spacing: 4) {
                                            Image(systemName: "square.and.arrow.up")
                                                .font(.system(size: 18, weight: .semibold))
                                            Text("UPLOAD")
                                                .font(.system(size: 9, weight: .black))
                                                .tracking(1)
                                        }
                                        .foregroundStyle(Color.white.opacity(0.8))
                                        .frame(width: 72)
                                        .frame(maxHeight: .infinity)
                                        .background(Color(hex: "#2C2C2E"))
                                        .clipShape(RoundedRectangle(cornerRadius: 12))
                                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                                    }
                                    .onChange(of: selectedPhoto) { _, item in
                                        Task {
                                            if let data = try? await item?.loadTransferable(type: Data.self) {
                                                logoData = data
                                            }
                                        }
                                    }
                                }
                                .fixedSize(horizontal: false, vertical: true)

                                // Entity Category
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("BUSINESS CATEGORY")
                                        .font(.system(size: 12, weight: .regular))
                                        .foregroundStyle(Color.white.opacity(0.45))
                                        .padding(.horizontal, 2)
                                    
                                    CustomSegmentedControl(options: ["Personal", "Business"], selection: $entityCategory)
                                    .simultaneousGesture(TapGesture().onEnded {
                                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                    })
                                    .onChange(of: entityCategory) { _, newValue in
                                        if newValue == "Personal" {
                                            structure = "Individual"
                                        } else {
                                            structure = "LLC"
                                        }
                                    }
                                }

                                // Structure Picker
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("BUSINESS STRUCTURE")
                                        .font(.system(size: 12, weight: .regular))
                                        .foregroundStyle(Color.white.opacity(0.45))
                                        .padding(.horizontal, 2)
                                    
                                    Picker("Select Structure", selection: $structure) {
                                        if entityCategory == "Personal" {
                                            Text("Household").tag("Household")
                                            Text("Individual").tag("Individual")
                                        } else {
                                            ForEach(Company.structures.filter { $0 != "Personal" && $0 != "Household" && $0 != "Individual" }, id: \.self) { s in
                                                Text(s).tag(s)
                                            }
                                        }
                                    }
                                    .pickerStyle(.wheel)
                                    .frame(height: 120)
                                    .frame(maxWidth: .infinity)
                                    .background(Color(hex: "#2C2C2E"))
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                                    .simultaneousGesture(DragGesture().onChanged { _ in
                                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                                    })
                                }
                            }
                        }

                        // MARK: - App Navigation Card
                        ZifrSheetCard(title: "APP NAVIGATION", icon: "arrow.triangle.turn.up.right.diamond.fill") {
                            VStack(spacing: 12) {
                                // Demo Account Toggle
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text("Demo Account")
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundStyle(.white)
                                        Text("Show dummy demo account data across the app")
                                            .font(.system(size: 11, weight: .regular))
                                            .foregroundStyle(Color.white.opacity(0.5))
                                    }
                                    Spacer()
                                    Toggle("", isOn: Binding(
                                        get: {
                                            appState.companies.contains(where: { $0.id == DummyDataSeeder.dummyCompanyId })
                                        },
                                        set: { enable in
                                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                            if enable {
                                                let userId = authViewModel.currentUser?.id ?? UUID()
                                                DummyDataSeeder.seed(appState: appState, userId: userId, force: true)
                                            } else {
                                                DummyDataSeeder.purge(appState: appState)
                                                if company?.id == DummyDataSeeder.dummyCompanyId {
                                                    dismiss()
                                                }
                                            }
                                        }
                                    ))
                                    .labelsHidden()
                                    .tint(Color.zifrGreen)
                                }
                                .padding(.horizontal, 14)
                                .frame(height: 52)
                                .background(Color(hex: "#2C2C2E"))
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))

                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    dismiss()
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                        vm.returnToDashboard()
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                                            onboardingState.startTutorial()
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "play.circle")
                                            .font(.system(size: 16))
                                        Text("Replay Tutorial")
                                            .font(.system(size: 14, weight: .semibold))
                                    }
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                }
                                .buttonStyle(MiloomSecondaryButtonStyle())
                            }
                        }

                        // MARK: - Actions Card
                        if isEditing && (!isSharedWithMe || shareRole == "Admin") {
                            ZifrSheetCard(title: "ACTIONS", icon: "slider.horizontal.3") {
                                VStack(spacing: 12) {
                                    // Share Entity
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        showShareSheet = true
                                    } label: {
                                        VStack(spacing: 4) {
                                            HStack(spacing: 6) {
                                                Image(systemName: "person.crop.circle.badge.plus")
                                                Text("Share Business")
                                            }
                                            .font(.system(size: 13, weight: .semibold))
                                            Text("Invite collaborators to access this business")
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

                        if isEditing {
                            // ── Unencapsulated Bottom Delete / Leave Button ─────
                            Button(role: .destructive) {
                                UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                                showDeleteConfirm = true
                            } label: {
                                HStack {
                                    Spacer()
                                    Image(systemName: company?.userId != authViewModel.currentUser?.id ? "rectangle.portrait.and.arrow.right" : "trash")
                                    Text(company?.userId != authViewModel.currentUser?.id ? "Leave Company" : "Delete \(name.isEmpty ? "Business" : name)")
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
                                company?.userId != authViewModel.currentUser?.id ? "Leave Company" : "Delete \"\(name.isEmpty ? "this business" : name)\"?",
                                isPresented: $showDeleteConfirm,
                                titleVisibility: .visible
                            ) {
                                Button(company?.userId != authViewModel.currentUser?.id ? "Leave" : "Delete Business", role: .destructive) {
                                    if let company { vm.deleteCompany(company, appState: appState, currentUserId: authViewModel.currentUser?.id) }
                                    dismiss()
                                }
                                Button("Cancel", role: .cancel) {}
                            } message: {
                                if company?.userId != authViewModel.currentUser?.id {
                                    Text("Are you sure you want to leave this company? It will be removed from your dashboard.")
                                } else {
                                    Text("This will permanently delete this entity and all associated data for everyone. This action cannot be undone.")
                                }
                            }
                        }
                    } // End Group
                    .disabled(isViewer)
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(
                Color(hex: "#1C1C1E")
                    .ignoresSafeArea()
                    .onTapGesture {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }
            )
            .navigationTitle(isEditing ? "Edit Business" : "New Business")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(isEditing ? "Edit Business" : "New Business")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color(hex: "#C1AA78"))
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if !isViewer {
                        Button("Save") {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            if save() { dismiss() }
                        }
                        .fontWeight(.semibold)
                        .tint((hasChanges && !name.isEmpty) ? .green : nil)
                        .disabled(!hasChanges || name.isEmpty)
                    }
                }
            }
        }
        .onAppear { prefill() }
        .sheet(isPresented: $showShareSheet) {
            if let c = company {
                ShareEntitySheet(resourceId: c.id, resourceType: "company", resourceTitle: c.name)
            }
        }
        .sheet(isPresented: $showPremiumUpgrade) {
            PremiumUpgradeView(gate: accessController.pendingGate)
        }
    }

    private var hasChanges: Bool {
        if let c = company {
            let colorChanged = colorHex.caseInsensitiveCompare(c.colorHex) != .orderedSame
            return name != c.name ||
                   structure != c.structure ||
                   entityCategory != ( (c.structure == "Individual" || c.structure == "Household") ? "Personal" : "Business" ) ||
                   colorChanged ||
                   website != c.website ||
                   logoData != c.logoData
        } else {
            return !name.isEmpty
        }
    }

    private func prefill() {
        guard let c = company else { return }
        name = c.name
        structure = c.structure
        entityCategory = (c.structure == "Individual" || c.structure == "Household") ? "Personal" : "Business"
        colorHex = c.colorHex.lowercased()
        website = c.website ?? ""
        logoData = c.logoData
    }

    @discardableResult
    private func save() -> Bool {
        let normalizedHex = colorHex.lowercased()
        if let c = company {
            var updated = c
            updated.name = name; updated.structure = structure; updated.colorHex = normalizedHex
            updated.website = website; updated.logoData = logoData
            vm.updateCompany(updated, appState: appState)
        } else {
            guard accessController.request(
                .additionalCompany,
                source: "company_editor",
                appState: appState,
                userId: authViewModel.currentUser?.id
            ) else {
                showPremiumUpgrade = true
                return false
            }
            // Get user ID synchronously from the AuthViewModel
            if let userId = authViewModel.currentUser?.id {
                vm.addCompany(appState: appState, userId: userId, name: name, structure: structure, colorHex: normalizedHex, logoData: logoData, website: website)
            } else {
                AppDiagnostics.failure("company", "create_without_authenticated_user")
                appState.error = "Your session is no longer available. Please sign in again before creating a company."
                return false
            }
        }
        return true
    }


}

// MARK: - Helpers

private func formSection<Content: View>(@ViewBuilder content: () -> Content) -> some View {
    VStack(spacing: 14) { content() }
}

// MARK: - Sharing UI

private func phoneSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
        Text(title).phoneSectionHeading()
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.tileInset, content: content)
            .padding(PhoneBentoSpacing.panelInset)
            .background { PhoneReportSectionGlass() }
    }
}

struct DuoShareScopeSummary: View {
    let resourceType: String
    let resourceTitle: String
    let entityName: String?

    private var type: String { resourceType.lowercased() }
    private var scope: EntitySharingScope? { EntitySharingScope(rawValue: type) }

    static func title(for type: String, named title: String) -> String {
        if let scope = EntitySharingScope(rawValue: type.lowercased()), scope != .company {
            return scope.title
        }
        return title
    }

    private var context: String? {
        if scope == .company { return EntitySharingScope.company.title }
        guard let entityName, !entityName.isEmpty else { return nil }
        switch type {
        case "institution": return "Institution · \(entityName)"
        case "card": return "Card · \(entityName)"
        case "loan": return "Loan · \(entityName)"
        case "subscription": return "Service · \(entityName)"
        case "document": return "Document · \(entityName)"
        default: return entityName
        }
    }

    private var icon: String {
        if let scope { return scope.icon }
        switch type {
        case "institution": return "building.columns"
        case "card": return "creditcard"
        case "loan": return "banknote"
        case "subscription": return "square.3.layers.3d"
        default: return iconForResourceType(type)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: PhoneBentoSpacing.tileInset) {
            Image(systemName: icon)
                .font(.title3.weight(.medium))
                .foregroundStyle(Color.miloomGold)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text(Self.title(for: type, named: resourceTitle))
                    .font(PhoneBentoStyle.detailTitle)
                    .foregroundStyle(.white)
                if let context {
                    Text(context)
                        .font(.subheadline)
                        .foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ShareEntitySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(AppState.self) private var appState
    @Environment(AuthViewModel.self) private var authVM
    @Environment(AccessController.self) private var accessController
    let resourceId: UUID
    let resourceType: String
    let resourceTitle: String
    
    @State private var email: String = ""
    @State private var role: String = "Viewer"
    @State private var isSending = false
    @State private var successMessage: String?
    @State private var warningMessage: String?
    @State private var errorMessage: String?
    @State private var showingPremiumUpgrade = false
    @State private var delivery: InvitationDelivery?

    private struct InvitationDelivery {
        let email: String
        let role: String
        let result: ShareInviteResult

        var title: LocalizedStringKey {
            switch result {
            case .sharedDirectly: return "Access granted"
            case .invitationEmailSent: return "Invitation pending"
            case .invitationCreatedEmailFailed: return "Invitation saved"
            }
        }

        var message: LocalizedStringKey {
            switch result {
            case .sharedDirectly:
                return "This person can access the shared scope now."
            case .invitationEmailSent:
                return "The email was sent. Access starts when the recipient accepts. Manage the invitation in Collaborators & Sharing."
            case .invitationCreatedEmailFailed:
                return "The email couldn’t be delivered. The invitation is still pending in Collaborators & Sharing."
            }
        }

        var symbol: String {
            switch result {
            case .sharedDirectly: return "checkmark.circle.fill"
            case .invitationEmailSent: return "envelope.badge"
            case .invitationCreatedEmailFailed: return "exclamationmark.circle.fill"
            }
        }
    }

    private var containingCompanyId: UUID? {
        switch resourceType.lowercased() {
        case "company", "all_subscriptions", "all_documents", "all_financials", "all_institutions":
            return resourceId
        case "subscription":
            return appState.subscriptions.first(where: { $0.id == resourceId })?.companyId
        case "institution":
            return appState.institutions.first(where: { $0.id == resourceId })?.companyId
        case "card":
            return appState.cards.first(where: { $0.id == resourceId })?.companyId
        case "loan":
            return appState.loans.first(where: { $0.id == resourceId })?.companyId
        case "document":
            return appState.documents.first(where: { $0.id == resourceId })?.companyId
        default:
            return nil
        }
    }

    private var companyName: String? {
        guard let id = containingCompanyId else { return nil }
        return appState.companies.first { $0.id == id }?.name
    }

    private var duoScopeSummary: DuoShareScopeSummary {
        DuoShareScopeSummary(resourceType: resourceType, resourceTitle: resourceTitle, entityName: companyName)
    }

    private var isDelegatedAdmin: Bool {
        guard let userId = authVM.currentUser?.id,
              let companyId = containingCompanyId,
              let company = appState.companies.first(where: { $0.id == companyId }),
              company.userId != userId else { return false }
        return appState.resourceShares.contains {
            $0.userId == userId && $0.resourceId == companyId
                && $0.resourceType == "company" && $0.role == "Admin"
        }
    }

    private var canManageSharing: Bool {
        guard let userId = authVM.currentUser?.id,
              let companyId = containingCompanyId,
              let company = appState.companies.first(where: { $0.id == companyId }) else { return false }
        return company.userId == userId || isDelegatedAdmin
    }
    
    private var roles: [String] {
        EntitySharingScope.allowedRoles(resourceType: resourceType, isEntityAdmin: isDelegatedAdmin)
    }
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: layout.usesV3Appearance ? PhoneBentoSpacing.section : 20) {
                    if layout.isDuoDevice, let delivery {
                        deliveryReceipt(delivery)
                    } else if layout.usesV3Appearance {
                        phoneForm.disabled(layout.isDuoDevice && isSending)
                    } else {
                        legacyForm
                    }

                    if let error = errorMessage {
                        shareStatusBanner(
                            message: error,
                            systemImage: "exclamationmark.triangle.fill",
                            color: .red
                        )
                    }

                    if let success = successMessage {
                        shareStatusBanner(
                            message: success,
                            systemImage: "checkmark.circle.fill",
                            color: .green
                        )
                    }

                    if let warning = warningMessage {
                        shareStatusBanner(
                            message: warning,
                            systemImage: "exclamationmark.triangle.fill",
                            color: .orange
                        )
                    }
                }
                .padding(.horizontal, layout.usesV3Appearance ? PhoneCommandCenterContentWidth.sideInset : 20)
                .padding(.top, 16)
                .padding(.bottom, 40)
                .contentShape(Rectangle())
                .onTapGesture {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(layout.usesV3Appearance ? .hidden : .automatic)
            .background {
                if layout.usesV3Appearance { PhoneReportLightLeak().ignoresSafeArea() }
                else { Color(hex: "#1C1C1E").ignoresSafeArea() }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(hex: "#1C1C1E"), for: .navigationBar)
            .toolbarBackground(layout.usesV3Appearance ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    if layout.usesV3Appearance {
                        Text(layout.isDuoDevice ? "SHARE ACCESS" : "SHARE")
                            .font(.callout.weight(.semibold)).foregroundStyle(.white)
                            .accessibilityAddTraits(.isHeader)
                    } else {
                        Text("Share \(resourceTitle)")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Color(hex: "#C1AA78"))
                            .lineLimit(1)
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    if delivery == nil {
                        Button("Cancel") { dismiss() }
                            .disabled(layout.isDuoDevice && isSending)
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if delivery != nil {
                        Button("Done") { dismiss() }.fontWeight(.semibold)
                    } else {
                        Button {
                            sendInvite()
                        } label: {
                            if isSending {
                                MiloomLoadingIndicator()
                                    .tint(layout.usesV3Appearance ? Color.white : .green)
                            } else {
                                Text(layout.isDuoDevice ? "Send invite" : "Send")
                                    .fontWeight(.semibold)
                            }
                        }
                        .tint(canSend && !isSending ? (layout.usesV3Appearance ? PhoneBentoStyle.activeReportTile : .green) : nil)
                        .disabled(!canSend || isSending)
                        .accessibilityIdentifier("share.invite.send")
                    }
                }
            }
        }
        .interactiveDismissDisabled(layout.isDuoDevice && isSending)
        .preferredColorScheme(layout.usesV3Appearance ? .dark : nil)
        .sheet(isPresented: $showingPremiumUpgrade) {
            PremiumUpgradeView(gate: accessController.pendingGate)
        }
    }

    @ViewBuilder
    private var phoneForm: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.tileInset) {
            if layout.isDuoDevice {
                duoScopeSummary
            } else {
                HStack(alignment: .center, spacing: PhoneBentoSpacing.tileInset) {
                    Image(systemName: iconForResourceType(resourceType))
                        .font(.title3.weight(.medium))
                        .foregroundStyle(Color.miloomGold)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                        Text(resourceTitle).font(PhoneBentoStyle.detailTitle).foregroundStyle(.white)
                        if let scope = EntitySharingScope(rawValue: resourceType), scope != .company,
                           let entity = appState.companies.first(where: { $0.id == resourceId }) {
                            Text("In \(entity.name)").font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        }
                    }
                }
            }
            if !layout.isDuoDevice || isDelegatedAdmin {
                Text(invitationGuidance)
                    .font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
            }
            if let scope = EntitySharingScope(rawValue: resourceType) {
                Text(scope.explanation).font(.footnote).foregroundStyle(PhoneBentoStyle.secondaryInk)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(PhoneBentoSpacing.panelInset)
        .background { PhoneReportSectionGlass() }

        phoneSection("Collaborator email") {
            TextField("name@example.com", text: $email)
                .accessibilityLabel("Collaborator email")
                .keyboardType(.emailAddress)
                .textContentType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.body)
                .padding(.horizontal, PhoneBentoSpacing.tileInset)
                .frame(minHeight: 44)
                .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 11))
        }
        phoneSection("Access level") {
            PhoneReportPillPicker(options: roles, selection: $role) { Text($0) }
                .accessibilityLabel("Access level")
            Text(roleDescription)
                .font(.footnote).foregroundStyle(PhoneBentoStyle.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func deliveryReceipt(_ delivery: InvitationDelivery) -> some View {
        PhoneReviewPanel(title: Text(delivery.title)) {
            Label(delivery.message, systemImage: delivery.symbol)
                .font(.subheadline)
                .foregroundStyle(PhoneBentoStyle.secondaryInk)
                .frame(maxWidth: .infinity, alignment: .leading)
            Divider()
            duoScopeSummary
            Divider()
            LabeledContent("Recipient", value: delivery.email)
            LabeledContent("Access level", value: delivery.role)
        }
        .foregroundStyle(.white)
        .accessibilityIdentifier("share.invite.receipt")
    }

    private var invitationGuidance: LocalizedStringKey {
        isDelegatedAdmin
            ? "As an entity Admin, you can invite Viewers to this resource."
            : "Invite a collaborator to access this resource."
    }

    @ViewBuilder
    private var legacyForm: some View {
        ZifrSheetCard(title: "SHARE RESOURCE", icon: iconForResourceType(resourceType)) {
            HStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color(hex: "#2C2C2E"))

                    Image(systemName: iconForResourceType(resourceType))
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Color(hex: "#C1AA78"))
                }
                .frame(width: 52, height: 52)
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.white.opacity(0.06), lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 4) {
                    Text(resourceTitle)
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    Text(invitationGuidance)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.48))
                        .fixedSize(horizontal: false, vertical: true)

                    if let scope = EntitySharingScope(rawValue: resourceType) {
                        if scope != .company,
                           let entity = appState.companies.first(where: { $0.id == resourceId }) {
                            Text("In \(entity.name)")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Color(hex: "#C1AA78"))
                        }
                        Text(scope.explanation)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 0)
            }
        }

        ZifrSheetCard(title: "INVITE COLLABORATOR", icon: "envelope.badge") {
            ZifrField(
                label: "COLLABORATOR EMAIL",
                placeholder: "name@example.com",
                text: $email,
                keyboardType: .emailAddress,
                textContentType: .emailAddress
            )
        }

        ZifrSheetCard(title: "ACCESS LEVEL", icon: "person.badge.key") {
            VStack(alignment: .leading, spacing: 12) {
                CustomSegmentedControl(options: roles, selection: $role)

                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(hex: "#C1AA78").opacity(0.8))
                        .padding(.top, 1)

                    Text(roleDescription)
                        .font(.system(size: 11, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.48))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var canSend: Bool {
        canManageSharing && roles.contains(role)
            && !email.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var roleDescription: String {
        switch role {
        case "Admin":
            return "Entity-wide editing and Viewer management. Only the owner can manage Editors and Admins, block people, or grant password access."
        case "Editor":
            return "Can edit this resource’s business details. Passwords remain owner-only for now."
        default:
            return isDelegatedAdmin
                ? "Viewer access only. The owner manages Editors, Admins, blocks, and passwords."
                : "Can view this resource’s non-secret details without making changes."
        }
    }

    private func shareStatusBanner(message: String, systemImage: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(color)

            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(color.opacity(0.35), lineWidth: 1)
        )
    }
    
    private func sendInvite() {
        guard canSend, !isSending, delivery == nil else { return }
        let cleanedEmail = email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let submittedRole = role
        let delegated = isDelegatedAdmin
        guard accessController.request(
            .guestCollaboration,
            source: "share_invitation",
            appState: appState,
            userId: authVM.currentUser?.id
        ) else {
            showingPremiumUpgrade = true
            return
        }
        isSending = true
        errorMessage = nil
        successMessage = nil
        warningMessage = nil
        
        Task {
            do {
                let result: ShareInviteResult
                if delegated {
                    result = try await DataRepository.shared.inviteViewerAsEntityAdmin(
                        email: cleanedEmail,
                        resourceId: resourceId,
                        resourceType: resourceType
                    )
                } else {
                    result = try await DataRepository.shared.inviteUser(
                        email: cleanedEmail,
                        role: submittedRole,
                        resourceId: resourceId,
                        resourceType: resourceType
                    )
                }

                switch result {
                case .sharedDirectly:
                    await DataRepository.shared.logSecurityEvent(
                        title: "Resource Shared",
                        message: "You granted \(cleanedEmail) access to \(resourceTitle)."
                    )
                case .invitationEmailSent:
                    await DataRepository.shared.logSecurityEvent(
                        title: "Invitation Sent",
                        message: "You invited \(cleanedEmail) to \(resourceTitle)."
                    )
                case .invitationCreatedEmailFailed:
                    await DataRepository.shared.logSecurityEvent(
                        title: "Invitation Created",
                        message: "You invited \(cleanedEmail) to \(resourceTitle), but email delivery failed."
                    )
                }

                await MainActor.run {
                    isSending = false
                    let generator = UINotificationFeedbackGenerator()

                    if layout.isDuoDevice {
                        delivery = InvitationDelivery(email: cleanedEmail, role: submittedRole, result: result)
                        if case .invitationCreatedEmailFailed = result {
                            generator.notificationOccurred(.warning)
                        } else {
                            generator.notificationOccurred(.success)
                        }
                        return
                    }

                    switch result {
                    case .sharedDirectly:
                        successMessage = "Access granted successfully."
                        generator.notificationOccurred(.success)
                    case .invitationEmailSent:
                        successMessage = "Invitation sent successfully."
                        generator.notificationOccurred(.success)
                    case .invitationCreatedEmailFailed:
                        warningMessage = "The invitation was created, but the email couldn’t be delivered. Review it in Collaborators & Sharing."
                        generator.notificationOccurred(.warning)
                        return
                    }

                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        dismiss()
                    }
                }
            } catch {
                await MainActor.run {
                    isSending = false
                    errorMessage = error.localizedDescription
                    let generator = UINotificationFeedbackGenerator()
                    generator.notificationOccurred(.error)
                }
            }
        }
    }
}

private func iconForResourceType(_ type: String) -> String {
    switch type {
    case "company": return "building.2.crop.circle"
    case "all_subscriptions", "subscription": return "repeat.circle"
    case "all_documents", "document": return "doc.text"
    case "all_financials", "all_institutions", "institution", "card", "loan": return "dollarsign.circle"
    default: return "person.crop.circle.badge.plus"
    }
}
