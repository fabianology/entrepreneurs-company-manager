import SwiftUI
import SwiftData
import LocalAuthentication
import AVFoundation

// ── Wallet Sleeve Component ──
struct AggressiveSleeveShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let radius: CGFloat = 20
        let topYLeft: CGFloat = 35
        let topYRight: CGFloat = 0
        
        path.move(to: CGPoint(x: 0, y: topYLeft))
        path.addLine(to: CGPoint(x: rect.width, y: topYRight))
        path.addLine(to: CGPoint(x: rect.width, y: rect.height - radius))
        path.addArc(center: CGPoint(x: rect.width - radius, y: rect.height - radius),
                    radius: radius, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: radius, y: rect.height))
        path.addArc(center: CGPoint(x: radius, y: rect.height - radius),
                    radius: radius, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.addLine(to: CGPoint(x: 0, y: topYLeft))
        
        return path
    }
}

struct WalletSleeveView: View {
    var body: some View {
        ZStack {
            // Main Leather Body (Matte Finish)
            AggressiveSleeveShape()
                .fill(Color(hex: "#121212"))
                // Subtle overlay to simulate deep matte leather finish
                .overlay(
                    AggressiveSleeveShape()
                        .fill(Color.black.opacity(0.15))
                        .blendMode(.multiply)
                )
                .shadow(color: .black.opacity(0.6), radius: 10, y: -4)
            
            // Premium Stitching
            AggressiveSleeveShape()
                .stroke(Color(hex: "#2B3A3B"), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                .padding(6)
                
            // Edge highlight
            AggressiveSleeveShape()
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.06), Color.clear],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
        }
        .frame(height: 120)
    }
}

// ── Shared Card Visual (Overlapping flippable view for stack) ──
struct FinancialCardVisual: View {
    let card: FinancialCard
    let isPopped: Bool
    var canAccessCredentials: Bool = true
    var showsNumberOnFace = false
    var showsAPR = false
    var reflectionProgress: CGFloat = 0
    var surfaceShade: Double = 0
    
    @Environment(\.scenePhase) private var scenePhase
    @State private var isFlipped: Bool = false
    @State private var isUnlocked: Bool = false
    @State private var sessionCVV = ""
    @State private var draftCVV = ""
    @State private var editingCVV = false

    var body: some View {
        ZStack {
            let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
            let isLight = card.cardGradientHex.first?.uppercased() == "#FFFFFF"
            let reflection = 2 * reflectionProgress - 0.5
            ZStack {
                LinearGradient(colors: card.cardGradientHex.map { Color(hex: $0) },
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                LinearGradient(colors: [.clear, .white.opacity(0.08), .clear, .white.opacity(0.12),
                                        .clear, .white.opacity(0.05), .clear],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .blendMode(.plusLighter)
                Canvas { context, size in
                    for y in stride(from: 0.0, to: size.height, by: 1.5) {
                        var line = Path()
                        line.move(to: CGPoint(x: 0, y: y))
                        line.addLine(to: CGPoint(x: size.width, y: y))
                        let intensity = 0.075 + 0.035 * sin(y * 2.4)
                        context.stroke(line, with: .color(.white.opacity(intensity)), lineWidth: 0.5)
                    }
                }
                LinearGradient(colors: [.clear, .white.opacity(isLight ? 0.08 : 0.15), .clear],
                               startPoint: UnitPoint(x: reflection - 0.5, y: 0),
                               endPoint: UnitPoint(x: reflection + 0.5, y: 1))
                    .blendMode(.plusLighter)
            }
            .overlay { if surfaceShade > 0 { Color.black.opacity(surfaceShade) } }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(isPopped ? 0.3 : 0.08), lineWidth: 1) }
            .allowsHitTesting(false)

            let primaryColor = isLight ? Color.black : Color.white
            let secondaryColor = isLight ? Color.black.opacity(0.7) : Color.white.opacity(0.7)
            
            ZStack {
                VStack(alignment: .leading, spacing: 0) {
                    frontHeaderRow(primaryColor: primaryColor, secondaryColor: secondaryColor)
                    Spacer(minLength: 0)
                    if isPopped {
                        numberLine(primaryColor: primaryColor)
                        HStack(spacing: 22) {
                            faceField("EXPIRES", value: expiryText)
                            if canAccessCredentials {
                                Button {
                                    draftCVV = sessionCVV
                                    editingCVV = true
                                } label: {
                                    faceField("CVV", value: sessionCVV.isEmpty ? "Enter code" : sessionCVV)
                                        .privacySensitive()
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(sessionCVV.isEmpty ? "Enter CVV" : "Edit CVV")
                            }
                            if showsAPR, card.apr > 0 {
                                faceField("APR", value: (card.apr / 100).formatted(.percent.precision(.fractionLength(0...2))))
                            }
                        }
                        .foregroundStyle(primaryColor)
                        .padding(.top, 6)
                        Spacer(minLength: 4)
                        HStack(alignment: .bottom) {
                            if let holder = card.cardHolder, !holder.isEmpty {
                                Text(holder.uppercased()).font(.caption.weight(.medium)).tracking(1)
                            }
                            Spacer()
                            networkMark(color: primaryColor)
                        }
                        .foregroundStyle(primaryColor)
                    }
                }
                .padding(16)
                .rotation3DEffect(.degrees(isFlipped ? 180 : 0), axis: (x: 0, y: 1, z: 0))
                .opacity(isFlipped ? 0 : 1)
                .allowsHitTesting(!isFlipped)
                .accessibilityHidden(isFlipped)
                
                if isFlipped && canAccessCredentials {
                    VStack(alignment: .leading, spacing: 8) {
                        backHeaderRow(primaryColor: primaryColor, secondaryColor: secondaryColor)

                        Spacer(minLength: 0)

                        unlockedBackDetails(isLight: isLight, primaryColor: primaryColor)
                            .id(isFlipped)

                        Spacer(minLength: 0)
                    }
                    .padding(16)
                    .rotation3DEffect(.degrees(isFlipped ? 0 : -180), axis: (x: 0, y: 1, z: 0))
                    .opacity(isFlipped ? 1 : 0)
                }
            }
        }
        .contentShape(Rectangle())
        .animation(.spring(response: 0.55, dampingFraction: 0.78), value: isFlipped)
        .onChange(of: isPopped) { _, popped in
            // Reset state if card collapses
            if !popped {
                isFlipped = false
                isUnlocked = false
            }
        }
        .onChange(of: isFlipped) { _, flipped in
            if !flipped { isUnlocked = false }
        }
        .alert("Card verification code", isPresented: $editingCVV) {
            SecureField("3 or 4 digits", text: $draftCVV).keyboardType(.numberPad)
            Button("Cancel", role: .cancel) { draftCVV = "" }
            Button("Show on card") {
                sessionCVV = draftCVV
                draftCVV = ""
            }
            .disabled(!(3...4).contains(draftCVV.count) || !draftCVV.utf8.allSatisfy { (48...57).contains($0) })
        } message: {
            Text("Visible until you close the card or leave MILOOM.")
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { clearSensitiveFields() }
        }
        .onChange(of: canAccessCredentials) { _, allowed in
            if !allowed { clearSensitiveFields() }
        }
        #if DEBUG && targetEnvironment(simulator) && MILOOM_LAYOUT_PREVIEW
        .onAppear {
            if showsNumberOnFace && canAccessCredentials && card.id == MiloomLayoutPreviewData.studioCreditID {
                sessionCVV = "123"
            }
        }
        #endif
        .onDisappear { clearSensitiveFields() }
    }
    
    // ── Helper Sub-Views (Opaque methods to bypass Swift compiler complex expressions checks) ──
    
    @ViewBuilder
    private func frontHeaderRow(primaryColor: Color, secondaryColor: Color) -> some View {
        HStack(alignment: .top) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(card.name.isEmpty ? "Card" : card.name)
                    .font(.system(size: isPopped ? 16 : 12, weight: .bold))
                    .foregroundStyle(primaryColor)
                
                if !isPopped && !(card.last4 ?? "").isEmpty {
                    Text("•••• \(card.last4 ?? "")")
                        .font(.system(size: isPopped ? 14 : 10, weight: .semibold))
                        .foregroundStyle(secondaryColor)
                }
            }

            Spacer()
            
            VStack(alignment: .trailing, spacing: 2) {
                HStack(spacing: 8) {
                    if isPopped {
                        ContactlessIndicator(color: primaryColor)
                    }
                    
                    if isPopped && canAccessCredentials {
                        Button { isFlipped = true } label: {
                            Image(systemName: "key.fill").frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Show card details")
                    } else if !isPopped {
                        networkMark(color: primaryColor)
                    }
                }
                
            }
        }
    }
    
    private func clearSensitiveFields() {
        isUnlocked = false
        sessionCVV = ""
        draftCVV = ""
        editingCVV = false
    }

    private var expiryText: String {
        if let expiry = card.expiry, !expiry.isEmpty { return expiry }
        if let date = card.expiresAt {
            return date.formatted(.dateTime.month(.twoDigits).year(.twoDigits).locale(Locale(identifier: "en_US")))
        }
        return "—"
    }

    private func faceField(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2.weight(.semibold)).tracking(1).opacity(0.74)
            Text(value).font(.caption.monospacedDigit())
        }
        .accessibilityElement(children: .combine)
    }

    private func numberLine(primaryColor: Color) -> some View {
        let digits = SecurityService.editableValue(card.cardNumber).filter(\.isNumber)
        let canReveal = canAccessCredentials && (12...19).contains(digits.count)
        let suffix = String((card.last4 ?? digits).suffix(4))
        let automaticallyVisible = showsNumberOnFace && scenePhase == .active
        let number = canReveal && (automaticallyVisible || isUnlocked) ? formatCardNumber(digits)
            : "•••• •••• •••• " + (suffix.isEmpty ? "••••" : suffix)
        return HStack(spacing: 6) {
            Text(number)
                .font(.system(.title3, design: .monospaced).weight(.medium))
                .lineLimit(1).minimumScaleFactor(0.68)
                .accessibilityLabel("Card number, " + number)
                .privacySensitive()
            if canReveal && !showsNumberOnFace {
                Button {
                    if isUnlocked { isUnlocked = false }
                    else { authenticateBiometrics { isUnlocked = $0 } }
                } label: {
                    Image(systemName: isUnlocked ? "eye.slash" : "eye").frame(width: 44, height: 44)
                }
                .accessibilityLabel(isUnlocked ? "Hide card number" : "Reveal full card number")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(primaryColor)
    }

    @ViewBuilder
    private func networkMark(color: Color) -> some View {
        switch card.network {
        case "Visa": VisaLogo(color: color)
        case "Mastercard": MastercardLogo()
        case "Amex": AmexLogo(color: color)
        default: Text(card.network).font(.subheadline.weight(.semibold)).foregroundStyle(color)
        }
    }

    @ViewBuilder
    private func backHeaderRow(primaryColor: Color, secondaryColor: Color) -> some View {
        HStack {
            Text("SECURE DATA")
                .font(.system(size: 10, weight: .black))
                .tracking(1.5)
                .foregroundStyle(secondaryColor)
            Spacer()
            
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                    isFlipped = false
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                    Text("BACK")
                }
                .font(.system(size: 9, weight: .black))
                .tracking(1.0)
                .foregroundStyle(primaryColor)
            }
            .buttonStyle(.plain)
        }
    }
    
    @ViewBuilder
    private func unlockedBackDetails(isLight: Bool, primaryColor: Color) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                BackFieldView(
                    label: "CARD NUMBER",
                    value: canAccessCredentials && isUnlocked ? formatCardNumber(card.cardNumber ?? "•••• •••• •••• ••••") : "•••• •••• •••• \(card.last4 ?? "••••")",
                    isLight: isLight,
                    primaryColor: primaryColor,
                    isSecure: false
                )
                Button {
                    if isUnlocked { isUnlocked = false }
                    else { authenticateBiometrics { isUnlocked = $0 } }
                } label: {
                    Image(systemName: isUnlocked ? "eye.slash" : "eye").font(.caption).foregroundStyle(primaryColor)
                }.buttonStyle(.plain).accessibilityLabel(isUnlocked ? "Hide card number" : "Reveal full card number")
            }
            
            HStack(spacing: 6) {
                BackFieldView(
                    label: "EXPIRY",
                    value: expiryText,
                    isLight: isLight,
                    primaryColor: primaryColor,
                    isSecure: false
                )
                faceField("CVV", value: sessionCVV.isEmpty ? "—" : sessionCVV)
                    .privacySensitive()
                    .foregroundStyle(primaryColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            
            if !(card.login ?? "").isEmpty || !(card.password ?? "").isEmpty {
                HStack(spacing: 6) {
                    if let login = card.login, !login.isEmpty {
                        BackFieldView(
                            label: "LOGIN ID",
                            value: login,
                            isLight: isLight,
                            primaryColor: primaryColor,
                            isSecure: false
                        )
                    }
                    if let pwd = card.password, !pwd.isEmpty {
                        BackFieldView(
                            label: "PASSWORD",
                            value: pwd,
                            isLight: isLight,
                            primaryColor: primaryColor,
                            isSecure: true,
                            credentialRecordID: "card:\(card.id.uuidString)"
                        )
                    }
                }
            }
        }
    }
    
    private func authenticateBiometrics(completion: @escaping (Bool) -> Void) {
        let context = LAContext()
        var error: NSError?
        
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) {
            let reason = "Reveal the full card number in Miloom"
            context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) { success, _ in
                DispatchQueue.main.async {
                    completion(success)
                }
            }
        } else {
            completion(false)
        }
    }
    
    private func formatCardNumber(_ raw: String) -> String {
        let digits = raw.replacingOccurrences(of: " ", with: "")
        guard digits.count == 16 else { return raw }
        var result = ""
        for (idx, char) in digits.enumerated() {
            if idx > 0 && idx % 4 == 0 {
                result += " "
            }
            result.append(char)
        }
        return result
    }
    

}

// ── Sub-component View Structures (To ensure perfect SwiftUI type check separation) ──

enum WalletCardCutoff {
    case rounded
    case slantedSleeve
    case flat
}

struct WalletCardOrigin {
    static let openingDuration = 0.74
    let frame: CGRect
    let institutionID: UUID?
    let exposedHeight: CGFloat
    let cutoff: WalletCardCutoff
    var surfaceShade: Double = 0

    func openingTop(landingY: CGFloat, progress: CGFloat) -> CGFloat {
        let crest = min(frame.minY, landingY) - 36
        let lift = min(progress / 0.62, 1)
        let settle = max(0, (progress - 0.62) / 0.38)
        return crest + (frame.minY - crest) * pow(1 - lift, 2) + (landingY - crest) * settle * settle
    }
}

struct WalletCardReturn {
    let source: WalletCardOrigin
    let destination: CGRect
    let releasePull: CGFloat
    let start: Date
    static let duration = 0.82

    static func progress(at date: Date, since start: Date, duration: TimeInterval) -> CGFloat {
        let elapsed = min(1, max(0, date.timeIntervalSince(start) / duration))
        return 1 - elapsed * elapsed * (3 - 2 * elapsed)
    }

    // Start at the dragged position, overshoot rest once, and settle into the pocket.
    // The header and both representations of the card sample this same return curve.
    static func recoil(at progress: CGFloat, pull: CGFloat) -> CGFloat {
        pull * pow(progress, 5) * (1 - 12 * (1 - progress))
    }

    // Both layers follow the same arc until the bank face takes over the occlusion.
    func top(at progress: CGFloat) -> CGFloat {
        let rise = min(100, 46 + abs(destination.minY - source.frame.minY) * 0.25)
        return source.frame.minY + (destination.minY - source.frame.minY) * progress
            - 4 * rise * progress * (1 - progress)
            + Self.recoil(at: progress, pull: releasePull)
    }

    func width(at progress: CGFloat) -> CGFloat {
        source.frame.width + (destination.width - source.frame.width) * progress
    }

    func centerX(at progress: CGFloat) -> CGFloat {
        source.frame.midX + (destination.midX - source.frame.midX) * progress
    }

    func detailFaceAmount(at progress: CGFloat) -> CGFloat {
        let t = min(1, max(0, (progress - 0.12) / 0.36))
        return t * t * (3 - 2 * t)
    }
}

private struct WalletCardReturnKey: EnvironmentKey {
    static let defaultValue: WalletCardReturn? = nil
}

private struct PresentedWalletCardKey: EnvironmentKey {
    static let defaultValue: UUID? = nil
}

extension EnvironmentValues {
    var walletCardReturn: WalletCardReturn? {
        get { self[WalletCardReturnKey.self] }
        set { self[WalletCardReturnKey.self] = newValue }
    }

    var presentedWalletCardID: UUID? {
        get { self[PresentedWalletCardKey.self] }
        set { self[PresentedWalletCardKey.self] = newValue }
    }

}

struct WalletCardTapSource: ViewModifier {
    let id: UUID
    var institutionID: UUID? = nil
    let exposedHeight: CGFloat
    var cutoff: WalletCardCutoff = .rounded
    var surfaceShade: Double = 0
    let open: (WalletCardOrigin?) -> Void
    @Environment(\.presentedWalletCardID) private var presentedID
    @Environment(\.walletCardReturn) private var cardReturn
    @State private var frame = CGRect.zero

    func body(content: Content) -> some View {
        Group {
            if presentedID == id, let motion = cardReturn, motion.source.institutionID == institutionID {
                TimelineView(.animation) { timeline in
                    let progress = WalletCardReturn.progress(at: timeline.date, since: motion.start,
                                                             duration: WalletCardReturn.duration)
                    content
                        .scaleEffect(x: motion.width(at: progress) / motion.source.frame.width, y: 1, anchor: .top)
                        .offset(x: motion.centerX(at: progress) - motion.source.frame.midX,
                                y: motion.top(at: progress) - motion.source.frame.minY)
                        .opacity(1 - motion.detailFaceAmount(at: progress))
                }
            } else {
                content.opacity(presentedID == id ? 0 : 1)
            }
        }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .onTapGesture {
                open(frame.isEmpty ? nil : WalletCardOrigin(frame: frame, institutionID: institutionID,
                                                            exposedHeight: exposedHeight, cutoff: cutoff, surfaceShade: surfaceShade))
            }
            .accessibilityAddTraits(.isButton)
    }
}

struct FinancialCardDetailPanel: View {
    let card: FinancialCard
    let canAccessCredentials: Bool
    var phoneFinanceLayout = false
    var isInLandscapePane = false
    var closeRequest = 0
    var onEdit: (() -> Void)?
    let origin: WalletCardOrigin?
    let onReturn: (WalletCardReturn) -> Void
    let dismiss: () -> Void
    private enum Phase { case opening, open, closing }

    @State private var phase: Phase = .opening
    @State private var travelStart = Date()
    @State private var headerCardFrame = CGRect.zero
    @State private var cardReturn: WalletCardReturn?
    @GestureState private var isPullingGrip = false
    @State private var headerPull: CGFloat = 0
    private let gripHeight: CGFloat = 20
    private let headerCornerRadius: CGFloat = 28
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let cardAspectRatio: CGFloat = 85.60 / 53.98
    private let graphite = Color(hex: "#252B2B")
    private let forest = Color(hex: "#193E32")
    private let blue = Color(hex: "#0B3C5D")
    private var isCredit: Bool { card.type.caseInsensitiveCompare("Credit") == .orderedSame }

    var body: some View {
        if phoneFinanceLayout {
            let credentials = canAccessCredentials && appState.portfolioUserID == card.userId
            PhoneStackCardTransition(card: card, canAccessCredentials: credentials, showsNumberOnFace: isCredit,
                                    stackOrigin: origin, closeRequest: closeRequest, dismiss: dismiss) { inFlight, close in
                PhoneFinancialCardPage(card: card, isCredit: isCredit, canAccessCredentials: credentials,
                                      services: paysForServices, paidFrom: paidFromWithInstitution,
                                      cardInFlight: inFlight, onEdit: onEdit,
                                      isInLandscapePane: isInLandscapePane, dismiss: close)
            }
        } else {
            walletPanel
        }
    }

    private var walletPanel: some View {
        TimelineView(.animation(paused: (phase != .opening && phase != .closing) || reduceMotion)) { timeline in
            panel(progress: travelProgress(at: timeline.date))
        }
        .task(id: phase) {
            guard phase == .opening || phase == .closing else { return }
            if !reduceMotion {
                do { try await Task.sleep(for: .seconds(phase == .closing ? WalletCardReturn.duration : WalletCardOrigin.openingDuration)) }
                catch { return }
            }
            if phase == .closing { dismiss() }
            else { phase = .open }
        }
    }

    private func panel(progress: CGFloat) -> some View {
        GeometryReader { area in
            let cardWidth = min(490, max(0, area.size.width - 40), area.size.height * 0.5 * Self.cardAspectRatio)
            let cardHeight = cardWidth / Self.cardAspectRatio
            let tuck = phase == .closing ? min(1, (1 - progress) * 5) : 0
            let pull = WalletCardReturn.recoil(at: phase == .closing ? progress : 1, pull: headerPull)
            let restingHeaderHeight = area.safeAreaInsets.top + 44 + cardHeight + gripHeight
            // Carry the details surface behind the curved corners.
            let detailsUnderlap = 2 * headerCornerRadius
            let detailsTop = restingHeaderHeight - detailsUnderlap
            let headerOffset = -(restingHeaderHeight + pull) * (1 - progress)
            ZStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    Button(action: returnToWallet) {
                        Label("Wallet", systemImage: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white)
                    .offset(y: headerOffset)

                    GeometryReader { slot in
                        travelingCard(destination: slot.frame(in: .global), progress: progress)
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { headerCardFrame = $0 }
                    .frame(width: cardWidth, height: cardHeight)
                    .frame(maxWidth: .infinity)
                    .zIndex(1)

                    closeGrip
                        .offset(y: headerOffset - 24 * tuck)
                        .opacity(tuck == 1 ? 0 : 1)
                }
                .padding(.horizontal, 20)
                // Keep blue behind the status bar while the entire header moves with the handle.
                .padding(.top, area.safeAreaInsets.top + pull)
                .background {
                    UnevenRoundedRectangle(bottomLeadingRadius: headerCornerRadius, bottomTrailingRadius: headerCornerRadius)
                        .fill(blue)
                        .shadow(color: .black.opacity(0.20), radius: 8, y: 4)
                        .offset(y: headerOffset)
                }
                .zIndex(1)

                ScrollView {
                    VStack(spacing: 10) {
                        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
                        layout {
                            summary("Balance", card.balance.currencyString, "wallet.bifold", graphite)
                            if isCredit {
                                summary("Available credit", card.limit > 0 ? max(0, card.limit - card.balance).currencyString : "—",
                                        "creditcard", forest)
                            } else {
                                summary("Status", card.status, "creditcard", forest)
                            }
                        }
                        VStack(spacing: 10) {
                            if isCredit && card.limit > 0 {
                                row("Credit limit", card.limit.currencyString)
                                ProgressView(value: min(1, max(0, card.balance / card.limit)))
                                    .tint(.zifrGreen)
                                    .accessibilityLabel("Credit utilization")
                            }
                            if isCredit && card.apr > 0 { row("APR", rate(card.apr)) }
                            if isCredit && (card.promoApr > 0 || card.promoEnds != nil) {
                                row("Promotional APR", rate(card.promoApr))
                                if let end = card.promoEnds { row("Promotion ends", end.formatted(date: .abbreviated, time: .omitted)) }
                            }
                            if card.moPayment > 0 { row("Monthly payment", card.moPayment.currencyString) }
                            if !card.autopay.isEmpty && card.autopay != "N/A" { row("Autopay", card.autopay) }
                            if !paidFromWithInstitution.isEmpty { row("Paid from", paidFromWithInstitution) }
                            row("Card type", card.type)
                        }
                        .padding(16)
                        .background(graphite, in: RoundedRectangle(cornerRadius: 22))
                        if !paysForServices.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Pays for").font(.headline)
                                ForEach(Array(paysForServices.enumerated()), id: \.offset) { _, service in
                                    row(service.name, service.cost.currencyString)
                                }
                            }
                            .padding(16)
                            .background(graphite, in: RoundedRectangle(cornerRadius: 22))
                        }
                    }
                    .frame(maxWidth: 660)
                    .padding(.horizontal, 14)
                    .padding(.top, detailsUnderlap + 12)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    Rectangle()
                        .fill(ImagePaint(image: Image("WalletGraphite"), scale: 0.5))
                        .ignoresSafeArea(.container, edges: .bottom)
                }
                .padding(.top, detailsTop)
                .offset(y: (1 - progress) * (area.size.height + area.safeAreaInsets.top + area.safeAreaInsets.bottom - detailsTop))
            }
            .ignoresSafeArea(.container, edges: [.top, .horizontal])
        }
        .allowsHitTesting(phase == .open)
        .foregroundStyle(.white)
        .accessibilityAction(.escape, returnToWallet)
    }

    private func resistedPull(_ translation: CGFloat) -> CGFloat {
        guard !reduceMotion else { return 0 }
        let distance = max(0, translation)
        return 102 * distance / (distance + 96)
    }

    private var closeGrip: some View {
        Capsule()
            .fill(Color(white: 0.82))
            .frame(width: 38, height: 4)
            .frame(width: 100, height: 44)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 4, coordinateSpace: .global)
                    .updating($isPullingGrip) { _, pulling, _ in pulling = true }
                    .onChanged { drag in
                        headerPull = resistedPull(drag.translation.height)
                    }
                    .onEnded { drag in
                        let distance = drag.translation.height
                        guard distance > abs(drag.translation.width) else { return }
                        if distance >= 104 || (distance >= 48 && drag.predictedEndTranslation.height >= 155) {
                            returnToWallet()
                        }
                    }
            )
            .onChange(of: isPullingGrip) { _, pulling in
                guard !pulling, phase == .open else { return }
                withAnimation(.spring(response: 0.40, dampingFraction: 0.58)) { headerPull = 0 }
            }
            .onTapGesture(perform: returnToWallet)
            .accessibilityLabel("Close card detail")
            .accessibilityHint("Returns to the wallet")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, returnToWallet)
            .frame(height: gripHeight)
            .frame(maxWidth: .infinity)
    }

    private func travelProgress(at date: Date) -> CGFloat {
        guard (phase == .opening || phase == .closing) && !reduceMotion else { return 1 }
        let closing = phase == .closing
        let remaining = WalletCardReturn.progress(at: date, since: travelStart,
                                                  duration: closing ? WalletCardReturn.duration : WalletCardOrigin.openingDuration)
        return closing ? remaining : 1 - remaining
    }

    private func returnToWallet() {
        guard phase == .open else { return }
        if reduceMotion { dismiss(); return }
        travelStart = Date()
        if let origin, !headerCardFrame.isEmpty {
            let restingFrame = headerCardFrame.offsetBy(dx: 0, dy: -headerPull)
            let motion = WalletCardReturn(source: origin, destination: restingFrame,
                                          releasePull: headerPull, start: travelStart)
            cardReturn = motion
            onReturn(motion)
        }
        phase = .closing
    }

    private func travelingCard(destination: CGRect, progress: CGFloat) -> some View {
        let landing = CGPoint(x: destination.midX, y: destination.minY)
        let start = origin.map { CGPoint(x: $0.frame.midX, y: $0.frame.minY) } ?? landing
        // Pass above the landing point, then lower the rigid card into the header.
        let top = origin?.openingTop(landingY: landing.y, progress: progress) ?? landing.y
        let cardTop = cardReturn?.top(at: progress) ?? top
        let width = cardReturn?.width(at: progress) ?? destination.width
        let faceAmount = cardReturn?.detailFaceAmount(at: progress) ?? 1
        let pocketDepth = origin.map { $0.frame.minY + $0.exposedHeight - cardTop } ?? destination.height
        // Bring the pocket lip in front of the card as the sheet clears, then hold it
        // at the bank edge while the card descends the rest of the way into the stack.
        let crossing = min(1, max(0, (0.72 - progress) / 0.28))
        let tucked = cardReturn == nil ? 0 : crossing * crossing * (3 - 2 * crossing)
        let lip = (destination.height + 16) * (1 - tucked) + pocketDepth * tucked
        return FinancialCardVisual(card: card, isPopped: true, canAccessCredentials: canAccessCredentials,
                                   reflectionProgress: progress)
            .overlay {
                if cardReturn != nil {
                    FinancialCardVisual(card: card, isPopped: false, canAccessCredentials: canAccessCredentials,
                                        reflectionProgress: progress)
                        .opacity(1 - faceAmount)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: destination.width, height: destination.height)
            .shadow(color: .black.opacity(0.22), radius: 8, y: 5)
            .scaleEffect(width / max(1, destination.width), anchor: .top)
            .overlay(alignment: .top) {
                if cardReturn != nil {
                    Group {
                        switch origin?.cutoff ?? .rounded {
                        case .slantedSleeve:
                            AggressiveSleeveShape()
                        case .flat:
                            Rectangle()
                        case .rounded:
                            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                        }
                    }
                        .frame(width: origin?.frame.width, height: destination.height + abs(pocketDepth) + 32)
                        .offset(y: lip)
                        .blendMode(.destinationOut)
                }
            }
            .compositingGroup()
            .opacity(cardReturn == nil ? 1 : min(1, progress / 0.08))
            .offset(x: (start.x - landing.x) * (1 - progress), y: cardTop - landing.y)
    }

    private func summary(_ label: String, _ value: String, _ symbol: String, _ color: Color) -> some View {
        Color.clear.aspectRatio(typeSize.isAccessibilitySize ? 2 : 1, contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: symbol)
                        .font(.footnote)
                        .frame(width: 32, height: 32)
                        .overlay { Circle().strokeBorder(.white.opacity(0.22)) }
                    Text(label).font(.subheadline.weight(.medium)).padding(.top, 3)
                    Spacer(minLength: 4)
                    Text(value).font(.title.weight(.medium)).lineLimit(1).minimumScaleFactor(0.55)
                }
                .padding(14)
            }
            .foregroundStyle(.white)
            .background {
                RoundedRectangle(cornerRadius: 22).fill(color)
                    .overlay {
                        RoundedRectangle(cornerRadius: 22)
                            .fill(EllipticalGradient(colors: [.white.opacity(0.12), .clear], center: .topLeading))
                    }
            }
            .accessibilityElement(children: .combine)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer()
            Text(value).fontWeight(.medium).multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private func rate(_ percent: Double) -> String {
        (percent / 100).formatted(.percent.precision(.fractionLength(0...2)))
    }

    private var subscriptions: [Subscription] { appState.subscriptions }

    private var paysForServices: [CardFundedService] {
        let cardName = card.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ id: UUID?, _ name: String?) -> Bool {
            if let id { return id == card.id }
            return !cardName.isEmpty && name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == cardName
        }
        var results: [CardFundedService] = []
        for sub in subscriptions where sub.companyId == card.companyId {
            let inactiveStatus = sub.status == "Active" ? nil : sub.status
            if matches(sub.paymentMethodId, sub.paymentMethod) {
                results.append(CardFundedService(name: sub.name.isEmpty ? "Unnamed Service" : sub.name, cost: sub.cost,
                    currency: sub.currency, cycle: sub.billingCycle, type: sub.resolvedServiceType.title, website: sub.website,
                    billingNote: inactiveStatus ?? (sub.isFree ? "Free" : nil)))
            }
            for subSvc in sub.subServices {
                if matches(subSvc.paymentMethodId, subSvc.paymentMethod) {
                    results.append(CardFundedService(name: subSvc.name.isEmpty ? "Unnamed Sub-service" : subSvc.name, cost: subSvc.cost,
                        currency: sub.currency, cycle: subSvc.billingCycle.rawValue, type: subSvc.resolvedServiceType.title, website: nil,
                        billingNote: inactiveStatus ?? (subSvc.status == .active ? nil : subSvc.status.rawValue)))
                }
            }
        }
        return results
    }

    private var paidFromWithInstitution: String {
        guard let paidFrom = card.paidFrom, !paidFrom.isEmpty else { return "" }
        let normalizedPaidFrom = paidFrom.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        
        // 1. Search in cards
        for c in appState.cards where c.companyId == card.companyId {
            if c.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == normalizedPaidFrom {
                let instName = (c.institutionName ?? "").isEmpty ? "" : c.institutionName!
                if !instName.isEmpty {
                    return "\(instName) · \(paidFrom)"
                }
            }
        }
        
        // 2. Search in institutions accounts
        for inst in appState.institutions where inst.companyId == card.companyId {
            for acc in inst.accounts {
                let accName = acc.name.isEmpty ? acc.type : acc.name
                if accName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == normalizedPaidFrom {
                    let instName = inst.name.isEmpty ? "" : inst.name
                    if !instName.isEmpty {
                        return "\(instName) · \(paidFrom)"
                    }
                }
            }
        }
        return paidFrom
    }
}

struct ContactlessIndicator: View {
    let color: Color
    var body: some View {
        Image(systemName: "wave.3.right")
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(color.opacity(0.6))
            .rotationEffect(.degrees(-90))
    }
}

struct VisaLogo: View {
    let color: Color
    var body: some View {
        Text("VISA")
            .font(.system(size: 14, weight: .black, design: .default))
            .italic()
            .foregroundStyle(color)
            .tracking(0.5)
    }
}

struct MastercardLogo: View {
    var body: some View {
        HStack(spacing: -6) {
            Circle()
                .fill(Color(hex: "#EB001B"))
                .frame(width: 16, height: 16)
            Circle()
                .fill(Color(hex: "#FF5F00").opacity(0.85))
                .frame(width: 16, height: 16)
                .blendMode(.plusLighter)
        }
    }
}

struct AmexLogo: View {
    let color: Color
    var body: some View {
        Text("AMEX")
            .font(.system(size: 11, weight: .bold))
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .border(color, width: 1.5)
            .foregroundStyle(color)
    }
}

struct BackFieldView: View {
    let label: String
    let value: String
    let isLight: Bool
    let primaryColor: Color
    let isSecure: Bool
    var credentialRecordID: String? = nil
    @State private var passwordRevealed = false
    @Environment(\.scenePhase) private var scenePhase

    @State private var isCopied = false
    private var isLocked: Bool { SecurityService.isLockedValue(value) }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 7, weight: .bold))
                .tracking(1.0)
                .foregroundStyle(isLight ? Color.black.opacity(0.4) : Color.white.opacity(0.4))
            
            HStack(spacing: 4) {
                Text(isLocked ? SecurityService.lockedValueLabel : (isSecure && !passwordRevealed ? "••••••••" : value))
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(primaryColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                
                Spacer()
                
                if isSecure && !isLocked {
                    Button { passwordRevealed.toggle() } label: {
                        Image(systemName: passwordRevealed ? "eye.slash" : "eye").font(.system(size: 10)).foregroundStyle(primaryColor.opacity(0.5))
                    }.buttonStyle(.plain).accessibilityLabel(passwordRevealed ? "Hide password" : "Reveal password")
                }

                Button {
                    guard !isLocked else { return }
                    if isSecure { SearchCredentialAccess.copy(value) }
                    else { UIPasteboard.general.string = value }
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    withAnimation { isCopied = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                        withAnimation { isCopied = false }
                    }
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 9))
                        .foregroundStyle(isCopied ? Color.green : primaryColor.opacity(0.5))
                }
                .buttonStyle(.plain)
                .disabled(isLocked)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isLight ? Color.black.opacity(0.04) : Color.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(isLight ? Color.black.opacity(0.08) : Color.white.opacity(0.08), lineWidth: 0.5)
                )
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: scenePhase) { _, phase in if phase != .active { passwordRevealed = false } }
        .onDisappear { passwordRevealed = false }
    }
}
