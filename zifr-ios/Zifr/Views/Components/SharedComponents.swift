import SwiftUI

/// Keeps the iPhone Command Center cards at the width of the inset viewport.
struct PhoneCommandCenterContentWidth: ViewModifier {
    static let sideInset: CGFloat = 20

    @Environment(MiloomDuoLayoutState.self) private var duoLayout

    func body(content: Content) -> some View {
        if duoLayout.isStandardIPhone {
            content
                .frame(minWidth: 0, maxWidth: .infinity)
                .containerRelativeFrame(.horizontal) { viewportWidth, _ in
                    max(0, viewportWidth - 2 * Self.sideInset)
                }
        } else {
            content
        }
    }
}

/// Shared geometry and surfaces for the standard iPhone Dashboard and Finance.
enum PhoneBentoStyle {
    static let canvas = Color(hex: "#1C1C1C")
    static let panel = Color(hex: "#111111")
    static let tile = Color(hex: "#232323")
    static let financialTile = Color(hex: "#171717")
    static let activeReportTile = Color(hex: "#2B4651")
    static let red = Color(hex: "#A63830")
    static let inactiveReportTile = Color(hex: "#1F313A")
    static let selectedReportOutline = Color(hex: "#5E92BE").opacity(0.55)
    static let inactiveReportAmount = Color(hex: "#BCC1BE")
    static let reportLogoSize: CGFloat = 38
    static let panelRadius: CGFloat = 24
    static let detailTitle = Font.title3.weight(.semibold)
    static let rowTitle = Font.subheadline.weight(.semibold)
    static let primaryAmount = Font.largeTitle.bold()
    static let tileAmount = Font.headline
    static let rowSubtitle = Font.caption
    static let secondaryInk = Color.white.opacity(0.66)
    // Illustrator uses regular Times New Roman for the captions above monetary totals.
    static let metricCaption = Font.custom("TimesNewRomanPSMT", size: 13, relativeTo: .footnote)
    static let investmentCaption = Font.custom("TimesNewRomanPSMT", size: 16, relativeTo: .callout)
}

/// Standard iPhone v3 spacing in points. Use the same relationships in mockups.
enum PhoneBentoSpacing {
    static let smallTileMinHeight: CGFloat = 60
    static let label: CGFloat = 4
    static let item: CGFloat = 8
    static let tileInset: CGFloat = 12
    static let panelInset: CGFloat = 14
    static let section: CGFloat = 24
}

extension Text {
    /// An outside heading aligns with panel content. A panel's own padding already supplies this inset.
    func phoneSectionHeading(panelProvidesInset: Bool = false) -> some View {
        modifier(PhoneSectionHeading(panelProvidesInset: panelProvidesInset))
    }
}

private struct PhoneSectionHeading: ViewModifier {
    let panelProvidesInset: Bool
    @ScaledMetric(relativeTo: .subheadline) private var titleSize: CGFloat = 14

    func body(content: Content) -> some View {
        content
            .font(.system(size: titleSize, weight: .regular))
            .foregroundStyle(Color(hex: "#C6C6C6"))
            .accessibilityAddTraits(.isHeader)
            .padding(.horizontal, panelProvidesInset ? 0 : PhoneBentoSpacing.panelInset)
    }
}

struct DuoSidebarBackAction: Equatable {
    let source: Namespace.ID
    let label: LocalizedStringKey
    let perform: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.source == rhs.source && lhs.label == rhs.label
    }
}

struct DuoSidebarBackPreference: PreferenceKey {
    static let defaultValue: DuoSidebarBackAction? = nil
    static func reduce(value: inout DuoSidebarBackAction?, nextValue: () -> DuoSidebarBackAction?) {
        if let next = nextValue() { value = next }
    }
}

extension EnvironmentValues {
    @Entry var usesDuoSidebarBack = false
}

/// The screen supplies its existing back action, and the Duo rail supplies the button.
struct DuoBackSlot<Label: View>: View {
    let title: LocalizedStringKey
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @Environment(\.usesDuoSidebarBack) private var usesSidebar
    @Namespace private var source

    var body: some View {
        if usesSidebar {
            Color.clear.frame(width: 44, height: 1)
                .accessibilityHidden(true)
                .preference(key: DuoSidebarBackPreference.self,
                            value: DuoSidebarBackAction(source: source, label: title, perform: action))
        } else {
            label()
        }
    }
}

struct PhoneDetailHeader<Title: View, Subtitle: View>: View {
    let backLabel: LocalizedStringKey
    let editLabel: LocalizedStringKey
    let onBack: () -> Void
    let onEdit: (() -> Void)?
    let logoWebsite: String?
    let logoInitial: String
    var showsBackButton = true
    @ViewBuilder let title: () -> Title
    @ViewBuilder let subtitle: () -> Subtitle

    var body: some View {
        VStack(spacing: PhoneBentoSpacing.label) {
            HStack(spacing: 2) {
                if showsBackButton {
                    DuoBackSlot(title: backLabel, action: onBack) {
                        Button(action: onBack) {
                            Image(systemName: "arrow.backward").foregroundStyle(.secondary)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel(backLabel)
                    }
                } else {
                    Color.clear.frame(width: 44, height: 1).accessibilityHidden(true)
                }

                HStack(spacing: PhoneBentoSpacing.item) {
                    if let logoWebsite {
                        FaviconImage(website: logoWebsite, size: 20, fallbackInitial: logoInitial)
                            .accessibilityHidden(true)
                    }
                    title()
                }
                .font(PhoneBentoStyle.detailTitle)
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity)

                if let onEdit {
                    Button(action: onEdit) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.80))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel(editLabel)
                } else {
                    Color.clear.frame(width: 44, height: 1).accessibilityHidden(true)
                }
            }
            subtitle()
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
        }
    }
}

extension EnvironmentValues {
    @Entry var phoneMetricFill: Color = PhoneBentoStyle.tile
}

extension EnvironmentValues {
    @Entry var usesSharedEntityBackdrop = false
}

struct EntityReportBackdrop: View {
    @Environment(\.usesSharedEntityBackdrop) private var usesSharedBackdrop

    var body: some View {
        if !usesSharedBackdrop { PhoneReportLightLeak().ignoresSafeArea() }
    }
}

struct PhoneReportLightLeak: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        PhoneLightLeakArtwork(isMoving: !reduceMotion && scenePhase == .active)
        .overlay(Color.black.opacity(0.30))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Only the artwork drifts. Its viewport and overscan follow layout immediately,
/// including when a report first expands into the status bar.
private struct PhoneLightLeakArtwork: UIViewRepresentable {
    let isMoving: Bool

    func makeUIView(context: Context) -> ArtworkView { ArtworkView() }

    func updateUIView(_ view: ArtworkView, context: Context) {
        if view.isMoving != isMoving {
            view.isMoving = isMoving
            view.setNeedsLayout()
        }
    }

    final class ArtworkView: UIView {
        var isMoving = false
        private let artwork = CALayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true
            isUserInteractionEnabled = false
            artwork.contents = UIImage(named: "financial-light-leak")?.cgImage
            artwork.contentsGravity = .resizeAspectFill
            layer.addSublayer(artwork)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            let size = bounds.size
            guard size.width > 0, size.height > 0 else { return }

            // Overscan covers the translation plus the corners swept by the rotation.
            let angle = CGFloat.pi / 90
            let width = max(size.width * 1.24, size.width * 1.08 + size.height * 1.06 * sin(angle))
            let height = max(size.height * 1.24, size.height * 1.06 + size.width * 1.08 * sin(angle))
            let imageBounds = CGRect(x: 0, y: 0, width: width, height: height)
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            let resized = artwork.bounds != imageBounds

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            artwork.bounds = imageBounds
            artwork.position = center

            if !isMoving {
                artwork.removeAnimation(forKey: "drift")
            } else if resized || artwork.animation(forKey: "drift") == nil {
                let drift = CABasicAnimation(keyPath: "transform")
                drift.fromValue = CATransform3DRotate(CATransform3DMakeTranslation(-0.04 * size.width, 0.02 * size.height, 0), -angle, 0, 0, 1)
                drift.toValue = CATransform3DRotate(CATransform3DMakeTranslation(0.04 * size.width, -0.03 * size.height, 0), angle, 0, 0, 1)
                drift.duration = 34
                drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                drift.autoreverses = true
                drift.repeatCount = .infinity
                artwork.add(drift, forKey: "drift")
            }
        }
    }
}

struct PhoneDashboardHeaderGlass: View {
    var body: some View {
        let headerShape = RoundedRectangle(cornerRadius: 13)
        if #available(iOS 26.0, *) {
            headerShape.fill(PhoneBentoStyle.inactiveReportTile.opacity(0.42))
                .glassEffect(.clear.tint(Color.zifrBlue.opacity(0.32)), in: headerShape)
        } else {
            headerShape.fill(.ultraThinMaterial)
                .overlay { headerShape.fill(Color.zifrBlue.opacity(0.20)) }
        }
    }
}

struct PhoneCredentialCopyField: View {
    let label: String
    let value: String?
    let placeholder: String
    let identifier: String
    var passwordVisibility: Binding<Bool>?
    var copyHaptic = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmation: UUID?

    var body: some View {
        Button {
            guard let value else { return }
            SearchCredentialAccess.copy(value)
            if copyHaptic { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            confirmation = UUID()
            UIAccessibility.post(notification: .announcement, argument: "\(label) copied")
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(label).font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                    if value != nil {
                        Image(systemName: confirmation == nil ? "doc.on.doc" : "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(confirmation == nil ? PhoneBentoStyle.secondaryInk : Color.green)
                            .contentTransition(.symbolEffect(.replace))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: confirmation != nil)
                    }
                }
                Text(value.map { passwordVisibility?.wrappedValue == false ? "••••••••" : $0 } ?? placeholder)
                    .font(.subheadline)
                    .privacySensitive().fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.trailing, passwordVisibility != nil && value != nil ? 44 : 0)
                    .background(PhoneBentoStyle.financialTile, in: RoundedRectangle(cornerRadius: 11))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(value == nil)
        .accessibilityLabel(value == nil ? label : "Copy \(label)")
        .accessibilityValue(confirmation == nil ? "" : "Copied")
        .accessibilityIdentifier(identifier)
        .overlay(alignment: .bottomTrailing) {
            if let passwordVisibility, value != nil {
                Button {
                    passwordVisibility.wrappedValue.toggle()
                } label: {
                    Image(systemName: passwordVisibility.wrappedValue ? "eye.slash" : "eye")
                        .font(.footnote).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(passwordVisibility.wrappedValue ? "Hide password" : "Reveal password")
            }
        }
        .onChange(of: value) { _, _ in confirmation = nil }
        .task(id: confirmation) {
            guard confirmation != nil else { return }
            do { try await Task.sleep(for: .milliseconds(1400)); confirmation = nil } catch {}
        }
    }
}

struct PhoneReportSectionGlass: View {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: PhoneBentoStyle.panelRadius)
        let tint = Color.black.opacity(0.60)
        Group {
            if reduceTransparency {
                shape.fill(.black)
            } else if #available(iOS 26.0, *) {
                shape.fill(tint)
                    .glassEffect(.clear, in: shape)
            } else {
                shape.fill(.ultraThinMaterial)
                    .overlay { shape.fill(tint) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The heading, controls, and glass surface shared by the two iPhone review sheets.
struct PhoneReviewSheet<Actions: View, Content: View>: View {
    @Environment(\.duoAdminDetailClose) private var duoAdminDetailClose

    let title: LocalizedStringKey
    let subtitle: String?
    var isEmbedded = false
    @ViewBuilder let actions: () -> Actions
    @ViewBuilder let content: () -> Content

    private var heading: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            Text(title).textCase(.uppercase).font(.callout.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(PhoneBentoStyle.secondaryInk) }
        }
    }

    var body: some View {
        if isEmbedded {
            reviewScrollView
        } else {
            reviewScrollView
                .background { if duoAdminDetailClose == nil { PhoneReportLightLeak().ignoresSafeArea() } }
                .toolbar(.hidden, for: .navigationBar)
                .presentationDragIndicator(.visible)
        }
    }

    private var reviewScrollView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.section) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        heading.fixedSize(horizontal: true, vertical: false)
                        Spacer()
                        actions()
                    }
                    VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
                        heading
                        actions().frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                content()
            }
            .padding(.horizontal, PhoneCommandCenterContentWidth.sideInset)
            .padding(.top, PhoneBentoSpacing.section)
            .padding(.bottom, isEmbedded ? 104 : PhoneBentoSpacing.section)
        }
        .foregroundStyle(.white)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }
}

struct PhoneReviewPanel<Content: View>: View {
    let title: Text
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) {
            title.phoneSectionHeading()
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.item) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(PhoneBentoSpacing.panelInset)
                .background { PhoneReportSectionGlass() }
        }
    }
}

struct PhoneReviewField<Content: View>: View {
    let label: LocalizedStringKey?
    let content: Content

    init(_ label: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
            if let label { Text(label).font(.footnote).foregroundStyle(PhoneBentoStyle.secondaryInk) }
            content
                .font(.body.weight(.medium))
                .padding(.horizontal, PhoneBentoSpacing.tileInset)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(Color(hex: "#161D20"), in: RoundedRectangle(cornerRadius: 10))
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(Color(hex: "#394950")).allowsHitTesting(false) }
        }
    }
}

struct PhoneReviewButtonStyle: ButtonStyle {
    var primary = false
    var compact = false
    var backgroundFill: Color? = nil
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 24 : 12)
        configuration.label
            .font(PhoneBentoStyle.rowTitle)
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 34 : 40)
            .background(backgroundFill ?? (primary ? PhoneBentoStyle.activeReportTile : Color.white.opacity(0.10)), in: shape)
            .overlay { if primary { shape.strokeBorder(PhoneBentoStyle.selectedReportOutline, lineWidth: 1) } }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .opacity(!isEnabled ? 0.5 : configuration.isPressed ? 0.75 : 1)
    }
}

struct PhoneReportPillPicker<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> Text

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                let selected = selection == option
                Button {
                    selection = option
                } label: {
                    title(option)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background {
                            if selected {
                                Capsule()
                                    .fill(PhoneBentoStyle.activeReportTile)
                                    .overlay { Capsule().strokeBorder(PhoneBentoStyle.selectedReportOutline, lineWidth: 1) }
                                    .padding(4)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background {
            Capsule()
                .fill(PhoneBentoStyle.financialTile)
                .overlay { Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 1) }
        }
        .accessibilityElement(children: .contain)
    }
}

struct PhoneReportTileSurface: ViewModifier {
    @Environment(\.phoneMetricFill) private var metricFill
    // A nil selection denotes a read-only metric.
    let selected: Bool?
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius)
        let fill = selected.map { $0 ? PhoneBentoStyle.activeReportTile : PhoneBentoStyle.inactiveReportTile } ?? metricFill
        content
            .background(fill, in: shape)
            .overlay {
                if selected == true {
                    shape.strokeBorder(PhoneBentoStyle.selectedReportOutline, lineWidth: 1)
                }
            }
    }
}

struct PhoneReportHeader: View {
    let title: LocalizedStringKey
    let companyName: String
    let share: AnyView?
    @Environment(MiloomDuoLayoutState.self) private var layout
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .callout) private var titleSize: CGFloat = 16

    private var companyIsInline: Bool { layout.usesExpandedDuoDesign && !dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        HStack(spacing: PhoneBentoSpacing.item) {
            VStack(alignment: .leading, spacing: PhoneBentoSpacing.label) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Date.now.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption).foregroundStyle(PhoneBentoStyle.secondaryInk)
                        .accessibilityIdentifier("report.header.date")
                    if companyIsInline {
                        HStack(alignment: .firstTextBaseline, spacing: PhoneBentoSpacing.tileInset) {
                            pageTitle.fixedSize(horizontal: true, vertical: false)
                            entityName.font(.subheadline.weight(.semibold)).lineLimit(1)
                        }
                    } else {
                        pageTitle
                    }
                }
                if !companyIsInline && (share != nil || layout.isDuoDevice) {
                    entityName.font(.headline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let share { share }
        }
        .padding(.horizontal, PhoneBentoSpacing.panelInset)
    }

    private var pageTitle: some View {
        Text(title)
            .font(.system(size: titleSize, weight: .semibold))
            .textCase(.uppercase)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("report.header.title")
    }

    private var entityName: some View {
        Text(companyName)
            .foregroundStyle(Color.zifrGold)
            .textCase(.uppercase)
            .accessibilityIdentifier("report.header.company")
    }
}

/// One disclosure direction across the app: right when closed, down when open.
struct DisclosureStateChevron: View {
    let isExpanded: Bool

    static func symbolName(isExpanded: Bool) -> String {
        isExpanded ? "chevron.down" : "chevron.right"
    }

    var body: some View {
        Image(systemName: Self.symbolName(isExpanded: isExpanded))
            .accessibilityHidden(true)
    }
}

/// Animate the occupied height while keeping the content at its natural size and
/// anchored at the top. Clipping reveals it downward instead of fading or scaling.
struct VerticalRevealLayout: Layout {
    var fraction: CGFloat
    var animatableData: CGFloat {
        get { fraction }
        set { fraction = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let size = content.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: size.width, height: size.height * min(1, max(0, fraction)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, anchor: .topLeading,
                             proposal: ProposedViewSize(width: bounds.width, height: nil))
    }
}

extension Animation {
    static let cardDeckReveal = Animation.smooth(duration: 0.46)
}

/// Lay out the rows at full width even while closed. Only the visible height changes.
struct CardDeckDetails<Content: View>: View {
    let isVisible: Bool
    @ViewBuilder let content: () -> Content

    var body: some View {
        VerticalRevealLayout(fraction: isVisible ? 1 : 0) {
            VStack(spacing: 0, content: content)
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .clipped()
        .allowsHitTesting(isVisible)
        .accessibilityHidden(!isVisible)
    }
}

struct CardTopEdgeStroke: View {
    var body: some View {
        UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
            .strokeBorder(Color(white: 0.23), lineWidth: 1)
            .frame(height: 32)
            .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .bottom))
            .allowsHitTesting(false)
    }
}

/// Uses the card's trailing inset for the details button so revealing it never reflows the text.
struct StackedCardHeader<Content: View>: View {
    let showsDetailsButton: Bool
    let detailsLabel: LocalizedStringKey
    let onEdit: (() -> Void)?
    let onTap: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 24)
            .padding(.trailing, onEdit == nil ? 24 : 52)
            .contentShape(Rectangle())
            .onTapGesture(perform: onTap)
            .overlay(alignment: .trailing) {
                if let onEdit {
                    StackedCardDetailsButton(isExpanded: showsDetailsButton, label: detailsLabel, onEdit: onEdit)
                }
            }
    }
}

struct StackedCardDetailsButton: View {
    private enum Phase { case hidden, open, closing }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = Phase.hidden

    let isExpanded: Bool
    let label: LocalizedStringKey
    let onEdit: () -> Void

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onEdit()
        } label: {
            Image(systemName: "ellipsis")
                .contentTransition(.identity)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.74))
                .frame(width: 16, height: 16)
                .keyframeAnimator(initialValue: CGFloat.zero, trigger: phase) { symbol, travel in
                    if phase == .open || reduceMotion {
                        symbol.scaleEffect(1 + travel / 8)
                    } else {
                        symbol.scaleEffect(x: 1 + travel / 8, y: 1)
                    }
                } keyframes: { _ in
                    if reduceMotion {
                        MoveKeyframe(0)
                    } else if phase == .open {
                        MoveKeyframe(0)
                        CubicKeyframe(2.25, duration: 0.36)
                        CubicKeyframe(0, duration: 0.54)
                    } else if phase == .closing {
                        CubicKeyframe(2.75, duration: 0.075)
                        CubicKeyframe(-1.5, duration: 0.085)
                    } else {
                        MoveKeyframe(-1.5)
                    }
                }
                .scaleEffect(phase == .hidden && !reduceMotion ? 0.86 : 1)
                .offset(y: phase == .hidden && !reduceMotion ? -3 : 0)
                .opacity(phase == .hidden ? 0 : 1)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityHidden(!isExpanded)
        .allowsHitTesting(isExpanded)
        .padding(.trailing, 6)
        .task(id: isExpanded) {
            if isExpanded {
                if !reduceMotion { try? await Task.sleep(for: .milliseconds(50)) }
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.22)) { phase = .open }
            } else if phase != .hidden {
                if !reduceMotion {
                    phase = .closing
                    try? await Task.sleep(for: .milliseconds(160))
                    guard !Task.isCancelled else { return }
                }
                withAnimation(.easeOut(duration: 0.065)) { phase = .hidden }
            }
        }
    }

}

// MARK: - Stacked Card Drag Zone
/// Reserves one small, invisible pull/push target so vertical drags everywhere
/// else on a card remain available to the surrounding ScrollView.
struct StackCardDragZone: View {
    let onChanged: (DragGesture.Value) -> Void
    let onEnded: (DragGesture.Value) -> Void

    var body: some View {
        Color.clear
            .frame(width: 84, height: 22)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged(onChanged)
                    .onEnded(onEnded)
            )
            .accessibilityLabel("Card pull area")
            .accessibilityHint("Swipe down to open the card or up to close it")
    }
}

// MARK: - ZifrField (CiFr-style text input — bg-[#111111] border white/10 rounded-2xl)
struct ZifrField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var isSecure: Bool = false
    var keyboardType: UIKeyboardType = .default
    var textContentType: UITextContentType? = nil
    var trailingSystemImage: String? = nil
    var trailingIconColor: Color = Color(hex: "#1FE400")
    var onTrailingTap: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !label.isEmpty {
                Text(label)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .textCase(.uppercase)
            }
            HStack(spacing: 8) {
                Group {
                    if isSecure {
                        SecureField(placeholder, text: $text)
                            .textContentType(textContentType)
                    } else {
                        TextField(placeholder, text: $text)
                            .keyboardType(keyboardType)
                            .textContentType(textContentType)
                    }
                }
                .textInputAutocapitalization(keyboardType == .URL || keyboardType == .emailAddress ? .never : .sentences)
                .autocorrectionDisabled()
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(.white)

                if let icon = trailingSystemImage {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onTrailingTap?()
                    } label: {
                        Image(systemName: icon)
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(trailingIconColor)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color(hex: "#2C2C2E"))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.06), lineWidth: 1))
        }
    }
}

struct CopyableField: View {
    let label: String
    let value: String
    var isPassword: Bool = false
    var accentColor: Color = Color.zifrGold

    @State private var copied = false
    @State private var revealed = false

    private var isLocked: Bool { SecurityService.isLockedValue(value) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(label)
                    .zifrLabel()
                    .foregroundStyle(copied ? accentColor : Color.white.opacity(0.35))
                    .animation(.easeInOut(duration: 0.2), value: copied)

                if isPassword && !isLocked {
                    Button {
                        revealed.toggle()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        Image(systemName: revealed ? "eye.slash" : "eye")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.3))
                    }
                }
            }

            Button {
                guard !value.isEmpty, !isLocked else { return }
                UIPasteboard.general.string = value
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                if isPassword {
                    Task { await DataRepository.shared.logSecurityEvent(title: "Password Copied", message: "A password was copied to your clipboard.") }
                }
                withAnimation { copied = true }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    withAnimation { copied = false }
                }
            } label: {
                HStack {
                    Text(displayValue)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(value.isEmpty ? Color.white.opacity(0.2) : .white)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.black.opacity(0.25))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.white.opacity(0.04), lineWidth: 1)
                )
            }
            .disabled(isLocked)
        }
    }

    private var displayValue: String {
        if isLocked { return SecurityService.lockedValueLabel }
        if value.isEmpty { return "—" }
        if isPassword && !revealed { return "••••••••" }
        return value
    }
}

struct StatusDot: View {
    let isGreen: Bool
    var label: String? = nil

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(isGreen ? Color.zifrGreen : Color.red)
                .frame(width: 6, height: 6)
                .shadow(color: isGreen ? Color.zifrGreen : Color.red, radius: 3)

            if let label {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .textCase(.uppercase)
                    .tracking(0.5)
                    .foregroundStyle(isGreen ? Color.zifrGreen : Color.red)
            }
        }
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: AnyView? = nil

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .black))
                .textCase(.uppercase)
                .tracking(2)
                .foregroundStyle(Color.white.opacity(0.35))
            Spacer()
            trailing
        }
        .padding(.horizontal, 4)
    }
}

struct FaviconImage: View {
    let website: String
    var size: CGFloat = 32
    var fallbackInitial: String? = nil

    private var cleanDomain: String {
        var str = website.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if str.isEmpty { return "" }
        if !str.hasPrefix("http://") && !str.hasPrefix("https://") {
            str = "https://\(str)"
        }
        if let url = URL(string: str), let host = url.host {
            return host.replacingOccurrences(of: "www.", with: "")
        }
        var raw = website.lowercased().replacingOccurrences(of: "www.", with: "")
        if let slashIdx = raw.firstIndex(of: "/") {
            raw = String(raw[..<slashIdx])
        }
        return raw
    }

    private var faviconURL: URL? {
        guard !cleanDomain.isEmpty else { return nil }
        return URL(string: "https://www.google.com/s2/favicons?domain=\(cleanDomain)&sz=256")
    }

    var body: some View {
        ZStack {
            if let url = faviconURL {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image.resizable()
                            .scaledToFit()
                            .frame(width: size, height: size)
                            .clipShape(RoundedRectangle(cornerRadius: max(4, size * 0.2)))
                    default:
                        globeFallback
                    }
                }
            } else {
                globeFallback
            }
        }
        .frame(width: size, height: size)
    }

    private var globeFallback: some View {
        ZStack {
            Circle().fill(Color.white.opacity(0.08))
            if let fallbackInitial {
                Text(fallbackInitial).font(.system(size: size * 0.45, weight: .semibold)).foregroundStyle(Color.zifrGold)
            } else {
                Image(systemName: "globe")
                    .font(.system(size: size * 0.55))
                    .foregroundStyle(Color.white.opacity(0.4))
            }
        }
        .frame(width: size, height: size)
    }
}

/// A logo-only row with full-size tap targets and arrows when the row can scroll.
struct InstitutionLogoStrip: View {
    let institutions: [Institution]
    var accessibilityPrefix = "dashboard.institution"
    var logoSize: CGFloat = PhoneBentoStyle.reportLogoSize
    let onOpen: (Institution) -> Void

    var body: some View {
        CommandCenterLogoStrip(items: institutions, previousLabel: "Previous institutions",
                               nextLabel: "More institutions", logoButton: logoButton)
    }

    private func logoButton(_ institution: Institution) -> some View {
        let name = institution.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return Button {
            onOpen(institution)
        } label: {
            FaviconImage(website: institution.loginUrl ?? "", size: logoSize,
                         fallbackInitial: name.first.map { String($0).uppercased() })
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name.isEmpty ? "Bank" : name)
        .accessibilityHint("Opens institution details")
        .accessibilityIdentifier("\(accessibilityPrefix).\(name)")
    }

}

struct CommandCenterLogoStrip<Item: Identifiable, Logo: View>: View {
    let items: [Item]
    let previousLabel: LocalizedStringKey
    let nextLabel: LocalizedStringKey
    @ViewBuilder let logoButton: (Item) -> Logo

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var leadingID: Item.ID?
    private let targetSize: CGFloat = 44
    private let logoSpacing: CGFloat = 12

    var body: some View {
        GeometryReader { geometry in
            let viewport = max(0, geometry.size.width - 2 * targetSize)
            let capacity = max(1, Int((viewport + logoSpacing) / (targetSize + logoSpacing)))
            let lastStart = max(0, items.count - capacity)
            let rowWidth = CGFloat(items.count) * (targetSize + logoSpacing) - logoSpacing
            if rowWidth <= geometry.size.width {
                HStack(spacing: logoSpacing) {
                    ForEach(items, content: logoButton)
                }
                .frame(maxWidth: .infinity)
            } else {
                let leadingIndex = items.firstIndex { $0.id == leadingID } ?? 0
                let selected = min(leadingIndex, lastStart)
                let visibleWidth = CGFloat(capacity) * (targetSize + logoSpacing) - logoSpacing
                ZStack {
                    ScrollView(.horizontal) {
                        LazyHStack(spacing: logoSpacing) {
                            ForEach(items, content: logoButton)
                        }
                        .scrollTargetLayout()
                        .padding(.trailing, max(0, viewport - visibleWidth))
                    }
                    .contentMargins(.horizontal, targetSize, for: .scrollContent)
                    .scrollIndicators(.hidden)
                    .scrollTargetBehavior(.viewAligned)
                    .scrollPosition(id: $leadingID, anchor: .leading)
                    .mask {
                        HStack(spacing: 0) {
                            LinearGradient(colors: [.clear, .white], startPoint: .leading, endPoint: .trailing)
                                .frame(width: targetSize)
                            Rectangle().fill(.white)
                            LinearGradient(colors: [.white, .clear], startPoint: .leading, endPoint: .trailing)
                                .frame(width: targetSize)
                        }
                    }

                    HStack(spacing: 0) {
                        scrollButton(previousLabel, symbol: "chevron.backward",
                                     target: selected - 1, enabled: selected > 0)
                        Spacer(minLength: 0)
                        scrollButton(nextLabel, symbol: "chevron.forward",
                                     target: selected + 1, enabled: selected < lastStart)
                    }
                }
            }
        }
        .frame(height: targetSize)
        .padding(.horizontal, -PhoneBentoSpacing.panelInset)
    }

    private func scrollButton(_ title: LocalizedStringKey, symbol: String, target: Int, enabled: Bool) -> some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                leadingID = items[target].id
            }
        } label: {
            Label(title, systemImage: symbol)
                .labelStyle(.iconOnly)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(enabled ? 0.8 : 0.24))
                .padding(.horizontal, 8)
                .frame(width: targetSize, height: targetSize,
                       alignment: symbol == "chevron.backward" ? .leading : .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

// MARK: - Safe Double Field (fixes HIG decimal truncation & forced 0)
struct DoubleField: View {
    let placeholder: String
    @Binding var value: Double
    @State private var text: String = ""
    
    private let explicitZero: Double = 0.000000001

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(.decimalPad)
            .onAppear { syncFromValue() }
            .onChange(of: text) { newValue in
                processTextChange(newValue)
            }
            .onChange(of: value) { _ in
                syncFromValue()
            }
    }

    private func processTextChange(_ newValue: String) {
        let clean = newValue.replacingOccurrences(of: ",", with: ".")
        if let d = Double(clean) {
            let actualValue = (d == 0 && !clean.isEmpty) ? explicitZero : d
            if value != actualValue { value = actualValue }
        } else if newValue.isEmpty {
            if value != 0 { value = 0 }
        }
    }

    private func syncFromValue() {
        if value == 0 {
            // True unset 0
            if !text.isEmpty { text = "" }
            return
        }
        
        if value == explicitZero {
            // Already showing some form of 0?
            if let currentVal = Double(text.replacingOccurrences(of: ",", with: ".")), currentVal == 0 {
                return
            }
            text = "0"
            return
        }
        
        if let currentTextDouble = Double(text.replacingOccurrences(of: ",", with: ".")), currentTextDouble == value {
            return // avoid wiping user's formatting like decimal trail
        }
        
        let isInt = floor(value) == value
        text = isInt ? String(format: "%.0f", value) : String(value)
    }
}
import SwiftUI

struct LiquidGlassButtonContainer<MenuContent: View>: View {
    let title: String
    let onAdd: () -> Void
    @ViewBuilder let shareMenuContent: () -> MenuContent
    
    @State private var dragOffset: CGSize = .zero
    @State private var isPressing = false
    
    var body: some View {
        ZStack {
            // Liquid Glass Background
            Canvas { context, size in
                context.addFilter(.alphaThreshold(min: 0.5, color: Color(hex: "#223d5a")))
                context.addFilter(.blur(radius: 8))
                
                context.drawLayer { ctx in
                    if let blobs = context.resolveSymbol(id: "blobs") {
                        ctx.draw(blobs, at: CGPoint(x: size.width / 2, y: size.height / 2))
                    }
                }
            } symbols: {
                HStack(spacing: 12) {
                    ZStack {
                        Capsule()
                            .fill(Color.black)
                            .frame(width: isPressing ? 160 : 145, height: isPressing ? 46 : 36)
                            .offset(dragOffset)
                    }
                    .frame(width: 145, height: 36) // Fixed footprint to prevent shifting
                    
                    Circle()
                        .fill(Color.black)
                        .frame(width: 36, height: 36)
                }
                .tag("blobs")
            }
            .padding(-20)
            
            // Interactive UI Overlays
            HStack(spacing: 12) {
                // Main Expandable Button
                ZStack {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color(hex: "#A2A2A2"))
                        Text(title)
                            .font(.system(size: 12, weight: .heavy))
                            .tracking(1)
                            .foregroundStyle(Color(hex: "#A2A2A2"))
                    }
                    .frame(width: isPressing ? 160 : 145, height: isPressing ? 46 : 36)
                    .offset(dragOffset)
                }
                .frame(width: 145, height: 36) // Fixed footprint
                .contentShape(Capsule())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            withAnimation(.interactiveSpring(response: 0.3, dampingFraction: 0.7)) {
                                isPressing = true
                                dragOffset = value.translation
                            }
                        }
                        .onEnded { value in
                            withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) {
                                isPressing = false
                                dragOffset = .zero
                            }
                            if abs(value.translation.width) < 10 && abs(value.translation.height) < 10 {
                                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                                onAdd()
                            }
                        }
                )
                
                // Share Menu
                Menu {
                    shareMenuContent()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color(hex: "#A2A2A2"))
                        .frame(width: 36, height: 36)
                        .contentShape(Circle())
                }
            }
        }
        .frame(width: 145 + 12 + 36, height: 46)
    }
}


// MARK: - Pro Context Menu (Zero-Click Access)
struct ProContextMenuModifier: ViewModifier {
    let enabled: Bool
    let password: String?
    let loginId: String?
    let last4: String?
    var credentialRecordID: String?
    @Environment(AppState.self) private var appState
    @Environment(AuthViewModel.self) private var auth

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.contextMenu {
                if let password, !password.isEmpty, !SecurityService.isLockedValue(password) {
                    Button {
                        guard auth.isAuthenticated, let userID = auth.currentUser?.id else { return }
                        let value: String?
                        if let credentialRecordID { value = try? SearchCredentialAccess.resolve(recordID: credentialRecordID, appState: appState, userID: userID) }
                        else { value = password }
                        if let value { SearchCredentialAccess.copy(value); UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
                    } label: { Label("Copy Password", systemImage: "doc.on.doc") }
                }
                if let login = loginId, !login.isEmpty {
                    Button {
                        UIPasteboard.general.string = login
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    } label: {
                        Label("Copy Login ID", systemImage: "person.crop.circle")
                    }
                }
                if let l4 = last4, !l4.isEmpty {
                    Button {
                        UIPasteboard.general.string = l4
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    } label: {
                        Label("Copy Last 4", systemImage: "creditcard.fill")
                    }
                }
                
                if let loginId, !loginId.isEmpty {
                    ShareLink(item: "Login: \(loginId)") { Label("Share login", systemImage: "square.and.arrow.up") }
                }
            }
        } else {
            content
        }
    }
}

extension View {
    func proContextMenu(enabled: Bool = true, password: String? = nil, loginId: String? = nil, last4: String? = nil, credentialRecordID: String? = nil) -> some View {
        self.modifier(ProContextMenuModifier(enabled: enabled, password: password, loginId: loginId, last4: last4, credentialRecordID: credentialRecordID))
    }
}

// MARK: - Tier 2 Autofill Smart Components

struct SubscriptionAutofillBar: View {
    let typedName: String
    let currentCompanyId: UUID
    let onAutofill: (Subscription) -> Void
    @Environment(AppState.self) private var appState
    
    private var allSubscriptions: [Subscription] { appState.subscriptions }
    private var allCompanies: [Company] { appState.companies }
    
    var body: some View {
        if let match = findMatch() {
            let companyName = allCompanies.first(where: { $0.id == match.companyId })?.name ?? "Another Entity"
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onAutofill(match)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color.zifrGold)
                    Text("Autofill from \(companyName)")
                        .font(.system(size: 13, weight: .bold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.zifrGold.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.zifrGold.opacity(0.3), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
    }
    
    private func findMatch() -> Subscription? {
        let normalized = typedName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty && normalized.count > 2 else { return nil }
        return allSubscriptions.first { 
            $0.companyId != currentCompanyId && 
            $0.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == normalized 
        }
    }
}

struct InstitutionAutofillBar: View {
    let typedName: String
    let currentCompanyId: UUID
    let onAutofill: (Institution) -> Void
    @Environment(AppState.self) private var appState
    
    private var allInstitutions: [Institution] { appState.institutions }
    private var allCompanies: [Company] { appState.companies }
    
    var body: some View {
        if let match = findMatch() {
            let companyName = allCompanies.first(where: { $0.id == match.companyId })?.name ?? "Another Entity"
            Button {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                onAutofill(match)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(Color.zifrGold)
                    Text("Autofill from \(companyName)")
                        .font(.system(size: 13, weight: .bold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.zifrGold.opacity(0.15))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.zifrGold.opacity(0.3), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
    }
    
    private func findMatch() -> Institution? {
        let normalized = typedName.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty && normalized.count > 2 else { return nil }
        return allInstitutions.first { 
            $0.companyId != currentCompanyId && 
            $0.name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) == normalized 
        }
    }
}

struct ZifrAutocompleteField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var keyboardType: UIKeyboardType = .default
    var textContentType: UITextContentType? = nil
    var suggestions: [String] = []
    var usesV3Appearance = false
    
    @FocusState private var isFocused: Bool
    
    var filteredSuggestions: [String] {
        let counts = suggestions.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        let unique = counts.keys

        if text.isEmpty {
            return unique.sorted {
                if counts[$0] != counts[$1] { return counts[$0]! > counts[$1]! }
                return $0 < $1
            }
        }

        return unique
            .filter { $0.lowercased().contains(text.lowercased()) && $0 != text }
            .sorted {
                if counts[$0] != counts[$1] { return counts[$0]! > counts[$1]! }
                return $0 < $1
            }
    }
    
    private var entryField: some View {
        TextField(placeholder, text: $text)
            .keyboardType(keyboardType)
            .textContentType(textContentType)
            .textInputAutocapitalization(keyboardType == .URL || keyboardType == .emailAddress ? .never : .sentences)
            .autocorrectionDisabled()
            .focused($isFocused)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if usesV3Appearance {
                PhoneReviewField(label.isEmpty ? nil : LocalizedStringKey(label)) {
                    entryField.accessibilityLabel(Text(label))
                }
            } else {
                if !label.isEmpty {
                    Text(label)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .textCase(.uppercase)
                }

                entryField
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 44)
                    .background(Color(hex: "#2C2C2E"))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.06), lineWidth: 1))
            }
            
            if isFocused && !filteredSuggestions.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(filteredSuggestions.prefix(3)), id: \.self) { suggestion in
                        Button {
                            text = suggestion
                            isFocused = false
                        } label: {
                            HStack {
                                Text(suggestion)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(.white)
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(usesV3Appearance ? PhoneBentoStyle.panel : Color(hex: "#1a1a1a"))
                        }
                        .buttonStyle(.plain)
                        
                        if suggestion != filteredSuggestions.prefix(3).last {
                            Rectangle()
                                .fill(Color.white.opacity(0.05))
                                .frame(height: 1)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.1), lineWidth: 1))
                .padding(.top, 4)
            }
        }
    }
}

// MARK: - Premium UI Components

struct CustomSegmentedControl: View {
    let options: [String]
    @Binding var selection: String
    @Namespace private var animation
    
    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.self) { option in
                Button {
                    withAnimation(.easeInOut(duration: 0.25)) {
                        selection = option
                    }
                } label: {
                    Text(option)
                        .font(.system(size: 14, weight: selection == option ? .semibold : .medium))
                        .foregroundStyle(selection == option ? Color(hex: "#121212") : Color.white.opacity(0.65))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if selection == option {
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(Color.miloomGold)
                                    .matchedGeometryEffect(id: "SEGMENT", in: animation)
                            }
                        }
                        .padding(2)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(height: 36)
        .background(Color(hex: "#2C2C2E"))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

struct CompactPickerField: View {
    let title: String
    let options: [String]
    @Binding var selection: String
    var displayName: (String) -> String = { $0.capitalized }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.45))

            Menu {
                ForEach(options, id: \.self) { option in
                    Button {
                        selection = option
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    } label: {
                        if selection == option {
                            Label(displayName(option), systemImage: "checkmark")
                        } else {
                            Text(displayName(option))
                        }
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(displayName(selection))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.miloomGold)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(Color(hex: "#2C2C2E"))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(Color.white.opacity(0.06), lineWidth: 1)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title), \(displayName(selection))")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PremiumInputField: View {
    let label: String
    let placeholder: String
    @Binding var text: String
    var isSecure: Bool = false
    var keyboardType: UIKeyboardType = .default
    var textContentType: UITextContentType? = nil
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.45))
                .textCase(.uppercase)
            
            Group {
                if isSecure {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .keyboardType(keyboardType)
            .textContentType(textContentType)
            .textInputAutocapitalization(keyboardType == .URL || keyboardType == .emailAddress ? .never : .sentences)
            .font(.system(size: 14, weight: .regular))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color(hex: "#2C2C2E"))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.06), lineWidth: 1))
        }
    }
}

struct PremiumDoubleField: View {
    let label: String
    let placeholder: String
    let currency: String
    @Binding var value: Double
    
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.45))
                .textCase(.uppercase)
            
            HStack(spacing: 4) {
                Text(currency).foregroundStyle(Color.white.opacity(0.45))
                DoubleField(placeholder: placeholder, value: $value)
            }
            .font(.system(size: 14, weight: .regular))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .background(Color(hex: "#2C2C2E"))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.06), lineWidth: 1))
        }
    }
}

struct PremiumToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 16)
                    .fill(configuration.isOn ? Color(hex: "#30D158") : Color(hex: "#2C2C2E"))
                    .frame(width: 50, height: 30)
                    .shadow(color: configuration.isOn ? Color(hex: "#30D158").opacity(0.3) : .clear, radius: 4)
                
                Circle()
                    .fill(Color.white)
                    .frame(width: 26, height: 26)
                    .offset(x: configuration.isOn ? 10 : -10)
            }
            .animation(.easeInOut(duration: 0.25), value: configuration.isOn)
            .onTapGesture {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                configuration.isOn.toggle()
            }
        }
    }
}

struct PremiumButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeInOut(duration: 0.2), value: configuration.isPressed)
    }
}

struct MiloomPrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? Color(hex: "#121212") : Color.white.opacity(0.3))
            .background {
                if isEnabled {
                    Color(hex: "#C1AA78")
                } else {
                    Color.white.opacity(0.05)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeInOut(duration: 0.2), value: configuration.isPressed)
    }
}

struct MiloomSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isEnabled ? .white : Color.white.opacity(0.3))
            .background {
                if isEnabled {
                    Color(hex: "#166A4E")
                } else {
                    Color.white.opacity(0.05)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .scaleEffect(configuration.isPressed ? 0.97 : 1.0)
            .animation(.easeInOut(duration: 0.2), value: configuration.isPressed)
    }
}
struct PremiumRow<Left: View, Right: View>: View {
    let left: Left
    let right: Right
    
    init(@ViewBuilder left: () -> Left, @ViewBuilder right: () -> Right) {
        self.left = left()
        self.right = right()
    }
    
    var body: some View {
        HStack(spacing: 16) {
            left
                .frame(maxWidth: .infinity, alignment: .leading)
            right
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Expandable Dashboard Cards
struct ExpandableDashboardCard<CollapsedHeader: View, InnerRows: View, ActionButtons: View>: View {
    let isExpanded: Bool
    let onToggle: () -> Void
    @ViewBuilder let collapsedHeader: () -> CollapsedHeader
    @ViewBuilder let innerRows: () -> InnerRows
    @ViewBuilder let actionButtons: () -> ActionButtons
    
    var body: some View {
        VStack(spacing: 0) {
            Button(action: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onToggle()
            }) {
                collapsedHeader()
                    .padding(.vertical, 14)
                    .padding(.horizontal, 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(spacing: 0) {
                    VStack(spacing: 12) {
                        innerRows()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    
                    Divider().background(Color.white.opacity(0.06))
                    
                    HStack(spacing: 0) {
                        actionButtons()
                    }
                    .frame(height: 44)
                }
                .background(Color(hex: "#2C2C2E"))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                .padding(.top, 12)
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .background(Color(hex: "#1C1C1E"))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.06), lineWidth: 1))
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: isExpanded)
    }
}

// MARK: - Grouped Dashboard Cards
struct InstitutionDashboardCard<CollapsedHeader: View, AccountsContent: View>: View {
    let isExpanded: Bool
    let onToggle: () -> Void
    @ViewBuilder let collapsedHeader: () -> CollapsedHeader
    @ViewBuilder let accountsContent: () -> AccountsContent
    
    var body: some View {
        VStack(spacing: 0) {
            Button(action: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onToggle()
            }) {
                collapsedHeader()
                    .padding(.vertical, 10)
                    .padding(.horizontal, 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                VStack(spacing: 0) {
                    Divider().background(Color.white.opacity(0.1))
                    accountsContent()
                }
            }
        }
        .background(Color(hex: "#1C1C1E"))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.06), lineWidth: 1))
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: isExpanded)
    }
}

struct AccountNestedRow<CollapsedHeader: View, InnerRows: View, ActionButtons: View>: View {
    let isExpanded: Bool
    let onToggle: () -> Void
    var isLast: Bool = false
    @ViewBuilder let collapsedHeader: () -> CollapsedHeader
    @ViewBuilder let innerRows: () -> InnerRows
    @ViewBuilder let actionButtons: () -> ActionButtons
    
    var body: some View {
        VStack(spacing: 0) {
            Button(action: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                onToggle()
            }) {
                collapsedHeader()
                    .padding(.vertical, 12)
                    .padding(.horizontal, 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            
            if isExpanded {
                VStack(spacing: 0) {
                    VStack(spacing: 12) {
                        innerRows()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    
                    Divider().background(Color.white.opacity(0.06))
                    
                    HStack(spacing: 0) {
                        actionButtons()
                    }
                    .frame(height: 44)
                }
                .background(Color(hex: "#2C2C2E"))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.06), lineWidth: 1))
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            
            if !isLast {
                Divider().background(Color.white.opacity(0.06)).padding(.horizontal, 16)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: isExpanded)
    }
}

struct DashboardActionButton: View {
    let icon: String?
    let title: String
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon = icon {
                    Image(systemName: icon)
                }
                Text(title)
            }
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(Color(hex: "#227b5f"))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(PremiumButtonStyle())
    }
}

struct DashboardInnerRow: View {
    var icon: String? = nil
    let label: String
    let value: String
    var valueColor: Color = .white
    var trailingView: AnyView? = nil
    var copyValue: String? = nil
    
    @State private var isCopied = false
    
    var body: some View {
        HStack(spacing: 12) {
            if let icon = icon {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundStyle(Color(hex: "#227b5f").opacity(0.8))
                    .frame(width: 20)
            }
            
            Text(label)
                .font(.system(size: 12, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.6))
            
            Spacer()
            
            Text(value)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isCopied ? Color(hex: "#818cf8") : valueColor)
                .animation(.easeOut(duration: 0.15), value: isCopied)
            
            if let copyValue = copyValue {
                Button {
                    UIPasteboard.general.string = copyValue
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    
                    isCopied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                        isCopied = false
                    }
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11))
                        .foregroundStyle(isCopied ? Color(hex: "#818cf8") : Color.white.opacity(0.4))
                }
                .buttonStyle(.plain)
            } else if let trailingView = trailingView {
                trailingView
            }
        }
    }
}

// MARK: - Miloom Global List Components

struct MiloomListView<Content: View>: View {
    @ViewBuilder let content: Content
    
    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                content
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 100)
        }
        .background(Color.clear)
    }
}

// MARK: - Premium Header Background
struct AnimatedHeaderBackground: View {
    var body: some View {
        Color.zifrBG
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

struct MiloomListCard<Content: View>: View {
    @ViewBuilder let content: Content
    
    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .zifrCardBox(cornerRadius: 24)
    }
}

struct MiloomAccordion<Content: View>: View {
    let title: String
    let count: Int?
    let expanded: Bool
    let action: () -> Void
    @ViewBuilder let content: Content
    
    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Color.white.opacity(0.06))
                .frame(height: 1)
            
            Button(action: action) {
                HStack {
                    if let count = count {
                        Text("\(title) ")
                            .font(.system(size: 14, weight: .semibold))
                            .tracking(0.2)
                            .foregroundStyle(Color.white.opacity(0.5))
                        + Text("(\(count))")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.white.opacity(0.2))
                    } else {
                        Text(title)
                            .font(.system(size: 14, weight: .semibold))
                            .tracking(0.2)
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                    Spacer()
                    DisclosureStateChevron(isExpanded: expanded)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color(hex: "#227b5f"))
                }
                .padding(.horizontal, 24)
                .frame(height: 47)
                .contentShape(Rectangle())
            }
            .buttonStyle(PremiumButtonStyle())
            
            if expanded {
                content
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                    .clipped()
            }
        }
    }
}

// MARK: - Dynamic Glass Placeholder Card
struct DynamicGlassCard<Content: View>: View {
    var cornerRadius: CGFloat = 24
    var height: CGFloat = 215
    @ViewBuilder let content: () -> Content
    
    @State private var rotation: Double = 0
    
    var body: some View {
        ZStack {
            // Glass background (4% white tint)
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(Color.white.opacity(0.04))
            
            // Dynamic Glass Specular Highlight Bevel Stroke
            RoundedRectangle(cornerRadius: cornerRadius)
                .stroke(
                    AngularGradient(
                        stops: [
                            .init(color: Color.white.opacity(0.55), location: 0.0),
                            .init(color: Color.white.opacity(0.15), location: 0.22),
                            .init(color: Color.white.opacity(0.05), location: 0.45),
                            .init(color: Color.white.opacity(0.40), location: 0.68),
                            .init(color: Color.white.opacity(0.12), location: 0.88),
                            .init(color: Color.white.opacity(0.55), location: 1.0)
                        ],
                        center: .center,
                        angle: .degrees(rotation)
                    ),
                    lineWidth: 1.2
                )
            
            content()
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
        .onAppear {
            withAnimation(.linear(duration: 8.0).repeatForever(autoreverses: false)) {
                rotation = 360
            }
        }
    }
}
