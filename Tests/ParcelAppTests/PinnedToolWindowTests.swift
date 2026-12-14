import AppKit
import ParcelCore
import XCTest
@testable import ParcelApp

final class PinnedToolWindowTests: XCTestCase {
  func testResizeBandCoversEightDirectionsWithoutCapturingTheInterior() {
    let bounds = CGRect(x: 0, y: 0, width: 340, height: 246)
    let targets: [(CGPoint, PinnedToolResizeEdge)] = [
      (CGPoint(x: 8, y: 123), .left), (CGPoint(x: 332, y: 123), .right),
      (CGPoint(x: 170, y: 8), .bottom), (CGPoint(x: 170, y: 238), .top),
      (CGPoint(x: 8, y: 8), .bottomLeft), (CGPoint(x: 332, y: 8), .bottomRight),
      (CGPoint(x: 8, y: 238), .topLeft), (CGPoint(x: 332, y: 238), .topRight),
    ]
    for (point, edge) in targets {
      XCTAssertEqual(PinnedToolResizeEdge.hit(at: point, in: bounds), edge)
    }
    XCTAssertEqual(PinnedToolResizeEdge.hit(at: CGPoint(x: 326, y: 14), in: bounds), .bottomRight)
    XCTAssertEqual(PinnedToolResizeEdge.hit(at: CGPoint(x: 326, y: 8), in: bounds), .bottomRight)
    XCTAssertEqual(PinnedToolResizeEdge.hit(at: CGPoint(x: 332, y: 14), in: bounds), .bottomRight)
    XCTAssertNil(PinnedToolResizeEdge.hit(at: CGPoint(x: 12, y: 234), in: bounds))
    XCTAssertNil(PinnedToolResizeEdge.hit(at: CGPoint(x: 170, y: 123), in: bounds))
    XCTAssertNil(PinnedToolResizeEdge.hit(at: CGPoint(x: -1, y: 123), in: bounds))
  }

  func testResizeKeepsTheOppositeCornerFixedAtMinimumSize() {
    let initial = CGRect(x: 100, y: 150, width: 340, height: 246)
    let minimum = CGSize(width: 220, height: 140)
    let maximum = CGSize(width: 1000, height: 1000)
    let shrunk = PinnedToolResizeEdge.bottomLeft.resizedFrame(from: initial,
      by: CGPoint(x: 500, y: 500), minimum: minimum, maximum: maximum)
    XCTAssertEqual(shrunk.size, minimum)
    XCTAssertEqual(shrunk.maxX, initial.maxX)
    XCTAssertEqual(shrunk.maxY, initial.maxY)
    let expanded = PinnedToolResizeEdge.right.resizedFrame(from: initial,
      by: CGPoint(x: 70, y: 77), minimum: minimum, maximum: maximum)
    XCTAssertEqual(expanded, CGRect(x: 100, y: 150, width: 410, height: 246))
  }

  @MainActor func testPinnedToolControlsFitEveryWindow() async throws {
    let app = NSApplication.shared
    let store = ParcelStore(persist: false)
    let suite = "SkippyPinnedWindows-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let fixture = URL(fileURLWithPath: #filePath)
    store.boxes[0].items = [
      ParcelItem(sourcePath: fixture.path, displayName: "File Shelf test fixture.swift")
    ]
    let shelf = DropPopupController(store: store, defaults: defaults)
    let screen = try XCTUnwrap(NSScreen.main).visibleFrame
    let anchor = CGRect(x: screen.midX - 20, y: screen.midY - 20, width: 40, height: 40)
    shelf.quiverAnchor = { anchor }
    shelf.quiverFloating = { true }

    let existing = Set(app.windows.map(ObjectIdentifier.init))
    defer {
      for window in app.windows where !existing.contains(ObjectIdentifier(window)) {
        window.close()
      }
    }

    for tool in NotchModule.allCases {
      shelf.openArrow(tool, at: anchor)
      shelf.toggleArrowRetention()
      let window = try XCTUnwrap(app.windows.first {
        !existing.contains(ObjectIdentifier($0)) && $0.title == "Skippy · " + tool.title &&
          $0.styleMask.contains(.resizable) && $0.isVisible
      }, tool.title)
      defer { window.close() }
      XCTAssertTrue(window.styleMask.contains(.nonactivatingPanel), tool.title)
      XCTAssertEqual((window as? NSPanel)?.becomesKeyOnlyIfNeeded, true, tool.title)
      XCTAssertFalse(window.isKeyWindow, "Pinning \(tool.title) should leave the keyboard available")
      let resizeView = try XCTUnwrap(window.contentView?.subviews.first { $0 is PinnedToolResizeView })
      XCTAssertFalse(resizeView.needsPanelToBecomeKey, tool.title)
      resizeView.updateTrackingAreas()
      XCTAssertTrue(resizeView.trackingAreas.contains {
        $0.options.contains([.activeAlways, .mouseMoved, .mouseEnteredAndExited])
      }, "\(tool.title): resize cursor must track while another app has focus")

      for size in [window.frame.size, window.minSize] {
        window.setFrame(CGRect(origin: window.frame.origin, size: size), display: true)
        try await Task.sleep(for: .milliseconds(45))
        let host = try XCTUnwrap(window.contentView, tool.title)
        host.layoutSubtreeIfNeeded()
        let contentBounds = host.convert(host.bounds, to: nil)
        XCTAssertEqual(window.contentLayoutRect, contentBounds,
                       "\(tool.title): native window chrome must not reserve space over the header")
        #if DEBUG
        for control in ["move", "close"] {
          guard let view = controlView(control, in: host) else {
            XCTFail("\(tool.title) \(size): missing \(control) control")
            continue
          }
          let frame = host.convert(view.bounds, from: view)
          XCTAssertGreaterThanOrEqual(frame.width, 20, "\(tool.title): \(control)")
          XCTAssertGreaterThanOrEqual(frame.height, 20, "\(tool.title): \(control)")
          XCTAssertTrue(host.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame),
                        "\(tool.title): \(control) \(frame) outside \(host.bounds)")
          let top = host.isFlipped ? frame.minY - host.bounds.minY : host.bounds.maxY - frame.maxY
          XCTAssertLessThanOrEqual(top, 22, "\(tool.title): \(control) leaves a top gap")
        }
        #endif
      }
    }
  }

  @MainActor func testPinningDrawerFromAnotherToolPreservesSearchAndKeepsDrawerOpen() throws {
    let app = NSApplication.shared
    let store = ParcelStore(persist: false)
    let suite = "SkippyPinnedDrawer-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let shelf = DropPopupController(store: store, defaults: defaults)
    let screen = try XCTUnwrap(NSScreen.main).visibleFrame
    let anchor = CGRect(x: screen.midX, y: screen.midY, width: 40, height: 40)
    shelf.quiverAnchor = { anchor }
    let existing = Set(app.windows.map(ObjectIdentifier.init))
    defer {
      for window in app.windows where !existing.contains(ObjectIdentifier(window)) { window.close() }
    }
    func drawerWindows() -> [NSWindow] {
      app.windows.filter {
        !existing.contains(ObjectIdentifier($0)) && $0.title == "Skippy · Tool Drawer" && $0.isVisible
      }
    }

    shelf.openArrow(.clipboard, at: anchor)
    shelf.chooseArrow()
    shelf.arrowQuery = "Calculator"
    shelf.toggleArrowRetention()
    let window = try XCTUnwrap(drawerWindows().first)
    let drawer = try XCTUnwrap(window.delegate as? DropPopupController)
    XCTAssertEqual(drawer.arrowQuery, "Calculator")
    XCTAssertTrue(drawer.keepArrowOpen)
    XCTAssertFalse(window.isKeyWindow)

    drawer.openArrow(.calculator, at: anchor)
    XCTAssertEqual(shelf.activeModule, .calculator)
    XCTAssertTrue(window.isVisible)
    shelf.chooseArrow()
    XCTAssertEqual(drawerWindows().map(ObjectIdentifier.init), [ObjectIdentifier(window)])

    drawer.arrowQuery = "Clipboard"
    drawer.toggleArrowRetention()
    XCTAssertTrue(drawerWindows().isEmpty)
    XCTAssertEqual(shelf.arrowQuery, "Clipboard")
  }

  @MainActor private func controlView(_ name: String, in root: NSView) -> NSView? {
    let identifier = NSUserInterfaceItemIdentifier("skippy.tool." + name)
    var pending = [root]
    while let view = pending.popLast() {
      if view.identifier == identifier { return view }
      pending += view.subviews
    }
    return nil
  }
}
