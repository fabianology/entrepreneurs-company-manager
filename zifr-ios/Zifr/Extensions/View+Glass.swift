import SwiftUI

extension EnvironmentValues {
    @Entry var usesDarkDuoControls = false
}

@available(iOS 26.0, *)
private struct MiloomControlGlass<Surface: Shape>: ViewModifier {
    @Environment(\.usesDarkDuoControls) private var darkensGlass
    let material: Glass
    let shape: Surface
    let duoTintOpacity: Double

    func body(content: Content) -> some View {
        if darkensGlass {
            content.background {
                // Composite the black layer over neutral glass at a fixed opacity.
                shape.fill(.black.opacity(duoTintOpacity))
                    .glassEffect(.clear.interactive(), in: shape)
            }
        } else {
            content.glassEffect(material, in: shape)
        }
    }
}

@available(iOS 26.0, *)
extension View {
    func miloomControlGlass<Surface: Shape>(_ material: Glass, in shape: Surface,
                                            duoTintOpacity: Double = 0.50) -> some View {
        modifier(MiloomControlGlass(material: material, shape: shape, duoTintOpacity: duoTintOpacity))
    }
}

struct MiloomFooterButton<Label: View, LegacyLabel: View>: View {
    @Environment(MiloomDuoLayoutState.self) private var duoLayout
    let borderShape: ButtonBorderShape
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @ViewBuilder let legacyLabel: () -> LegacyLabel

    var body: some View {
        if #available(iOS 26.0, *), duoLayout.isDuoDevice {
            Button(action: action) {
                let isCircular = borderShape == .circle
                label()
                    .font(.system(size: 17, weight: .medium))
                    .padding(.horizontal, isCircular ? 0 : 18)
                    .frame(width: isCircular ? 50 : nil, height: 50)
                    .contentShape(Capsule())
                    .miloomControlGlass(.clear.interactive(), in: Capsule())
            }
            .buttonStyle(.plain)
        } else if #available(iOS 26.0, *), duoLayout.usesPhoneAndPadGlassNavigation {
            Button(action: action, label: label)
                .buttonStyle(.glass(.clear.tint(Color.zifrBG.opacity(0.45))))
                .buttonBorderShape(borderShape)
                .controlSize(.large)
        } else {
            Button(action: action, label: legacyLabel)
                .buttonStyle(.plain)
        }
    }
}

extension EnvironmentValues {
    @Entry var duoFloatingFooterHeight: CGFloat = 0
}

extension View {
    /// Reserve scroll travel for the controls while keeping the viewport full height.
    @ViewBuilder
    func floatingFooterOnDuo<Footer: View>(_ isDuo: Bool, spacing: CGFloat? = nil,
                                           @ViewBuilder footer: () -> Footer) -> some View {
        if isDuo {
            modifier(DuoFloatingFooter(footer: footer()))
        } else {
            safeAreaInset(edge: .bottom, spacing: spacing, content: footer)
        }
    }
}

private struct DuoFloatingFooter<Footer: View>: ViewModifier {
    @Environment(\.duoFloatingFooterHeight) private var outerHeight
    @State private var height: CGFloat = 0
    let footer: Footer

    func body(content: Content) -> some View {
        content
            .environment(\.duoFloatingFooterHeight, outerHeight + height)
            .contentMargins(.bottom, outerHeight + height, for: .scrollContent)
            .overlay(alignment: .bottom) {
                footer
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                    .padding(.bottom, outerHeight)
            }
    }
}

// MARK: - Glass Card Modifier
struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 24
    var padding: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Color(hex: "#1C1C1E"))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius)
                            .stroke(Color.white.opacity(0.05), lineWidth: 1)
                    )
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
    }
}

// MARK: - Liquid Glass Modifier (native HIG material)
struct LiquidGlassModifier: ViewModifier {
    var cornerRadius: CGFloat = 24

    func body(content: Content) -> some View {
        content
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(.white.opacity(0.2), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.15), radius: 12, x: 0, y: 4)
    }
}

// MARK: - Zifr Card Box Modifier (Signature zifrTabBarFill + Gold Linear Gradient Stroke)
struct ZifrCardBoxModifier: ViewModifier {
    var cornerRadius: CGFloat = 24

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color.zifrTabBarFill.opacity(0.70))
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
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
            .shadow(color: Color.black.opacity(0.4), radius: 6, x: 0, y: 3)
    }
}


// MARK: - Premium Dark Bar Modifier (70% Opacity Black)
struct PremiumDarkBarModifier: ViewModifier {
    var cornerRadius: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Color.black.opacity(0.70))
            )
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius))
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(Color.white.opacity(0.1), lineWidth: 1)
            )
    }
}

// MARK: - Miloom Report Stroke Modifier
struct MiloomReportStrokeModifier: ViewModifier {
    var cornerRadius: CGFloat = 12
    @State private var rotation: Double = 0.0

    func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius)
                    .stroke(
                        AngularGradient(
                            gradient: Gradient(colors: [
                                Color(hex: "#4f609a"), // Miloom Primary Start
                                Color(hex: "#f2ac5b"), // Miloom Primary End
                                Color(hex: "#15566a"), // Miloom Secondary Start
                                Color(hex: "#00544e"), // Miloom Secondary End
                                Color(hex: "#4f609a")  // Seamless loop point
                            ]),
                            center: .center,
                            angle: .degrees(rotation)
                        ),
                        lineWidth: 1.2
                    )
            )
            .onAppear {
                withAnimation(.linear(duration: 6.0).repeatForever(autoreverses: false)) {
                    rotation = 360.0
                }
            }
    }
}


// MARK: - CiFr Modal Field style
struct CifrFieldModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.black.opacity(0.4))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.05), lineWidth: 1))
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 24) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius))
    }

    func liquidGlass(cornerRadius: CGFloat = 24) -> some View {
        modifier(LiquidGlassModifier(cornerRadius: cornerRadius))
    }

    func zifrCardBox(cornerRadius: CGFloat = 24) -> some View {
        modifier(ZifrCardBoxModifier(cornerRadius: cornerRadius))
    }


    func premiumDarkBar(cornerRadius: CGFloat = 12) -> some View {
        modifier(PremiumDarkBarModifier(cornerRadius: cornerRadius))
    }

    func miloomReportStroke(cornerRadius: CGFloat = 12) -> some View {
        modifier(MiloomReportStrokeModifier(cornerRadius: cornerRadius))
    }


    func cifrField() -> some View {
        modifier(CifrFieldModifier())
    }

    func zifrLabel() -> some View {
        self
            .font(.system(size: 9, weight: .black))
            .textCase(.uppercase)
            .tracking(1.5)
            .foregroundStyle(Color.white.opacity(0.35))
    }

    func hapticFeedback(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) -> some View {
        self.onTapGesture {
            UIImpactFeedbackGenerator(style: style).impactOccurred()
        }
    }
}



// MARK: - Zifr Plus Circle Component (Tab Bar style & color)
struct ZifrPlusCircle: View {
    var size: CGFloat = 44
    var iconSize: CGFloat = 18

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.zifrTabBarFill.opacity(0.70))
                .overlay(
                    Circle()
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
                .shadow(color: Color.black.opacity(0.4), radius: 6, x: 0, y: 3)

            Image(systemName: "plus")
                .font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.85))
        }
        .frame(width: size, height: size)
    }
}
