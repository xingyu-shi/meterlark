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

    private func descendants<T: NSView>(of view: NSView, matching type: T.Type) -> [T] {
        view.subviews.flatMap { child in
            (child as? T).map { [$0] } ?? []
        } + view.subviews.flatMap { descendants(of: $0, matching: type) }
    }
}
