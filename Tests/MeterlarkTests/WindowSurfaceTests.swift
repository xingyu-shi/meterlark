import AppKit
import SwiftUI
import XCTest
@testable import MeterlarkApp

@MainActor
final class WindowSurfaceTests: XCTestCase {
    func testHostedBackgroundRemovesBlurAfterSwitchingFromGlassToSolid() {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: AppSurfaceBackground(style: .glass))
        host.frame = NSRect(x: 0, y: 0, width: 120, height: 80)
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(descendants(of: host, matching: NSVisualEffectView.self).isEmpty)

        host.rootView = AppSurfaceBackground(style: .solid)
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(descendants(of: host, matching: NSVisualEffectView.self).isEmpty)
    }

    func testWindowSwitchesFromGlassBackToOpaqueSolid() {
        _ = NSApplication.shared
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 20, height: 20),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let bridge = WindowAppearanceBridge.AppearanceView(appearance: .light, surfaceStyle: .glass)
        window.contentView = bridge
        XCTAssertFalse(window.isOpaque)
        XCTAssertEqual(window.backgroundColor.alphaComponent, 0)

        bridge.preferredSurfaceStyle = .solid
        XCTAssertTrue(window.isOpaque)
        XCTAssertEqual(window.backgroundColor.alphaComponent, 1)

        bridge.preferredSurfaceStyle = .glass
        XCTAssertFalse(window.isOpaque)
        bridge.preferredAppAppearance = .dark
        bridge.preferredSurfaceStyle = .solid
        XCTAssertTrue(window.isOpaque)
        XCTAssertEqual(window.appearance?.name, .darkAqua)
        XCTAssertEqual(window.backgroundColor.alphaComponent, 1)
    }

    func testPopoverWindowSizerFitsExpansionAndCollapseKeepingTopEdge() throws {
        _ = NSApplication.shared
        // Stay inside the visible frame: AppKit moves windows that cross the
        // menu bar, and CI runners have small screens.
        let visible = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let frame = NSRect(x: visible.minX + 20, y: visible.minY, width: 390, height: visible.height)
        let fittedHeight = (frame.height / 2).rounded()
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        func content(height: CGFloat) -> some View {
            Color.clear
                .frame(width: 390, height: height)
                .background(PopoverWindowSizer(windowHeight: Double(height)) { _ in })
        }
        let host = NSHostingView(rootView: content(height: fittedHeight))
        // Like the MenuBarExtra host, the hosting view does not size the window.
        host.sizingOptions = []
        window.contentView = host
        window.setFrame(frame, display: false)
        window.orderFront(nil)
        defer { window.close() }

        func assertFits(_ height: CGFloat, line: UInt = #line) {
            host.layoutSubtreeIfNeeded()
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline, abs(window.frame.height - height) > 0.5 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            XCTAssertEqual(window.frame.height, height, accuracy: 0.5, line: line)
            XCTAssertEqual(window.frame.maxY, frame.maxY, accuracy: 0.5, line: line)
            XCTAssertEqual(window.frame.width, frame.width, accuracy: 0.5, line: line)
        }
        assertFits(fittedHeight)
        let expandedHeight = (frame.height * 0.75).rounded()
        host.rootView = content(height: expandedHeight)
        assertFits(expandedHeight)
        host.rootView = content(height: fittedHeight)
        assertFits(fittedHeight)
    }

    func testPopoverWindowSizerRetargetsRapidUpdatesKeepingTopEdge() throws {
        _ = NSApplication.shared
        let visible = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let frame = NSRect(x: visible.minX + 20, y: visible.minY, width: 390, height: visible.height)
        let fittedHeight = (frame.height * 0.45).rounded()
        let expandedHeight = (frame.height * 0.80).rounded()
        let midHeight = (frame.height * 0.62).rounded()
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        func content(height: CGFloat) -> some View {
            Color.clear
                .frame(width: 390, height: height)
                .background(PopoverWindowSizer(windowHeight: Double(height)) { _ in })
        }
        let host = NSHostingView(rootView: content(height: fittedHeight))
        host.sizingOptions = []
        window.contentView = host
        window.setFrame(frame, display: false)
        window.orderFront(nil)
        defer { window.close() }

        func waitUntilFitted(_ height: CGFloat, line: UInt = #line) {
            host.layoutSubtreeIfNeeded()
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline, abs(window.frame.height - height) > 0.5 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            XCTAssertEqual(window.frame.height, height, accuracy: 0.5, line: line)
            XCTAssertEqual(window.frame.maxY, frame.maxY, accuracy: 0.5, line: line)
            XCTAssertEqual(window.frame.width, frame.width, accuracy: 0.5, line: line)
        }

        waitUntilFitted(fittedHeight)
        // Retarget mid-flight without waiting for earlier animations to finish.
        host.rootView = content(height: expandedHeight)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        host.rootView = content(height: fittedHeight)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        host.rootView = content(height: midHeight)
        waitUntilFitted(midHeight)
    }

    func testPopoverHeightDriverKeepsScrollViewFullHeightAndTopAlignedInPopoverAndWindow() throws {
        _ = NSApplication.shared

        struct DrivenScrollContent: View {
            @ObservedObject var driver: PopoverHeightDriver
            let targetHeight: Double
            var attachSizer: Bool

            var body: some View {
                ScrollView(.vertical) {
                    VStack(spacing: 14) {
                        ForEach(0..<30, id: \.self) { index in
                            Text("Row \(index)")
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                        }
                    }
                    .padding(16)
                }
                .frame(width: 390, height: CGFloat(driver.displayedHeight ?? targetHeight), alignment: .top)
                .background {
                    if attachSizer {
                        PopoverWindowSizer(windowHeight: targetHeight, heightDriver: driver) { _ in }
                    }
                }
            }
        }

        // Part A: A concrete height prevents NSPopover / MenuBarExtra from collapsing
        // the hosted ScrollView down to ~320pt.
        let popoverDriver = PopoverHeightDriver()
        let anchor = NSWindow(
            contentRect: NSRect(x: 100, y: 800, width: 40, height: 40),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        anchor.isReleasedWhenClosed = false
        anchor.orderFront(nil)
        defer { anchor.close() }

        let popover = NSPopover()
        let vc = NSHostingController(rootView: DrivenScrollContent(
            driver: popoverDriver,
            targetHeight: 785,
            attachSizer: false
        ))
        popover.contentViewController = vc
        popover.show(relativeTo: anchor.contentView!.bounds, of: anchor.contentView!, preferredEdge: .minY)
        defer { popover.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        let popoverScroll = try XCTUnwrap(descendants(of: vc.view, matching: NSScrollView.self).first)
        XCTAssertEqual(popoverScroll.frame.height, 785, accuracy: 1.0)

        // Part B: Lockstep animation keeps driver.displayedHeight, NSWindow frame,
        // and ScrollView top edge aligned on every intermediate step and completion.
        let visible = try XCTUnwrap(NSScreen.main?.visibleFrame)
        let baseHeight = min(500, (visible.height * 0.55).rounded())
        let expandedHeight = min(700, (visible.height * 0.85).rounded())
        let frame = NSRect(x: visible.minX + 20, y: visible.maxY - baseHeight - 20, width: 390, height: baseHeight)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let driver = PopoverHeightDriver()
        let host = NSHostingView(rootView: DrivenScrollContent(
            driver: driver,
            targetHeight: Double(baseHeight),
            attachSizer: true
        ))
        host.sizingOptions = []
        window.contentView = host
        window.setFrame(frame, display: false)
        window.orderFront(nil)
        defer { window.close() }

        func verifyLockstepTransition(to target: CGFloat, line: UInt = #line) {
            host.rootView = DrivenScrollContent(
                driver: driver,
                targetHeight: Double(target),
                attachSizer: true
            )
            host.layoutSubtreeIfNeeded()
            let deadline = Date().addingTimeInterval(3)
            var observedIntermediate = false
            while Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.016))
                host.layoutSubtreeIfNeeded()
                let currentHeight = window.frame.height
                XCTAssertEqual(window.frame.maxY, frame.maxY, accuracy: 0.5, line: line)
                if let displayed = driver.displayedHeight {
                    XCTAssertEqual(displayed, Double(currentHeight), accuracy: 1.0, line: line)
                }
                if let scroll = descendants(of: host, matching: NSScrollView.self).first {
                    let scrollInWindow = scroll.convert(scroll.bounds, to: nil)
                    XCTAssertEqual(currentHeight - scrollInWindow.maxY, 0, accuracy: 1.0, line: line)
                }
                if abs(currentHeight - target) > 2.0 {
                    observedIntermediate = true
                } else if abs(currentHeight - target) <= 0.5 {
                    break
                }
            }
            XCTAssertEqual(window.frame.height, target, accuracy: 0.5, line: line)
            XCTAssertEqual(driver.displayedHeight ?? -1, Double(target), accuracy: 0.5, line: line)
            XCTAssertEqual(window.frame.maxY, frame.maxY, accuracy: 0.5, line: line)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                XCTAssertTrue(observedIntermediate, "Expected intermediate animation frames", line: line)
            }
        }

        // Initial settle.
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertEqual(driver.displayedHeight ?? -1, Double(baseHeight), accuracy: 0.5)

        verifyLockstepTransition(to: expandedHeight)
        verifyLockstepTransition(to: baseHeight)
    }

    private func descendants<T: NSView>(of view: NSView, matching type: T.Type) -> [T] {
        view.subviews.flatMap { child in
            (child as? T).map { [$0] } ?? []
        } + view.subviews.flatMap { descendants(of: $0, matching: type) }
    }
}
