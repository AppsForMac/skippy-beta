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
        print("WINDOW", base, w.effectiveAppearance.name.rawValue)
        if module == .timer || module == .color || module == .dashboard {
          let previous = w.appearance
          w.appearance = NSAppearance(named: skin == .night ? .darkAqua : .aqua)
          try await image(w, "control-" + base)
          w.appearance = previous
        }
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
    let titles = NotchModule.allCases.filter { $0 != .dashboard }.map { ($0.title, $0) }
    for (query, target) in titles + [("  QR  ", NotchModule.qr), ("Timer", .timer), ("Color Picker", .color),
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

extension UIReviewTests {
  func testScoutScaleAndToolSize() async throws {
    let app = NSApplication.shared
    let suite = "UIScale-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let store = ShelfStore(persist: false)
    let shelf = DropPopupController(store: store, defaults: defaults)
    let scout = SkippyQuiver(defaults: defaults, shelf: shelf, tools: NotchToolStore(defaults: defaults))
    let existing = Set(app.windows.map(ObjectIdentifier.init))
    scout.install()
    defer { shelf.dismiss(); scout.setSettingsPresented(true) }
    for scale in [CGFloat(0.7), 1.0, 1.6] {
      scout.scale = scale
      try await Task.sleep(for: .milliseconds(500))
      let anchor = try XCTUnwrap(scout.anchor)
      shelf.openArrow(.color, at: anchor)
      let w = try XCTUnwrap(app.windows.first {
        !existing.contains(ObjectIdentifier($0)) && $0.isVisible && $0.title == "Skippy · Pick colour"
      })
      try await image(w, "scale-" + String(Int(100 * scale)))
      print("SIZE", scale, anchor.size, w.frame.size)
      XCTAssertEqual(shelf.activeModule, .color)
      shelf.dismiss()
      try await Task.sleep(for: .milliseconds(280))
    }
  }

  func testSelectedArchiveContrastMeasurement() {
    for scheme in [ColorScheme.light, .dark] {
      var env = EnvironmentValues()
      env.colorScheme = scheme
      func luminance(_ color: Color) -> Double {
        let rgb = color.resolve(in: env)
        return 0.2126 * Double(rgb.linearRed) + 0.7152 * Double(rgb.linearGreen) + 0.0722 * Double(rgb.linearBlue)
      }
      let bg = luminance(Ink.green)
      for fg in [Color.white, Ink.paper] {
        let value = luminance(fg)
        print("PILL", scheme, fg == .white ? "selected" : "alternative", (max(value, bg) + 0.05) / (min(value, bg) + 0.05))
      }
    }
  }

  func testWorkflowStates() async throws {
    let app = NSApplication.shared
    let suite = "UIStates-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    let store = ShelfStore(persist: false)
    let shelf = DropPopupController(store: store, defaults: defaults)
    let original = SkinStore.shared.skin
    let tools = NotchToolStore.shared
    let oldNote = tools.note
    let existing = Set(app.windows.map(ObjectIdentifier.init))
    let screen = try XCTUnwrap(NSScreen.main).visibleFrame
    let anchor = CGRect(x: screen.midX - 20, y: screen.midY - 20, width: 40, height: 40)
    shelf.quiverAnchor = { anchor }
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer {
      shelf.dismiss()
      for w in app.windows where !existing.contains(ObjectIdentifier(w)) { w.close() }
      tools.clearCaptures()
      tools.note = oldNote
      SkinStore.shared.skin = original
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: dir)
    }
    let files = ["Résumé • revised pricing for 2027 and launch notes.txt","東京.csv", "🟢 checklist.txt"].map { dir.appendingPathComponent($0) }
    for file in files { try "Example,Amount\nOne,1".write(to: file, atomically: true, encoding: .utf8) }
    store.boxes[0].items = files.map { ShelfItem(sourcePath: $0.path, displayName: $0.lastPathComponent) }
    store.selectedBox = store.boxes[0].id
    tools.note = "Remember to check the final export.\n" + String(repeating: "Notes with accents é, symbols ✓ and 漢字. ", count: 20)
    for hex in ["#007AFF", "#000000", "#FFFFFF", "#F4D44F"] { tools.copyColour(hex) }
    XCTAssertEqual(tools.pickedColour, "#F4D44F")
    XCTAssertEqual(NotchToolStore(defaults: .standard).recentColours.first, "#F4D44F")
    let context = try XCTUnwrap(CGContext(data: nil, width: 100, height: 80, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    tools.clearCaptures()
    for colour in [NSColor.systemBlue, .systemGreen, .systemPurple, .systemPink] {
      context.setFillColor(colour.cgColor)
      context.fill(CGRect(x: 0, y: 0, width: 100, height: 80))
      tools.acceptCaptures(.success([try XCTUnwrap(context.makeImage())]))
    }
    XCTAssertEqual(tools.captures.count, 4)
    let first = tools.captures[0]
    tools.moveCapture(0, by: 1)
    XCTAssertTrue(tools.captures[1] === first)
    for skin in [SkippySkin.night, .slate] {
      SkinStore.shared.skin = skin
      for module in NotchModule.allCases {
        shelf.openArrow(module, at: anchor)
        try await Task.sleep(for: .milliseconds(260))
        let w = try XCTUnwrap(app.windows.first {
          !existing.contains(ObjectIdentifier($0)) && $0.isVisible && $0.title == "Skippy · " + module.title
        }, module.title)
        XCTAssertEqual(shelf.activeModule, module)
        XCTAssertTrue(screen.insetBy(dx: -1, dy: -1).contains(w.frame), module.title)
        try await image(w, "inline-" + skin.rawValue + "-" + module.rawValue)
      }
    }
    tools.removeCapture(1)
    XCTAssertEqual(tools.captures.count, 3)
    XCTAssertFalse(tools.captures.contains { $0 === first })
    shelf.dismiss()
    let canvas = ScreenMarkupController.shared
    canvas.open()
    defer { canvas.close() }
    let markup = try XCTUnwrap(app.windows.first { $0.isVisible && $0.title == "Skippy · Markup canvas" })
    try await image(markup, "drawing-controls")
    let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 365, height: 412),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.contentView = NSHostingView(rootView: CaptureComposer(tools: tools))
    w.orderFrontRegardless()
    try await image(w, "compose")
  }
}
