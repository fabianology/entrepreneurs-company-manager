import SwiftUI

/// One shared indicator for report preparation and refresh. The surrounding control supplies its label.
struct ReportLoadingArtwork: View {
    var width: CGFloat = 108
    var active = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var start = Date()

    var body: some View {
        Group {
            if reduceMotion || !active || scenePhase != .active {
                ReportLoadingReel(beat: Double(ReportLoadingMark.miloom.rawValue), width: width)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 60)) { clock in
                    // Start with Financial already visible, even for a very short fetch.
                    let beat = max(0, clock.date.timeIntervalSince(start)) / 0.95
                    ReportLoadingReel(beat: beat, width: width)
                }
            }
        }
        .frame(width: width, height: width * 0.64)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private enum ReportLoadingMark: Int, CaseIterable {
    case financial, services, documents, miloom

    @ViewBuilder
    var image: some View {
        switch self {
        case .financial: Image(systemName: EntityHomeTab.financial.icon).resizable()
        case .services: Image(systemName: EntityHomeTab.subscriptions.icon).resizable()
        case .documents: Image(systemName: "doc.text").resizable()
        case .miloom: Image("miloom_emblem").renderingMode(.original).resizable()
        }
    }
}

private struct ReportLoadingReel: View {
    let beat: Double
    let width: CGFloat

    // Move one detent up, overshoot by a few points, then settle back into the notch.
    private func advance(at phase: Double) -> Double {
        func ease(_ fraction: Double) -> Double {
            let t = min(max(fraction, 0), 1)
            return t * t * (3 - 2 * t)
        }
        return 1.055 * ease((phase - 0.46) / 0.38) - 0.055 * ease((phase - 0.84) / 0.16)
    }

    var body: some View {
        let marks = ReportLoadingMark.allCases
        let index = Int(beat) % marks.count
        let phase = beat - floor(beat)
        let advance = advance(at: phase)
        let pitch = width * 0.66
        let trailingOffset = pitch * (advance - self.advance(at: phase - 0.026))

        ZStack {
            slot(marks[index], distance: -advance, pitch: pitch, trail: trailingOffset)
            if advance > 0 {
                slot(marks[(index + 1) % marks.count], distance: 1 - advance, pitch: pitch, trail: trailingOffset)
            }
        }
        .frame(width: width, height: width * 0.64)
        .clipped()
    }

    private func slot(_ mark: ReportLoadingMark, distance: Double, pitch: CGFloat, trail: CGFloat) -> some View {
        let edge = min(abs(distance), 1)
        let softness = abs(trail) * 0.25
        let glyph = mark.image
            .scaledToFit()
            .frame(height: width * (mark == .miloom ? 0.34 : 0.36))
            .foregroundStyle(LinearGradient(colors: [Color(red: 0.30, green: 0.67, blue: 0.64),
                                                       Color(red: 0.09, green: 0.43, blue: 0.46)],
                                            startPoint: .topLeading, endPoint: .bottomTrailing))
        return ZStack {
            if abs(trail) > 0.25 {
                glyph.blur(radius: softness).opacity(0.24).offset(y: trail)
            }
            glyph.blur(radius: softness * 0.48)
        }
        .scaleEffect(x: 1, y: 1 - 0.32 * edge * edge)
        .opacity(1 - 0.58 * edge * edge)
        .offset(y: distance * pitch)
    }
}

#if canImport(UIKit)
import UIKit

@MainActor
private func installLoadingArtwork(in control: UIRefreshControl, moving: Bool) -> UIView {
    let graphic = UIHostingConfiguration {
        ReportLoadingArtwork(width: 56, active: moving)
    }.margins(.all, 0).makeContentView()
    graphic.backgroundColor = .clear
    graphic.isUserInteractionEnabled = false
    graphic.accessibilityElementsHidden = true
    graphic.translatesAutoresizingMaskIntoConstraints = false
    control.addSubview(graphic)
    NSLayoutConstraint.activate([
        graphic.centerXAnchor.constraint(equalTo: control.centerXAnchor),
        graphic.centerYAnchor.constraint(equalTo: control.centerYAnchor),
        graphic.widthAnchor.constraint(equalToConstant: 56),
        graphic.heightAnchor.constraint(equalToConstant: 36)
    ])
    return graphic
}

/// Keeps the native pull threshold, haptic and release behavior, with the same loading
/// artwork that appears during the initial fetch.
struct CashFlowPullToRefresh: UIViewRepresentable {
    var sync: @MainActor () async -> Void

    func makeUIView(context: Context) -> Anchor {
        let anchor = Anchor()
        anchor.isUserInteractionEnabled = false
        return anchor
    }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.sync = sync
        anchor.attach()
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) {
        anchor.detach()
    }

    final class Anchor: UIView {
        var sync: (@MainActor () async -> Void)?
        private weak var scroll: UIScrollView?
        private var refreshObservation: NSKeyValueObservation?
        private var previousVerticalBounce = false
        private let control = UIRefreshControl()
        private var artwork: UIView?
        private var task: Task<Void, Never>?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                detach()
            } else {
                // SwiftUI configures the scroll view during the same layout pass.
                DispatchQueue.main.async { [weak self] in self?.attach() }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            // A SwiftUI scroll view may finish configuring itself after window attachment.
            if let scroll, scroll.refreshControl === control { return }
            DispatchQueue.main.async { [weak self] in self?.attach() }
        }

        func attach() {
            guard window != nil else { return }
            if let scroll, scroll.refreshControl === control { return }
            var ancestor = superview
            while let view = ancestor {
                if let list = view as? UIScrollView {
                    guard list.refreshControl == nil else { return }
                    if scroll !== list {
                        scroll = list
                        previousVerticalBounce = list.alwaysBounceVertical
                        control.tintColor = .clear
                        control.accessibilityLabel = "Refresh transactions"
                        control.addTarget(self, action: #selector(refresh), for: .valueChanged)
                        // SwiftUI can clear the native refresh control when it updates its scroll view.
                        refreshObservation = list.observe(\.refreshControl) { [weak self, weak list] _, _ in
                            Task { @MainActor in
                                guard let self, let list, self.scroll === list,
                                      list.refreshControl == nil else { return }
                                self.attach()
                            }
                        }
                    }
                    list.alwaysBounceVertical = true
                    list.refreshControl = control
                    if artwork == nil { showArtwork(moving: false) }
                    return
                }
                ancestor = view.superview
            }
        }

        func detach() {
            refreshObservation?.invalidate()
            refreshObservation = nil
            control.removeTarget(self, action: #selector(refresh), for: .valueChanged)
            if let scroll, scroll.refreshControl === control {
                control.endRefreshing()
                scroll.refreshControl = nil
                scroll.alwaysBounceVertical = previousVerticalBounce
            }
            artwork?.removeFromSuperview()
            artwork = nil
            scroll = nil
        }

        private func showArtwork(moving: Bool) {
            artwork?.removeFromSuperview()
            artwork = installLoadingArtwork(in: control, moving: moving)
        }

        @objc private func refresh() {
            guard task == nil else { return }
            showArtwork(moving: true)
            task = Task {
                await sync?()
                control.endRefreshing()
                if scroll != nil { showArtwork(moving: false) }
                task = nil
            }
        }
    }
}
#endif

/// Uses the report reel at status-message size or inside a button without changing its hit target.
struct MiloomLoadingIndicator: View {
    private let title: LocalizedStringKey?

    init(_ title: LocalizedStringKey? = nil) { self.title = title }

    var body: some View {
        if let title {
            VStack(spacing: 6) {
                ReportLoadingArtwork()
                Text(title)
            }
            .accessibilityElement(children: .combine)
        } else {
            ReportLoadingArtwork(width: 36)
                .accessibilityRepresentation { Text("Loading") }
        }
    }
}

extension View {
    func miloomRefreshable(action: @escaping @Sendable () async -> Void) -> some View {
        modifier(MiloomRefreshModifier(action: action))
    }
}

private struct MiloomRefreshModifier: ViewModifier {
    let action: @Sendable () async -> Void
    @State private var refreshing = false

    func body(content: Content) -> some View {
        content
            .refreshable {
                refreshing = true
                defer { refreshing = false }
                await action()
            }
            .background { NativeRefreshArtwork(moving: refreshing).allowsHitTesting(false) }
    }
}

/// Decorate the existing refresh control. SwiftUI still owns the gesture, action and completion.
private struct NativeRefreshArtwork: UIViewRepresentable {
    let moving: Bool

    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ marker: Marker, context: Context) {
        marker.moving = moving
        marker.scheduleUpdate()
    }

    static func dismantleUIView(_ marker: Marker, coordinator: ()) { marker.detach() }

    final class Marker: UIView {
        var moving = false
        private weak var control: UIRefreshControl?
        private var previousTint: UIColor?
        private var artwork: UIView?
        private var animated: Bool?
        private var scheduled = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { detach() } else { scheduleUpdate() }
        }
        override func layoutSubviews() {
            super.layoutSubviews()
            scheduleUpdate()
        }

        func scheduleUpdate() {
            guard window != nil, !scheduled else { return }
            scheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                scheduled = false
                updateArtwork()
            }
        }

        private func updateArtwork() {
            guard let window, !bounds.isEmpty else { return }
            if control?.window !== window || control == nil {
                // A SwiftUI background is a sibling of the list or scroll view. Look
                // in its nearest container and match its viewport to avoid adjacent panes.
                let center = convert(CGPoint(x: bounds.midX, y: bounds.midY), to: window)
                func find(in view: UIView) -> UIRefreshControl? {
                    guard !view.isHidden, view.alpha > 0,
                          view.bounds.contains(view.convert(center, from: window)) else { return nil }
                    if let scroll = view as? UIScrollView, let refresh = scroll.refreshControl { return refresh }
                    for child in view.subviews.reversed() {
                        if let refresh = find(in: child) { return refresh }
                    }
                    return nil
                }
                var ancestor = superview
                while let container = ancestor, container !== window {
                    if let found = find(in: container) {
                        detach()
                        control = found
                        previousTint = found.tintColor
                        break
                    }
                    ancestor = container.superview
                }
            }
            guard let control, animated != moving else { return }
            artwork?.removeFromSuperview()
            control.tintColor = .clear
            artwork = installLoadingArtwork(in: control, moving: moving)
            animated = moving
        }

        func detach() {
            control?.tintColor = previousTint
            artwork?.removeFromSuperview()
            artwork = nil
            control = nil
            animated = nil
        }
    }
}
