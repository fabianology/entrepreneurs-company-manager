import SwiftUI
import Supabase
import LocalAuthentication

private struct AdminProButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .offset(y: configuration.isPressed ? 3 : 0)
            .brightness(configuration.isPressed ? -0.04 : 0)
            .animation(.easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

private struct DuoAdminDetailCloseKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var duoAdminDetailClose: (() -> Void)? {
        get { self[DuoAdminDetailCloseKey.self] }
        set { self[DuoAdminDetailCloseKey.self] = newValue }
    }
}

private struct AdminSettingsNavigation<Content: View>: View {
    @Environment(\.duoAdminDetailClose) private var duoAdminDetailClose
    @ViewBuilder let content: () -> Content

    var body: some View {
        if duoAdminDetailClose == nil {
            NavigationStack(root: content)
        } else {
            content()
        }
    }
}

struct AdminSettingsView: View {
    private enum Detail: Hashable {
        case membership, profile, inbox, alerts, export, vault, linkedAccounts
        case collaborators, sharedItems, sessions, signOut, deleteAccount
    }

    private enum MembershipSheet: String, Identifiable {
        case details, plans

        var id: String { rawValue }
    }

    @State private var detail: Detail = .membership
    @Environment(MiloomDuoLayoutState.self) private var duoLayout
    @Environment(\.layoutDirection) private var layoutDirection
    @Bindable var vm: AppViewModel
    @Environment(AuthViewModel.self) private var authVM
    @Environment(\.dismiss) private var dismiss
    @Environment(AppState.self) private var appState
    @Environment(AccessController.self) private var accessController
    @Environment(NotificationRouteCoordinator.self) private var notificationRouter
    
    @State private var userEmail: String = "Loading..."
    @AppStorage("autoLockTimeout") private var autoLockTimeout: Int = 0
    @AppStorage("aiConsentStatus") private var aiConsentStatus: String = "unset"
    @State private var showingExportAlert: Bool = false
    @State private var showingDeleteAccountSheet: Bool = false
    @State private var showingEditProfile: Bool = false
    @State private var membershipSheet: MembershipSheet?
    @State private var showingMessages: Bool = false
    @State private var showingNotificationPreferences: Bool = false
    @State private var showingLinkedAccounts: Bool = false
    @State private var showingCollaborators: Bool = false
    @State private var showingSharedItems = false
    @State private var collaboratorsSheetNeedsDismissal = false
    @State private var showingActiveSessions: Bool = false
    @State private var showingVaultSecurity: Bool = false
    
    private var activeInstitutions: [Institution] {
        let linkedInstitutionIds = Set(
            appState.plaidItems
                .filter(\.representsLinkedInstitution)
                .compactMap(\.institutionId)
        )
        return appState.institutions.filter { inst in
            linkedInstitutionIds.contains(inst.id)
                && appState.companies.contains { $0.id == inst.companyId }
        }
    }

    private var notificationPreferencesSummary: String {
        let weeklyEnabled = appState.userPreferences?.weeklyBriefingEnabled ?? true
        let immediateEnabled = appState.userPreferences?.criticalAlertsEnabled ?? false
        guard !appState.alertRules.isEmpty else { return "Loading alert preferences…" }
        let enabledRuleCount = appState.alertRules.filter(\.enabled).count

        let delivery: String
        switch (weeklyEnabled, immediateEnabled) {
        case (true, true): delivery = "Weekly + immediate"
        case (true, false): delivery = "Weekly push"
        case (false, true): delivery = "Immediate alerts"
        case (false, false): delivery = "In-app only"
        }

        let rules = "\(enabledRuleCount) alert rule\(enabledRuleCount == 1 ? "" : "s")"
        return "\(delivery) · \(rules)"
    }

    var body: some View {
        Group {
            if duoLayout.usesExpandedLandscape { duoAdmin }
            else if hasDuoAdminSidebar { compactDuoAdmin }
            else if duoLayout.usesV3Appearance { phoneAdmin }
            else { legacyAdmin }
        }
        .ignoresSafeArea(.container, edges: duoLayout.extendsContentToBottomEdge ? .bottom : [])
        .navigationBarHidden(true)
        .onReceive(NotificationCenter.default.publisher(for: .miloomInvitationLinkOpened)) { notification in
            guard collaboratorsSheetNeedsDismissal else { return }
            (notification.object as? InvitationPresentationRequest)?.waitsForCollaboratorsDismissal = true
            showingCollaborators = false
        }
        .gesture(
            DragGesture()
                .onEnded { value in
                    if value.translation.width > 50 && abs(value.translation.height) < 50 {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        dismiss()
                    }
                }
        )
        .alert("Export Data", isPresented: $showingExportAlert) {
            Button("Cancel", role: .cancel) { }
            Button("Export (JSON)") {
                // Trigger export
            }
        } message: {
            Text("A secure download link containing all your company and financial data will be generated.")
        }
        .sheet(isPresented: $showingDeleteAccountSheet) {
            DeleteAccountView()
                .environment(authVM)
        }
        .task {
            if let session = try? await SupabaseService.shared.client.auth.session {
                await MainActor.run {
                    self.userEmail = session.user.email ?? "User"
                }
            } else {
                await MainActor.run { self.userEmail = "User" }
            }
            await authVM.fetchActiveSessions()
        }
        .sheet(isPresented: $showingEditProfile) {
            EditProfileView(userEmail: $userEmail)
                .environment(authVM)
        }
        .sheet(item: $membershipSheet) { sheet in
            switch sheet {
            case .details:
                DuoAdminMembershipView(close: { membershipSheet = nil }) { membershipSheet = .plans }
            case .plans:
                PremiumUpgradeView()
                    .environment(authVM)
            }
        }
        .sheet(isPresented: $showingMessages) {
            NotificationInboxView(vm: vm, onOpenRoute: openInboxRoute)
        }
        .sheet(isPresented: $showingNotificationPreferences) {
            BriefingPreferencesSheet()
        }
        .sheet(isPresented: $showingLinkedAccounts) {
            LinkedAccountsSheet(vm: vm, appState: appState)
        }
        .sheet(isPresented: $showingCollaborators, onDismiss: {
            collaboratorsSheetNeedsDismissal = false
            NotificationCenter.default.post(name: .miloomInvitationCoverDismissed, object: nil)
        }) {
            CollaboratorsSheet(vm: vm, appState: appState)
        }
        .sheet(isPresented: $showingActiveSessions) {
            ActiveSessionsSheet()
                .environment(authVM)
        }
        .sheet(isPresented: $showingVaultSecurity) {
            VaultSecuritySheet()
        }
    }

    private func openDetail(_ destination: Detail, presentSheet: () -> Void) {
        if duoLayout.usesExpandedLandscape { detail = destination }
        else { presentSheet() }
    }

    private func signOut() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        Task { await authVM.signOut() }
    }

    private var duoAdmin: some View {
        GeometryReader { geometry in
            let spacing = PhoneBentoSpacing.item
            let railWidth: CGFloat = 94
            let width = max(0, (geometry.size.width - railWidth - spacing) / 2)
            HStack(alignment: .top, spacing: spacing) {
                adminDetail
                    .id(detail)
                    .frame(width: width, height: geometry.size.height, alignment: .top)
                    .clipped()
                    .environment(\.duoAdminDetailClose, { detail = .membership })
                    .accessibilityIdentifier("duo.admin.detail")

                phoneAdminSettings
                    .frame(width: width, height: geometry.size.height, alignment: .top)

                duoAdminSidebar
                    .frame(width: railWidth - spacing)
                    .frame(height: geometry.size.height, alignment: .bottom)
            }
        }
        .ignoresSafeArea(.container, edges: .trailing)
        .background { PhoneReportLightLeak().ignoresSafeArea() }
        .preferredColorScheme(.dark)
    }

    private var compactDuoAdmin: some View {
        let onLeadingEdge = duoLayout.placesSplitControlsOnLeadingEdge(in: layoutDirection)
        let edge: HorizontalEdge = onLeadingEdge ? .leading : .trailing
        let paddingEdge: Edge.Set = onLeadingEdge ? .leading : .trailing
        return phoneAdminSettings
            .safeAreaInset(edge: edge, spacing: 0) {
                duoAdminSidebar
                    .padding(paddingEdge, 22)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .ignoresSafeArea(.container, edges: paddingEdge)
            .background { PhoneReportLightLeak().ignoresSafeArea() }
            .preferredColorScheme(.dark)
    }

    private var hasDuoAdminSidebar: Bool {
        duoLayout.usesExpandedDuoDesign || duoLayout.usesClosedStyleLayout
    }

    private var duoAdminSidebar: some View {
        VStack(spacing: PhoneBentoSpacing.item) {
            duoAdminSidebarControl {
                Button(action: goBack) {
                    Label("Back", systemImage: "chevron.backward")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 20, weight: .semibold))
                        .frame(width: 52, height: 52)
                        .contentShape(Circle())
                }
                .accessibilityIdentifier("duo.admin.back")
            }

            duoAdminSidebarControl {
                MiloomEntitySwitcher(vm: vm, selectedCompanyID: nil, usesSystemToolbar: true) {
                    vm.returnToDashboard()
                }
                .frame(width: 52, height: 52)
                .accessibilityLabel("Jump to Entity")
                .accessibilityIdentifier("duo.admin.jumpToEntity")
            }
        }
        .padding(.bottom, PhoneBentoSpacing.tileInset +
                 (duoLayout.extendsContentToBottomEdge ? duoLayout.windowBottomSafeArea : 0))
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private func duoAdminSidebarControl<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        if #available(iOS 26.0, *) {
            content().miloomControlGlass(.clear.interactive(), in: Circle())
        } else {
            content().background(.ultraThinMaterial, in: Circle())
        }
    }

    private func goBack() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        dismiss()
    }

    @ViewBuilder
    private var adminDetail: some View {
        switch detail {
        case .membership:
            DuoAdminMembershipView {
                membershipSheet = .plans
            }
        case .profile:
            EditProfileView(userEmail: $userEmail)
        case .inbox:
            NotificationInboxView(vm: vm, presentation: .duoDrawer, onOpenSharedItems: {
                detail = .sharedItems
            }) { route in
                openInboxRoute(route)
            }
        case .alerts:
            BriefingPreferencesSheet()
        case .export:
            PhoneReviewSheet(title: "Export My Data", subtitle: nil) {
                Button("Done") { detail = .membership }.buttonStyle(PhoneReviewButtonStyle(compact: true))
            } content: {
                PhoneReviewPanel(title: Text("Export format")) {
                    Text("A secure download link containing all your company and financial data will be generated.")
                    Button("Export (JSON)") { showingExportAlert = true }.buttonStyle(.bordered)
                }
            }
        case .vault:
            VaultSecuritySheet()
        case .linkedAccounts:
            LinkedAccountsSheet(vm: vm, appState: appState)
        case .collaborators:
            CollaboratorsSheet(vm: vm, appState: appState)
        case .sharedItems:
            SharedWithMeView()
        case .sessions:
            ActiveSessionsSheet()
        case .signOut:
            PhoneReviewSheet(title: "Sign Out This Device", subtitle: nil) {
                Button("Cancel") { detail = .membership }.buttonStyle(PhoneReviewButtonStyle(compact: true))
            } content: {
                PhoneReviewPanel(title: Text("Current device")) {
                    Text("You’ll need to sign in again to use Miloom on this device.")
                    Button("Sign Out", role: .destructive, action: signOut).buttonStyle(.bordered)
                }
            }
        case .deleteAccount:
            DeleteAccountView()
        }
    }

    private func openInboxRoute(_ route: NotificationRoute) {
        showingMessages = false
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            notificationRouter.enqueue(route)
        }
    }

    private var phoneAdmin: some View {
        phoneAdminSettings
            .background { PhoneReportLightLeak().ignoresSafeArea() }
    }

    private var phoneAdminSettings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.panelInset) {
                    HStack(spacing: PhoneBentoSpacing.item) {
                        if !hasDuoAdminSidebar {
                            Button(action: goBack) {
                                Image(systemName: "chevron.left")
                                    .font(.body.weight(.semibold))
                                    .frame(width: 38, height: 38)
                                    .background(.black.opacity(0.55), in: Circle())
                                    .frame(width: 44, height: 44)
                            }
                            .accessibilityLabel("Back")
                        }
                        Text("ACCOUNT & SETTINGS")
                            .font(.callout.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                    }
                    .frame(minHeight: hasDuoAdminSidebar ? 44 : nil, alignment: .leading)
                    phoneProfile
                }
                settingsSections
            }
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.top, PhoneBentoSpacing.item)
            .padding(.bottom, PhoneBentoSpacing.section)
        }
        .scrollIndicators(.hidden)
        .miloomRefreshable { await authVM.fetchActiveSessions() }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
        .accessibilityIdentifier("duo.admin.settings")
        .sheet(isPresented: $showingSharedItems) {
            SharedWithMeView()
        }
    }

    @ViewBuilder
    private var settingsSections: some View {
        phoneSection("Notifications") {
            phoneLink(.inbox, "Inbox", icon: "tray", subtitle: "Alerts, briefings, and activity", count: appState.unreadInboxCount) {
                openDetail(.inbox) { showingMessages = true }
            }
            phoneDivider
            phoneLink(.alerts, "Notifications & Alerts", icon: "bell", subtitle: notificationPreferencesSummary) {
                openDetail(.alerts) { showingNotificationPreferences = true }
            }
        }
        phoneSection("Security & privacy") {
            Toggle(isOn: Binding(get: { authVM.isBiometricEnabled }, set: { authVM.isBiometricEnabled = $0 })) {
                phoneRowLabel("Require Face ID", icon: "faceid")
            }
            phoneDivider
            Menu {
                Button("Immediately") { autoLockTimeout = 0 }
                Button("1 Minute") { autoLockTimeout = 1 }
                Button("5 Minutes") { autoLockTimeout = 5 }
            } label: {
                HStack {
                    phoneRowLabel("Auto-Lock", icon: "clock")
                    Text(autoLockTimeout == 0 ? "Immediately" : "\(autoLockTimeout) min")
                        .font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    phoneChevron
                }.contentShape(Rectangle())
            }
            phoneDivider
            phoneLink(.export, "Export My Data", icon: "square.and.arrow.down") { openDetail(.export) { showingExportAlert = true } }
            phoneDivider
            Toggle(isOn: Binding(get: { aiConsentStatus == "yes" }, set: { aiConsentStatus = $0 ? "yes" : "no" })) {
                phoneRowLabel("AI Document Processing", icon: "wand.and.stars")
            }
            phoneDivider
            phoneLink(.vault, "Password Vault", icon: "lock.shield", subtitle: "Encryption, recovery, and trusted devices") {
                openDetail(.vault) { showingVaultSecurity = true }
            }
            .accessibilityHint("Opens password encryption and trusted device settings")
        }
        phoneSection("Account access") {
            phoneLink(.linkedAccounts, "Linked Accounts", icon: "link", subtitle: "Manage Plaid bank connections", count: activeInstitutions.count) {
                openDetail(.linkedAccounts) { showingLinkedAccounts = true }
            }
            phoneDivider
            phoneLink(.collaborators, "Collaborators & Sharing", icon: "person.2", subtitle: "Manage access and active shares") {
                openDetail(.collaborators) {
                    collaboratorsSheetNeedsDismissal = true
                    showingCollaborators = true
                }
            }
            if authVM.currentUser != nil {
                phoneDivider
                phoneLink(.sharedItems, "Shared items", icon: "folder", subtitle: "Items shared with you") {
                    openDetail(.sharedItems) { showingSharedItems = true }
                }
            }
            phoneDivider
            phoneLink(.sessions, "Active Sessions", icon: "iphone", subtitle: "Manage signed-in devices",
                      count: authVM.activeSessions.count,
                      loading: authVM.isLoadingActiveSessions && authVM.activeSessions.isEmpty) {
                openDetail(.sessions) { showingActiveSessions = true }
            }
            .accessibilityHint("Opens signed-in device management")
        }
        phoneSection("Account actions") {
            if duoLayout.usesExpandedLandscape {
                phoneLink(.signOut, "Sign Out This Device", icon: "rectangle.portrait.and.arrow.right") {
                    detail = .signOut
                }
                phoneDivider
                phoneLink(.deleteAccount, "Delete Account", icon: "trash", destructive: true) {
                    detail = .deleteAccount
                }
            } else {
                Button(action: signOut) { phoneRowLabel("Sign Out This Device") }
                Divider()
                Button {
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    showingDeleteAccountSheet = true
                } label: { phoneRowLabel("Delete Account").foregroundStyle(.red) }
            }
        }
    }

    private var phoneProfile: some View {
        VStack(spacing: PhoneBentoSpacing.label) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                openDetail(.profile) { showingEditProfile = true }
            } label: {
                HStack(spacing: PhoneBentoSpacing.tileInset) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 13).fill(Color.white.opacity(0.12))
                        Image(systemName: "person.crop.circle.fill")
                            .font(.title2).foregroundStyle(.white.opacity(0.85))
                        if case let .string(url)? = authVM.currentUser?.userMetadata["avatar_url"] {
                            AsyncImage(url: URL(string: url)) { image in
                                image.resizable().scaledToFill()
                            } placeholder: { Color.clear }
                        }
                    }
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 13))
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                        Text(userEmail).font(.headline).lineLimit(2)
                        Text("Edit profile").font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "pencil").foregroundStyle(.white.opacity(0.75))
                }
                .padding(PhoneBentoSpacing.tileInset)
                .frame(minHeight: 72)
                .background {
                    if !isSelected(.profile) { PhoneDashboardHeaderGlass() }
                }
                .padding(.top, duoLayout.usesExpandedLandscape ? PhoneBentoSpacing.panelInset : 0)
                .contentShape(Rectangle())
                .modifier(selectedDetail(.profile))
            }
            .accessibilityAddTraits(isSelected(.profile) ? .isSelected : [])
            let beta = accessController.isBetaAccessActive
            let title = beta ? "MILOOM Pro — Beta Access" : accessController.hasProSubscription ? "Manage MILOOM Pro" : "Upgrade to MILOOM Pro"
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if duoLayout.usesExpandedLandscape {
                    detail = .membership
                } else if duoLayout.usesDuoPortraitOrStacked && (beta || accessController.hasProSubscription) {
                    membershipSheet = .details
                } else if !beta {
                    membershipSheet = .plans
                }
            } label: {
                HStack {
                    phoneRowLabel(title, icon: beta || accessController.hasProSubscription ? "checkmark.seal.fill" : "star.fill",
                                  subtitle: accessController.membershipSubtitle, iconColor: .miloomGold)
                    if beta { Image(systemName: "checkmark").foregroundStyle(Color.miloomGold) }
                    else { phoneChevron }
                }
                .padding(.bottom, duoLayout.usesExpandedLandscape ? PhoneBentoSpacing.panelInset : 0)
                .contentShape(Rectangle())
                .modifier(selectedDetail(.membership))
            }
            .accessibilityAddTraits(isSelected(.membership) ? .isSelected : [])
        }
        .padding(.horizontal, PhoneBentoSpacing.panelInset)
        .padding(.vertical, duoLayout.usesExpandedLandscape ? 0 : PhoneBentoSpacing.panelInset)
        .clipShape(RoundedRectangle(cornerRadius: PhoneBentoStyle.panelRadius))
        .background { PhoneReportSectionGlass() }
    }

    private func isSelected(_ destination: Detail) -> Bool {
        duoLayout.usesExpandedLandscape && detail == destination
    }

    private func selectedDetail(_ destination: Detail) -> SelectedAdminDetail {
        SelectedAdminDetail(isSelected: isSelected(destination))
    }

    private struct SelectedAdminDetail: ViewModifier {
        let isSelected: Bool

        func body(content: Content) -> some View {
            content.background {
                if isSelected {
                    Rectangle()
                        .fill(PhoneBentoStyle.activeReportTile.opacity(0.72))
                        .padding(.horizontal, -PhoneBentoSpacing.panelInset)
                }
            }
        }
    }

    private func phoneSection<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Text(title).phoneSectionHeading()
            VStack(spacing: 0, content: rows)
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
                .clipShape(RoundedRectangle(cornerRadius: PhoneBentoStyle.panelRadius))
                .background { PhoneReportSectionGlass() }
        }
    }

    private var phoneDivider: some View {
        Divider().overlay(.white.opacity(0.10)).padding(.leading, 32)
    }

    private var phoneChevron: some View {
        Image(systemName: "chevron.forward")
            .font(.caption.weight(.semibold))
            .foregroundStyle(PhoneBentoStyle.secondaryInk)
            .accessibilityHidden(true)
    }

    private func phoneRowLabel(_ title: String, icon: String? = nil, subtitle: String? = nil,
                               iconColor: Color = Color.white.opacity(0.68)) -> some View {
        HStack(spacing: PhoneBentoSpacing.tileInset) {
            if let icon {
                Image(systemName: icon).font(.body).frame(width: 20)
                    .foregroundStyle(iconColor).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text(title).font(.body.weight(.medium))
                if let subtitle {
                    Text(subtitle).font(PhoneBentoStyle.rowSubtitle).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
            }
            .multilineTextAlignment(.leading)
        }
        .padding(.vertical, PhoneBentoSpacing.item)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: subtitle == nil ? 51 : 61)
        .contentShape(Rectangle())
    }

    private func phoneLink(_ destination: Detail, _ title: String, icon: String, subtitle: String? = nil,
                           count: Int = 0, loading: Bool = false, destructive: Bool = false,
                           action: @escaping () -> Void) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack {
                phoneRowLabel(title, icon: icon, subtitle: subtitle)
                    .foregroundStyle(destructive ? .red : .white)
                if loading {
                    MiloomLoadingIndicator().controlSize(.small).accessibilityLabel("Loading active sessions")
                } else if count > 0 {
                    Text("\(count)").font(.caption.weight(.semibold)).monospacedDigit()
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.white.opacity(0.14), in: Capsule())
                }
                phoneChevron
            }
            .contentShape(Rectangle())
            .modifier(selectedDetail(destination))
        }
        .accessibilityAddTraits(isSelected(destination) ? .isSelected : [])
    }

    private var legacyAdmin: some View {
        ZStack(alignment: .top) {
            Color.zifrBG.ignoresSafeArea()
            
            AnimatedHeaderBackground()
                .ignoresSafeArea(edges: .top)
            
            ScrollView {
                VStack(spacing: 24) {
                    // Header
                    HStack {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            dismiss()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(Color.white.opacity(0.1))
                                .clipShape(Circle())
                        }
                        
                        Spacer()
                        
                        Text("ACCOUNT & SETTINGS")
                            .zifrLabel()
                        
                        Spacer()
                        
                        Color.clear.frame(width: 44, height: 44) // Balance
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    
                    // Profile Section
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showingEditProfile = true
                    } label: {
                        ZStack {
                            // 1. Background Photo / Base
                            if let user = authVM.currentUser,
                               case let .string(avatarUrlString) = user.userMetadata["avatar_url"],
                               let avatarUrl = URL(string: avatarUrlString) {
                                AsyncImage(url: avatarUrl) { phase in
                                    switch phase {
                                    case .success(let image):
                                        image
                                            .resizable()
                                            .aspectRatio(contentMode: .fill)
                                    default:
                                        Color.zifrTabBarFill.opacity(0.70)
                                    }
                                }
                                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                                .clipped()
                                .overlay(
                                    LinearGradient(
                                        colors: [
                                            Color.black.opacity(0.15),
                                            Color.black.opacity(0.70)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                            } else {
                                Color.zifrTabBarFill.opacity(0.70)
                                
                                Image(systemName: "person.crop.circle.fill")
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 72, height: 72)
                                    .foregroundStyle(Color.white.opacity(0.2))
                                    .offset(y: -20)
                            }
                            
                            // 2. Email and Edit Profile overlaid directly over the picture
                            VStack(spacing: 8) {
                                Spacer()
                                
                                Text(userEmail)
                                    .font(.system(size: 20, weight: .bold))
                                    .foregroundStyle(.white)
                                    .shadow(color: Color.black.opacity(0.9), radius: 6, x: 0, y: 2)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                
                                Text("EDIT PROFILE")
                                    .font(.system(size: 11, weight: .bold))
                                    .tracking(0.5)
                                    .foregroundStyle(Color.white.opacity(0.85))
                                    .shadow(color: Color.black.opacity(0.9), radius: 4, x: 0, y: 1)
                            }
                            .padding(.horizontal, 20)
                            .padding(.bottom, 24)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 200)
                        .background(Color.zifrTabBarFill.opacity(0.70))
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .stroke(
                                    LinearGradient(
                                        colors: [
                                            Color(hex: "#918457"),
                                            Color(hex: "#918457").opacity(0.3)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 1.5
                                )
                        )
                        .shadow(color: Color.black.opacity(0.4), radius: 10, x: 0, y: 4)
                    }
                    .padding(.horizontal, 20)

                    // Premium Upgrade
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        if !accessController.isBetaAccessActive {
                            membershipSheet = .plans
                        }
                    } label: {
                        HStack(spacing: 14) {
                            ZStack {
                                Circle()
                                    .fill(Color.black.opacity(0.12))
                                    .frame(width: 46, height: 46)
                                Image(systemName: (accessController.hasProSubscription || accessController.isBetaAccessActive) ? "checkmark.seal.fill" : "star.fill")
                                    .foregroundStyle(Color(hex: "#171914"))
                                    .font(.system(size: 19, weight: .bold))
                            }
                            
                            VStack(alignment: .leading, spacing: 4) {
                                Text(accessController.isBetaAccessActive ? "MILOOM PRO — BETA ACCESS" : (accessController.hasProSubscription ? "MANAGE MILOOM PRO" : "UPGRADE TO MILOOM PRO"))
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(Color(hex: "#171914"))
                                Text(accessController.membershipSubtitle)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.black.opacity(0.62))
                            }
                            
                            Spacer()
                            
                            ZStack {
                                Circle()
                                    .fill(Color.black.opacity(0.10))
                                    .frame(width: 34, height: 34)
                                Image(systemName: accessController.isBetaAccessActive ? "checkmark" : "chevron.right")
                                    .font(.system(size: 13, weight: .black))
                                    .foregroundStyle(Color(hex: "#171914"))
                            }
                        }
                        .padding(.horizontal, 16)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 78)
                        .background(
                            LinearGradient(
                                colors: [Color(hex: "#D1BE91"), Color.miloomGold],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .stroke(Color.white.opacity(0.30), lineWidth: 1)
                        }
                        .shadow(color: Color.black.opacity(0.42), radius: 12, x: 0, y: 8)
                        .shadow(color: Color.miloomGold.opacity(0.22), radius: 18, x: 0, y: 5)
                    }
                    .buttonStyle(AdminProButtonStyle())
                    .padding(.horizontal, 20)
                    
                    // Inbox
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showingMessages = true
                    } label: {
                        HStack {
                            Image(systemName: "tray.full.fill")
                                .foregroundStyle(Color(hex: "#4f46e5"))
                                .font(.system(size: 20, weight: .semibold))
                                .frame(width: 44, height: 44)
                            
                            VStack(alignment: .leading, spacing: 4) {
                                Text("INBOX")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white)
                                Text("Alerts, briefings, and activity")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.6))
                            }
                            
                            Spacer()
                            
                            let unreadCount = appState.unreadInboxCount
                            if unreadCount > 0 {
                                Text("\(unreadCount)")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.red)
                                    .clipShape(Capsule())
                            }
                            
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Color.white.opacity(0.4))
                                .padding(.leading, 8)
                        }
                        .padding(16)
                        .zifrCardBox(cornerRadius: 24)
                    }
                    .padding(.horizontal, 20)

                    // Notification Preferences
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showingNotificationPreferences = true
                    } label: {
                        HStack {
                            Image(systemName: "bell.badge.fill")
                                .foregroundStyle(Color.zifrGold)
                                .font(.system(size: 20, weight: .semibold))
                                .frame(width: 44, height: 44)

                            VStack(alignment: .leading, spacing: 4) {
                                Text("NOTIFICATIONS & ALERTS")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white)
                                Text(notificationPreferencesSummary)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.6))
                            }

                            Spacer()

                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Color.white.opacity(0.4))
                                .padding(.leading, 8)
                        }
                        .padding(16)
                        .zifrCardBox(cornerRadius: 24)
                    }
                    .padding(.horizontal, 20)
                    
                    // Security & Privacy
                    VStack(alignment: .leading, spacing: 16) {
                        Text("SECURITY & PRIVACY")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.5))
                            .padding(.leading, 40)
                            
                        VStack(spacing: 0) {
                            ToggleRow(
                                icon: "faceid", 
                                title: "Require Face ID", 
                                isOn: Binding(
                                    get: { authVM.isBiometricEnabled },
                                    set: { authVM.isBiometricEnabled = $0 }
                                )
                            )
                            Divider().background(Color.white.opacity(0.1)).padding(.leading, 56)
                            
                            Menu {
                                Button("Immediately") { autoLockTimeout = 0 }
                                Button("1 Minute") { autoLockTimeout = 1 }
                                Button("5 Minutes") { autoLockTimeout = 5 }
                            } label: {
                                SettingsRow(icon: "clock.fill", title: "Auto-Lock", value: autoLockTimeout == 0 ? "Immediately" : "\(autoLockTimeout) min")
                            }
                            
                            Divider().background(Color.white.opacity(0.1)).padding(.leading, 56)
                            
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                showingExportAlert = true
                            } label: {
                                SettingsRow(icon: "square.and.arrow.down.fill", title: "Export My Data", value: "")
                            }
                            
                            Divider().background(Color.white.opacity(0.1)).padding(.leading, 56)
                            
                            ToggleRow(
                                icon: "wand.and.stars", 
                                title: "AI Document Processing", 
                                isOn: Binding(
                                    get: { aiConsentStatus == "yes" },
                                    set: { aiConsentStatus = $0 ? "yes" : "no" }
                                )
                            )
                        }
                        .zifrCardBox(cornerRadius: 24)
                        .padding(.horizontal, 20)
                    }

                    // Linked Accounts
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showingVaultSecurity = true
                    } label: {
                        HStack {
                            Image(systemName: "key.viewfinder")
                                .foregroundStyle(Color.zifrGold)
                                .font(.system(size: 20, weight: .semibold))
                                .frame(width: 44, height: 44)

                            VStack(alignment: .leading, spacing: 4) {
                                Text("PASSWORD VAULT")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white)
                                Text("Encryption, recovery, and trusted devices")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.6))
                            }

                            Spacer()

                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Color.white.opacity(0.4))
                                .padding(.leading, 8)
                        }
                        .padding(16)
                        .zifrCardBox(cornerRadius: 24)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                    .accessibilityHint("Opens password encryption and trusted device settings")

                    // Linked Accounts
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showingLinkedAccounts = true
                    } label: {
                        HStack {
                            Image(systemName: "building.columns.fill")
                                .foregroundStyle(Color(hex: "#1A7077"))
                                .font(.system(size: 20, weight: .semibold))
                                .frame(width: 44, height: 44)
                            
                            VStack(alignment: .leading, spacing: 4) {
                                Text("LINKED ACCOUNTS")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white)
                                 Text("Manage Plaid bank connections")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.6))
                            }
                            
                            Spacer()
                            
                            if !activeInstitutions.isEmpty {
                                Text("\(activeInstitutions.count)")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.15))
                                    .clipShape(Capsule())
                            }
                            
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Color.white.opacity(0.4))
                                .padding(.leading, 8)
                        }
                        .padding(16)
                        .zifrCardBox(cornerRadius: 24)
                    }
                    .padding(.horizontal, 20)
                    
                    // Collaborators & Sharing
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        collaboratorsSheetNeedsDismissal = true
                        showingCollaborators = true
                    } label: {
                        HStack {
                            Image(systemName: "person.2.fill")
                                .foregroundStyle(Color(hex: "#4f46e5"))
                                .font(.system(size: 20, weight: .semibold))
                                .frame(width: 44, height: 44)
                            
                            VStack(alignment: .leading, spacing: 4) {
                                Text("COLLABORATORS & SHARING")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white)
                                Text("Manage access and active shares")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.6))
                            }
                            
                            Spacer()
                            
                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Color.white.opacity(0.4))
                                .padding(.leading, 8)
                        }
                        .padding(16)
                        .zifrCardBox(cornerRadius: 24)
                    }
                    .padding(.horizontal, 20)
                    
                    // Active Sessions
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        showingActiveSessions = true
                    } label: {
                        HStack {
                            Image(systemName: "laptopcomputer.and.iphone")
                                .foregroundStyle(Color.zifrGold)
                                .font(.system(size: 20, weight: .semibold))
                                .frame(width: 44, height: 44)

                            VStack(alignment: .leading, spacing: 4) {
                                Text("ACTIVE SESSIONS")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundStyle(.white)
                                Text("Manage signed-in devices")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(Color.white.opacity(0.6))
                            }

                            Spacer()

                            if authVM.isLoadingActiveSessions && authVM.activeSessions.isEmpty {
                                MiloomLoadingIndicator()
                                    .controlSize(.small)
                                    .tint(Color.zifrGold)
                                    .accessibilityLabel("Loading active sessions")
                            } else if !authVM.activeSessions.isEmpty {
                                Text("\(authVM.activeSessions.count)")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.white.opacity(0.15))
                                    .clipShape(Capsule())
                                    .accessibilityLabel("\(authVM.activeSessions.count) active sessions")
                            }

                            Image(systemName: "chevron.right")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(Color.white.opacity(0.4))
                                .padding(.leading, 8)
                        }
                        .padding(16)
                        .zifrCardBox(cornerRadius: 24)
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 20)
                    .accessibilityHint("Opens signed-in device management")
                    
                    // Actions
                    VStack(spacing: 0) {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            Task {
                                await authVM.signOut()
                            }
                        } label: {
                            HStack {
                                Image(systemName: "rectangle.portrait.and.arrow.right")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(.red)
                                    .frame(width: 24)
                                Text("Sign Out This Device")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(.red)
                                Spacer()
                            }
                            .padding(.horizontal, 20)
                            .frame(height: 56)
                        }
                        
                        Divider().background(Color.white.opacity(0.1)).padding(.leading, 56)
                        
                        Button {
                            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                            showingDeleteAccountSheet = true
                        } label: {
                            HStack {
                                Image(systemName: "trash.fill")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(Color.red.opacity(0.7))
                                    .frame(width: 24)
                                Text("Delete Account")
                                    .font(.system(size: 16, weight: .medium))
                                    .foregroundStyle(Color.red.opacity(0.7))
                                Spacer()
                            }
                            .padding(.horizontal, 20)
                            .frame(height: 56)
                        }
                    }
                    .zifrCardBox(cornerRadius: 24)
                    .padding(.horizontal, 20)
                    
                }
                .padding(.bottom, 60)
            }
            .miloomRefreshable {
                await authVM.fetchActiveSessions()
            }
        }
    }

}

struct SettingsRow: View {
    let icon: String
    let title: String
    let value: String
    
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.5))
                .frame(width: 24)
            
            Text(title)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white)
            
            Spacer()
            
            Text(value)
                .font(.system(size: 16, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.4))
            
            Image(systemName: "chevron.right")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.2))
        }
        .padding(.horizontal, 20)
        .frame(height: 56)
        .background(Color.clear)
    }
}

struct ToggleRow: View {
    let icon: String
    let title: String
    @Binding var isOn: Bool
    
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.5))
                .frame(width: 24)
            
            Text(title)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white)
            
            Spacer()
            
            Toggle("", isOn: $isOn)
                .tint(Color(hex: "#3b82f6"))
                .labelsHidden()
        }
        .padding(.horizontal, 20)
        .frame(height: 56)
        .background(Color.clear)
    }
}

private enum VaultPresenceError: LocalizedError {
    case unavailable
    case notConfirmed

    var errorDescription: String? {
        switch self {
        case .unavailable: return "Face ID or your device passcode is required to manage the vault."
        case .notConfirmed: return "Your identity wasn’t confirmed. No vault changes were made."
        }
    }
}

@MainActor
@Observable
private final class VaultSecurityController {
    var overview: VaultOverview?
    var pendingSecretRequests: [ResourceSecretAccessRequest] = []
    var secretRequestLoadFailed = false
    var scopedSecretServiceAvailable = false
    var lockedResourceSecrets: [LockedResourceSecret] = []
    var lockedResourceLoadFailed = false
    var isLoading = false
    var hasLoaded = false
    var activeOperation: String?
    var errorMessage: String?
    var recoveryCode: String?
    var recoveryInput = ""
    var migrationReport: VaultMigrationReport?
    var preparationReport: ResourceSecretPreparationReport?

    var isInitialized: Bool { overview?.metadata != nil }
    var isUnlocked: Bool { overview?.isUnlocked == true }
    var currentDevice: VaultDeviceRecord? { overview?.currentDevice }
    var pendingDevices: [VaultDeviceRecord] {
        overview?.devices.filter { $0.status == "pending" && $0.id != currentDevice?.id } ?? []
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer {
            isLoading = false
            hasLoaded = true
        }
        do {
            overview = try await VaultService.shared.overview()
            if overview?.isUnlocked == true {
                do {
                    pendingSecretRequests = try await VaultService.shared.listPendingResourceSecretRequests()
                    secretRequestLoadFailed = false
                    scopedSecretServiceAvailable = true
                } catch let error as PostgrestError where error.code == "PGRST202" {
                    // The scoped-secret migration has not been deployed yet.
                    pendingSecretRequests = []
                    secretRequestLoadFailed = false
                    scopedSecretServiceAvailable = false
                } catch {
                    pendingSecretRequests = []
                    secretRequestLoadFailed = true
                    scopedSecretServiceAvailable = false
                    AppDiagnostics.failure("vault", "load_credential_requests", error: error)
                }
                do {
                    lockedResourceSecrets = try await VaultService.shared.listLockedResourceSecrets()
                    lockedResourceLoadFailed = false
                } catch let error as PostgrestError where error.code == "PGRST202" {
                    // The resource-key rotation migration is not deployed.
                    lockedResourceSecrets = []
                    lockedResourceLoadFailed = false
                } catch {
                    lockedResourceSecrets = []
                    lockedResourceLoadFailed = true
                    AppDiagnostics.failure("vault", "load_locked_resource_secrets", error: error)
                }
            } else {
                pendingSecretRequests = []
                secretRequestLoadFailed = false
                scopedSecretServiceAvailable = false
                lockedResourceSecrets = []
                lockedResourceLoadFailed = false
            }
        } catch {
            pendingSecretRequests = []
            secretRequestLoadFailed = false
            scopedSecretServiceAvailable = false
            lockedResourceSecrets = []
            lockedResourceLoadFailed = false
            AppDiagnostics.failure("vault", "load_settings", error: error)
            errorMessage = "Vault security couldn’t be loaded. Check your connection and try again."
        }
    }

    func setup() async {
        await perform("Setting Up Vault…", reason: "Set up encrypted password syncing for your Miloom account.") {
            let code = try await VaultService.shared.bootstrap()
            self.recoveryCode = code
            self.overview = try await VaultService.shared.overview()
        }
    }

    func requestAccess() async {
        await perform("Requesting Access…", reason: "Register this device with your encrypted password vault.") {
            try await VaultService.shared.registerCurrentDevice()
            self.overview = try await VaultService.shared.overview()
        }
    }

    func recover() async {
        guard !recoveryInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorMessage = "Enter the recovery code you saved when the vault was created."
            return
        }
        await perform("Recovering Vault…", reason: "Use your recovery code to unlock encrypted passwords on this device.") {
            try await VaultService.shared.recoverCurrentDevice(code: self.recoveryInput)
            self.recoveryInput = ""
            self.overview = try await VaultService.shared.overview()
        }
    }

    func approve(_ device: VaultDeviceRecord) async {
        await perform("Approving Device…", reason: "Approve \(device.label) to decrypt your Miloom passwords.") {
            try await VaultService.shared.approve(device: device)
            self.overview = try await VaultService.shared.overview()
        }
    }

    func revoke(_ device: VaultDeviceRecord) async {
        await perform(
            device.status == "pending" ? "Canceling Request…" : "Revoking Device & Rotating Key…",
            reason: device.status == "pending"
                ? "Cancel the vault access request from \(device.label)."
                : "Revoke \(device.label) and rotate encryption for your remaining trusted devices."
        ) {
            if device.status == "pending" {
                try await VaultService.shared.cancelPendingDevice(device)
            } else {
                let result = try await VaultService.shared.revokeAndRotate(device: device)
                self.recoveryCode = result.recoveryCode
                self.migrationReport = result.report
            }
            self.overview = try await VaultService.shared.overview()
        }
    }

    func rotateRecoveryCode() async {
        await perform("Rotating Recovery Code…", reason: "Replace your Miloom vault recovery code.") {
            self.recoveryCode = try await VaultService.shared.rotateRecoveryCode()
            self.overview = try await VaultService.shared.overview()
        }
    }

    func resumeRotation() async {
        await perform("Finishing Key Rotation…", reason: "Finish re-encrypting records after device revocation.") {
            self.migrationReport = try await VaultService.shared.resumeRotation()
            self.overview = try await VaultService.shared.overview()
        }
    }

    func approveSecretRequest(_ request: ResourceSecretAccessRequest) async {
        await perform(
            "Granting Credential Access…",
            reason: "Approve credential access for one collaborator device.",
            requiresPresence: false
        ) {
            // VaultService authenticates locally and re-fetches the exact
            // request before wrapping any key for the recipient device.
            try await VaultService.shared.approveResourceSecretRequest(request)
            self.pendingSecretRequests.removeAll { $0.id == request.id }
            do {
                self.pendingSecretRequests = try await VaultService.shared.listPendingResourceSecretRequests()
                self.secretRequestLoadFailed = false
            } catch {
                // An already-accepted grant must not be reported as failed
                // merely because the follow-up refresh is unavailable.
                self.secretRequestLoadFailed = true
                AppDiagnostics.failure("vault", "refresh_credential_requests", error: error)
            }
        }
    }

    func prepareResourceSecrets() async {
        await perform(
            "Preparing Encrypted Copies…",
            reason: "Prepare encrypted copies of your credentials for future resource-specific access.",
            requiresPresence: false
        ) {
            // The vault service authenticates locally before reading or staging
            // any credentials, then verifies each encrypted server readback.
            self.preparationReport = try await VaultService.shared.prepareOwnedResourceSecrets()
        }
    }

    func rotateLockedResourceSecret(_ secret: LockedResourceSecret) async {
        await perform(
            "Replacing Resource Key…",
            reason: "Replace a locked resource credential key.",
            requiresPresence: false
        ) {
            try await VaultService.shared.rotateLockedResourceSecret(secret)
            do {
                self.lockedResourceSecrets = try await VaultService.shared.listLockedResourceSecrets()
                self.lockedResourceLoadFailed = false
            } catch {
                // The verified rotation completed. A failed list refresh does
                // not undo it or turn this action into a false failure.
                self.lockedResourceLoadFailed = true
                AppDiagnostics.failure("vault", "refresh_locked_resource_secrets", error: error)
            }
        }
    }

    @discardableResult
    func migrate() async -> Bool {
        var completed = false
        await perform("Encrypting Existing Passwords…", reason: "Encrypt existing passwords with your synced Miloom vault key.") {
            self.migrationReport = try await VaultService.shared.migrateLegacySecrets()
            completed = true
        }
        return completed
    }

    private func perform(
        _ operation: String, reason: String,
        requiresPresence: Bool = true, work: () async throws -> Void
    ) async {
        activeOperation = operation
        errorMessage = nil
        defer { activeOperation = nil }
        do {
            if requiresPresence { try await confirmUserPresence(reason: reason) }
            try await work()
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch let error as VaultPresenceError {
            errorMessage = error.localizedDescription
        } catch {
            AppDiagnostics.failure("vault", operation, error: error)
            errorMessage = friendlyMessage(for: error)
        }
    }

    private func confirmUserPresence(reason: String) async throws {
        let context = LAContext()
        context.localizedCancelTitle = "Cancel"
        var policyError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &policyError) else {
            throw VaultPresenceError.unavailable
        }
        guard try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) else {
            throw VaultPresenceError.notConfirmed
        }
    }

    private func friendlyMessage(for error: Error) -> String {
        if let grantError = error as? ResourceSecretGrantError {
            return grantError.localizedDescription
        }
        if let rotationError = error as? ResourceSecretRotationError {
            return rotationError.localizedDescription
        }
        if error is AuthError {
            return "This device was signed out when vault access was revoked. Sign in again, then request access."
        }
        if let approvalError = error as? VaultApprovalServiceError {
            switch approvalError {
            case .relayUnavailable:
                return "Miloom couldn’t reach the vault approval service. Check your connection and try again."
            case let .remote(statusCode, reason):
                switch reason {
                case "UNAUTHORIZED":
                    return "The approval service couldn’t verify your sign-in (\(statusCode)). Sign in again, then retry."
                case "INVALID_APPROVAL_REQUEST", "INVALID_APPROVAL_CRYPTOGRAPHY":
                    return "This device created an invalid approval request (\(statusCode)). No vault access was granted."
                case "APPROVAL_CHALLENGE_INVALID":
                    return "That approval request is no longer valid (\(statusCode)). Refresh the vault and try again."
                case "APPROVING_DEVICE_NOT_AUTHORIZED":
                    return "This iPhone is no longer authorized to approve devices (\(statusCode)). No vault access was granted."
                case "APPROVAL_SIGNATURE_INVALID":
                    return "The vault rejected this device’s approval signature (\(statusCode)). No vault access was granted."
                case "APPROVAL_FINALIZATION_FAILED":
                    return "The approval was verified but couldn’t be saved (\(statusCode)). No vault access was granted."
                case "APPROVAL_REQUEST_FAILED":
                    return "The approval service couldn’t process this request (\(statusCode)). No vault access was granted."
                default:
                    return "The approval service returned an unexpected error (\(statusCode)). No vault access was granted."
                }
            }
        }
        if case VaultCryptographyError.invalidRecoveryCode = error {
            return "That recovery code isn’t valid. Check the complete code and try again."
        }
        if case VaultCryptographyError.authenticationFailed = error {
            return "The vault couldn’t verify that key. No passwords were changed."
        }
        return "The vault change couldn’t be completed. Check your connection and try again."
    }
}

private struct VaultSecuritySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.duoAdminDetailClose) private var duoAdminDetailClose
    @Environment(AppState.self) private var appState
    @Environment(MiloomDuoLayoutState.self) private var layout
    private enum PhonePage: Hashable {
        case overview, tools, grant(UUID), replace(String)
    }
    @State private var phonePage = PhonePage.overview
    @State private var recoveryPresentation = 0
    private var isPhone: Bool { layout.usesV3Appearance }

    @State private var controller = VaultSecurityController()
    @State private var showingMigrationConfirmation = false
    @State private var showingPreparationConfirmation = false
    private enum VaultAlert: Identifiable {
        case revoke(VaultDeviceRecord)
        case approve(ResourceSecretAccessRequest)
        case rotate(LockedResourceSecret)
        case error(String)

        var id: String {
            switch self {
            case .revoke(let device): return "revoke-\(device.id)"
            case .approve(let request): return "approve-\(request.id)"
            case .rotate(let secret): return "rotate-\(secret.id)"
            case .error(let message): return "error-\(message)"
            }
        }
    }
    @State private var pendingAlert: VaultAlert?

    var body: some View {
        AdminSettingsNavigation {
            ScrollView {
                VStack(alignment: .leading, spacing: isPhone ? PhoneBentoSpacing.section : 20) {
                    if isPhone {
                        phoneContent
                    } else {
                        statusCard
                        if let code = controller.recoveryCode { recoveryCodeCard(code) }
                        if controller.isInitialized && !controller.isUnlocked {
                            deviceAccessCard
                            recoveryCard
                        }
                        if controller.isUnlocked {
                            trustedDevicesCard
                            pendingRequests
                            lockedCredentials
                            maintenance
                        }
                        securityExplanation
                    }
                }
                .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
                .padding(.top, 16)
                .padding(.bottom, 40)
            }
            .id(recoveryPresentation)
            .id(phonePage)
            .scrollIndicators(isPhone ? .hidden : .automatic)
            .safeAreaInset(edge: .top, spacing: 0) {
                if isPhone { phoneHeader }
            }
            .background {
                if isPhone {
                    if duoAdminDetailClose == nil { PhoneReportLightLeak().ignoresSafeArea() }
                }
                else { Color(hex: "#1C1C1E") }
            }
            .navigationTitle("Password Vault")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(hex: "#1C1C1E"), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar(isPhone ? .hidden : .automatic, for: .navigationBar)
            .toolbar {
                if !isPhone {
                    ToolbarItem(placement: .principal) {
                        Text("Password Vault").font(.system(size: 17, weight: .bold)).foregroundStyle(Color.zifrGold)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { duoAdminDetailClose?() ?? dismiss() }.fontWeight(.semibold)
                    }
                }
            }
            .overlay {
                if let operation = controller.activeOperation {
                    ZStack {
                        Color.black.opacity(0.32).ignoresSafeArea()
                        VStack(spacing: 14) {
                            MiloomLoadingIndicator()
                            Text(operation)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(operation)
                }
            }
        }
        .preferredColorScheme(isPhone ? .dark : nil)
        .onChange(of: phonePageAvailable) { _, available in
            if !available { phonePage = .overview }
        }
        .onChange(of: controller.recoveryCode) { _, code in
            if isPhone && code != nil {
                phonePage = .overview
                recoveryPresentation += 1
            }
        }
        .task { await controller.load() }
        .miloomRefreshable { await controller.load() }
        .confirmationDialog("Encrypt Existing Passwords?", isPresented: $showingMigrationConfirmation, titleVisibility: .visible) {
            Button("Encrypt Existing Passwords") {
                Task {
                    if await controller.migrate() {
                        await DataRepository.shared.fetchAllData(appState: appState)
                    }
                }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Miloom will migrate passwords this device can read. Locked legacy values will be skipped and never overwritten.")
        }
        .confirmationDialog("Prepare Encrypted Copies?", isPresented: $showingPreparationConfirmation, titleVisibility: .visible) {
            Button("Prepare Encrypted Copies") {
                Task { await controller.prepareResourceSecrets() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Miloom will encrypt readable credentials under separate resource keys and verify them. Your existing records stay unchanged, and this step grants no new access.")
        }
        // One presenter prevents sibling alerts from masking approval/revocation.
        .alert(item: Binding<VaultAlert?>(
            get: { controller.errorMessage.map(VaultAlert.error) ?? pendingAlert },
            set: { pendingAlert = $0; if $0 == nil { controller.errorMessage = nil } }
        )) { alert in
            switch alert {
            case .error(let message):
                return Alert(title: Text("Vault Security"), message: Text(message), dismissButton: .default(Text("OK")))
            case .revoke(let device):
                return Alert(
                title: Text(device.status == "pending" ? "Cancel Device Request?" : "Revoke \(device.label)?"),
                message: Text(device.status == "pending"
                    ? "This pending device will need to request access again."
                    : "Miloom will revoke this device, end its linked sign-in session, rotate the account vault key, rewrap it for remaining devices, and re-encrypt protected records. Existing access tokens may remain valid briefly, and this cannot erase passwords the device already viewed."),
                primaryButton: .destructive(Text(device.status == "pending" ? "Cancel Request" : "Revoke & Rotate")) {
                    Task { await controller.revoke(device) }
                },
                secondaryButton: .cancel()
            )
            case .approve(let request):
                return Alert(
                title: Text("Grant Credential Access?"),
                message: Text("\(request.recipientEmail) on \(request.recipientDeviceLabel) will be able to reveal credentials for \(request.resourceTitle ?? request.resourceType.capitalized) in \(request.companyName). Previously viewed passwords cannot be taken back."),
                primaryButton: .default(Text("Grant Access")) {
                    Task { await controller.approveSecretRequest(request) }
                },
                secondaryButton: .cancel()
            )
            case .rotate(let secret):
                return Alert(
                title: Text("Replace Locked Credential Key?"),
                message: Text(rotationMessage(secret)),
                primaryButton: .default(Text("Replace Key")) {
                    Task { await controller.rotateLockedResourceSecret(secret) }
                },
                secondaryButton: .cancel()
            )
        }
        }
        .presentationDetents([.fraction(0.9), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(24)
    }

    private var phoneHeader: some View {
        HStack(spacing: PhoneBentoSpacing.item) {
            if phonePage != .overview {
                Button { phonePage = .overview } label: {
                    Image(systemName: "chevron.backward").frame(width: 44, height: 44)
                }
                .buttonStyle(.plain).accessibilityLabel("Back to Password Vault")
            }
            Text("PASSWORD VAULT").font(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Done") { duoAdminDetailClose?() ?? dismiss() }.font(PhoneBentoStyle.rowTitle)
                .buttonStyle(.bordered).buttonBorderShape(.capsule).frame(minHeight: 44)
        }
        .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
        .padding(.top, PhoneBentoSpacing.tileInset)
    }

    private var phonePageAvailable: Bool {
        switch phonePage {
        case .overview: true
        case .tools: controller.isUnlocked
        case .grant(let id): controller.isUnlocked && controller.pendingSecretRequests.contains { $0.id == id }
        case .replace(let id): controller.isUnlocked && controller.lockedResourceSecrets.contains { $0.id == id }
        }
    }

    @ViewBuilder private var phoneContent: some View {
        switch phonePage {
        case .overview:
            if let code = controller.recoveryCode { recoveryCodeCard(code) }
            statusCard
            if controller.isInitialized && !controller.isUnlocked {
                deviceAccessCard
                recoveryCard
            }
            if controller.isUnlocked {
                pendingRequests
                trustedDevicesCard
                lockedCredentials
                vaultCard("Encryption & recovery", icon: "key") {
                    Button { phonePage = .tools } label: {
                        HStack(spacing: PhoneBentoSpacing.tileInset) {
                            Image(systemName: "key.horizontal").foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                                Text("Manage encryption & recovery").font(PhoneBentoStyle.rowTitle)
                                Text("Existing passwords, resource keys, and recovery code")
                                    .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(.secondary)
                            }
                            Spacer()
                            DisclosureStateChevron(isExpanded: false)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            } else { securityExplanation }
        case .tools:
            if controller.isUnlocked {
                maintenance
                securityExplanation
            }
        case .grant(let id):
            if controller.isUnlocked, let request = controller.pendingSecretRequests.first(where: { $0.id == id }) {
                vaultCard("Grant credential access?", icon: "key.horizontal") {
                    HStack {
                        heroIcon("key.horizontal")
                        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                            Text(request.resourceTitle ?? request.resourceType.capitalized).font(PhoneBentoStyle.detailTitle)
                            Text(request.companyName).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Divider()
                    reviewRow(icon: "person", value: request.recipientEmail, caption: "Recipient")
                    Divider()
                    reviewRow(icon: "iphone", value: request.recipientDeviceLabel, caption: "Recipient device")
                    Text("This person can reveal the credentials on this device. Previously viewed passwords cannot be taken back.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button("Grant Access") {
                        phonePage = .overview
                        Task { await controller.approveSecretRequest(request) }
                    }.buttonStyle(PhoneVaultButtonStyle(prominent: true))
                    cancelReview
                }.privacySensitive()
            }
        case .replace(let id):
            if controller.isUnlocked, let secret = controller.lockedResourceSecrets.first(where: { $0.id == id }) {
                vaultCard("Replace locked credential key?", icon: "lock.shield") {
                    reviewRow(icon: "lock.shield", value: secret.resourceTitle ?? secret.resourceType.capitalized, caption: secret.companyName)
                    Text(rotationMessage(secret)).font(.subheadline).foregroundStyle(.secondary)
                    Button("Replace Key") {
                        phonePage = .overview
                        Task { await controller.rotateLockedResourceSecret(secret) }
                    }.buttonStyle(PhoneVaultButtonStyle(prominent: true))
                    cancelReview
                }.privacySensitive()
            }
        }
    }

    private func reviewRow(icon: String, value: String, caption: String) -> some View {
        HStack(spacing: PhoneBentoSpacing.tileInset) {
            Image(systemName: icon).frame(width: 24).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text(value).font(PhoneBentoStyle.rowTitle)
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var cancelReview: some View {
        Button("Cancel") { phonePage = .overview }.buttonStyle(PhoneVaultButtonStyle())
    }

    @ViewBuilder private var pendingRequests: some View {
        if !controller.pendingSecretRequests.isEmpty || controller.secretRequestLoadFailed { credentialRequestsCard }
    }

    @ViewBuilder private var lockedCredentials: some View {
        if !controller.lockedResourceSecrets.isEmpty || controller.lockedResourceLoadFailed { lockedResourceSecretsCard }
    }

    @ViewBuilder private var maintenance: some View {
        migrationCard
        if controller.scopedSecretServiceAvailable { resourcePreparationCard }
        auditCard
        secretSharingBoundaryCard
    }

    private var securityExplanation: some View {
        vaultCard("How the vault is protected", legacyTitle: "ZERO-KNOWLEDGE SECURITY", icon: "lock.shield.fill") {
            Text("Miloom stores encrypted vault-key wraps and public device keys. Your recovery code and plaintext vault key stay off the server.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func vaultCard<Content: View>(_ title: String, legacyTitle: String? = nil, icon: String,
                                                      @ViewBuilder content: @escaping () -> Content) -> some View {
        if isPhone {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                Text(title).phoneSectionHeading()
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.tileInset, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(PhoneBentoSpacing.panelInset)
                    .background { PhoneReportSectionGlass() }
            }
        } else {
            ZifrSheetCard(title: legacyTitle ?? title.uppercased(), icon: icon, content: content)
        }
    }

    private func heroIcon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.title2.weight(.semibold))
            .frame(width: 48, height: 48)
            .background(PhoneBentoStyle.inactiveReportTile, in: RoundedRectangle(cornerRadius: 14))
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var statusCard: some View {
        vaultCard("Vault status", icon: "key.viewfinder") {
            if (controller.isLoading || (isPhone && !controller.hasLoaded)) && controller.overview == nil {
                HStack(spacing: 12) {
                    MiloomLoadingIndicator()
                    Text("Checking vault security…").foregroundStyle(.secondary)
                }
                .frame(minHeight: 52)
            } else if controller.hasLoaded && controller.overview == nil {
                VStack(alignment: .leading, spacing: 14) {
                    Label("Vault unavailable", systemImage: "exclamationmark.icloud")
                        .font(.headline)
                        .foregroundStyle(Color.orange)
                    Text("Miloom couldn’t verify this account’s vault. Your existing vault and recovery information were not changed.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Try Again") { Task { await controller.load() } }
                        .modifier(VaultActionAppearance(isPhone: isPhone, kind: .secondary, size: .large))
                }
            } else if !controller.isInitialized {
                VStack(alignment: .leading, spacing: 14) {
                    if isPhone {
                        HStack(spacing: PhoneBentoSpacing.tileInset) {
                            heroIcon("lock.open")
                            Text("Not set up").font(PhoneBentoStyle.detailTitle)
                        }
                    } else {
                        Label("Not set up", systemImage: "lock.open").font(.headline).foregroundStyle(Color.zifrGold)
                    }
                    Text("Create an account vault to sync encrypted passwords across devices without sending the plaintext key to Miloom.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Set Up Synced Vault") { Task { await controller.setup() } }
                        .modifier(VaultActionAppearance(isPhone: isPhone, kind: .primary, size: .large))
                }
            } else {
                HStack(spacing: 14) {
                    if isPhone {
                        heroIcon(controller.isUnlocked ? "lock.shield.fill" : "lock.shield")
                    } else {
                        Image(systemName: controller.isUnlocked ? "lock.shield.fill" : "lock.trianglebadge.exclamationmark")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(controller.isUnlocked ? Color.green : Color.orange)
                        .frame(width: 44, height: 44)
                        .background(.thinMaterial, in: Circle())
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(controller.isUnlocked ? (isPhone ? "Vault unlocked" : "Vault Unlocked") : (isPhone ? "This device needs access" : "This Device Needs Access"))
                            .font(isPhone ? PhoneBentoStyle.detailTitle : .headline)
                            .foregroundStyle(.white)
                        Text(controller.isUnlocked ? "Passwords use your synced account key" : "Approve this device or use recovery")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
            }
        }
    }

    private func recoveryCodeCard(_ code: String) -> some View {
        vaultCard("Save your recovery code", icon: "exclamationmark.shield.fill") {
            VStack(alignment: .leading, spacing: 14) {
                Text("This code is shown once. Store it in a trusted password manager before continuing.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(code)
                    .font(.system(.footnote, design: .monospaced, weight: .semibold))
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .privacySensitive()
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Button {
                    UIPasteboard.general.string = code
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } label: {
                    Label("Copy Recovery Code", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .modifier(VaultActionAppearance(isPhone: isPhone, kind: .secondary))
                Button("I Saved This Code") { controller.recoveryCode = nil }
                    .modifier(VaultActionAppearance(isPhone: isPhone, kind: .primary))
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private var deviceAccessCard: some View {
        vaultCard("This device", icon: "iphone") {
            VStack(alignment: .leading, spacing: 12) {
                if let device = controller.currentDevice {
                    if device.status == "revoked" {
                        Label("Access revoked", systemImage: "xmark.shield.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.orange)
                        Text("This device no longer has a vault key. Request access again for approval, or use your replacement recovery code.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Request Access Again") { Task { await controller.requestAccess() } }
                            .modifier(VaultActionAppearance(isPhone: isPhone, kind: .primary, size: .large))
                    } else {
                        Label("Approval requested", systemImage: "clock.badge.exclamationmark")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.orange)
                        Text("Approve \(device.label) from an already trusted device, or use your recovery code below.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Register this iPhone so a trusted device can approve it.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Request Device Access") { Task { await controller.requestAccess() } }
                        .modifier(VaultActionAppearance(isPhone: isPhone, kind: .primary, size: .large))
                }
            }
        }
    }

    private var recoveryCard: some View {
        vaultCard("Recover access", icon: "lifepreserver.fill") {
            VStack(spacing: 12) {
                TextField("Recovery code", text: $controller.recoveryInput)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
                    .textContentType(.oneTimeCode)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 48)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .privacySensitive()
                Button("Recover This Device") { Task { await controller.recover() } }
                    .modifier(VaultActionAppearance(isPhone: isPhone, kind: .secondary, size: .large))
                    .disabled(controller.recoveryInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private var trustedDevicesCard: some View {
        vaultCard("Trusted devices", icon: "laptopcomputer.and.iphone") {
            VStack(spacing: 0) {
                ForEach(controller.overview?.devices ?? []) { device in
                    HStack(spacing: 12) {
                        Image(systemName: device.id == controller.currentDevice?.id ? "iphone.gen3" : "iphone")
                            .foregroundStyle(isPhone ? PhoneBentoStyle.secondaryInk : (device.status == "approved" ? Color.zifrGold : Color.orange))
                            .frame(width: 30)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(device.label)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            Text(device.id == controller.currentDevice?.id ? "This device" : device.status.capitalized)
                                .font(.caption)
                                .foregroundStyle(isPhone && device.status == "pending" ? Color.zifrGold : Color.secondary)
                        }
                        Spacer()
                        if device.status == "pending" {
                            HStack(spacing: 8) {
                                Button("Approve") { Task { await controller.approve(device) } }
                                    .modifier(VaultActionAppearance(isPhone: isPhone, kind: .approve, size: .small))
                                Button(role: .destructive) { pendingAlert = .revoke(device) } label: {
                                    Image(systemName: "xmark")
                                        .frame(width: 30, height: 30)
                                }
                                .modifier(VaultActionAppearance(isPhone: isPhone, kind: .destructive))
                                .accessibilityLabel("Cancel access request for \(device.label)")
                            }
                        } else if device.status == "approved" && device.id != controller.currentDevice?.id {
                            Button(role: .destructive) { pendingAlert = .revoke(device) } label: {
                                Image(systemName: "trash")
                                    .frame(width: 32, height: 32)
                            }
                            .modifier(VaultActionAppearance(isPhone: isPhone, kind: .destructive))
                            .accessibilityLabel("Revoke \(device.label)")
                        } else if device.status == "approved" {
                            Image(systemName: "checkmark.seal.fill")
                                .foregroundStyle(Color.green)
                                .accessibilityLabel("Approved")
                        } else {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("Revoked")
                        }
                    }
                    .frame(minHeight: 56)
                    if device.id != controller.overview?.devices.last?.id {
                        Divider().background(Color.white.opacity(0.1)).padding(.leading, 42)
                    }
                }
            }
        }
    }

    private var credentialRequestsCard: some View {
        vaultCard("Credential access requests", icon: "key.horizontal.fill") {
            if controller.secretRequestLoadFailed {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Credential requests couldn’t be checked. Your existing vault access was not changed.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Try Again") { Task { await controller.load() } }
                        .modifier(VaultActionAppearance(isPhone: isPhone, kind: .secondary))
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(controller.pendingSecretRequests) { request in
                        Button {
                            if isPhone { phonePage = .grant(request.id) }
                            else { pendingAlert = .approve(request) }
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: "person.crop.circle.badge.checkmark")
                                    .foregroundStyle(Color.zifrGold)
                                    .frame(width: 28)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(request.resourceTitle ?? request.resourceType.capitalized)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                    Text(request.companyName)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text("\(request.recipientEmail) · \(request.recipientDeviceLabel)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Review credential access for \(request.recipientEmail), \(request.resourceTitle ?? request.resourceType), \(request.companyName)")
                        if request.id != controller.pendingSecretRequests.last?.id {
                            Divider().background(Color.white.opacity(0.1))
                        }
                    }
                }
            }
        }
        .privacySensitive()
    }

    private var lockedResourceSecretsCard: some View {
        vaultCard("Locked resource credentials", icon: "lock.shield") {
            if controller.lockedResourceLoadFailed {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Locked credentials couldn't be checked. Existing access was not changed.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Try Again") { Task { await controller.load() } }
                        .modifier(VaultActionAppearance(isPhone: isPhone, kind: .secondary))
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Access stays locked until each credential is re-encrypted with a fresh key. Previous device approvals will not be reused.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    ForEach(controller.lockedResourceSecrets) { secret in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(secret.resourceTitle ?? secret.resourceType.capitalized)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                Text(secret.companyName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Button("Replace Key") {
                                if isPhone { phonePage = .replace(secret.id) }
                                else { pendingAlert = .rotate(secret) }
                            }
                                .modifier(VaultActionAppearance(isPhone: isPhone, kind: .secondary))
                                .disabled(controller.activeOperation != nil)
                        }
                        .frame(minHeight: 52)
                    }
                }
            }
        }
        .privacySensitive()
    }

    private var migrationCard: some View {
        vaultCard("Encryption & recovery", legacyTitle: "ENCRYPTION MIGRATION", icon: "arrow.triangle.2.circlepath") {
            VStack(alignment: .leading, spacing: 12) {
                if let report = controller.migrationReport {
                    Label("\(report.migratedFields) field\(report.migratedFields == 1 ? "" : "s") encrypted", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Color.green)
                    if report.skippedLockedFields > 0 {
                        Text("\(report.skippedLockedFields) locked legacy field\(report.skippedLockedFields == 1 ? " was" : "s were") left unchanged.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if report.failedRecords > 0 {
                        Text("\(report.failedRecords) record\(report.failedRecords == 1 ? "" : "s") couldn’t be updated. You can safely retry.")
                            .font(.caption)
                            .foregroundStyle(Color.orange)
                    }
                } else {
                    Text("Move readable legacy passwords and account numbers to record-bound account encryption. Values locked to another device are preserved.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Button("Encrypt Existing Passwords") { showingMigrationConfirmation = true }
                    .modifier(VaultActionAppearance(isPhone: isPhone, kind: .secondary, size: .large))
                if controller.overview?.metadata?.rotationStatus == "migrating" {
                    Button("Resume Key Rotation") { Task { await controller.resumeRotation() } }
                        .modifier(VaultActionAppearance(isPhone: isPhone, kind: .rotation, size: .large))
                    Text("The previous key remains encrypted under the current key until every old-version vault field has migrated.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Button("Replace Recovery Code") { Task { await controller.rotateRecoveryCode() } }
                    .modifier(VaultActionAppearance(isPhone: isPhone, kind: .secondary, size: .large))
            }
        }
    }

    private var resourcePreparationCard: some View {
        vaultCard("Resource credentials", icon: "key.horizontal.fill") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Prepare separate encrypted copies of credentials for future, precisely scoped sharing. This step grants no new access and leaves your existing passwords unchanged.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let report = controller.preparationReport {
                    if report.preparedRecords > 0 {
                        Label("\(report.preparedRecords) resource\(report.preparedRecords == 1 ? "" : "s") prepared and verified", systemImage: "checkmark.shield.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.green)
                    }
                    if report.preparedRecords == 0 && report.alreadyPreparedRecords == 0 && report.failedRecords == 0 && report.skippedLockedRecords == 0 {
                        Text("No readable credentials needed preparation.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if report.alreadyPreparedRecords > 0 {
                        Text("\(report.alreadyPreparedRecords) already prepared.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if report.skippedLockedRecords > 0 {
                        Text("\(report.skippedLockedRecords) locked resource\(report.skippedLockedRecords == 1 ? " was" : "s were") left unchanged.")
                            .font(.caption)
                            .foregroundStyle(Color.orange)
                    }
                    if report.failedRecords > 0 {
                        Text("\(report.failedRecords) resource\(report.failedRecords == 1 ? "" : "s") couldn’t be verified. You can retry safely.")
                            .font(.caption)
                            .foregroundStyle(Color.orange)
                    }
                    if report.deferredRecords > 0 {
                        Text("\(report.deferredRecords) more to prepare. Run again to continue.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Button("Prepare Encrypted Copies") {
                    showingPreparationConfirmation = true
                }
                .modifier(VaultActionAppearance(isPhone: isPhone, kind: .secondary, size: .large))
                .disabled(controller.activeOperation != nil)
            }
        }
    }

    private var auditCard: some View {
        vaultCard("Vault activity", icon: "clock.arrow.circlepath") {
            if controller.overview?.auditEvents.isEmpty != false {
                Text("No vault security activity yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(spacing: 0) {
                    ForEach(controller.overview?.auditEvents.prefix(8).map { $0 } ?? []) { event in
                        HStack(spacing: 12) {
                            Image(systemName: auditIcon(event.eventType))
                                .foregroundStyle(Color.zifrGold)
                                .frame(width: 28)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(auditTitle(event.eventType))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                Text(event.createdAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .frame(minHeight: 52)
                    }
                }
            }
        }
    }

    private var secretSharingBoundaryCard: some View {
        vaultCard("Credential sharing", legacyTitle: "COLLABORATOR SECRET ACCESS", icon: "person.2.fill") {
            Label {
                Text(isPhone ? "Sharing an entity or resource does not share its passwords or account numbers. Credential access requires a separate approval for that resource and device." : "Company and resource sharing never includes passwords or account numbers. A future secret grant must be separate, resource-specific, and explicitly confirmed.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.58))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "hand.raised.fill")
                    .foregroundStyle(Color.zifrGold)
            }
        }
    }

    private func rotationMessage(_ secret: LockedResourceSecret) -> String {
        "Miloom will re-encrypt \(secret.resourceTitle ?? secret.resourceType.capitalized) in \(secret.companyName) under a new resource key. Previous collaborator device grants will not carry over. Passwords already viewed outside Miloom cannot be recalled; change them at the provider if needed."
    }

    private func auditTitle(_ type: String) -> String {
        switch type {
        case "vault_bootstrapped": return "Vault created"
        case "device_registration_requested": return "Device access requested"
        case "device_approved": return "Device approved"
        case "device_revoked": return "Device revoked"
        case "recovery_device_approved": return "Device recovered"
        case "recovery_rotated": return "Recovery code replaced"
        case "vault_key_rotated": return "Vault key rotated"
        case "vault_rotation_completed": return "Key rotation completed"
        default: return "Vault security updated"
        }
    }

    private func auditIcon(_ type: String) -> String {
        switch type {
        case "device_revoked": return "iphone.slash"
        case "recovery_rotated": return "lifepreserver"
        case "vault_key_rotated", "vault_rotation_completed": return "arrow.triangle.2.circlepath"
        case "device_approved", "recovery_device_approved": return "checkmark.shield.fill"
        default: return "lock.shield.fill"
        }
    }
}

private struct PhoneVaultButtonStyle: ButtonStyle {
    var prominent = false
    var compact = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let fill = configuration.role == .destructive ? PhoneBentoStyle.red :
            (prominent ? PhoneBentoStyle.activeReportTile : PhoneBentoStyle.inactiveReportTile)
        configuration.label.font(compact ? .caption.weight(.semibold) : PhoneBentoStyle.rowTitle)
            .foregroundStyle(.white)
            .padding(.horizontal, compact ? 8 : PhoneBentoSpacing.tileInset)
            .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 30 : 44)
            .background(fill, in: RoundedRectangle(cornerRadius: 13))
            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
    }
}

private struct VaultActionAppearance: ViewModifier {
    var isPhone: Bool
    enum Kind { case primary, secondary, approve, destructive, rotation }
    let kind: Kind
    var size = ControlSize.regular

    @ViewBuilder func body(content: Content) -> some View {
        if isPhone {
            content.buttonStyle(PhoneVaultButtonStyle(prominent: kind != .secondary,
                                                      compact: kind == .approve || kind == .destructive))
        } else {
            switch kind {
            case .primary:
                content.buttonStyle(.borderedProminent).tint(Color.zifrGold).foregroundStyle(.black).controlSize(size)
            case .rotation:
                content.buttonStyle(.borderedProminent).tint(.orange).controlSize(size)
            case .secondary, .approve:
                content.buttonStyle(.bordered).tint(Color.zifrGold).controlSize(size)
            case .destructive:
                content.buttonStyle(.bordered)
            }
        }
    }
}

struct ActiveSessionsSheet: View {
    @Environment(AuthViewModel.self) private var authVM
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(\.dismiss) private var dismiss
    @Environment(\.duoAdminDetailClose) private var duoAdminDetailClose
    @Environment(\.scenePhase) private var scenePhase
    @State private var sessionToRevoke: ActiveSession?
    @State private var showingSignOutOtherSessionsConfirmation = false

    private var otherActiveSessionCount: Int {
        authVM.activeSessions.filter { !$0.isCurrent }.count
    }

    private var sessionCountSubtitle: String {
        let count = authVM.activeSessions.count
        guard count > 0 else { return "signed-in devices" }
        return "\(count) active"
    }

    var body: some View {
        Group {
            if layout.usesV3Appearance { phoneSheet } else { legacySheet }
        }
        .task {
            await authVM.fetchActiveSessions()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, !authVM.activeSessions.isEmpty else { return }
            Task { await authVM.fetchActiveSessions() }
        }
        .alert(item: $sessionToRevoke) { session in
            let device = parseUserAgent(session.userAgent).name
            return Alert(
                title: Text("Revoke \(device)?"),
                message: Text("This device will no longer be able to refresh its sign-in. Its current access may continue briefly until its security token expires."),
                primaryButton: .destructive(Text("Revoke")) {
                    Task { await authVM.revokeSession(id: session.id) }
                },
                secondaryButton: .cancel()
            )
        }
        .alert("Sign Out Other Devices?", isPresented: $showingSignOutOtherSessionsConfirmation) {
            Button("Cancel", role: .cancel) { }
            Button("Sign Out Other Devices", role: .destructive) {
                Task { await authVM.signOutOtherSessions() }
            }
        } message: {
            Text("Your current device will stay signed in. Every other device will need to sign in again after its current security token expires.")
        }
        .presentationDetents([.fraction(0.86), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(24)
    }

    private var phoneSheet: some View {
        let sessions = authVM.activeSessions
        let current = sessions.filter(\.isCurrent)
        let others = sessions.filter { !$0.isCurrent }
        return PhoneReviewSheet(title: "Active sessions",
                                subtitle: "\(sessions.count) signed-in \(sessions.count == 1 ? "device" : "devices")") {
            Button("Done") { duoAdminDetailClose?() ?? dismiss() }.buttonStyle(PhoneReviewButtonStyle(compact: true))
        } content: {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                HStack {
                    Text(current.isEmpty ? "Signed-in devices" : "Current device").phoneSectionHeading()
                    Spacer()
                    refreshButton
                }
                if sessions.isEmpty {
                    sessionsContent.background { PhoneReportSectionGlass() }
                } else if !current.isEmpty {
                    sessionRows(current).background { PhoneReportSectionGlass() }
                }
            }
            if !others.isEmpty {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    Text("Other devices").phoneSectionHeading()
                    sessionRows(others).background { PhoneReportSectionGlass() }
                }
                VStack(spacing: PhoneBentoSpacing.label) {
                    Button(role: .destructive) {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        showingSignOutOtherSessionsConfirmation = true
                    } label: {
                        Text(authVM.isSigningOutOtherSessions ? "Signing out other devices…" : "Sign out other devices")
                            .font(PhoneBentoStyle.rowTitle)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .foregroundStyle(.white)
                            .background(PhoneBentoStyle.red, in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                    .disabled(authVM.isSigningOutOtherSessions)
                    .accessibilityHint("Only this iPhone stays signed in")
                    Text("Only this iPhone stays signed in")
                        .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                }
            }
            if !sessions.isEmpty { sessionFeedback }
            Text("Revoked devices lose access when their current security token expires.")
                .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
        }
        .miloomRefreshable { await authVM.fetchActiveSessions() }
    }

    private var refreshButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Task { await authVM.fetchActiveSessions() }
        } label: {
            if authVM.isLoadingActiveSessions && !authVM.activeSessions.isEmpty {
                MiloomLoadingIndicator()
                    .controlSize(.small)
                    .tint(Color.zifrGold)
            } else {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.zifrGold)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .disabled(authVM.isLoadingActiveSessions)
        .accessibilityLabel("Refresh active sessions")
    }

    private var legacySheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    ZifrSheetCard(
                        title: "SIGNED-IN DEVICES",
                        icon: "laptopcomputer.and.iphone",
                        subtitle: sessionCountSubtitle,
                        contentHorizontalPadding: 0,
                        contentTopPadding: 0,
                        contentBottomPadding: 0,
                        contentSpacing: 0,
                        trailing: {
                            refreshButton
                        }
                    ) {
                        sessionsContent
                    }

                    if otherActiveSessionCount > 0 {
                        ZifrSheetCard(
                            title: "ACTIONS",
                            icon: "slider.horizontal.3"
                        ) {
                            Button(role: .destructive) {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                showingSignOutOtherSessionsConfirmation = true
                            } label: {
                                HStack(spacing: 12) {
                                    Group {
                                        if authVM.isSigningOutOtherSessions {
                                            MiloomLoadingIndicator()
                                                .controlSize(.small)
                                                .tint(.red)
                                        } else {
                                            Image(systemName: "rectangle.stack.badge.minus")
                                                .font(.system(size: 17, weight: .semibold))
                                        }
                                    }
                                    .frame(width: 24)

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(authVM.isSigningOutOtherSessions ? "Signing Out Other Devices…" : "Sign Out Other Devices")
                                            .font(.system(size: 15, weight: .semibold))
                                        Text("Keep this iPhone signed in")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(Color.white.opacity(0.5))
                                    }

                                    Spacer()
                                }
                                .foregroundStyle(.red)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 56)
                                .background(Color.red.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .stroke(Color.red.opacity(0.16), lineWidth: 1)
                                }
                            }
                            .buttonStyle(.plain)
                            .disabled(authVM.isSigningOutOtherSessions)
                            .accessibilityHint("Signs out every device except this one")
                        }
                    }

                    ZifrSheetCard(
                        title: "SESSION SECURITY",
                        icon: "lock.shield"
                    ) {
                        Label {
                            Text("Revoked devices can no longer refresh their sign-in. Existing access may continue briefly until the current security token expires.")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Color.white.opacity(0.58))
                                .fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(Color.zifrGold)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 40)
            }
            .miloomRefreshable {
                await authVM.fetchActiveSessions()
            }
            .background(Color(hex: "#1C1C1E"))
            .navigationTitle("Active Sessions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(hex: "#1C1C1E"), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Active Sessions")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color(hex: "#C1AA78"))
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        duoAdminDetailClose?() ?? dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    @ViewBuilder
    private var sessionsContent: some View {
        if authVM.isLoadingActiveSessions && authVM.activeSessions.isEmpty {
            VStack(spacing: 12) {
                MiloomLoadingIndicator()
                    .controlSize(.regular)
                    .tint(Color.zifrGold)
                Text("Loading signed-in devices…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Loading signed-in devices")
        } else if let error = authVM.activeSessionsError,
                  authVM.activeSessions.isEmpty {
            ActiveSessionsUnavailableView(message: error) {
                Task { await authVM.fetchActiveSessions() }
            }
        } else if authVM.activeSessions.isEmpty {
            ContentUnavailableView(
                "No Signed-In Devices",
                systemImage: "lock.shield",
                description: Text("Pull down to check again.")
            )
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        } else {
            sessionRows(authVM.activeSessions)
        }
        sessionFeedback
    }

    private func sessionRows(_ sessions: [ActiveSession]) -> some View {
        VStack(spacing: 0) {
            ForEach(sessions) { session in
                SessionRow(
                    session: session,
                    phoneStyle: layout.usesV3Appearance,
                    isRevoking: authVM.revokingSessionID == session.id,
                    onRevoke: {
                        sessionToRevoke = session
                    }
                )

                if session.id != sessions.last?.id {
                    Divider()
                        .background(Color.white.opacity(0.1))
                        .padding(.leading, 56)
                }
            }
        }
    }

    @ViewBuilder
    private var sessionFeedback: some View {

        if let notice = authVM.activeSessionsNotice {
            Divider().background(Color.white.opacity(0.1)).padding(.leading, 56)
            SessionFeedbackRow(
                icon: "checkmark.circle.fill",
                message: notice,
                color: .green
            )
        }

        if let error = authVM.activeSessionsError,
           !authVM.activeSessions.isEmpty {
            Divider().background(Color.white.opacity(0.1)).padding(.leading, 56)
            SessionFeedbackRow(
                icon: "exclamationmark.triangle.fill",
                message: error,
                color: .orange
            )
        }
    }
}

private struct ActiveSessionsUnavailableView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(Color.zifrGold)

            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("Try Again", action: retry)
                .buttonStyle(.bordered)
                .tint(Color.zifrGold)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }
}

private struct SessionFeedbackRow: View {
    let icon: String
    let message: String
    let color: Color

    var body: some View {
        Label(message, systemImage: icon)
            .font(.footnote)
            .foregroundStyle(color)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .accessibilityElement(children: .combine)
    }
}

struct SessionRow: View {
    let session: ActiveSession
    var phoneStyle = false
    let isRevoking: Bool
    var onRevoke: (() -> Void)? = nil

    private var deviceDetails: (name: String, icon: String) {
        parseUserAgent(session.userAgent)
    }
    
    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: deviceDetails.icon)
                .font(.headline.weight(.semibold))
                .foregroundStyle(session.isCurrent ? Color.zifrGold : Color.white.opacity(0.72))
                .frame(width: 38, height: 38)
                .background(.thinMaterial, in: Circle())
                .accessibilityHidden(true)
            
            VStack(alignment: .leading, spacing: 4) {
                if phoneStyle {
                    Text(session.isCurrent ? "This iPhone" : deviceDetails.name).font(.headline)
                } else {
                    legacyDeviceHeading
                }

                Text(sessionLastActiveDescription(session.updatedAt))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                if let network = maskedSessionAddress(session.ipAddress) {
                    Text(network)
                        .font(.caption.monospaced())
                        .foregroundStyle(Color.white.opacity(0.38))
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(sessionAccessibilityLabel(session))
            
            Spacer()
            
            if !session.isCurrent {
                Button(role: .destructive) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    onRevoke?()
                } label: {
                    if isRevoking {
                        MiloomLoadingIndicator()
                            .controlSize(.small)
                            .tint(.red)
                            .frame(minWidth: 58)
                    } else {
                        Text("Revoke")
                            .underline(phoneStyle)
                            .font(.subheadline.weight(.semibold))
                            .frame(minWidth: 58)
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(phoneStyle ? PhoneBentoStyle.secondaryInk : Color.red)
                .frame(minHeight: 44)
                .disabled(isRevoking)
                .accessibilityLabel("Revoke \(deviceDetails.name) session")
                .accessibilityHint("Requires confirmation")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
        .background(Color.clear)
    }

    private var legacyDeviceHeading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                sessionDeviceName
                currentDeviceBadge
            }
            VStack(alignment: .leading, spacing: 5) {
                sessionDeviceName
                currentDeviceBadge
            }
        }
    }

    private var sessionDeviceName: some View {
        Text(deviceDetails.name)
            .font(.headline)
            .foregroundStyle(.white)
    }

    @ViewBuilder
    private var currentDeviceBadge: some View {
        if session.isCurrent {
            Label("This Device", systemImage: "checkmark.circle.fill")
                .font(.caption2.weight(.bold))
                .foregroundStyle(Color(hex: "#171914"))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.zifrGold)
                .clipShape(Capsule())
        }
    }
}

private func sessionLastActiveDescription(_ date: Date, relativeTo now: Date = Date()) -> String {
    if abs(date.timeIntervalSince(now)) < 60 {
        return "Active now"
    }

    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .full
    return "Last active \(formatter.localizedString(for: date, relativeTo: now))"
}

func maskedSessionAddress(_ address: String?) -> String? {
    guard let address, !address.isEmpty, address != "127.0.0.1", address != "::1" else {
        return nil
    }

    let ipv4Parts = address.split(separator: ".")
    if ipv4Parts.count == 4 {
        return "Network \(ipv4Parts[0]).\(ipv4Parts[1]).•••.•••"
    }

    let ipv6Parts = address.split(separator: ":", omittingEmptySubsequences: true)
    if ipv6Parts.count >= 2 {
        return "Network \(ipv6Parts[0]):\(ipv6Parts[1]):…"
    }

    return nil
}

private func sessionAccessibilityLabel(_ session: ActiveSession) -> String {
    let device = parseUserAgent(session.userAgent).name
    let current = session.isCurrent ? ", this device" : ""
    let activity = sessionLastActiveDescription(session.updatedAt)
    let network = maskedSessionAddress(session.ipAddress).map { ", \($0)" } ?? ""
    return "\(device)\(current), \(activity)\(network)"
}

func parseUserAgent(_ userAgent: String?) -> (name: String, icon: String) {
    guard let ua = userAgent?.lowercased() else {
        return ("Unknown Device", "laptopcomputer")
    }
    
    if ua.contains("iphone") {
        return ("iPhone", "iphone")
    } else if ua.contains("ipad") {
        return ("iPad", "ipad")
    } else if ua.contains("macintosh") || ua.contains("mac os x") || ua.contains("macos") || ua.contains("miloom app (mac)") {
        return ("MacBook", "macbook.and.iphone")
    } else if ua.contains("android") {
        return ("Android Device", "phone")
    } else if ua.contains("windows") {
        return ("Windows PC", "laptopcomputer")
    } else if ua.contains("linux") {
        return ("Linux PC", "laptopcomputer")
    } else {
        return ("Web Session", "globe")
    }
}

struct LinkedAccountRow: View {
    @Environment(MiloomDuoLayoutState.self) private var layout
    let inst: Institution
    let plaidItem: PlaidItemSummary
    @Bindable var vm: AppViewModel
    let appState: AppState
    let onUnlinked: (String) -> Void
    @State private var showingUnlinkAlert = false
    @State private var isExpanded = false
    @State private var isUnlinking = false
    @State private var unlinkError: String?

    init(inst: Institution, plaidItem: PlaidItemSummary, vm: AppViewModel, appState: AppState,
         initiallyExpanded: Bool = false, onUnlinked: @escaping (String) -> Void) {
        self.inst = inst
        self.plaidItem = plaidItem
        self.vm = vm
        self.appState = appState
        self.onUnlinked = onUnlinked
        _isExpanded = State(initialValue: initiallyExpanded)
    }

    private var hasConnectionIssue: Bool {
        inst.isDisconnected || plaidItem.status != "active" || plaidItem.errorCode?.isEmpty == false
    }
    
    var body: some View {
        Group {
            if layout.usesV3Appearance { phoneSheet } else { legacySheet }
        }
        .alert("Unlink Connection?", isPresented: $showingUnlinkAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Unlink", role: .destructive) {
                isUnlinking = true
                Task {
                    do {
                        try await vm.deleteInstitutionConfirmed(inst, appState: appState)
                        await MainActor.run {
                            isUnlinking = false
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            onUnlinked(inst.name)
                        }
                    } catch {
                        await MainActor.run {
                            isUnlinking = false
                            unlinkError = error.localizedDescription
                        }
                    }
                }
            }
        } message: {
            Text("This will permanently remove the Plaid connection for \(inst.name) and erase all linked card and bank account data.")
        }
        .alert("Could Not Unlink", isPresented: Binding(
            get: { unlinkError != nil },
            set: { if !$0 { unlinkError = nil } }
        )) {
            Button("OK", role: .cancel) { unlinkError = nil }
        } message: {
            Text(unlinkError ?? "The Plaid connection was not removed. Please try again.")
        }
    }

    private var phoneSheet: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.smooth) { isExpanded.toggle() }
            } label: {
                HStack(spacing: PhoneBentoSpacing.tileInset) {
                    bankLogo
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                        Text(inst.name).font(.headline)
                        Text(appState.companies.first { $0.id == inst.companyId }?.name ?? "Unknown Entity")
                            .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        HStack(spacing: 6) {
                            Circle().fill(hasConnectionIssue ? PhoneBentoStyle.red : Color.green)
                                .frame(width: 7, height: 7)
                            Text(hasConnectionIssue ? "Connection issue" : "Connected via Plaid")
                                .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        }
                    }
                    Spacer()
                    DisclosureStateChevron(isExpanded: isExpanded)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            if isExpanded {
                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                    if inst.accounts.isEmpty {
                        Text("No sub-accounts found").font(.footnote).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    }
                    ForEach(inst.accounts) { account in
                        if account.id != inst.accounts.first?.id { Divider() }
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.name).font(PhoneBentoStyle.rowTitle)
                                Text([account.type, account.last4.isEmpty ? "" : "•••• \(account.last4)"]
                                    .filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                            }
                            Spacer()
                            Text(formatCurrency(account.balance, code: account.currency))
                                .font(PhoneBentoStyle.rowTitle).monospacedDigit()
                        }
                    }
                }
                .padding(PhoneBentoSpacing.tileInset)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 12))
            }
            if hasConnectionIssue {
                Divider()
                HStack(spacing: PhoneBentoSpacing.item) {
                    reconnectMessage.frame(maxWidth: .infinity, alignment: .leading)
                    reconnectButton.frame(maxWidth: 148)
                }
            }
            if isExpanded {
                Button(role: .destructive) {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    showingUnlinkAlert = true
                } label: {
                    Text(isUnlinking ? "Unlinking…" : "Unlink institution")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(PhoneBentoStyle.red)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isUnlinking)
            }
        }
        .padding(PhoneBentoSpacing.panelInset)
        .background { PhoneReportSectionGlass() }
    }

    private var reconnectMessage: some View {
        Text("Reconnect to sync recent bank updates.")
            .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
    }

    @ViewBuilder
    private var bankLogo: some View {
        if let loginUrl = inst.loginUrl, !loginUrl.isEmpty {
            FaviconImage(website: loginUrl, size: 36)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(hex: "#1A7077"))
                    .frame(width: 36, height: 36)
                Image(systemName: "building.columns.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
            }
        }

    }

    private var reconnectButton: some View {
        PlaidLinkButton(
            companyId: inst.companyId,
            institutionId: inst.id,
            buttonText: layout.usesV3Appearance ? "Reconnect" : "Fix",
            isReconnect: true,
            phoneRepairStyle: layout.usesV3Appearance,
            onSuccess: { _, _, _ in
                var updatedInst = inst
                updatedInst.isDisconnected = false
                vm.saveInstitution(updatedInst, appState: appState)
            }
        )
    }

    private var legacySheet: some View {
        VStack(spacing: 0) {
            // Top Header (Tappable to expand)
            HStack(spacing: 16) {
                bankLogo

                VStack(alignment: .leading, spacing: 4) {
                    Text(inst.name)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                    
                    if let company = appState.companies.first(where: { $0.id == inst.companyId }) {
                        Text(company.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                    } else {
                        Text("Unknown Entity")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.4))
                    }
                    
                    HStack(spacing: 6) {
                        Circle()
                            .fill(hasConnectionIssue ? Color.red : Color.green)
                            .frame(width: 6, height: 6)
                        Text(hasConnectionIssue ? "Connection issue" : "Connected via Plaid")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(hasConnectionIssue ? .red : .green)
                    }
                }
                
                Spacer()
                
                HStack(spacing: 12) {
                    Button {
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        showingUnlinkAlert = true
                    } label: {
                        Group {
                            if isUnlinking {
                                MiloomLoadingIndicator()
                            } else {
                                Text("Unlink")
                                    .font(.system(size: 12, weight: .bold))
                            }
                        }
                        .foregroundStyle(.red)
                        .frame(minWidth: 50)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.red.opacity(0.1))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isUnlinking)
                    
                    DisclosureStateChevron(isExpanded: isExpanded)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.4))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    isExpanded.toggle()
                }
            }
            
            // Accordion expanded bank accounts
            if isExpanded {
                VStack(spacing: 0) {
                    Divider()
                        .background(Color.white.opacity(0.1))
                        .padding(.vertical, 14)
                    
                    if inst.accounts.isEmpty {
                        Text("No sub-accounts found")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.white.opacity(0.4))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.bottom, 6)
                    } else {
                        VStack(spacing: 12) {
                            ForEach(inst.accounts) { acc in
                                HStack(spacing: 12) {
                                    ZStack {
                                        Circle()
                                            .fill(Color.white.opacity(0.05))
                                            .frame(width: 32, height: 32)
                                        Image(systemName: acc.isCard ? "creditcard.fill" : "dollarsign.circle.fill")
                                            .font(.system(size: 14))
                                            .foregroundStyle(acc.isCard ? Color.orange : Color(hex: "#1A7077"))
                                    }
                                    
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(acc.name)
                                            .font(.system(size: 14, weight: .bold))
                                            .foregroundStyle(.white)
                                        HStack(spacing: 6) {
                                            Text(acc.type)
                                                .font(.system(size: 11, weight: .semibold))
                                                .foregroundStyle(Color.white.opacity(0.4))
                                            if !acc.last4.isEmpty {
                                                Text("•••• \(acc.last4)")
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(Color.white.opacity(0.4))
                                            }
                                        }
                                    }
                                    
                                    Spacer()
                                    
                                    Text(formatCurrency(acc.balance, code: acc.currency))
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                            }
                        }
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
            
            // Connection Fix Banner
            if hasConnectionIssue {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Action Required")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.red)
                        Text("Fix connection to sync recent bank updates.")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.6))
                    }
                    Spacer()
                    
                    reconnectButton
                    .frame(width: 80, height: 32)
                }
                .padding(12)
                .background(Color.red.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.red.opacity(0.15), lineWidth: 1))
                .padding(.top, 14)
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Color.black)
        )
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [
                            Color(hex: "#918457"),
                            Color(hex: "#918457").opacity(0.3)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.5
                )
        }
    }

    private func formatCurrency(_ value: Double, code: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: value)) ?? "$\(value)"
    }
}

struct LinkedAccountsSheet: View {
    @Bindable var vm: AppViewModel
    let appState: AppState
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(\.dismiss) private var dismiss
    @Environment(\.duoAdminDetailClose) private var duoAdminDetailClose
    @State private var unlinkConfirmation: String?
    
    private var activeInstitutions: [Institution] {
        let linkedInstitutionIds = Set(
            appState.plaidItems
                .filter(\.representsLinkedInstitution)
                .compactMap(\.institutionId)
        )
        return appState.institutions.filter { inst in
            linkedInstitutionIds.contains(inst.id)
                && appState.companies.contains { $0.id == inst.companyId }
        }
    }

    private func plaidItem(for institution: Institution) -> PlaidItemSummary? {
        appState.plaidItems
            .filter { $0.representsLinkedInstitution && $0.institutionId == institution.id }
            .sorted {
                if ($0.status == "active") != ($1.status == "active") {
                    return $0.status == "active"
                }
                return ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast)
            }
            .first
    }
    
    var body: some View {
        Group {
            if layout.usesV3Appearance { phoneSheet } else { legacySheet }
        }
        .presentationDetents([.fraction(0.86), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(24)
    }

    private var phoneSheet: some View {
        let count = activeInstitutions.count
        return PhoneReviewSheet(title: "Linked accounts",
                                subtitle: "\(count) linked \(count == 1 ? "institution" : "institutions")") {
            Button("Done") { duoAdminDetailClose?() ?? dismiss() }.buttonStyle(PhoneReviewButtonStyle(compact: true))
        } content: {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                Text("Institutions").phoneSectionHeading()
                institutionsContent
            }
        }
    }

    private var institutionsContent: some View {
        LazyVStack(spacing: 12) {
            if let unlinkConfirmation {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("\(unlinkConfirmation) was removed from Plaid and deleted from the server.")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.green.opacity(0.1))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            if activeInstitutions.isEmpty {
                ContentUnavailableView(
                    "No Linked Accounts",
                    systemImage: "building.columns",
                    description: Text("Plaid-linked accounts will appear here.")
                )
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            } else {
                ForEach(activeInstitutions) { inst in
                    if let item = plaidItem(for: inst) {
                        LinkedAccountRow(
                            inst: inst,
                            plaidItem: item,
                            vm: vm,
                            appState: appState,
                            initiallyExpanded: layout.usesV3Appearance && inst.id == activeInstitutions.first?.id,
                            onUnlinked: { unlinkConfirmation = $0 }
                        )
                    }
                }
            }
        }
    }

    private var legacySheet: some View {
        NavigationStack {
            ScrollView {
                institutionsContent
                    .padding(.horizontal, 20)
                    .padding(.top, 16)
                    .padding(.bottom, 40)
            }
            .background(Color(hex: "#1C1C1E"))
            .navigationTitle("Linked Accounts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(hex: "#1C1C1E"), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("Linked Accounts")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(Color(hex: "#C1AA78"))
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        duoAdminDetailClose?() ?? dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }
}

// MARK: - Collaborators & Revocation Sheet

struct EntityCollaborators: Identifiable {
    var id: UUID { company.id }
    let company: Company
    var companyShares: [ManagedResourceAccess] = []
    var bankShares: [ManagedResourceAccess] = []
    var subscriptionShares: [ManagedResourceAccess] = []
    var documentShares: [ManagedResourceAccess] = []
    
    var isEmpty: Bool {
        companyShares.isEmpty && bankShares.isEmpty && subscriptionShares.isEmpty && documentShares.isEmpty
    }
}

struct CollaboratorsSheet: View {
    @Bindable var vm: AppViewModel
    let appState: AppState
    @Environment(AuthViewModel.self) private var authVM
    @Environment(\.dismiss) private var dismiss
    @Environment(\.duoAdminDetailClose) private var duoAdminDetailClose
    @Environment(MiloomDuoLayoutState.self) private var layout

    private enum PhoneAccessAction { case manage, block, unblock }
    @State private var phoneAction: PhoneAccessAction?
    @State private var otherExpanded = false
    
    @State private var collaborators: [ManagedResourceAccess] = []
    @State private var blockedCollaborators: [BlockedCollaborator] = []
    @State private var isLoading = false
    @State private var selectedAccess: ManagedResourceAccess?
    @State private var showingRevokeOptions = false
    @State private var showingBlockConfirmation = false
    @State private var selectedBlock: BlockedCollaborator?
    @State private var showingUnblockAlert = false
    @State private var errorMessage: String?
    @State private var resendingInvitationId: UUID?

    private var adminCompanyIds: [UUID] {
        guard let userId = authVM.currentUser?.id else { return [] }
        return appState.resourceShares.filter {
            $0.userId == userId && $0.resourceType == "company" && $0.role == "Admin"
        }.map(\.resourceId)
    }

    private func isAdminManaged(_ access: ManagedResourceAccess) -> Bool {
        guard let companyId = access.companyId,
              let company = appState.companies.first(where: { $0.id == companyId }),
              let userId = authVM.currentUser?.id else { return false }
        return company.userId != userId && adminCompanyIds.contains(companyId)
    }

    private func canManage(_ access: ManagedResourceAccess) -> Bool {
        !isAdminManaged(access) || access.role == "Viewer"
    }
    
    var groupedCollaborators: [EntityCollaborators] {
        var groups: [EntityCollaborators] = []
        
        for company in appState.companies {
            var companyShares: [ManagedResourceAccess] = []
            var bankShares: [ManagedResourceAccess] = []
            var subscriptionShares: [ManagedResourceAccess] = []
            var documentShares: [ManagedResourceAccess] = []
            
            for collab in collaborators {
                let type = collab.resourceType.lowercased()
                guard collab.companyId == company.id else { continue }

                if type == "company" {
                    companyShares.append(collab)
                } else if ["all_financials", "all_institutions", "institution", "card", "loan"].contains(type) {
                    bankShares.append(collab)
                } else if ["all_subscriptions", "subscription"].contains(type) {
                    subscriptionShares.append(collab)
                } else if ["all_documents", "document"].contains(type) {
                    documentShares.append(collab)
                }
            }
            
            let group = EntityCollaborators(
                company: company,
                companyShares: companyShares,
                bankShares: bankShares,
                subscriptionShares: subscriptionShares,
                documentShares: documentShares
            )
            
            if !group.isEmpty {
                groups.append(group)
            }
        }
        
        return groups
    }
    
    var uncategorizedShares: [ManagedResourceAccess] {
        collaborators.filter { access in
            guard let companyId = access.companyId else { return true }
            return !appState.companies.contains(where: { $0.id == companyId })
        }
    }
    
    var body: some View {
        AdminSettingsNavigation {
            Group {
                if isLoading {
                    VStack {
                        MiloomLoadingIndicator()
                            .scaleEffect(1.2)
                        Text("Loading collaborators...")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(Color.white.opacity(0.5))
                            .padding(.top, 8)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if collaborators.isEmpty && blockedCollaborators.isEmpty {
                    ContentUnavailableView(
                        "No Collaborators",
                        systemImage: "person.2.slash",
                        description: Text("People you share resources with will appear here.")
                    )
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: layout.usesV3Appearance ? PhoneBentoSpacing.section : 16) {
                            let groups = groupedCollaborators
                            ForEach(groups) { group in
                                let isFirst = layout.usesV3Appearance && group.id == groups.first?.id
                                VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                                    if isFirst { Text("Shared access").phoneSectionHeading() }
                                    EntityCollaboratorsCard(
                                        group: group,
                                        appState: appState,
                                        resendingInvitationId: resendingInvitationId,
                                        canManage: canManage,
                                        canResend: { !isAdminManaged($0) },
                                        onResend: performResend,
                                        onRevoke: manageAccess,
                                        isExpanded: isFirst
                                    )
                                }
                            }

                            if !uncategorizedShares.isEmpty {
                                if layout.usesV3Appearance {
                                    phoneOtherShares
                                } else {
                                    UncategorizedCollaboratorsCard(
                                        shares: uncategorizedShares,
                                        resendingInvitationId: resendingInvitationId,
                                        onResend: performResend,
                                        onRevoke: manageAccess
                                    )
                                }
                            }

                            if !blockedCollaborators.isEmpty {
                                if layout.usesV3Appearance {
                                    phoneBlockedPeople
                                } else {
                                    BlockedCollaboratorsCard(blocks: blockedCollaborators) { block in
                                        selectedBlock = block
                                        showingUnblockAlert = true
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 20)
                        .padding(.top, 16)
                        .padding(.bottom, 40)
                    }
                    .scrollIndicators(layout.usesV3Appearance ? .hidden : .automatic)
                    .miloomRefreshable {
                        await loadCollaborators()
                    }
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if layout.usesV3Appearance {
                    HStack(spacing: PhoneBentoSpacing.item) {
                        Text("COLLABORATORS & SHARING")
                            .font(.callout.weight(.semibold)).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 0)
                        Button("Done") { duoAdminDetailClose?() ?? dismiss() }
                            .font(PhoneBentoStyle.rowTitle)
                            .buttonStyle(.bordered).buttonBorderShape(.capsule)
                            .frame(minHeight: 44)
                    }
                    .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
                    .padding(.top, PhoneBentoSpacing.tileInset)
                }
            }
            .background {
                if layout.usesV3Appearance {
                    if duoAdminDetailClose == nil { PhoneReportLightLeak().ignoresSafeArea() }
                }
                else { Color(hex: "#1C1C1E") }
            }
            .navigationTitle("Collaborators & Sharing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(hex: "#1C1C1E"), for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar(layout.usesV3Appearance ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                if !layout.usesV3Appearance {
                    ToolbarItem(placement: .principal) {
                        Text("Collaborators & Sharing")
                            .font(.system(size: 17, weight: .bold))
                            .foregroundStyle(Color(hex: "#C1AA78"))
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { duoAdminDetailClose?() ?? dismiss() }.fontWeight(.semibold)
                    }
                }
            }
        }
        .task {
            await loadCollaborators()
        }
        .preferredColorScheme(layout.usesV3Appearance ? .dark : nil)
        .sheet(isPresented: Binding(get: { phoneAction != nil }, set: { if !$0 { phoneAction = nil } })) {
            phoneActionSheet
        }
        .confirmationDialog(
            "Manage \(selectedAccess?.email ?? "Collaborator")",
            isPresented: $showingRevokeOptions,
            titleVisibility: .visible
        ) {
            if let access = selectedAccess, canManage(access) {
                Button(access.accessKind == "invitation" ? "Cancel This Invitation" : "Remove from This Resource", role: .destructive) {
                    performRevoke(scope: .resource)
                }
                if !isAdminManaged(access) {
                    Button("Remove from This Entity", role: .destructive) {
                        performRevoke(scope: .entity)
                    }
                    .disabled(access.companyId == nil)
                    Button("Block All Access for This Person", role: .destructive) {
                        showingBlockConfirmation = true
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(selectedAccess.map(isAdminManaged) == true
                 ? "Entity Admins can remove Viewer access from this resource only. Other shares remain in place."
                 : "Choose how broadly Miloom should remove access. Other independent shares remain unless you select a broader scope.")
        }
        .alert("Block All Access?", isPresented: $showingBlockConfirmation) {
            Button("Cancel", role: .cancel) {
                selectedAccess = nil
            }
            Button("Block All Access", role: .destructive) {
                performRevoke(scope: .person)
            }
        } message: {
            Text("Remove \(selectedAccess?.email ?? "this person") from every resource you've shared with them and prevent new invitations until you unblock them? There is no Undo.")
        }
        .alert("Unblock Collaborator?", isPresented: $showingUnblockAlert) {
            Button("Cancel", role: .cancel) {}
            Button("Unblock") {
                performUnblock()
            }
        } message: {
            Text("\(selectedBlock?.email ?? "This person") can be invited again after being unblocked.")
        }
        .alert("Access Couldn’t Be Updated", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "Please try again.")
        }
        .presentationDetents([.fraction(0.86), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(24)
    }
    
    private func manageAccess(_ access: ManagedResourceAccess) {
        guard canManage(access) else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        selectedAccess = access
        if layout.usesV3Appearance { phoneAction = .manage }
        else { showingRevokeOptions = true }
    }

    private var phoneOtherShares: some View {
        VStack(spacing: 0) {
            Button { otherExpanded.toggle() } label: {
                HStack {
                    Image(systemName: "folder")
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                        Text("Other shared items").font(PhoneBentoStyle.rowTitle)
                        Text("Uncategorized or legacy shares").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(uncategorizedShares.count)").font(.caption).foregroundStyle(.secondary)
                    DisclosureStateChevron(isExpanded: otherExpanded)
                }
                .padding(PhoneBentoSpacing.panelInset).contentShape(Rectangle())
            }
            if otherExpanded {
                ForEach(uncategorizedShares) { access in
                    PhoneManagedAccessRow(access: access, resource: access.resourceType.capitalized,
                                          canManage: canManage(access), canResend: !isAdminManaged(access),
                                          isResending: resendingInvitationId == access.id,
                                          onResend: { performResend(access) }, onManage: { manageAccess(access) })
                }
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
            }
        }
        .buttonStyle(.plain)
        .background { PhoneReportSectionGlass() }
    }

    private var phoneBlockedPeople: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            Text("Blocked people").phoneSectionHeading()
            VStack(spacing: 0) {
                ForEach(blockedCollaborators) { block in
                    if block.id != blockedCollaborators.first?.id { Divider() }
                    HStack {
                        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                            Text(block.email).font(PhoneBentoStyle.rowTitle)
                            Text("Blocked").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Unblock") {
                            selectedBlock = block
                            phoneAction = .unblock
                        }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.borderedProminent)
                        .tint(PhoneBentoStyle.activeReportTile)
                        .accessibilityLabel("Unblock \(block.email)")
                        .accessibilityHint("Allows this person to be invited again")
                    }
                    .padding(.vertical, PhoneBentoSpacing.tileInset)
                }
            }
            .padding(.horizontal, PhoneBentoSpacing.panelInset)
            .background { PhoneReportSectionGlass() }
        }
    }

    private var phoneActionSheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.panelInset) {
                switch phoneAction {
                case .manage:
                    if let access = selectedAccess, canManage(access) {
                        Text("Manage access").phoneSectionHeading(panelProvidesInset: true)
                        Text(access.email).font(PhoneBentoStyle.detailTitle)
                        Text([access.displayResource(in: appState), access.role, access.status.capitalized].joined(separator: " · "))
                            .font(.subheadline).foregroundStyle(.secondary)
                        if isAdminManaged(access) {
                            Text("Entity Admins can remove Viewer access from this resource only. Other shares remain in place.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        VStack(spacing: 0) {
                            phoneActionButton(access.accessKind == "invitation" ? "Cancel This Invitation" : "Remove from This Resource") {
                                phoneAction = nil
                                performRevoke(scope: .resource)
                            }
                            if !isAdminManaged(access) {
                                Divider()
                                phoneActionButton("Remove from This Entity") {
                                    phoneAction = nil
                                    performRevoke(scope: .entity)
                                }
                                .disabled(access.companyId == nil)
                            }
                        }
                        .background { PhoneReportSectionGlass() }
                        if !isAdminManaged(access) {
                            phoneActionButton("Block All Access for This Person", fill: PhoneBentoStyle.red) {
                                phoneAction = .block
                            }
                        }
                    }
                case .block:
                    if let access = selectedAccess, !isAdminManaged(access) {
                        Text("Block all access?").font(PhoneBentoStyle.detailTitle)
                        Text("Remove \(access.email) from every resource you've shared with them and prevent new invitations until you unblock them? There is no Undo.")
                            .foregroundStyle(.secondary)
                        phoneActionButton("Block All Access", fill: PhoneBentoStyle.red) {
                            phoneAction = nil
                            performRevoke(scope: .person)
                        }
                    }
                case .unblock:
                    if let block = selectedBlock {
                        Text("Unblock collaborator?").font(PhoneBentoStyle.detailTitle)
                        Text("\(block.email) can be invited again after being unblocked.").foregroundStyle(.secondary)
                        phoneActionButton("Unblock", fill: PhoneBentoStyle.activeReportTile) {
                            phoneAction = nil
                            performUnblock()
                        }
                    }
                case nil: EmptyView()
                }
                phoneActionButton("Cancel", fill: PhoneBentoStyle.financialTile) { phoneAction = nil }
            }
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.vertical, PhoneBentoSpacing.section)
        }
        .scrollIndicators(.hidden)
        .presentationBackground { PhoneReportLightLeak() }
        .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }

    private func phoneActionButton(_ title: LocalizedStringKey, fill: Color = .clear,
                                  action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(PhoneBentoStyle.rowTitle)
                .padding(.horizontal, PhoneBentoSpacing.tileInset)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(fill, in: RoundedRectangle(cornerRadius: 13))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func loadCollaborators() async {
        guard (try? await SupabaseService.shared.client.auth.session) != nil else { return }
        
        await MainActor.run { isLoading = true }
        
        do {
            async let access = DataRepository.shared.fetchManagedResourceAccess()
            async let blocks = DataRepository.shared.fetchBlockedCollaborators()
            let (ownedAccess, blocked) = try await (access, blocks)
            var list = ownedAccess
            for companyId in adminCompanyIds {
                list.append(contentsOf: try await DataRepository.shared.fetchEntityAdminAccess(companyId: companyId))
            }
            
            await MainActor.run {
                self.collaborators = list
                self.blockedCollaborators = blocked
                self.isLoading = false
            }
        } catch {
            AppDiagnostics.failure("sharing", "fetch_active_shares", error: error)
            await MainActor.run {
                self.isLoading = false
                self.errorMessage = "Collaborators couldn’t be loaded. Pull down to try again."
            }
        }
    }
    
    private func performRevoke(scope: AccessRevokeScope) {
        guard let access = selectedAccess else { return }
        Task {
            do {
                if isAdminManaged(access) {
                    guard access.role == "Viewer", scope == .resource else { return }
                    try await DataRepository.shared.revokeViewerAsEntityAdmin(
                        accessId: access.accessId,
                        accessKind: access.accessKind
                    )
                } else {
                    try await DataRepository.shared.revokeResourceAccess(
                        accessId: access.accessId,
                        accessKind: access.accessKind,
                        scope: scope
                    )
                }
                await DataRepository.shared.logSecurityEvent(
                    title: scope == .person ? "Collaborator Blocked" : "Access Revoked",
                    message: "You removed \(access.email)'s access with \(scope.rawValue) scope."
                )
                await loadCollaborators()
                await DataRepository.shared.fetchAllData(appState: appState)
                await MainActor.run {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    selectedAccess = nil
                }
            } catch {
                AppDiagnostics.failure("sharing", "revoke_share", error: error)
                await MainActor.run {
                    errorMessage = "Access couldn’t be updated. Please try again."
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                }
            }
        }
    }

    private func performUnblock() {
        guard let block = selectedBlock else { return }
        Task {
            do {
                try await DataRepository.shared.unblockCollaborator(blockId: block.id)
                await DataRepository.shared.logSecurityEvent(
                    title: "Collaborator Unblocked",
                    message: "You unblocked \(block.email)."
                )
                await loadCollaborators()
                await MainActor.run {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    selectedBlock = nil
                }
            } catch {
                AppDiagnostics.failure("sharing", "unblock_collaborator", error: error)
                await MainActor.run {
                    errorMessage = "The collaborator couldn’t be unblocked. Please try again."
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                }
            }
        }
    }

    private func performResend(_ access: ManagedResourceAccess) {
        guard access.accessKind == "invitation", !isAdminManaged(access), resendingInvitationId == nil else { return }
        resendingInvitationId = access.id
        Task {
            do {
                try await DataRepository.shared.resendInvitation(id: access.id)
                await DataRepository.shared.logSecurityEvent(
                    title: "Invitation Resent",
                    message: "You resent \(access.email)'s invitation."
                )
                await loadCollaborators()
                await MainActor.run {
                    resendingInvitationId = nil
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                }
            } catch {
                AppDiagnostics.failure("sharing", "resend_invitation", error: error)
                await MainActor.run {
                    resendingInvitationId = nil
                    errorMessage = "The invitation couldn’t be resent. Wait a moment and try again."
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                }
            }
        }
    }
}

struct EntityCollaboratorsCard: View {
    @Environment(MiloomDuoLayoutState.self) private var layout
    let group: EntityCollaborators
    let appState: AppState
    let resendingInvitationId: UUID?
    let canManage: (ManagedResourceAccess) -> Bool
    let canResend: (ManagedResourceAccess) -> Bool
    let onResend: (ManagedResourceAccess) -> Void
    let onRevoke: (ManagedResourceAccess) -> Void
    
    @State var isExpanded = false
    @State private var isCompanyExpanded: Bool = true
    @State private var isBanksExpanded: Bool = false
    @State private var isSubscriptionsExpanded: Bool = false
    @State private var isDocumentsExpanded: Bool = false
    
    var body: some View {
        if layout.usesV3Appearance { phoneCard } else { legacyCard }
    }

    private var phoneCard: some View {
        VStack(spacing: 0) {
            Button { withAnimation { isExpanded.toggle() } } label: {
                HStack(spacing: PhoneBentoSpacing.tileInset) {
                    CompanyAvatar(company: group.company, size: 36)
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                        Text(group.company.name.isEmpty ? "New Entity" : group.company.name)
                            .font(PhoneBentoStyle.rowTitle)
                        Text(group.company.structure).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    let access = group.companyShares + group.bankShares + group.subscriptionShares + group.documentShares
                    if layout.isDuoDevice {
                        let pending = access.filter(\.isPendingInvitation).count
                        let active = access.filter { $0.accessKind == "direct" && $0.status == "Active" }.count
                        VStack(alignment: .trailing, spacing: 3) {
                            if active > 0 { Text("\(active) active").foregroundStyle(.secondary) }
                            if pending > 0 { Text("\(pending) pending").foregroundStyle(Color.miloomGold) }
                        }
                        .font(.caption)
                    } else {
                        Text(access.count == 1 ? "1 share" : "\(access.count) shares").font(.caption).foregroundStyle(.secondary)
                    }
                    DisclosureStateChevron(isExpanded: isExpanded)
                }
                .padding(PhoneBentoSpacing.panelInset).contentShape(Rectangle())
                .background { PhoneDashboardHeaderGlass() }
            }
            if isExpanded {
                VStack(spacing: 0) {
                    phoneGroup("Company access", icon: "building.2", shares: group.companyShares, expanded: $isCompanyExpanded)
                    phoneGroup("Financials", icon: "building.columns", shares: group.bankShares, expanded: $isBanksExpanded)
                    phoneGroup("Services", icon: "square.3.layers.3d", shares: group.subscriptionShares, expanded: $isSubscriptionsExpanded)
                    phoneGroup("Vault", icon: "doc.text", shares: group.documentShares, expanded: $isDocumentsExpanded)
                }
                .padding(.horizontal, PhoneBentoSpacing.panelInset)
                .padding(.bottom, PhoneBentoSpacing.item)
            }
        }
        .buttonStyle(.plain)
        .background { PhoneReportSectionGlass() }
    }

    @ViewBuilder private func phoneGroup(_ title: LocalizedStringKey, icon: String, shares: [ManagedResourceAccess],
                                         expanded: Binding<Bool>) -> some View {
        if !shares.isEmpty {
            Divider()
            Button { withAnimation { expanded.wrappedValue.toggle() } } label: {
                HStack {
                    Image(systemName: icon).frame(width: 20).foregroundStyle(.secondary)
                    Text(title).font(.subheadline)
                    Spacer()
                    Text("\(shares.count)").font(.caption).foregroundStyle(.secondary)
                    DisclosureStateChevron(isExpanded: expanded.wrappedValue)
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            if expanded.wrappedValue {
                ForEach(shares) { access in
                    PhoneManagedAccessRow(access: access,
                                          resource: access.resourceType == "company" ? nil : access.displayResource(in: appState),
                                          canManage: canManage(access), canResend: canResend(access),
                                          isResending: resendingInvitationId == access.id,
                                          onResend: { onResend(access) }, onManage: { onRevoke(access) })
                }
            }
        }
    }

    private var legacyCard: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    CompanyAvatar(company: group.company, size: 36)
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text(group.company.name.isEmpty ? "New Entity" : group.company.name)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                        
                        Text(group.company.structure)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.4))
                    }
                    
                    Spacer()
                    
                    let totalSharesCount = group.companyShares.count + group.bankShares.count + group.subscriptionShares.count + group.documentShares.count
                    Text("\(totalSharesCount) \(totalSharesCount == 1 ? "share" : "shares")")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color(hex: "#4f46e5"))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(hex: "#4f46e5").opacity(0.15))
                        .clipShape(Capsule())
                    
                    DisclosureStateChevron(isExpanded: isExpanded)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.5))
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            
            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    Divider()
                        .background(Color.white.opacity(0.1))
                        .padding(.horizontal, 16)
                        .padding(.bottom, 4)
                    
                    // 1. Company Level Access
                    if !group.companyShares.isEmpty {
                        VStack(spacing: 8) {
                            CollaboratorSubAccordionHeader(
                                title: "Company Access",
                                icon: "building.2.crop.circle",
                                count: group.companyShares.count,
                                isExpanded: isCompanyExpanded
                            ) {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                    isCompanyExpanded.toggle()
                                }
                            }
                            
                            if isCompanyExpanded {
                                VStack(spacing: 8) {
                                    ForEach(group.companyShares) { collab in
                                        NestedCollaboratorRow(collab: collab, resourceName: collab.displayResource(in: appState), isResending: resendingInvitationId == collab.id, canManage: canManage(collab), canResend: canResend(collab), onResend: { onResend(collab) }, onRevoke: { onRevoke(collab) })
                                    }
                                }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                                .padding(.leading, 8)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    
                    // 2. Shared Financials
                    if !group.bankShares.isEmpty {
                        VStack(spacing: 8) {
                            CollaboratorSubAccordionHeader(
                                title: "Banks / Financials",
                                icon: "dollarsign.circle",
                                count: group.bankShares.count,
                                isExpanded: isBanksExpanded
                            ) {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                    isBanksExpanded.toggle()
                                }
                            }
                            
                            if isBanksExpanded {
                                VStack(spacing: 8) {
                                    ForEach(group.bankShares) { collab in
                                        NestedCollaboratorRow(collab: collab, resourceName: collab.displayResource(in: appState), isResending: resendingInvitationId == collab.id, canManage: canManage(collab), canResend: canResend(collab), onResend: { onResend(collab) }, onRevoke: { onRevoke(collab) })
                                    }
                                }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                                .padding(.leading, 8)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    
                    // 3. Shared Subscriptions
                    if !group.subscriptionShares.isEmpty {
                        VStack(spacing: 8) {
                            CollaboratorSubAccordionHeader(
                                title: "Subscriptions",
                                icon: "repeat.circle",
                                count: group.subscriptionShares.count,
                                isExpanded: isSubscriptionsExpanded
                            ) {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                    isSubscriptionsExpanded.toggle()
                                }
                            }
                            
                            if isSubscriptionsExpanded {
                                VStack(spacing: 8) {
                                    ForEach(group.subscriptionShares) { collab in
                                        NestedCollaboratorRow(collab: collab, resourceName: collab.displayResource(in: appState), isResending: resendingInvitationId == collab.id, canManage: canManage(collab), canResend: canResend(collab), onResend: { onResend(collab) }, onRevoke: { onRevoke(collab) })
                                    }
                                }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                                .padding(.leading, 8)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    
                    // 4. Shared Documents
                    if !group.documentShares.isEmpty {
                        VStack(spacing: 8) {
                            CollaboratorSubAccordionHeader(
                                title: "Documents",
                                icon: "doc.text",
                                count: group.documentShares.count,
                                isExpanded: isDocumentsExpanded
                            ) {
                                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                                    isDocumentsExpanded.toggle()
                                }
                            }
                            
                            if isDocumentsExpanded {
                                VStack(spacing: 8) {
                                    ForEach(group.documentShares) { collab in
                                        NestedCollaboratorRow(collab: collab, resourceName: collab.displayResource(in: appState), isResending: resendingInvitationId == collab.id, canManage: canManage(collab), canResend: canResend(collab), onResend: { onResend(collab) }, onRevoke: { onRevoke(collab) })
                                    }
                                }
                                .transition(.opacity.combined(with: .move(edge: .top)))
                                .padding(.leading, 8)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.bottom, 16)
            }
        }
        .modifier(AdminSheetCardSurface(cornerRadius: 20))
    }

}

private extension ManagedResourceAccess {
    var isPendingInvitation: Bool {
        accessKind == "invitation" && status.caseInsensitiveCompare("pending") == .orderedSame
    }

    func displayResource(in appState: AppState) -> String {
        switch resourceType.lowercased() {
        case "company": return appState.companies.first(where: { $0.id == companyId })?.name ?? "Entity"
        case "all_financials": return "All Financials"
        case "all_institutions": return "All Institutions"
        case "all_subscriptions": return "All Subscriptions"
        case "all_documents": return "All Documents"
        case "institution": return appState.institutions.first(where: { $0.id == resourceId })?.name ?? "Financial Institution"
        case "card": return appState.cards.first(where: { $0.id == resourceId })?.name ?? "Financial Card"
        case "loan": return appState.loans.first(where: { $0.id == resourceId })?.name ?? "Loan"
        case "subscription": return appState.subscriptions.first(where: { $0.id == resourceId })?.name ?? "Subscription"
        case "document": return appState.documents.first(where: { $0.id == resourceId })?.name ?? "Document"
        default: return "Shared Resource"
        }
    }
}

private struct PhoneManagedAccessRow: View {
    @Environment(MiloomDuoLayoutState.self) private var layout
    let access: ManagedResourceAccess
    let resource: String?
    let canManage: Bool
    let canResend: Bool
    let isResending: Bool
    let onResend: () -> Void
    let onManage: () -> Void

    var body: some View {
        Divider()
        HStack(spacing: PhoneBentoSpacing.label) {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                Text(access.email).font(PhoneBentoStyle.rowTitle)
                if layout.isDuoDevice {
                    let scope = DuoShareScopeSummary.title(for: access.resourceType,
                                                          named: resource ?? EntitySharingScope.company.title)
                    Text(scope).font(PhoneBentoStyle.rowSubtitle).foregroundStyle(.secondary)
                    Text("\(access.role) · \(access.isPendingInvitation ? "Invitation pending" : access.status.capitalized)")
                        .font(PhoneBentoStyle.rowSubtitle)
                        .foregroundStyle(access.isPendingInvitation ? Color.miloomGold : Color.secondary)
                } else {
                    let status = Text(access.status.capitalized)
                        .foregroundColor(access.status.lowercased() == "pending" ? .zifrGold : .secondary)
                    (Text(access.role + " · ") + status + Text(resource.map { " · " + $0 } ?? ""))
                        .font(PhoneBentoStyle.rowSubtitle).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if access.accessKind == "invitation" && canResend {
                Button(action: onResend) {
                    ZStack {
                        Circle().fill(Color.zifrGold.opacity(0.12))
                        if isResending { MiloomLoadingIndicator().controlSize(.small) }
                        else { Image(systemName: "paperplane").foregroundStyle(Color.zifrGold) }
                    }
                    .frame(width: 32, height: 32).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .disabled(isResending).accessibilityLabel("Resend invitation to \(access.email)")
            }
            if canManage {
                Button(action: onManage) {
                    Image(systemName: "ellipsis").font(.subheadline.weight(.semibold))
                        .frame(width: 32, height: 32).background(PhoneBentoStyle.inactiveReportTile, in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Manage access for \(access.email)")
            }
        }
        .padding(.vertical, PhoneBentoSpacing.label)
        .buttonStyle(.plain)
    }
}

struct CollaboratorSubAccordionHeader: View {
    let title: String
    let icon: String
    let count: Int
    let isExpanded: Bool
    let onToggle: () -> Void
    
    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(hex: "#4f46e5"))
                
                Text(title.uppercased())
                    .font(.system(size: 11, weight: .black))
                    .foregroundStyle(Color.white.opacity(0.8))
                    .tracking(0.5)
                
                Spacer()
                
                Text("\(count)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.6))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.1))
                    .clipShape(Capsule())
                
                DisclosureStateChevron(isExpanded: isExpanded)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.4))
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 12)
            .background(Color.white.opacity(0.02))
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}

struct NestedCollaboratorRow: View {
    let collab: ManagedResourceAccess
    let resourceName: String
    let isResending: Bool
    let canManage: Bool
    let canResend: Bool
    let onResend: () -> Void
    let onRevoke: () -> Void
    
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(collab.email)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    
                    Text(collab.status.uppercased())
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(statusColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(statusColor.opacity(0.15))
                            .clipShape(Capsule())
                }
                
                HStack(spacing: 6) {
                    Text(resourceName)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Color.white.opacity(0.6))
                        .lineLimit(1)
                    
                    Text("•")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.white.opacity(0.3))
                    
                    Text(collab.role.uppercased())
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(roleColor)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(roleColor.opacity(0.15))
                        .clipShape(Capsule())
                }
            }
            
            Spacer()

            if collab.accessKind == "invitation" && canResend {
                Button(action: onResend) {
                    ZStack {
                        Circle()
                            .fill(Color.zifrGold.opacity(0.1))
                            .frame(width: 32, height: 32)
                        if isResending {
                            MiloomLoadingIndicator()
                                .controlSize(.small)
                                .tint(Color.zifrGold)
                        } else {
                            Image(systemName: "envelope.arrow.triangle.branch")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.zifrGold)
                        }
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isResending)
                .accessibilityLabel("Resend invitation to \(collab.email)")
            }

            if canManage {
            Button(action: onRevoke) {
                ZStack {
                    Circle()
                        .fill(Color.red.opacity(0.1))
                        .frame(width: 32, height: 32)
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.red.opacity(0.85))
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Manage access for \(collab.email)")
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.04))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(
            RoundedRectangle(cornerRadius: 12)
                .stroke(Color.white.opacity(0.06), lineWidth: 1)
        )
    }
    
    private var roleColor: Color {
        switch collab.role {
        case "Admin": return .red
        case "Editor": return .green
        default: return Color(hex: "#3b82f6")
        }
    }

    private var statusColor: Color {
        switch collab.status.lowercased() {
        case "active", "accepted": return .green
        case "pending": return .orange
        default: return .red
        }
    }
}

struct UncategorizedCollaboratorsCard: View {
    let shares: [ManagedResourceAccess]
    let resendingInvitationId: UUID?
    let onResend: (ManagedResourceAccess) -> Void
    let onRevoke: (ManagedResourceAccess) -> Void
    
    @State private var isExpanded: Bool = false
    
    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        Circle()
                            .fill(Color.white.opacity(0.1))
                            .frame(width: 36, height: 36)
                        Image(systemName: "questionmark.circle")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Other Shared Items")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                        
                        Text("Uncategorized or legacy shares")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.4))
                    }
                    
                    Spacer()
                    
                    Text("\(shares.count) \(shares.count == 1 ? "share" : "shares")")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.6))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.1))
                        .clipShape(Capsule())
                    
                    DisclosureStateChevron(isExpanded: isExpanded)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.5))
                }
                .padding(16)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            
            if isExpanded {
                VStack(alignment: .leading, spacing: 12) {
                    Divider()
                        .background(Color.white.opacity(0.1))
                        .padding(.horizontal, 16)
                        .padding(.bottom, 4)
                    
                    VStack(spacing: 8) {
                        ForEach(shares) { collab in
                            NestedCollaboratorRow(
                                collab: collab,
                                resourceName: "Resource type: \(collab.resourceType.capitalized)",
                                isResending: resendingInvitationId == collab.id,
                                canManage: true,
                                canResend: true,
                                onResend: { onResend(collab) },
                                onRevoke: { onRevoke(collab) }
                            )
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 16)
            }
        }
        .modifier(AdminSheetCardSurface(cornerRadius: 20))
    }
}

struct BlockedCollaboratorsCard: View {
    let blocks: [BlockedCollaborator]
    let onUnblock: (BlockedCollaborator) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(Color.red.opacity(0.12))
                        .frame(width: 36, height: 36)
                    Image(systemName: "hand.raised.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.red)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("Blocked People")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                    Text("They cannot receive new access")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.45))
                }

                Spacer()

                Text("\(blocks.count)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.red.opacity(0.12), in: Capsule())
            }
            .padding(16)

            Divider()
                .overlay(Color.white.opacity(0.08))
                .padding(.horizontal, 16)

            VStack(spacing: 8) {
                ForEach(blocks) { block in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(block.email)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text("BLOCKED")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.red)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.red.opacity(0.12), in: Capsule())
                        }

                        Spacer()

                        Button("Unblock") {
                            onUnblock(block)
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .buttonStyle(.bordered)
                        .tint(Color(hex: "#C1AA78"))
                        .frame(minHeight: 44)
                        .accessibilityHint("Allows this person to be invited again")
                    }
                    .padding(12)
                    .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.white.opacity(0.06), lineWidth: 1)
                    }
                }
            }
            .padding(16)
        }
        .modifier(AdminSheetCardSurface(cornerRadius: 20))
    }
}

private struct AdminSheetCardSurface: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        content
            .background(shape.fill(Color.black.opacity(0.70)))
            .background(.regularMaterial, in: shape)
            .clipShape(shape)
            .overlay {
                shape.stroke(
                    LinearGradient(
                        colors: [
                            Color(hex: "#918457"),
                            Color(hex: "#918457").opacity(0.3)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1.5
                )
            }
    }
}
