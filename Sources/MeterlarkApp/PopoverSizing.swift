import AppKit
import QuartzCore
import SwiftUI

enum PopoverMotion {
    static let resizeDuration: TimeInterval = 0.24
    static let timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
    static let swiftUIResize = Animation.timingCurve(0.22, 1.0, 0.36, 1.0, duration: resizeDuration)

    /// Matches `Animation.timingCurve(0.22, 1.0, 0.36, 1.0, duration: resizeDuration)`.
    static func easedProgress(_ t: Double) -> Double {
        let clamped = min(1, max(0, t))
        if clamped == 0 || clamped == 1 { return clamped }
        let x1 = 0.22, y1 = 1.0, x2 = 0.36, y2 = 1.0
        var u = clamped
        for _ in 0..<8 {
            let inv = 1 - u
            let bx = 3 * inv * inv * u * x1 + 3 * inv * u * u * x2 + u * u * u
            let dbx = 3 * inv * inv * x1 + 6 * inv * u * (x2 - x1) + 3 * u * u * (1 - x2)
            if abs(bx - clamped) < 1e-6 || abs(dbx) < 1e-6 { break }
            u = min(1, max(0, u - (bx - clamped) / dbx))
        }
        let inv = 1 - u
        return 3 * inv * inv * u * y1 + 3 * inv * u * u * y2 + u * u * u
    }
}

/// Drives the popover root's concrete height in lockstep with `NSWindow.setFrame`.
/// Observed only by `PopoverAnimatedFrame` so chart and dashboard subtrees do not
/// re-evaluate on resize frames.
@MainActor
final class PopoverHeightDriver: ObservableObject {
    @Published var displayedHeight: Double?

    func setHeight(_ height: Double?) {
        if let height, let current = displayedHeight, abs(current - height) <= 0.01 {
            return
        }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            displayedHeight = height
        }
    }
}

struct PopoverContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// Reports the usable screen height to SwiftUI and keeps the hosting
/// window's content height equal to the popover's resolved height.
///
/// A `MenuBarExtra(.window)` window does not shrink when its SwiftUI root
/// gets shorter; it keeps the larger size and centers the root inside it,
/// leaving empty bands above and below the dashboard. Pass `windowHeight`
/// to resize that window directly. Pass `nil` when another owner sizes the
/// window, such as the dashboard layout preview.
struct RelativeTimeTimelineSchedule: TimelineSchedule {
    let referenceDate: Date

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> Entries {
        Entries(current: startDate, referenceDate: referenceDate, mode: mode)
    }

    struct Entries: Sequence, IteratorProtocol {
        var current: Date
        let referenceDate: Date
        let mode: TimelineScheduleMode
        private var emittedFirst = false

        mutating func next() -> Date? {
            if !emittedFirst {
                emittedFirst = true
                return current
            }
            let step: TimeInterval = (mode != .lowFrequency && abs(current.timeIntervalSince(referenceDate)) < 60)
                ? 1.0
                : 60.0
            current = current.addingTimeInterval(step)
            return current
        }
    }
}

struct PopoverWindowSizer: NSViewRepresentable {
    let windowHeight: Double?
    let heightDriver: PopoverHeightDriver?
    let onVisibilityChange: ((Bool) -> Void)?
    let onScreenHeightChange: (Double) -> Void

    init(
        windowHeight: Double?,
        heightDriver: PopoverHeightDriver? = nil,
        onVisibilityChange: ((Bool) -> Void)? = nil,
        onScreenHeightChange: @escaping (Double) -> Void
    ) {
        self.windowHeight = windowHeight
        self.heightDriver = heightDriver
        self.onVisibilityChange = onVisibilityChange
        self.onScreenHeightChange = onScreenHeightChange
    }

    func makeNSView(context: Context) -> SizerView {
        let view = SizerView()
        view.isHidden = true
        view.onScreenHeightChange = onScreenHeightChange
        view.onVisibilityChange = onVisibilityChange
        view.windowHeight = windowHeight
        view.heightDriver = heightDriver
        return view
    }

    func updateNSView(_ nsView: SizerView, context: Context) {
        nsView.onScreenHeightChange = onScreenHeightChange
        nsView.onVisibilityChange = onVisibilityChange
        nsView.windowHeight = windowHeight
        nsView.heightDriver = heightDriver
        if nsView.window?.isVisible == false {
            nsView.resetWindowFitTracking()
        }
        nsView.reportVisibility()
        nsView.reportHeight()
        nsView.scheduleWindowFit(animated: true)
    }

    final class SizerView: NSView {
        var onScreenHeightChange: ((Double) -> Void)?
        var onVisibilityChange: ((Bool) -> Void)?
        var windowHeight: Double?
        var heightDriver: PopoverHeightDriver?
        private var lastHeight: Double?
        private var lastReportedVisibility: Bool?
        private var hasFittedWindow = false
        private var lastFittedHeight: CGFloat?
        private var activeTargetHeight: CGFloat?
        private var animationTimer: Timer?
        private var animationStartTime: CFTimeInterval = 0
        private var animationStartHeight: CGFloat = 0
        private var animationTargetHeight: CGFloat = 0
        private var animationAnchoredMaxY: CGFloat = 0
        private var pendingAnimatedFit: Bool?

        private var isAnimatingFrame: Bool { animationTimer != nil }

        private func stopAnimation() {
            animationTimer?.invalidate()
            animationTimer = nil
        }

        func resetWindowFitTracking() {
            stopAnimation()
            hasFittedWindow = false
            activeTargetHeight = nil
            heightDriver?.setHeight(nil)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            stopAnimation()
            hasFittedWindow = false
            lastFittedHeight = nil
            activeTargetHeight = nil
            pendingAnimatedFit = nil
            guard let window else {
                heightDriver?.setHeight(nil)
                return
            }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(screenDidChange),
                name: NSWindow.didChangeScreenNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(screenDidChange),
                name: NSApplication.didChangeScreenParametersNotification,
                object: nil
            )
            // The menu bar window is reused across openings; fit it again
            // each time it is shown.
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowDidBecomeKey),
                name: NSWindow.didBecomeKeyNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowVisibilityDidChange),
                name: NSWindow.didChangeOcclusionStateNotification,
                object: window
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(windowWillClose),
                name: NSWindow.willCloseNotification,
                object: window
            )
            reportVisibility()
            reportHeight()
            scheduleWindowFit(animated: false)
        }

        @objc private func screenDidChange(_ notification: Notification) {
            reportHeight()
        }

        @objc private func windowVisibilityDidChange(_ notification: Notification) {
            reportVisibility()
        }

        @objc private func windowWillClose(_ notification: Notification) {
            reportVisibility(override: false)
        }

        @objc private func windowDidBecomeKey(_ notification: Notification) {
            reportVisibility(override: window?.isVisible)
            if hasFittedWindow, let window, let expected = lastFittedHeight {
                if isAnimatingFrame || abs(window.contentRect(forFrameRect: window.frame).height - expected) <= 0.5 {
                    return
                }
            }
            stopAnimation()
            hasFittedWindow = false
            scheduleWindowFit(animated: false)
        }

        func reportVisibility(override: Bool? = nil) {
            let visible = override ?? (window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false)
            guard visible != lastReportedVisibility else { return }
            lastReportedVisibility = visible
            DispatchQueue.main.async { [weak self] in self?.onVisibilityChange?(visible) }
        }

        func reportHeight() {
            guard let screen = window?.screen else { return }
            // visibleFrame excludes the menu bar and Dock. Leave a little room
            // for the popover's surrounding chrome at the screen edges.
            let height = Double(max(1, screen.visibleFrame.height - 16))
            guard height != lastHeight else { return }
            lastHeight = height
            DispatchQueue.main.async { [weak self] in self?.onScreenHeightChange?(height) }
        }

        /// Resizes outside the SwiftUI update pass, keeping the top edge
        /// pinned under the menu bar.
        func scheduleWindowFit(animated: Bool) {
            guard windowHeight != nil else { return }
            if let existing = pendingAnimatedFit {
                pendingAnimatedFit = existing && animated
                return
            }
            pendingAnimatedFit = animated
            DispatchQueue.main.async { [weak self] in
                guard let self, let animated = self.pendingAnimatedFit else { return }
                self.pendingAnimatedFit = nil
                self.fitWindow(animated: animated)
            }
        }

        private func applyFrame(height: CGFloat, maxY: CGFloat, in window: NSWindow) {
            heightDriver?.setHeight(Double(height))
            let content = window.contentRect(forFrameRect: window.frame)
            let targetContent = NSRect(
                x: content.minX,
                y: maxY - height,
                width: content.width,
                height: height
            )
            let targetFrame = window.frameRect(forContentRect: targetContent)
            window.setFrame(targetFrame, display: true)
        }

        private func fitWindow(animated: Bool) {
            guard let window, let windowHeight, windowHeight.isFinite, windowHeight > 0 else { return }
            let height = CGFloat(windowHeight)
            if isAnimatingFrame, let active = activeTargetHeight, abs(active - height) <= 0.5 {
                return
            }
            let content = window.contentRect(forFrameRect: window.frame)
            if !isAnimatingFrame, abs(content.height - height) <= 0.5 {
                hasFittedWindow = true
                lastFittedHeight = height
                activeTargetHeight = height
                heightDriver?.setHeight(Double(height))
                return
            }
            let shouldAnimate = animated
                && hasFittedWindow
                && window.isVisible
                && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let anchoredMaxY = isAnimatingFrame ? animationAnchoredMaxY : content.maxY
            activeTargetHeight = height
            lastFittedHeight = height
            hasFittedWindow = true

            if shouldAnimate {
                stopAnimation()
                animationStartTime = CACurrentMediaTime()
                animationStartHeight = content.height
                animationTargetHeight = height
                animationAnchoredMaxY = anchoredMaxY
                let timer = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.stepAnimation()
                    }
                }
                animationTimer = timer
                RunLoop.main.add(timer, forMode: .common)
            } else {
                stopAnimation()
                applyFrame(height: height, maxY: anchoredMaxY, in: window)
            }
        }

        private func stepAnimation() {
            guard let window else {
                stopAnimation()
                return
            }
            let elapsed = CACurrentMediaTime() - animationStartTime
            let progress = min(1.0, max(0.0, elapsed / PopoverMotion.resizeDuration))
            let eased = PopoverMotion.easedProgress(progress)
            let scale = max(1.0, window.backingScaleFactor)
            let rawHeight = animationStartHeight + (animationTargetHeight - animationStartHeight) * CGFloat(eased)
            let nextHeight = progress >= 1.0 ? animationTargetHeight : (rawHeight * scale).rounded() / scale
            applyFrame(height: nextHeight, maxY: animationAnchoredMaxY, in: window)
            if progress >= 1.0 {
                stopAnimation()
            }
        }

        deinit {
            animationTimer?.invalidate()
            NotificationCenter.default.removeObserver(self)
        }
    }
}
