import AppKit
import SwiftUI
import SkippyCore
import XCTest
@testable import SkippyApp

@MainActor final class UIReviewTests: XCTestCase {
  private func reviewDirectory() throws -> URL {
    let output = try XCTUnwrap(ProcessInfo.processInfo.environment["SKIPPY_PREVIEW_DIRECTORY"])
    let dir = URL(fileURLWithPath: output).appendingPathComponent("review")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }

  private func image(_ window: NSWindow, _ name: String) async throws {
    try await Task.sleep(for: .milliseconds(320))
    let host = try XCTUnwrap(window.contentView)
    host.layoutSubtreeIfNeeded()
    window.displayIfNeeded()
    let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
    host.cacheDisplay(in: host.bounds, to: rep)
    XCTAssertGreaterThanOrEqual(rep.pixelsWide, Int(host.bounds.width))
    XCTAssertGreaterThanOrEqual(rep.pixelsHigh, Int(host.bounds.height))
    let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    try data.write(to: reviewDirectory().appendingPathComponent(name + ".png"))
    print("UI", name, host.bounds.size)
  }

  private func buttons(_ element: Any, depth: Int = 0) -> [String] {
    guard depth < 24, let node = element as? NSAccessibilityProtocol else { return [] }
    var labels = [String]()
    if node.accessibilityRole() == .button {
      let label = node.accessibilityLabel() ?? node.accessibilityTitle() ?? ""
      labels.append(label.isEmpty ? "[unnamed]" : label)
    }
    for child in node.accessibilityChildren() ?? [] {
      labels += buttons(child, depth: depth + 1)
    }
    return labels
  }

  func testPinnedToolsAndDrawer() async throws {
    let app = NSApplication.shared
    let store = ShelfStore(persist: false)
    let suite = "UIReview-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let original = SkinStore.shared.skin
    let existing = Set(app.windows.map(ObjectIdentifier.init))
    let shelf = DropPopupController(store: store, defaults: defaults)
    defer {
      shelf.dismiss()
      for w in app.windows where !existing.contains(ObjectIdentifier(w)) { w.close() }
      defaults.removePersistentDomain(forName: suite)
      SkinStore.shared.skin = original
    }
    let bounds = try XCTUnwrap(NSScreen.main).visibleFrame
    let anchor = CGRect(x: bounds.midX - 20, y: bounds.midY - 20, width: 40, height: 40)
    shelf.quiverAnchor = { anchor }
    shelf.quiverFloating = { true }
    for skin in [SkippySkin.night, .slate] {
      SkinStore.shared.skin = skin
      for module in NotchModule.allCases {
        shelf.openArrow(module, at: anchor)
        XCTAssertEqual(shelf.activeModule, module)
        var draft = ToolPanelDraft()
        draft.qrInput = "Skippy Beta"
        draft.webQuery = "coffee & tea"
        shelf.toggleArrowRetention(draft: draft)
        let w = try XCTUnwrap(app.windows.first {
          !existing.contains(ObjectIdentifier($0)) && $0.isVisible &&
            $0.title == "Skippy · " + module.title && $0.styleMask.contains(.resizable)
        }, module.title)
        defer { w.close() }
        let panel = try XCTUnwrap(w.delegate as? DropPopupController)
        XCTAssertTrue(panel.keepArrowOpen)
        XCTAssertEqual(panel.activeModule, module)
        let initial = w.frame
        let base = skin.rawValue + "-" + module.rawValue
        if module == .dashboard { try await Task.sleep(for: .milliseconds(600)) }
        try await image(w, base + "-open")
        let labels = buttons(w)
        print("AX", base, labels)
        if module == .calculator {
          panel.toggleCalculatorMode()
          w.setContentSize(CGSize(width: 470, height: 390))
          try await image(w, base + "-science")
          panel.toggleCalculatorMode()
        }
        if module == .dashboard {
          panel.arrowQuery = "zz-missing"
          try await image(w, base + "-empty")
          panel.arrowQuery = ""
        }
        w.setFrame(CGRect(origin: initial.origin, size: w.minSize), display: true)
        try await image(w, base + "-small")
        w.setFrame(initial, display: true)
        XCTAssertTrue(w.isVisible)
        panel.toggleArrowRetention()
        XCTAssertFalse(w.isVisible, module.title)
      }
    }
  }

  func testSettingsInBothAppearances() async throws {
    _ = NSApplication.shared
    let store = ShelfStore(persist: false)
    let original = SkinStore.shared.skin
    defer { SkinStore.shared.skin = original }
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 688, height: 548),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    defer { w.close() }
    for skin in [SkippySkin.night, .slate] {
      SkinStore.shared.skin = skin
      w.appearance = NSAppearance(named: skin == .night ? .darkAqua : .aqua)
      for tab in [0, 6, 7, 1, 8, 9, 2, 4] {
        w.contentView = NSHostingView(rootView: UniversalInterface {
          PreferencesView(initialTab: tab).environmentObject(store)
        })
        w.setContentSize(CGSize(width: 688, height: 548))
        w.center()
        w.orderFrontRegardless()
        let name = "settings-" + skin.rawValue + "-" + String(tab)
        try await image(w, name)
        print("AX", name, buttons(w))
        w.setContentSize(CGSize(width: 640, height: 470))
        try await image(w, name + "-compact")
      }
    }
    w.setContentSize(CGSize(width: 490, height: 350))
    try await image(w, "settings-resize")
  }

  private func field(in view: NSView) -> NSSearchField? {
    if let field = view as? NSSearchField, field.placeholderString == "Find a tool" { return field }
    for child in view.subviews {
      if let found = field(in: child) { return found }
    }
    return nil
  }

  func testSearchFieldCommands() async throws {
    let app = NSApplication.shared
    let store = ShelfStore(persist: false)
    let existing = Set(app.windows.map(ObjectIdentifier.init))
    let shelf = DropPopupController(store: store)
    defer { shelf.dismiss() }
    let screen = try XCTUnwrap(NSScreen.main).visibleFrame
    let anchor = CGRect(x: screen.midX, y: screen.midY, width: 30, height: 30)
    shelf.quiverAnchor = { anchor }
    shelf.summon()
    let window = try XCTUnwrap(app.windows.first {
      !existing.contains(ObjectIdentifier($0)) && $0.isVisible && $0.title == "Skippy · Tool Drawer"
    })
    let host = try XCTUnwrap(window.contentView)
    for (query, target) in [("  QR  ", NotchModule.qr), ("Timer", .timer), ("Color Picker", .color),
                            ("screen capture", .screenshot), ("Markup", .draw), ("Calculator", .calculator)] {
      if !shelf.choosingArrow { shelf.chooseArrow() }
      try await Task.sleep(for: .milliseconds(350))
      let search = try XCTUnwrap(field(in: host))
      XCTAssertEqual(search.accessibilityLabel(), "Find a tool")
      XCTAssertTrue(window.makeFirstResponder(search))
      let editor = try XCTUnwrap(search.currentEditor() as? NSTextView)
      editor.selectAll(nil)
      editor.insertText(query, replacementRange: editor.selectedRange())
      try await Task.sleep(for: .milliseconds(150))
      XCTAssertEqual(shelf.arrowQuery, query)
      XCTAssertEqual(shelf.arrowIndex, 0)
      editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
      try await Task.sleep(for: .milliseconds(280))
      XCTAssertEqual(shelf.activeModule, target, query)
      XCTAssertFalse(shelf.choosingArrow, query)
      XCTAssertEqual(window.title, "Skippy · " + target.title)
    }
    shelf.chooseArrow()
    shelf.arrowQuery = ""
    try await Task.sleep(for: .milliseconds(450))
    let search = try XCTUnwrap(field(in: host))
    XCTAssertTrue(window.makeFirstResponder(search))
    let editor = try XCTUnwrap(search.currentEditor() as? NSTextView)
    editor.doCommand(by: #selector(NSResponder.moveDown(_:)))
    XCTAssertEqual(shelf.arrowIndex, 4)
    editor.doCommand(by: #selector(NSResponder.moveUp(_:)))
    XCTAssertEqual(shelf.arrowIndex, 0)
    editor.insertText("zzz-no-result", replacementRange: editor.selectedRange())
    try await Task.sleep(for: .milliseconds(200))
    editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    XCTAssertTrue(shelf.choosingArrow)
    editor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    XCTAssertFalse(shelf.choosingArrow)
    XCTAssertEqual(shelf.activeModule, .calculator)
    XCTAssertTrue(shelf.isVisible)
  }
}
