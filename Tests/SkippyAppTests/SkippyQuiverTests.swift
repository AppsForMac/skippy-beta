import SkippyCore
import AppKit
import XCTest
@testable import SkippyApp

final class SkippyQuiverTests: XCTestCase {
  @MainActor func testMascotWakesAndWinksWithoutChangingTheLauncherFrame() throws {
    _ = NSApplication.shared
    let frame = CGRect(x: 0, y: 0, width: 80, height: 80)
    let mark = QuiverMark(frame: frame)
    func render() throws -> NSBitmapImageRep {
      let rep = try XCTUnwrap(mark.bitmapImageRepForCachingDisplay(in: mark.bounds))
      mark.cacheDisplay(in: mark.bounds, to: rep)
      return rep
    }
    func pixel(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) -> NSColor? {
      image.colorAt(x: x * image.pixelsWide / 80, y: y * image.pixelsHigh / 80)
    }
    func snapshot() throws -> Data {
      try XCTUnwrap(render().representation(using: .png, properties: [:]))
    }
    func settle(_ seconds: TimeInterval) {
      RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    let idleImage = try render()
    let idle = try snapshot()
    XCTAssertEqual(pixel(idleImage, 0, 0)?.alphaComponent, 0, "Scout artwork has a transparent surround.")
    XCTAssertGreaterThan(pixel(idleImage, 40, 20)?.alphaComponent ?? 0, 0.9)
    mark.setPointerInside(true)
    settle(0.22)
    let awake = try snapshot()
    if SkippyMotion.reduced {
      mark.wink()
      settle(0.20)
      XCTAssertEqual(try snapshot(), idle, "Scout should keep a static portrait under Reduce Motion.")
      XCTAssertEqual(mark.frame, frame)
      return
    }
    XCTAssertNotEqual(awake, idle)

    mark.look = CGPoint(x: 1, y: 0)
    XCTAssertNotEqual(try snapshot(), awake)
    mark.look = .zero
    mark.wink()
    settle(0.20)
    XCTAssertNotEqual(try snapshot(), awake)
    settle(0.30)
    XCTAssertEqual(try snapshot(), awake)

    mark.setPointerInside(false)
    settle(0.28)
    XCTAssertEqual(try snapshot(), idle)
    XCTAssertEqual(mark.frame, frame)
  }

  @MainActor func testHistoryRespectsConcealedContentAndPause() {
    let history = ClipboardHistoryStore(persist: false)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.setString("private sample", forType: .string)
    board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
    history.capture(board)
    XCTAssertTrue(history.entries.isEmpty)
    board.clearContents()
    board.setString("ordinary sample", forType: .string)
    history.captureEnabled = false
    history.capture(board)
    XCTAssertTrue(history.entries.isEmpty)
    history.captureEnabled = true
    history.capture(board)
    XCTAssertEqual(history.entries.first?.text, "ordinary sample")
  }

  func testSnapTargetsUseTheChosenDisplaysCoordinates() {
    let screen = CGRect(x: -1440, y: 200, width: 1440, height: 900)
    let visible = screen.insetBy(dx: 0, dy: 28)
    let cases: [(CGPoint, QuiverSurface)] = [
      (.init(x: -720, y: 1098), .notch), (.init(x: -20, y: 1098), .menu),
      (.init(x: -1040, y: 1098), .menu), (.init(x: -1040, y: 1068), .top), (.init(x: -720, y: 231), .bottom),
      (.init(x: -1433, y: 650), .left), (.init(x: -4, y: 650), .right),
      (.init(x: -720, y: 204), .dock), (.init(x: -500, y: 600), .floating)]
    for (point, expected) in cases {
      XCTAssertEqual(QuiverSurface.snapped(at: point, screen: screen, visible: visible), expected)
      let anchor = CGRect(origin: point, size: CGSize(width: 30, height: 24))
      let frame = QuiverSurface.panel(at: anchor, within: visible, size: CGSize(width: 460, height: 340))
      XCTAssertTrue(visible.contains(frame))
    }
  }

  func testSystemLauncherDrawersOpenInwardOnOffsetDisplays() {
    let visible = CGRect(x: -1380, y: 242, width: 1320, height: 830)
    let size = CGSize(width: 352, height: 404)
    let menu = CGRect(x: -215, y: 1072, width: 28, height: 24)
    let below = QuiverSurface.panel(at: menu, within: visible, size: size, gap: 12, edge: .maxYEdge)
    XCTAssertTrue(visible.contains(below))
    XCTAssertEqual(below.maxY, menu.minY - 12)

    let dock = CGRect(x: -690, y: 206, width: 34, height: 36)
    let above = QuiverSurface.panel(at: dock, within: visible, size: size, gap: 12, edge: .minYEdge)
    XCTAssertTrue(visible.contains(above))
    XCTAssertEqual(above.minY, dock.maxY + 12)
    XCTAssertEqual(above.midX, dock.midX)

    let leftDock = CGRect(x: -1420, y: 560, width: 40, height: 40)
    let inwardRight = QuiverSurface.panel(at: leftDock, within: visible, size: size, gap: 12, edge: .minXEdge)
    XCTAssertTrue(visible.contains(inwardRight))
    XCTAssertEqual(inwardRight.minX, leftDock.maxX + 12)
    XCTAssertEqual(inwardRight.midY, leftDock.midY)

    let rightDock = CGRect(x: -60, y: 560, width: 40, height: 40)
    let inwardLeft = QuiverSurface.panel(at: rightDock, within: visible, size: size, gap: 12, edge: .maxXEdge)
    XCTAssertTrue(visible.contains(inwardLeft))
    XCTAssertEqual(inwardLeft.maxX, rightDock.minX - 12)
    XCTAssertEqual(inwardLeft.midY, rightDock.midY)
  }

  @MainActor func testFreshLauncherClickShowsTheChosenToolsPlusMoreAndOutsideClickClosesCalculatorAndPalette() throws {
    _ = NSApplication.shared
    let suite = "SkippyCatalogue-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let tools = NotchToolStore(defaults: defaults)
    let store = ShelfStore(persist: false)
    let shelf = DropPopupController(store: store, defaults: defaults)
    let quiver = SkippyQuiver(defaults: defaults, shelf: shelf, tools: tools)
    let preexisting = Set(NSApp.windows.map(ObjectIdentifier.init))
    quiver.install()
    defer { quiver.setSettingsPresented(true); shelf.dismiss() }
    func visibleTools() -> [NSWindow] {
      NSApp.windows.filter { !preexisting.contains(ObjectIdentifier($0)) && $0.isVisible && $0.title.hasPrefix("Skippy tool · ") }
    }
    XCTAssertTrue(tools.launcherPins.pins.isEmpty)
    XCTAssertTrue(visibleTools().isEmpty)
    quiver.hover(true)
    XCTAssertTrue(visibleTools().isEmpty)
    let mark = try XCTUnwrap(quiver.strip.subviews.last as? QuiverMark)
    mark.tap()
    // Let the wheel finish flying out before measuring it.
    RunLoop.main.run(until: Date().addingTimeInterval(0.9))
    let toolWindows = visibleTools()
    XCTAssertEqual(Set(toolWindows.map(\.title)), Set(SkippyQuiver.defaultShownTools.map { "Skippy tool · " + $0.title }
      + ["Skippy tool · More tools"]))
    let scout = try XCTUnwrap(quiver.anchor)
    let screen = try XCTUnwrap(NSScreen.main).visibleFrame
    for (index, window) in toolWindows.enumerated() {
      XCTAssertTrue(screen.contains(window.frame), window.title)
      XCTAssertFalse(window.frame.intersects(scout), window.title)
      XCTAssertFalse(toolWindows.dropFirst(index + 1).contains { $0.frame.intersects(window.frame) }, window.title)
    }
    let calculator = try XCTUnwrap(toolWindows.first { $0.title == "Skippy tool · Calculator" })
    let button = try XCTUnwrap(calculator.contentView as? QuickPinButton)
    XCTAssertEqual(button.pinMenu?()?.items.first?.title, "Pin to Skippy")
    for module in SkippyQuiver.defaultShownTools {
      let window = try XCTUnwrap(toolWindows.first { $0.title == "Skippy tool · " + module.title })
      let control = try XCTUnwrap(window.contentView as? QuickPinButton)
      control.activatePin()
      XCTAssertTrue(shelf.isVisible, module.title)
      XCTAssertEqual(shelf.activeModule, module)
      control.activatePin()
      XCTAssertFalse(shelf.isVisible, "Second click must close " + module.title)
    }
    button.activatePin()
    XCTAssertEqual(shelf.activeModule, .calculator)
    XCTAssertTrue(shelf.isVisible)
    let panel = try XCTUnwrap(shelf.presentationFrame)
    quiver.outsideClick(at: CGPoint(x: panel.midX, y: panel.midY))
    XCTAssertTrue(shelf.isVisible)
    quiver.outsideClick(at: CGPoint(x: screen.minX + 2, y: screen.minY + 2))
    XCTAssertFalse(shelf.isVisible)
    XCTAssertFalse(quiver.unfolded)
    RunLoop.main.run(until: Date().addingTimeInterval(0.4))
    XCTAssertTrue(visibleTools().isEmpty)
    XCTAssertEqual(quiver.anchor, scout)
  }

  @MainActor func testPreviewCanBeBrowsedThenCommittedWithoutReplacingAnOpenEditor() throws {
    let store = ShelfStore(persist: false)
    let popup = DropPopupController(store: store)
    let point = try XCTUnwrap(NSScreen.main).visibleFrame
    let anchor = CGRect(x: point.midX, y: point.maxY - 32, width: 31, height: 32)
    popup.quiverAnchor = { anchor }
    defer { popup.dismiss() }
    popup.previewArrow(.notes, at: anchor)
    XCTAssertTrue(popup.isArrowPreview)
    XCTAssertEqual(popup.activeModule, .notes)
    popup.previewArrow(.calculator, at: anchor)
    XCTAssertEqual(popup.activeModule, .calculator)
    popup.openArrow(.calculator, at: anchor)
    XCTAssertTrue(popup.isVisible)
    XCTAssertFalse(popup.isArrowPreview)
    popup.previewArrow(.notes, at: anchor)
    popup.dismissArrowPreview()
    XCTAssertTrue(popup.isVisible)
    XCTAssertEqual(popup.activeModule, .calculator)
    popup.dismiss()
    popup.previewArrow(.fileShelf, at: anchor)
    popup.dismissArrowPreview()
    XCTAssertFalse(popup.isVisible)
  }

  @MainActor func testFloatingWheelRestoresWhileColourPanelFollowsItsSource() async throws {
    _ = NSApplication.shared
    let suite = "SkippyColourRestore-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(0.5, forKey: "skippy.x")
    defaults.set(0.5, forKey: "skippy.y")
    let store = ShelfStore(persist: false)
    let shelf = DropPopupController(store: store, defaults: defaults)
    let quiver = SkippyQuiver(defaults: defaults, shelf: shelf, tools: NotchToolStore(defaults: defaults))
    let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
    quiver.install()
    defer { quiver.setSettingsPresented(true); shelf.dismiss() }
    quiver.toggleLauncherRetention()
    try await Task.sleep(for: .milliseconds(620))
    let source = try XCTUnwrap(NSApp.windows.first {
      !existing.contains(ObjectIdentifier($0)) && $0.title == "Skippy tool · Pick colour"
    })
    let settled = source.frame
    try XCTUnwrap(source.contentView as? QuickPinButton).activatePin()
    XCTAssertEqual(shelf.activeModule, .color)
    let restorePanel = shelf.beginScreenSelection()
    let restoreLauncher = quiver.suspendForCapture()
    XCTAssertFalse(shelf.isVisible)
    XCTAssertFalse(source.isVisible)
    restorePanel()
    restoreLauncher()
    try await Task.sleep(for: .milliseconds(650))
    XCTAssertTrue(shelf.isVisible)
    XCTAssertTrue(source.isVisible)
    XCTAssertEqual(source.frame, settled)
    XCTAssertEqual(shelf.arrowSourcePin, NotchModule.color.id)
    withExtendedLifetime(store) {}
  }

  @MainActor func testFloatingPinsRevealAndUnpinWithoutConnectorWindows() async throws {
    _ = NSApplication.shared
    let suite = "SkippyPinWindows-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let tools = NotchToolStore(defaults: defaults)
    let pins = tools.launcherPins
    let modules: [NotchModule] = [.music, .color, .calculator, .timer, .qr]
    modules.forEach { pins.toggle($0.id) }
    pins.setVisibility(NotchModule.qr.id, always: true)
    let shelf = DropPopupController(store: ShelfStore(persist: false), defaults: defaults)
    let quiver = SkippyQuiver(defaults: defaults, shelf: shelf,
      tools: tools)
    let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
    func visible(_ title: String) -> Bool {
      NSApp.windows.contains { !existing.contains(ObjectIdentifier($0)) && $0.title == title && $0.isVisible }
    }
    func visiblePin(_ module: NotchModule) -> Bool { visible("Skippy pin · " + module.title) }
    quiver.install()
    defer { quiver.setSettingsPresented(true); shelf.dismiss() }
    XCTAssertTrue(visiblePin(.qr))
    XCTAssertFalse(visiblePin(.timer))
    XCTAssertFalse(visible("Skippy connectors"))
    quiver.hover(true)
    XCTAssertFalse(quiver.unfolded, "Hovering should reveal pins without opening the full catalogue")
    XCTAssertTrue(modules.allSatisfy(visiblePin))
    XCTAssertFalse(visible("Skippy connectors"))
    let before = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.title == "Skippy pin · " + NotchModule.timer.title })
    let button = try XCTUnwrap(before.contentView as? QuickPinButton)
    XCTAssertEqual(button.pinMenu?()?.items.first?.title, "Unpin from Skippy")
    let diameter = before.frame.width
    pins.remove(NotchModule.timer.id)
    try await Task.sleep(for: .milliseconds(80))
    XCTAssertFalse(before.isVisible)
    quiver.toggleLauncherRetention()
    let ordinaryTimer = "Skippy tool · " + NotchModule.timer.title
    XCTAssertFalse(visible(ordinaryTimer), "The four remaining pins fill all four slots")
    quiver.visibleToolCount = 6
    try await Task.sleep(for: .milliseconds(500))
    let after = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.title == ordinaryTimer })
    XCTAssertEqual(after.frame.width, diameter, "Starring a tool should not change its size in the wheel")
    let unpinnedButton = try XCTUnwrap(after.contentView as? QuickPinButton)
    XCTAssertEqual(unpinnedButton.pinMenu?()?.items.first?.title, "Pin to Skippy")
  }

  @MainActor func testAttachedPinsShareTheBarInEveryPlacement() async throws {
    _ = NSApplication.shared
    let suite = "SkippyAttachedPins-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(0.45, forKey: "skippy.y")
    let tools = NotchToolStore(defaults: defaults)
    let pins = tools.launcherPins
    let app = PinnedNotchApp(bundleIdentifier: "test.skippy.attachedPin", name: "Sample sidebar app")
    let persistent = NotchModule.qr
    let hover = NotchModule.music
    pins.add(hover.id)
    tools.pinApp(app)
    pins.add(persistent.id)
    pins.setVisibility(persistent.id, always: true)
    let store = ShelfStore(persist: false)
    let shelf = DropPopupController(store: store, defaults: defaults)
    let quiver = SkippyQuiver(defaults: defaults, shelf: shelf, tools: tools)
    let screen = try XCTUnwrap(NSScreen.main)
    let dock = CGRect(x: screen.visibleFrame.midX - 18, y: screen.visibleFrame.minY - 35, width: 36, height: 34)
    quiver.install()
    defer { quiver.setSettingsPresented(true); shelf.dismiss() }
    for placement in QuiverSurface.allCases where placement != .floating && placement != .menu {
      quiver.surface = placement
      if placement == .dock { quiver.enterDockTile(dock) }
      quiver.toggleLauncherRetention()
      quiver.toggleLauncherRetention()
      try await Task.sleep(for: .milliseconds(240))
      let buttons = quiver.strip.subviews.compactMap { $0 as? ArrowButton }
      let mark = try XCTUnwrap(quiver.strip.subviews.last as? QuiverMark)
      let permanent = try XCTUnwrap(buttons.first)
      let music = try XCTUnwrap(buttons.first { $0.identifier?.rawValue == hover.id })
      let appButton = try XCTUnwrap(buttons.first { $0.accessibilityLabel() == app.name })
      XCTAssertEqual(permanent.identifier?.rawValue, persistent.id, placement.rawValue)
      XCTAssertFalse(permanent.isHidden, placement.rawValue)
      XCTAssertTrue(music.isHidden, placement.rawValue)
      XCTAssertTrue(appButton.isHidden, placement.rawValue)
      let markBefore = mark.frame.offsetBy(dx: 0, dy: -quiver.strip.bounds.height)
      quiver.hover(true)
      try await Task.sleep(for: .milliseconds(325))
      XCTAssertTrue(quiver.unfolded, placement.rawValue)
      XCTAssertTrue([permanent, music, appButton].allSatisfy { !$0.isHidden && $0.isEnabled }, placement.rawValue)
      XCTAssertTrue([permanent, music, appButton].allSatisfy { quiver.strip.bounds.contains($0.frame) }, placement.rawValue)
      if placement.isSideBar {
        XCTAssertEqual(mark.frame.midY - quiver.strip.bounds.height, markBefore.midY, accuracy: 1)
        XCTAssertEqual(mark.frame.midX, permanent.frame.midX)
        XCTAssertGreaterThan(mark.frame.midY, permanent.frame.midY)
        XCTAssertGreaterThan(permanent.frame.midY, music.frame.midY)
        XCTAssertGreaterThan(music.frame.midY, appButton.frame.midY)
        music.performClick(nil)
        try await Task.sleep(for: .milliseconds(260))
        XCTAssertEqual(shelf.activeModule, hover)
        XCTAssertEqual(shelf.arrowSourcePin, hover.id)
        let pane = try XCTUnwrap(shelf.presentationFrame)
        let rail = try XCTUnwrap(quiver.strip.window?.frame)
        XCTAssertFalse(rail.intersects(pane))
        XCTAssertTrue(screen.visibleFrame.contains(pane))
        XCTAssertEqual(quiver.strip.window?.level, .skippyLauncher)
        XCTAssertGreaterThan(NSWindow.Level.skippyTool.rawValue, NSWindow.Level.floating.rawValue)
        XCTAssertLessThan(NSWindow.Level.skippyLauncher.rawValue, NSWindow.Level.popUpMenu.rawValue)
        XCTAssertFalse(NSApp.windows.contains { $0.title == "Skippy connectors" })
        shelf.toggleMusicLyrics()
        try await Task.sleep(for: .milliseconds(265))
        let expanded = try XCTUnwrap(shelf.presentationFrame)
        XCTAssertGreaterThan(expanded.height, pane.height + 140)
        XCTAssertFalse(rail.intersects(expanded))
        shelf.toggleMusicLyrics()
        shelf.dismiss()
      }
      XCTAssertFalse(NSApp.windows.contains { $0.isVisible && $0.title == "Skippy pin · " + hover.title })
    }
    quiver.surface = .menu
    quiver.hover(true)
    XCTAssertFalse(quiver.unfolded)
    XCTAssertFalse(quiver.strip.subviews.contains { $0 is ArrowButton })
    let mark = try XCTUnwrap(quiver.strip.subviews.last as? QuiverMark)
    XCTAssertEqual(quiver.strip.bounds.width, mark.frame.width)
    mark.tap()
    XCTAssertTrue(shelf.choosingArrow)
    XCTAssertEqual(quiver.strip.bounds.width, mark.frame.width)
  }

  func testLyricsSidecarRemovesTimestampsAndKeepsTheVerses() {
    let lyrics = "[ar:Test artist]\n[ti:Test track]\n[00:01.25]First line\n[00:03]Second line\n\n[00:08.320]Third line"
    XCTAssertEqual(NotchToolStore.cleanLyrics(lyrics), "First line\nSecond line\n\nThird line")
    XCTAssertNil(NotchToolStore.cleanLyrics("[ti:Only metadata]\n[00:00]"))
  }

  @MainActor func testMacAppPinsRevealAroundScoutAndLengthenTheBarUntilUnhovered() async throws {
    _ = NSApplication.shared
    let suite = "SkippyAppPins-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let screen = try XCTUnwrap(NSScreen.main).visibleFrame
    let pointer = NSEvent.mouseLocation
    defaults.set(pointer.x > screen.midX ? 0.25 : 0.75, forKey: "skippy.x")
    defaults.set(pointer.y > screen.midY ? 0.25 : 0.75, forKey: "skippy.y")
    let tools = NotchToolStore(defaults: defaults)
    let apps = (0..<5).map { PinnedNotchApp(bundleIdentifier: "test.skippy.pin.\($0)", name: "Sample app \($0)") }
    apps.forEach(tools.pinApp)
    let always = try XCTUnwrap(apps.first)
    tools.launcherPins.setVisibility(always.id, always: true)
    let shelf = DropPopupController(store: ShelfStore(persist: false), defaults: defaults)
    let quiver = SkippyQuiver(defaults: defaults, shelf: shelf, tools: tools)
    quiver.install()
    defer { quiver.setSettingsPresented(true); shelf.dismiss() }
    func visible(_ app: PinnedNotchApp) -> Bool {
      NSApp.windows.contains { $0.isVisible && $0.title == "Skippy pin · " + app.name }
    }
    XCTAssertTrue(visible(always))
    XCTAssertFalse(apps.dropFirst().contains(where: visible))
    quiver.hover(true)
    XCTAssertTrue(apps.allSatisfy(visible))
    quiver.hover(false)
    try await Task.sleep(for: .milliseconds(550))
    XCTAssertFalse(apps.dropFirst().contains(where: visible))

    defaults.set(0.55, forKey: "skippy.y")
    quiver.surface = .right
    let closedHeight = quiver.strip.bounds.height
    let anchor = try XCTUnwrap(quiver.anchor)
    XCTAssertFalse(apps.contains(where: visible))
    quiver.hover(true)
    try await Task.sleep(for: .milliseconds(350))
    XCTAssertGreaterThan(quiver.strip.bounds.height, closedHeight + 4 * 30)
    XCTAssertEqual(try XCTUnwrap(quiver.anchor).midY, anchor.midY, accuracy: 1)
    let last = try XCTUnwrap(apps.last)
    let button = try XCTUnwrap(quiver.strip.subviews.compactMap { $0 as? NSButton }
      .first { $0.accessibilityLabel() == last.name })
    XCTAssertFalse(button.isHidden)
    button.performClick(nil)
    quiver.hover(false)
    try await Task.sleep(for: .milliseconds(350))
    XCTAssertTrue(quiver.unfolded, "Clicking a pin should keep the launcher open after the pointer leaves")
    quiver.toggleLauncherRetention()
    try await Task.sleep(for: .milliseconds(275))
    XCTAssertEqual(quiver.strip.bounds.height, closedHeight)
    XCTAssertTrue(button.isHidden)
  }

  @MainActor func testUnpinnedMacAppDisappearsEvenFromExpandedPalette() async throws {
    let suite = "SkippyRemovedApp-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let tools = NotchToolStore(defaults: defaults)
    let app = PinnedNotchApp(bundleIdentifier: "com.apple.TextEdit", name: "TextEdit")
    tools.pinApp(app)
    let store = ShelfStore(persist: false)
    let shelf = DropPopupController(store: store, defaults: defaults)
    let launcher = SkippyQuiver(defaults: defaults, shelf: shelf, tools: tools)
    launcher.install()
    defer { launcher.setSettingsPresented(true); shelf.dismiss() }
    launcher.toggleLauncherRetention()
    XCTAssertTrue(NSApp.windows.contains { $0.isVisible && $0.title == "Skippy pin · TextEdit" })
    tools.launcherPins.remove(app.id)
    try await Task.sleep(for: .milliseconds(120))
    XCTAssertTrue(launcher.unfolded)
    XCTAssertFalse(NSApp.windows.contains { $0.isVisible && $0.title.hasSuffix(" · TextEdit") })
    XCTAssertTrue(tools.launcherApps.isEmpty)
    XCTAssertTrue(NotchToolStore(defaults: defaults).launcherApps.isEmpty)
  }

  @MainActor func testShortcutResetClearsCollisionsIndependentOfKeyboardLayout() throws {
    let name = "Skippy.Shortcuts." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let keys = CourierShortcutStore(defaults: defaults)
    let k = CourierCommand.chooseArrow.defaultBinding
    XCTAssertFalse(keys.update(.tools, binding: .init(keyCode: k.keyCode, modifiers: k.modifiers, keyLabel: "alternate")))
    XCTAssertTrue(keys.update(.chooseArrow, binding: .init(keyCode: 47, modifiers: k.modifiers, keyLabel: ".")))
    XCTAssertTrue(keys.update(.tools, binding: k))
    keys.resetAll()
    let restored = CourierShortcutStore(defaults: defaults)
    for c in CourierCommand.allCases { XCTAssertEqual(restored.binding(for: c), c.defaultBinding) }
  }


  @MainActor func testPinsTakeTheShownPlacesFirstAndAllPinsAlwaysShow() throws {
    _ = NSApplication.shared
    let suite = "SkippyCount-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let tools = NotchToolStore(defaults: defaults)
    let store = ShelfStore(persist: false)
    let shelf = DropPopupController(store: store, defaults: defaults)
    let quiver = SkippyQuiver(defaults: defaults, shelf: shelf, tools: tools)
    let preexisting = Set(NSApp.windows.map(ObjectIdentifier.init))
    quiver.install()
    defer { quiver.setSettingsPresented(true); shelf.dismiss() }
    func shown() -> Set<String> {
      Set(NSApp.windows.filter { !preexisting.contains(ObjectIdentifier($0)) && $0.isVisible
        && ($0.title.hasPrefix("Skippy tool · ") || $0.title.hasPrefix("Skippy pin · ")) }
        .map { $0.title.replacingOccurrences(of: "Skippy pin · ", with: "").replacingOccurrences(of: "Skippy tool · ", with: "") })
    }
    XCTAssertEqual(quiver.visibleToolCount, 4)
    // Two pins replace the last two default places.
    tools.launcherPins.add(NotchModule.music.id)
    tools.launcherPins.add(NotchModule.qr.id)
    let mark = try XCTUnwrap(quiver.strip.subviews.last as? QuiverMark)
    mark.tap()
    RunLoop.main.run(until: Date().addingTimeInterval(0.9))
    XCTAssertEqual(shown(), ["Music", "QR tools", "File Shelf", "Calculator", "More tools"])
    // More pins than places: every pin still shows, no default tools.
    for module in [NotchModule.notes, .search, .draw] { tools.launcherPins.add(module.id) }
    RunLoop.main.run(until: Date().addingTimeInterval(0.9))
    XCTAssertEqual(shown(), ["Music", "QR tools", "Notes", "Search", "Draw on screen", "More tools"])
    // The count is editable, clamped and saved.
    quiver.visibleToolCount = 40
    XCTAssertEqual(quiver.visibleToolCount, SkippyQuiver.toolCountRange.upperBound)
    XCTAssertEqual(defaults.integer(forKey: "skippy.visibleToolCount"), SkippyQuiver.toolCountRange.upperBound)
    quiver.scale = 9
    XCTAssertEqual(quiver.scale, SkippyQuiver.scaleRange.upperBound)
    XCTAssertEqual(defaults.double(forKey: "skippy.scale"), Double(SkippyQuiver.scaleRange.upperBound), accuracy: 0.001)
  }
}
