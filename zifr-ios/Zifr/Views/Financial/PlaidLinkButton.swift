import SwiftUI
import LinkKit

struct PlaidLinkButton: View {
    @SwiftUI.Environment(AppState.self) private var appState
    @SwiftUI.Environment(AuthViewModel.self) private var authVM
    @SwiftUI.Environment(AccessController.self) private var accessController
    @SwiftUI.Environment(PlaidLinkSession.self) private var plaidSession
    let companyId: UUID
    var institutionId: UUID? = nil
    var buttonText: String = "Connect Bank via Plaid"
    var isReconnect: Bool = false
    var investments = false
    var investmentAccountID: String?
    var phoneRepairStyle = false
    var accentColor: Color = Color(red: 59/255, green: 130/255, blue: 246/255)
    var foregroundColor: Color = .white
    var iconAssetName: String? = nil
    var importProgress: PlaidImportProgress?
    var prepareForExchange: (() async throws -> Void)? = nil
    var onExchangeFailure: (() async -> Void)? = nil
    let onSuccess: (String, [PlaidService.PlaidAccount], String?) -> Void
    
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var linkHandler: LinkKit.Handler?
    
    @State private var showingPremiumUpgrade = false
    
    private var labelColor: Color {
        isReconnect && !phoneRepairStyle ? Color(hex: "#C1AA78") : foregroundColor
    }

    private var buttonFill: Color {
        if phoneRepairStyle { return PhoneBentoStyle.activeReportTile }
        return isReconnect ? Color(hex: "#C1AA78").opacity(0.15) : accentColor
    }

    var body: some View {
        Button {
            if isReconnect || accessController.request(
                .plaidConnection,
                source: "plaid_link",
                appState: appState,
                userId: authVM.currentUser?.id
            ) {
                Task { await startLink() }
            } else {
                showingPremiumUpgrade = true
            }
        } label: {
            HStack(spacing: 12) {
                if isLoading {
                    MiloomLoadingIndicator()
                } else if let iconAssetName {
                    Image(iconAssetName)
                        .resizable()
                        .renderingMode(.template)
                        .scaledToFit()
                        .frame(width: 22, height: 22)
                        .foregroundStyle(foregroundColor)
                } else {
                    Image(systemName: investments ? "chart.line.uptrend.xyaxis" :
                            (isReconnect ? "exclamationmark.triangle.fill" : "building.columns.fill"))
                        .foregroundStyle(labelColor)
                }
                Text(isLoading ? "Preparing connection..." : buttonText)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(labelColor)
            }
            .frame(maxWidth: .infinity)
            .frame(height: isReconnect ? 44 : 56)
            .background(buttonFill)
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .disabled(isLoading)
        .alert("Plaid Error", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            if let errorMessage { Text(errorMessage) }
        }
        .sheet(isPresented: $showingPremiumUpgrade) {
            PremiumUpgradeView(gate: accessController.pendingGate)
        }
    }
    
    @MainActor
    private func startLink() async {
        guard let owner = authVM.currentUser?.id, authVM.isAuthenticated else { return }
        isLoading = true
        defer { isLoading = false }
        
        do {
            let linkToken: PlaidService.LinkToken
            if investments {
                linkToken = try await PlaidService.shared.investmentLink(
                    company: companyId, institution: institutionId, account: investmentAccountID)
            } else {
                linkToken = try await PlaidService.shared.createLinkToken(
                    companyId: companyId, institutionId: institutionId)
            }

            guard linkToken.isUpdateMode == isReconnect else {
                throw NSError(
                    domain: "PlaidService",
                    code: 409,
                    userInfo: [
                        NSLocalizedDescriptionKey: isReconnect
                            ? "The existing Plaid connection could not be opened for repair. Remove and reconnect this bank if the problem continues."
                            : "Plaid returned an unexpected reconnect session. Please try again."
                    ]
                )
            }
            
            guard authVM.isAuthenticated, authVM.currentUser?.id == owner,
                  let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                    .first(where: { $0.activationState == .foregroundActive }),
                  let window = scene.keyWindow, var presenter = window.rootViewController else {
                errorMessage = "Couldn’t open Plaid. Please try again."
                return
            }
            while let presented = presenter.presentedViewController { presenter = presented }

            let session = plaidSession
            let attempt = UUID()
            var config = LinkTokenConfiguration(token: linkToken.value) { success in
                Task { @MainActor in
                    session.receive(attempt, auth: authVM) {
                        linkHandler = nil
                        Task { await finishLink(success, owner: owner) }
                    }
                }
            }

            config.onEvent = { event in
                switch event.eventName {
                case .open:
                    let mode = event.metadata.isUpdateMode == "true" ? "update" : "standard"
                    AppDiagnostics.event("plaid", "link_open", status: mode)
                case .failOAuth:
                    AppDiagnostics.event("plaid", "oauth", status: "failure")
                case .error:
                    AppDiagnostics.event("plaid", "link_event", status: "failure")
                default:
                    break
                }
            }
            
            config.onExit = { exit in
                Task { @MainActor in
                    session.receive(attempt, auth: authVM) {
                        linkHandler = nil
                        if let error = exit.error {
                            errorMessage = "Plaid exited: \(error.errorMessage)"
                        }
                    }
                }
            }

            switch Plaid.create(config) {
            case .success(let handler):
                guard session.begin(attempt, owner: owner, window: window) else { return }
                linkHandler = handler
                handler.open(presentUsing: .viewController(presenter))
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
            
        } catch {
            errorMessage = investments ? "Couldn’t open your investment connection. Check your connection and try again." : error.localizedDescription
        }
    }

    @MainActor
    private func finishLink(_ success: LinkSuccess, owner: UUID) async {
        guard authVM.isAuthenticated, authVM.currentUser?.id == owner else { return }
        let institution = success.metadata.institution
        if isReconnect {
            onSuccess(institution.name, [], nil)
            return
        }
        importProgress?.start(bank: institution.name, stage: .fetching)
        defer { importProgress?.finish() }
        do {
            try await prepareForExchange?()
            guard authVM.isAuthenticated, authVM.currentUser?.id == owner else { return }
            let result = try await PlaidService.shared.exchangePublicToken(
                publicToken: success.publicToken,
                institutionName: institution.name,
                institutionId: institution.id,
                companyId: companyId
            )
            guard authVM.isAuthenticated, authVM.currentUser?.id == owner else { return }
            onSuccess(institution.name, result.accounts, result.item_id)
        } catch {
            AppDiagnostics.failure("plaid", "exchange_public_token", error: error)
            guard authVM.currentUser?.id == owner else { return }
            await onExchangeFailure?()
            errorMessage = error.localizedDescription
        }
    }
}

// LinkKit presents above SwiftUI sheets. Preserve the presenting hierarchy across
// the bank round trip, but cover it with a separate window until access is restored.
@MainActor @Observable
final class PlaidLinkSession {
    typealias Authenticate = @MainActor (AuthViewModel, @escaping @MainActor (UUID) -> Bool) async -> Void
    private let authenticate: Authenticate
    private var attempt: UUID?
    private var owner: UUID?
    private weak var presenter: UIWindow?
    private var cover: UIWindow?
    private var pending: (() -> Void)?
    private var backgrounded = false
    private var challenge: UUID?

    init(authenticate: @escaping Authenticate = { auth, valid in
        await auth.authenticateWithBiometrics(canUnlock: valid)
    }) {
        self.authenticate = authenticate
    }

    var isCovered: Bool { cover != nil }

    static func shouldLock(since background: Date?, now: Date, minutes: Int, biometricsEnabled: Bool) -> Bool {
        guard biometricsEnabled, let background else { return false }
        return minutes == 0 || now.timeIntervalSince(background) >= Double(minutes) * 60
    }

    func begin(_ id: UUID, owner: UUID, window: UIWindow) -> Bool {
        guard attempt == nil else { return false }
        attempt = id
        self.owner = owner
        presenter = window
        return true
    }

    func suspend(auth: AuthViewModel) {
        guard attempt != nil else { return }
        backgrounded = true
        challenge = nil
        guard cover == nil else { return }
        guard let scene = presenter?.windowScene else {
            cancel()
            return
        }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        window.backgroundColor = .black
        let lock = UIHostingController(rootView: PlaidUnlockView(session: self, auth: auth))
        lock.view.backgroundColor = .black
        window.rootViewController = lock
        presenter?.isUserInteractionEnabled = false
        presenter?.accessibilityElementsHidden = true
        cover = window
        window.makeKeyAndVisible()
    }

    func foreground(auth: AuthViewModel) {
        // Face ID itself causes inactive → active. Only process a real return.
        guard backgrounded else { return }
        backgrounded = false
        cancelIfOwnerChanged(to: auth.currentUser?.id)
        guard isCovered else { return }
        if auth.isAuthenticated {
            resume()
        } else {
            unlock(auth: auth)
        }
    }

    var authenticating: Bool { challenge != nil }

    func unlock(auth: AuthViewModel) {
        guard isCovered, !backgrounded, !authenticating, let owner else { return }
        let id = UUID()
        challenge = id
        Task {
            guard challenge == id else { return }
            await authenticate(auth) { userID in
                self.challenge == id && userID == owner && auth.currentUser?.id == owner
            }
            guard challenge == id else { return }
            challenge = nil
            cancelIfOwnerChanged(to: auth.currentUser?.id)
            if auth.isAuthenticated { resume() }
        }
    }

    func receive(_ id: UUID, auth: AuthViewModel, result: @escaping () -> Void) {
        cancelIfOwnerChanged(to: auth.currentUser?.id)
        guard attempt == id, pending == nil else { return }
        pending = result
        if !isCovered && !backgrounded && auth.isAuthenticated { resume() }
    }

    private func resume() {
        uncover()
        guard let result = pending else { return }
        pending = nil
        attempt = nil
        owner = nil
        presenter = nil
        result()
    }

    func cancelIfOwnerChanged(to userID: UUID?) {
        if let owner, userID != owner { cancel() }
    }

    func cancel() {
        pending = nil
        challenge = nil
        attempt = nil
        owner = nil
        backgrounded = false
        presenter?.rootViewController?.dismiss(animated: false)
        uncover()
        presenter = nil
    }

    private func uncover() {
        guard let cover else { return }
        presenter?.isUserInteractionEnabled = true
        presenter?.accessibilityElementsHidden = false
        cover.isHidden = true
        self.cover = nil
        presenter?.makeKey()
    }
}

private struct PlaidUnlockView: View {
    let session: PlaidLinkSession
    let auth: AuthViewModel

    var body: some View {
        VStack(spacing: 22) {
            Image(systemName: "lock.fill").font(.largeTitle)
            Text("Miloom is locked").font(.title2.bold())
            Button("Unlock to continue") { session.unlock(auth: auth) }
                .buttonStyle(.borderedProminent)
                .tint(Color.zifrGreen)
            Button("Cancel bank connection", role: .cancel) { session.cancel() }
        }
        .disabled(session.authenticating)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}

/// One instance per setup sheet. Only actual requests advance the displayed stage.
@MainActor @Observable
final class PlaidImportProgress {
    enum Stage {
        case fetching, saving, linking, syncing

        var detail: String {
            switch self {
            case .fetching: "Getting your accounts ready for review."
            case .saving: "Saving your selected accounts in Miloom."
            case .linking: "Linking your accounts through Plaid."
            case .syncing: "Syncing balances and transactions."
            }
        }
    }

    private(set) var bank = ""
    private(set) var stage: Stage?

    func start(bank: String, stage: Stage) {
        let name = bank.trimmingCharacters(in: .whitespacesAndNewlines)
        self.bank = name.isEmpty ? "your bank" : name
        self.stage = stage
    }

    func finish() {
        stage = nil
        bank = ""
    }

    func save(
        institution: Institution,
        itemID: String?,
        appState: AppState? = nil,
        link: (String, UUID) async throws -> Void = PlaidService.shared.linkInstitution,
        sync: (UUID) async throws -> Void = { try await PlaidService.shared.syncLatestAvailableData(institutionId: $0) },
        saveAccounts: () async throws -> Void
    ) async throws {
        guard let itemID else { return try await saveAccounts() }
        start(bank: institution.name, stage: .saving)
        defer { finish() }
        try await saveAccounts()
        stage = .linking
        try await link(itemID, institution.id)
        stage = .syncing
        // The connection is already saved. Initial sync is best effort and may
        // still be pending at the bank, so don't claim that all history arrived.
        try? await sync(institution.id)
        if let appState {
            await DataRepository.shared.refreshBrokerageLink(institution, appState: appState)
        }
    }
}

extension View {
    @MainActor
    func plaidImportOverlay(_ progress: PlaidImportProgress) -> some View {
        disabled(progress.stage != nil)
            .accessibilityHidden(progress.stage != nil)
            .overlay {
                if let stage = progress.stage {
                    PlaidImportOverlay(bank: progress.bank, stage: stage)
                }
            }
    }
}

struct PlaidImportOverlay: View {
    let bank: String
    let stage: PlaidImportProgress.Stage
    @State private var longerWait = false
    @SwiftUI.Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @SwiftUI.Environment(\.accessibilityReduceMotion) private var reduceMotion
    @SwiftUI.Environment(\.scenePhase) private var scenePhase

    private var title: String { "Importing from \(bank)" }
    private var thanks: String {
        longerWait ? "This can take a little longer the first time. Thanks for your patience." : "Thanks for your patience."
    }

    var body: some View {
        ZStack {
            Color.black.opacity(reduceTransparency ? 1 : 0.68).ignoresSafeArea()
            ViewThatFits(in: .vertical) {
                panel
                ScrollView { panel.frame(maxWidth: .infinity) }
                    .scrollIndicators(.hidden)
            }
            .padding(.horizontal, 20)
        }
        .task {
            AccessibilityNotification.Announcement("\(title). \(stage.detail)").post()
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            longerWait = true
        }
        .onChange(of: stage) { _, newStage in
            AccessibilityNotification.Announcement(newStage.detail).post()
        }
        .accessibilityIdentifier("plaid.import.progress")
    }

    private var panel: some View {
        VStack(spacing: 0) {
            transferMark
                .padding(.bottom, 20)
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
            Text(stage.detail)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.86))
                .padding(.top, 8)
            Text(thanks)
                .font(.footnote)
                .foregroundStyle(PhoneBentoStyle.secondaryInk)
                .padding(.top, 16)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 22)
        .padding(.vertical, 28)
        .frame(maxWidth: 354)
        .background { PhoneReportSectionGlass() }
        .overlay {
            RoundedRectangle(cornerRadius: PhoneBentoStyle.panelRadius)
                .stroke(.white.opacity(0.16), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isModal)
    }

    private var transferMark: some View {
        Group {
            if reduceMotion || scenePhase != .active {
                BankTransferMark(time: nil)
            } else {
                BankTransferAnimation()
            }
        }
        .frame(height: 50)
        .accessibilityHidden(true)
    }
}

private struct BankTransferAnimation: View {
    @State private var start = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { clock in
            let elapsed = max(0, clock.date.timeIntervalSince(start))
            BankTransferMark(time: elapsed)
        }
    }
}

/// One clock keeps the bank, the traveling pulse and the emblem in sync across import stages.
private struct BankTransferMark: View {
    let time: TimeInterval?
    private let green = Color.zifrGreen

    // Reflect at each end so the gradient and dots retrace the same path on the return.
    private var position: Double {
        guard let time else { return 0 }
        let leg = (time / 1.6).truncatingRemainder(dividingBy: 2)
        return 1 - abs(1 - leg)
    }

    var body: some View {
        HStack(spacing: 14) {
            bank
            if time != nil {
                HStack(spacing: 10) {
                    ForEach(0..<7, id: \.self) { index in
                        dot(at: 0.23 + Double(index) * 0.09)
                    }
                }
            } else {
                Image(systemName: "arrow.right").foregroundStyle(.secondary).frame(width: 95)
            }
            emblem
        }
        .fixedSize()
    }

    private var bank: some View {
        let charge = time == nil ? 0 : 1 - ramp(0, 0.32)
        let symbol = Image(systemName: "building.columns.fill")
        return symbol
            .foregroundStyle(.white)
            .overlay { sweep(charge, fromRight: true).mask(symbol) }
            .font(.system(size: 31, weight: .medium))
            .scaleEffect(1 + 0.08 * charge)
            .frame(width: 40)
    }

    private func dot(at peak: Double) -> some View {
        let wave = ramp(peak - 0.18, peak) - ramp(peak, peak + 0.18)
        return Circle()
            .fill(green.opacity(0.36 + 0.64 * wave))
            .frame(width: 5, height: 5)
            .scaleEffect(1 + 0.75 * wave)
    }

    private var emblem: some View {
        let received = ramp(0.68, 1)
        let logo = Image("miloom_emblem").resizable()
        return logo
            .scaledToFit()
            .frame(width: 58)
            .overlay { sweep(received).mask(logo) }
            .scaleEffect(1 + 0.09 * received)
    }

    // Keep the color inside the artwork and fill each icon from the side facing the dots.
    private func sweep(_ amount: Double, fromRight: Bool = false) -> LinearGradient {
        let edge = -0.6 + 1.7 * amount
        return LinearGradient(
            colors: [green, green.opacity(0)],
            startPoint: UnitPoint(x: fromRight ? 1 - edge : edge, y: 0.55),
            endPoint: UnitPoint(x: fromRight ? 0.5 - edge : edge + 0.5, y: 0.45)
        )
    }

    private func ramp(_ start: Double, _ end: Double) -> Double {
        let x = min(1, max(0, (position - start) / (end - start)))
        return x * x * (3 - 2 * x)
    }
}
