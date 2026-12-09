import SwiftUI

// MARK: - Custom Swipe to Delete for ScrollView
struct ZifrSwipeToDeleteModifier: ViewModifier {
    let action: () -> Void
    @State private var offset: CGFloat = 0
    
    func body(content: Content) -> some View {
        ZStack(alignment: .trailing) {
            Color.red
                .overlay(alignment: .trailing) {
                    Image(systemName: "trash")
                        .foregroundColor(.white)
                        .padding(.trailing, 20)
                }
            
            content
                .background(Color(hex: "#2C2C2E"))
                .offset(x: offset)
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            if value.translation.width < 0 {
                                offset = value.translation.width
                            }
                        }
                        .onEnded { value in
                            withAnimation(.spring()) {
                                if value.translation.width < -80 {
                                    action()
                                    offset = 0
                                } else {
                                    offset = 0
                                }
                            }
                        }
                )
        }
        .clipped()
    }
}

// MARK: - Custom Swipe Actions for ScrollView
struct ZifrSwipeActionsModifier: ViewModifier {
    let onEdit: () -> Void
    let onDelete: () -> Void
    @State private var offset: CGFloat = 0
    
    func body(content: Content) -> some View {
        ZStack {
            // Edit Background (Leading)
            Color.blue
                .overlay(alignment: .leading) {
                    Image(systemName: "pencil")
                        .foregroundColor(.white)
                        .padding(.leading, 20)
                }
                .opacity(offset > 0 ? 1 : 0)
            
            // Delete Background (Trailing)
            Color.red
                .overlay(alignment: .trailing) {
                    Image(systemName: "trash")
                        .foregroundColor(.white)
                        .padding(.trailing, 20)
                }
                .opacity(offset < 0 ? 1 : 0)
            
            content
                .background(Color(hex: "#2C2C2E"))
                .offset(x: offset)
                .gesture(
                    DragGesture()
                        .onChanged { value in
                            offset = value.translation.width
                        }
                        .onEnded { value in
                            withAnimation(.spring()) {
                                if value.translation.width < -80 {
                                    onDelete()
                                    offset = 0
                                } else if value.translation.width > 80 {
                                    onEdit()
                                    offset = 0
                                } else {
                                    offset = 0
                                }
                            }
                        }
                )
        }
        .clipped()
    }
}

extension View {
    /// Apply to the whole section so only the outermost row corners are rounded.
    func phoneSwipeActionPanel() -> some View {
        clipShape(RoundedRectangle(cornerRadius: PhoneBentoStyle.panelRadius))
            .background { PhoneReportSectionGlass() }
    }
}

/// Square action edges and the black halftone used by standard iPhone swipe rows.
struct PhoneSwipeActionSurface: View {
    static let actionWidth: CGFloat = 104
    static let deleteFill = Color(hex: "#7A2E2E")
    let fill: Color
    let mirrored: Bool
    let revealWidth: CGFloat

    var body: some View {
        Rectangle().fill(fill)
            .overlay(alignment: mirrored ? .trailing : .leading) {
                trail.frame(width: revealWidth)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var trail: some View {
        Canvas { context, size in
            let pitch: CGFloat = 4
            let fadeLength: CGFloat = 42
            var dots = Path()
            for row in 0..<Int(ceil(size.height / pitch)) {
                let y = (CGFloat(row) + 0.5) * pitch
                let stagger = row.isMultiple(of: 2) ? pitch / 4 : 3 * pitch / 4
                for x in stride(from: stagger, to: size.width, by: pitch) {
                    let intensity = max(0, 1 - (size.width - x) / fadeLength)
                    guard intensity > 0 else { continue }
                    let radius = 1.5 * intensity
                    let center = mirrored ? size.width - x : x
                    dots.addEllipse(in: CGRect(x: center - radius, y: y - radius,
                                               width: radius * 2, height: radius * 2))
                }
            }
            context.fill(dots, with: .color(.black))
        }
    }
}

struct PhoneSwipeActionLabel: View {
    let title: String
    let symbol: String
    let ink: Color
    let width: CGFloat

    var body: some View {
        VStack(spacing: 5) {
            Image(systemName: symbol).font(.system(size: 17, weight: .bold))
            Text(title.uppercased()).font(.system(size: 9, weight: .black)).tracking(0.8)
        }
        .foregroundStyle(ink)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
    }
}

// MARK: - Message Swipe Actions (Unread / Delete)
struct ZifrMessageSwipeModifier: ViewModifier {
    let onReadToggle: () -> Void
    let onDelete: () -> Void
    let isRead: Bool
    var markReadOnly = false
    var phoneInboxStyle = false

    private var canSwipeToRead: Bool { !markReadOnly || !isRead }
    private var readActionTitle: String {
        if phoneInboxStyle { return "Mark read" }
        return isRead ? "Unread" : "Read"
    }
    @State private var offset: CGFloat = 0
    @GestureState private var dragOffset: CGFloat = 0

    private let actionWidth = PhoneSwipeActionSurface.actionWidth
    private let revealThreshold: CGFloat = 52
    private let fullSwipeThreshold: CGFloat = 220
    private let fullSwipeExitOffset: CGFloat = 420
    
    func body(content: Content) -> some View {
        let rawOffset = offset + dragOffset
        let visibleOffset = rawOffset < -actionWidth
            ? max(-fullSwipeExitOffset, rawOffset)
            : min(canSwipeToRead ? actionWidth : 0, max(-actionWidth, rawOffset))

        return ZStack {
            Color.clear
                .overlay(alignment: .leading) {
                    actionSurface(isDelete: false, width: max(0, visibleOffset))
                }
                .overlay(alignment: .trailing) {
                    actionSurface(isDelete: true, width: max(0, -visibleOffset))
                }
                .allowsHitTesting(false)

            if markReadOnly {
                content
                    .background {
                        if phoneInboxStyle && visibleOffset != 0 {
                            Rectangle().fill(PhoneBentoStyle.panel)
                        }
                    }
                    .offset(x: visibleOffset)
                    .simultaneousGesture(swipe)
            } else {
                content
                    .offset(x: visibleOffset)
                    .gesture(swipe)
            }
        }
        .overlay(alignment: .leading) {
            if visibleOffset > 0 {
                Button {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        offset = 0
                    }
                    onReadToggle()
                } label: {
                    PhoneSwipeActionLabel(title: readActionTitle,
                                         symbol: isRead ? "envelope.badge" : "envelope.open",
                                         ink: .white, width: actionWidth)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(readActionTitle))
                .mask(alignment: .leading) { Rectangle().frame(width: visibleOffset) }
                .allowsHitTesting(visibleOffset >= actionWidth - 1)
                .accessibilityHidden(visibleOffset < actionWidth - 1)
            }
        }
        .overlay(alignment: .trailing) {
            if visibleOffset < 0 {
                Button {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        offset = 0
                    }
                    onDelete()
                } label: {
                    PhoneSwipeActionLabel(title: "Delete", symbol: "trash.fill", ink: .white, width: actionWidth)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete")
                .mask(alignment: .trailing) { Rectangle().frame(width: -visibleOffset) }
                .allowsHitTesting(visibleOffset <= -actionWidth + 1)
                .accessibilityHidden(visibleOffset > -actionWidth + 1)
            }
        }
        .clipShape(.rect(cornerRadius: markReadOnly ? 0 : 24))
        .onChange(of: isRead) { _, read in
            if markReadOnly && read && offset > 0 { offset = 0 }
        }
    }

    @ViewBuilder
    private func actionSurface(isDelete: Bool, width: CGFloat) -> some View {
        if phoneInboxStyle {
            PhoneSwipeActionSurface(fill: isDelete ? PhoneSwipeActionSurface.deleteFill : PhoneBentoStyle.activeReportTile,
                                   mirrored: isDelete, revealWidth: width)
                .frame(width: width)
        } else {
            (isDelete ? PhoneSwipeActionSurface.deleteFill : Color(hex: "#315B50")).frame(width: width)
        }
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: markReadOnly ? 22 : 10)
            .updating($dragOffset) { value, state, _ in
                guard isHorizontal(value) else { return }
                state = value.translation.width
            }
            .onEnded { value in
                guard isHorizontal(value) else { return }
                let projectedOffset = offset + value.predictedEndTranslation.width
                let completedOffset = offset + value.translation.width

                if completedOffset <= -fullSwipeThreshold {
                    UINotificationFeedbackGenerator().notificationOccurred(.warning)
                    if markReadOnly {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { offset = 0 }
                        onDelete()
                    } else {
                        withAnimation(.easeIn(duration: 0.16)) { offset = -fullSwipeExitOffset }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { onDelete() }
                    }
                    return
                }

                if markReadOnly && canSwipeToRead && completedOffset >= fullSwipeThreshold {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { offset = 0 }
                    onReadToggle()
                    return
                }

                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    if offset < 0 {
                        offset = value.translation.width > revealThreshold / 2 ? 0 : -actionWidth
                    } else if offset > 0 {
                        offset = value.translation.width < -revealThreshold / 2 ? 0 : actionWidth
                    } else if projectedOffset < -revealThreshold {
                        offset = -actionWidth
                    } else if canSwipeToRead && projectedOffset > revealThreshold {
                        offset = actionWidth
                    } else {
                        offset = 0
                    }
                }
            }
    }

    private func isHorizontal(_ value: DragGesture.Value) -> Bool {
        !markReadOnly || abs(value.translation.width) > abs(value.translation.height) * 1.3
    }

}
