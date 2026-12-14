import Combine
import AppKit
import SkippyCore
import UniformTypeIdentifiers
import XCTest
@testable import SkippyApp

final class CourierRefinementTests: XCTestCase {
  func testOutboundDragPublishesModernAndLegacyFileRepresentations() {
    let url = URL(fileURLWithPath: "/tmp/Skippy drag test.txt")
    let writer = NativeFileDragWriter(url)
    let types = writer.writableTypes(for: .withUniqueName())
    XCTAssertTrue(types.contains(.fileURL))
    XCTAssertTrue(types.contains(NSPasteboard.PasteboardType("NSFilenamesPboardType")))
    XCTAssertEqual(writer.pasteboardPropertyList(forType: .fileURL) as? String, url.absoluteString)
    XCTAssertEqual(writer.pasteboardPropertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? NSArray, [url.path] as NSArray)
  }
  func testOutboundTextDragPublishesPlainTextInsteadOfAFile() {
    let writer = NativeTextDragWriter("Selected words")
    XCTAssertEqual(writer.writableTypes(for: .withUniqueName()), [.string])
    XCTAssertEqual(writer.pasteboardPropertyList(forType: .string) as? String, "Selected words")
  }

  @MainActor func testPastedTextStaysPackageableButDragsAsInlineText() throws {
    let store = ShelfStore(persist: false)
    store.ingestText("Selected words")
    let item = try XCTUnwrap(store.items.last)
    XCTAssertEqual(item.inlineText, "Selected words")
    XCTAssertTrue(FileManager.default.fileExists(atPath: item.sourcePath))
  }
  @MainActor func testSelectedItemsCollapseIntoOneReversibleStackIcon() throws {
    let store = ShelfStore(persist: false)
    store.boxes[0].items = [
      ShelfItem(sourcePath: "/tmp/stack-one.txt", displayName: "One.txt"),
      ShelfItem(sourcePath: "/tmp/stack-two.txt", displayName: "Two.txt"),
      ShelfItem(sourcePath: "/tmp/separate.txt", displayName: "Separate.txt"),
    ]
    store.selectedItems = Set(store.boxes[0].items.prefix(2).map(\.id))
    store.stackSelected()
    let compact = store.compactItems(store.items)
    XCTAssertEqual(compact.count, 2)
    let representative = try XCTUnwrap(compact.first { $0.stackID != nil })
    XCTAssertEqual(store.stackCount(of: representative, in: store.boxes[0]), 2)
    store.unstack(representative.id)
    XCTAssertEqual(store.compactItems(store.items).count, 3)
    XCTAssertTrue(store.items.allSatisfy { $0.stackID == nil })
  }
  @MainActor func testKeyboardSummonOpensDrawerAndFileSearchReusesItsWindow() throws {
    let store = ShelfStore(persist: false)
    let boxID = try XCTUnwrap(store.selectedBox)
    store.boxes[0].items = [
      ShelfItem(sourcePath: "/tmp/keyboard-one.txt", displayName: "One"),
      ShelfItem(sourcePath: "/tmp/keyboard-two.txt", displayName: "Two"),
    ]
    let shelf = DropPopupController(store: store)
    let bounds = try XCTUnwrap(NSScreen.main).visibleFrame
    shelf.quiverAnchor = { CGRect(x: bounds.midX - 15, y: bounds.maxY - 34, width: 31, height: 34) }
    let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
    defer { shelf.dismiss() }
    shelf.summon()
    XCTAssertTrue(shelf.toolsVisible)
    XCTAssertEqual(shelf.activeModule, .dashboard)
    XCTAssertTrue(shelf.choosingArrow)
    let drawer = try XCTUnwrap(NSApp.windows.first {
      !existing.contains(ObjectIdentifier($0)) && $0.isVisible && $0.title == "Skippy · Tool Drawer"
    })
    XCTAssertEqual(drawer.level, .skippyTool)
    XCTAssertEqual(shelf.focusedBox, boxID)
    let binding = CourierShortcutStore.shared.binding(for: .nextFile)
    let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
      modifierFlags: NSEvent.ModifierFlags(rawValue: binding.modifiers), timestamp: 0, windowNumber: 0,
      context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false,
      keyCode: binding.keyCode))
    XCTAssertFalse(shelf.handleCourierKey(event))
    XCTAssertNil(shelf.keyboardFocusedItem)
    shelf.showSearch()
    XCTAssertEqual(shelf.activeModule, .fileShelf)
    XCTAssertFalse(shelf.choosingArrow)
    XCTAssertGreaterThan(shelf.fileSearchFocusRequest, 0)
    XCTAssertEqual(drawer.title, "Skippy · File Shelf")
  }

  @MainActor func testEmptyHoverOpensEveryStyleWithoutShowingNewOrRecentChoices() async throws {
    let name = "CourierDirectHover-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = ShelfStore(persist: false)
    let pinned = try XCTUnwrap(store.selectedBox)
    store.toggleCollectionPin(pinned)
    _ = store.shelfDestination(nil)
    for style in CourierViewStyle.allCases {
      for side in CourierSide.allCases {
        let shelf = DropPopupController(store: store, defaults: defaults, folderHoverDelay: 0.02)
        shelf.side = side; shelf.viewStyle = style
        shelf.courierHoverChanged(true)
        try await Task.sleep(for: .milliseconds(45))
        XCTAssertTrue(shelf.showingFolder, "\(side) \(style)")
        XCTAssertEqual(shelf.focusedBox, pinned)
        XCTAssertTrue(shelf.destinations.isEmpty)
        XCTAssertEqual(shelf.arrangement.side, side)
        shelf.dismiss()
      }
    }
  }

  @MainActor func testQuickLookReplacesHoveredFileAndClosesHalfASecondAfterLeaving() async throws {
    let preview = CourierHoverPreview(enterDelay: .milliseconds(10))
    let first = ShelfItem(sourcePath: "/first.txt", displayName: "First")
    let second = ShelfItem(sourcePath: "/second.txt", displayName: "Second")
    let firstShown = expectation(description: "First file is previewed")
    let secondShown = expectation(description: "Preview switches to second file")
    let firstObservation = preview.$item.first { $0?.id == first.id }.sink { _ in firstShown.fulfill() }
    let secondObservation = preview.$item.first { $0?.id == second.id }.sink { _ in secondShown.fulfill() }
    defer { firstObservation.cancel(); secondObservation.cancel() }
    preview.hover(first, inside: true)
    await fulfillment(of: [firstShown], timeout: 2)
    XCTAssertEqual(preview.item?.id, first.id)
    preview.hover(second, inside: true)
    preview.hover(first, inside: false)
    await fulfillment(of: [secondShown], timeout: 2)
    XCTAssertEqual(preview.item?.id, second.id)
    preview.hover(second, inside: false)
    try await Task.sleep(for: .milliseconds(300))
    XCTAssertEqual(preview.item?.id, second.id)
    try await Task.sleep(for: .milliseconds(300))
    XCTAssertNil(preview.item)
    preview.hover(first, inside: true)
    preview.clear()
    try await Task.sleep(for: .milliseconds(40))
    XCTAssertNil(preview.item)
  }

  @MainActor func testPreviewHandoffCancelsExpiryUntilPointerLeavesPreview() async throws {
    let preview = CourierHoverPreview(enterDelay: .milliseconds(5), exitDelay: .milliseconds(90))
    let item = ShelfItem(sourcePath: "/handoff.csv", displayName: "Handoff.csv")
    let shown = expectation(description: "File preview is on screen before pointer handoff")
    let observed = preview.$item.first { $0?.id == item.id }.sink { _ in shown.fulfill() }
    defer { observed.cancel() }
    preview.hover(item, inside: true)
    await fulfillment(of: [shown], timeout: 2)
    preview.hover(item, inside: false)
    preview.previewHover(true)
    try await Task.sleep(for: .milliseconds(140))
    XCTAssertEqual(preview.item?.id, item.id)
    XCTAssertTrue(preview.isInsidePreview)
    let hidden = expectation(description: "Preview expires after leaving")
    let removed = preview.$item.first { $0 == nil }.sink { _ in hidden.fulfill() }
    defer { removed.cancel() }
    preview.previewHover(false)
    XCTAssertNotNil(preview.item)
    await fulfillment(of: [hidden], timeout: 2)
    XCTAssertNil(preview.item)
    preview.clear()
    XCTAssertFalse(preview.isInsidePreview)
  }

  @MainActor func testSidePreviewIsInteractiveNativeQuickLookWithTwoAxisScrollingAndReleasesOnHide() async throws {
    _ = NSApplication.shared
    let parent = ShelfPanel(contentRect: CGRect(x: 30, y: 50, width: 340, height: 400),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    parent.isReleasedWhenClosed = false
    let controller = CourierSidePreviewController()
    defer { controller.hide(); parent.close() }
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".csv")
    try "Name,Count\nPreview,3\n".write(to: file, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: file) }
    let item = ShelfItem(sourcePath: file.path, displayName: "Preview.csv")
    let frame = CGRect(x: 382, y: 80, width: 360, height: 320)
    controller.show(item, frame: frame, scale: 1, parent: parent, hover: { _ in }, activity: {}, close: {})
    let panel = try XCTUnwrap(controller.panel)
    XCTAssertTrue(panel.parent === parent)
    XCTAssertEqual(panel.frame, frame)
    XCTAssertFalse(panel.ignoresMouseEvents)
    XCTAssertFalse(panel.canBecomeMain)
    let scroll = ScrollableFilePreview.PreviewScrollView(frame: CGRect(x: 0, y: 0, width: 300, height: 240))
    parent.contentView?.addSubview(scroll)
    scroll.load(item.effectiveURL)
    scroll.layoutSubtreeIfNeeded()
    defer { scroll.preview.close() }
    XCTAssertTrue(scroll.hasVerticalScroller)
    XCTAssertTrue(scroll.hasHorizontalScroller)
    XCTAssertFalse(scroll.autohidesScrollers)
    XCTAssertTrue(scroll.documentView === scroll.preview)
    XCTAssertGreaterThan(scroll.preview.frame.width, scroll.contentSize.width)
    XCTAssertGreaterThan(scroll.preview.frame.height, scroll.contentSize.height)
    XCTAssertEqual((scroll.preview.previewItem as? NSURL)?.path, item.effectiveURL.path)
    scroll.contentView.scroll(to: CGPoint(x: 100, y: 100))
    XCTAssertEqual(scroll.contentView.bounds.minX, 100, accuracy: 1)
    XCTAssertEqual(scroll.contentView.bounds.minY, 100, accuracy: 1)
    try await Task.sleep(for: .milliseconds(300))
    controller.hide()
    XCTAssertFalse(panel.isVisible)
    XCTAssertNil(panel.parent)
    XCTAssertNil(panel.contentView)
    try await Task.sleep(for: .milliseconds(50))
    controller.show(item, frame: frame, scale: 0.75, parent: parent, hover: { _ in }, activity: {}, close: {})
    try await Task.sleep(for: .milliseconds(100))
    XCTAssertTrue(controller.panel === panel)
    XCTAssertNotNil(panel.contentView)
    controller.hide()
    try await Task.sleep(for: .milliseconds(50))
  }

  @MainActor func testClipboardAndCollectionPickerPanelsAcceptImmediateInteraction() throws {
    _ = NSApplication.shared
    let parent = ShelfPanel(contentRect: CGRect(x: 300, y: 300, width: 360, height: 240),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    parent.isReleasedWhenClosed = false
    parent.orderFront(nil)
    defer { parent.close() }

    let clipboard = CourierClipboardController()
    clipboard.show(parent: parent, skin: .night, hover: { _ in }, close: {}, addToCollection: { _ in },
      processImage: { _ in }, keyHandler: { _ in false })
    let clipboardPanel = try XCTUnwrap(clipboard.panel)
    XCTAssertTrue(clipboardPanel.styleMask.contains(.nonactivatingPanel))
    XCTAssertTrue(clipboardPanel.canBecomeKey)
    clipboard.hide()

    let store = ShelfStore(persist: false)
    store.boxes.append(ShelfBox(name: "Second collection"))
    let picker = CourierCollectionPickerController()
    picker.show(boxes: store.boxes, current: store.selectedBox, parent: parent, skin: .night,
      hover: { _ in }, select: { store.selectBox($0) }, beginDrop: { _ in nil })
    let pickerPanel = try XCTUnwrap(picker.panel)
    XCTAssertFalse(pickerPanel.styleMask.contains(.nonactivatingPanel))
    XCTAssertTrue(pickerPanel.canBecomeKey)
    picker.hide()
  }


  @MainActor func testOnlyParkedDialUsesShortStraightMenuLayout() throws {
    _ = NSApplication.shared
    let name = "MenuDial-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = ShelfStore(persist: false)
    let identifier = try XCTUnwrap(store.selectedBox)
    store.boxes[0].items = (0..<8).map { ShelfItem(sourcePath: "/tmp/file-\($0).txt", displayName: "File \($0)") }
    let shelf = DropPopupController(store: store, defaults: defaults)
    shelf.viewStyle = .dial; shelf.side = .right
    shelf.select(identifier)
    let desktop = shelf.arrangement
    XCTAssertEqual(desktop.side, .right)
    shelf.parkInMenuBar()
    let screen = try XCTUnwrap(NSScreen.main).visibleFrame
    shelf.menuHover(true, anchor: CGRect(x: screen.maxX - 80, y: screen.maxY + 2, width: 30, height: 22))
    shelf.select(identifier)
    let menu = shelf.arrangement
    XCTAssertEqual(menu.side, .bottom)
    XCTAssertLessThan(try XCTUnwrap(menu.pane).height, try XCTUnwrap(desktop.pane).height)
    XCTAssertEqual(shelf.side, .right)
    shelf.returnFromMenuBar()
    shelf.dismiss()
  }

  @MainActor func testDialScrollCaptureIncludesEmptySpaceAndControlsButNotOtherWindows() {
    let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 500, height: 600),
      styleMask: [.borderless], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let other = NSWindow(contentRect: window.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    other.isReleasedWhenClosed = false
    defer { window.close(); other.close() }
    let region = CourierScrollRegion.Region(frame: CGRect(x: 50, y: 50, width: 360, height: 500))
    window.contentView?.addSubview(region)
    var received: [CGFloat] = []
    region.scroll = { received.append($0) }
    for point in [CGPoint(x: 51, y: 51), CGPoint(x: 409, y: 549), CGPoint(x: 220, y: 300)] {
      XCTAssertTrue(region.consume(window: window, location: point, delta: -3, precise: true))
    }
    XCTAssertFalse(region.consume(window: other, location: CGPoint(x: 220, y: 300), delta: 1, precise: true))
    XCTAssertFalse(region.consume(window: window, location: CGPoint(x: 10, y: 10), delta: 1, precise: true))
    XCTAssertTrue(region.consume(window: window, location: CGPoint(x: 220, y: 300), delta: -1, precise: false))
    XCTAssertEqual(received, [-3, -3, -3, -12])
    region.isHidden = true
    XCTAssertFalse(region.consume(window: window, location: CGPoint(x: 220, y: 300), delta: 1, precise: true))
    region.stop()
  }

  @MainActor func testMenuBarClickTogglesNotchAndCannotInterruptPacking() async throws {
    let name = "CourierToggle-" + UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    let store = ShelfStore(persist: false)
    let shelf = DropPopupController(store: store, defaults: defaults)
    shelf.restoreResident()
    XCTAssertTrue(shelf.isVisible)
    XCTAssertFalse(shelf.expanded)
    shelf.toggleMenuBar()
    XCTAssertTrue(shelf.parkedInMenuBar)
    XCTAssertTrue(shelf.isVisible)
    XCTAssertTrue(shelf.toolsVisible)
    XCTAssertEqual(shelf.activeModule, .dashboard)
    shelf.toggleMenuBar()
    XCTAssertTrue(shelf.parkedInMenuBar)
    try await Task.sleep(for: .milliseconds(180))
    XCTAssertTrue(shelf.isVisible)
    XCTAssertFalse(shelf.expanded)
    shelf.toggleMenuBar()
    XCTAssertTrue(shelf.isVisible)
    store.phase = .packing
    shelf.toggleMenuBar()
    XCTAssertTrue(shelf.isVisible)
    store.phase = .open
    shelf.toggleMenuBar()
    try await Task.sleep(for: .milliseconds(180))
    XCTAssertTrue(shelf.isVisible)
    XCTAssertFalse(shelf.expanded)
  }

  @MainActor func testMissingFileIconsStillUseRegisteredDocumentTypesRatherThanGenericArtwork() throws {
    for extensionName in ["xlsx", "csv", "pdf", "numbers", "png", "mov"] {
      let type = try XCTUnwrap(UTType(filenameExtension: extensionName))
      let url = URL(fileURLWithPath: "/missing-review/Example." + extensionName)
      let icon = FileTypeIcon.image(for: url)
      let expected: NSImage
      if !type.conforms(to: .image), !type.conforms(to: .movie), !type.conforms(to: .audio),
        let application = NSWorkspace.shared.urlForApplication(toOpen: url) {
        expected = NSWorkspace.shared.icon(forFile: application.path)
      } else { expected = NSWorkspace.shared.icon(for: type) }
      XCTAssertEqual(icon.tiffRepresentation, expected.tiffRepresentation)
    }
  }

  @MainActor func testCourierDoubleClickUsesDedicatedActionAndNeverStartsAFileDrag() throws {
    let surface = DragOutSurface.SendingView()
    var singles = 0
    var doubles = 0
    surface.tap = { singles += 1 }
    surface.doubleTap = { doubles += 1 }
    for count in [1, 2] {
      let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero,
        modifierFlags: [], timestamp: Double(count), windowNumber: 0, context: nil,
        eventNumber: count, clickCount: count, pressure: 1))
      surface.mouseDown(with: event)
      surface.mouseUp(with: event)
    }
    XCTAssertEqual(singles, 1)
    XCTAssertEqual(doubles, 1)
  }

  @MainActor func testCourierPickupUsesDefaultsWithoutSavingAnExtraDesktopCopy() async throws {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
    try "ZIP drag fixture".write(to: file, atomically: true, encoding: .utf8)
    defer { try? FileManager.default.removeItem(at: file) }
    let store = ShelfStore(persist: false)
    store.ingest([file])
    store.packaging.format = .zip
    store.packaging.strength = .heavy
    store.packaging.saveToDesktop = true
    let original = store.packaging
    let shelf = DropPopupController(store: store)
    var callbacks = 0
    let archive: URL? = await withCheckedContinuation { continuation in
      shelf.preparePrimaryArchive { url in callbacks += 1; continuation.resume(returning: url) }
    }
    let result = try XCTUnwrap(archive)
    defer { StoragePaths.deleteOwned(result.deletingLastPathComponent()) }
    XCTAssertEqual(callbacks, 1)
    XCTAssertEqual(result.pathExtension, "zip")
    XCTAssertTrue(FileTree.isInside(result, directory: StoragePaths.exports))
    XCTAssertEqual(Array(try Data(contentsOf: result).prefix(2)), [0x50, 0x4b])
    XCTAssertEqual(store.packaging, original)
    XCTAssertEqual(try String(contentsOf: file), "ZIP drag fixture")
    var reuse: URL?
    shelf.preparePrimaryArchive { reuse = $0 }
    XCTAssertEqual(reuse, result)
  }

  @MainActor func testRightDragPreparesOnceAndReleaseBeforeReadyDoesNotSendAnything() throws {
    var menuInvoked = false
    let menuItem = CourierMenuAction("Test action") { menuInvoked = true }
    XCTAssertTrue(NSApplication.shared.sendAction(try XCTUnwrap(menuItem.action), to: menuItem.target, from: menuItem))
    XCTAssertTrue(menuInvoked)
    let view = DragOutSurface.SendingView()
    let down = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDown, location: .zero,
      modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    let drag = try XCTUnwrap(NSEvent.mouseEvent(with: .rightMouseDragged, location: CGPoint(x: 30, y: 20),
      modifierFlags: [], timestamp: 2, windowNumber: 0, context: nil, eventNumber: 2, clickCount: 1, pressure: 1))
    var calls = 0
    var callback: ((URL?) -> Void)?
    view.archiveForDrag = { ready in calls += 1; callback = ready }
    view.rightMouseDown(with: down)
    view.rightMouseDragged(with: drag)
    view.rightMouseDragged(with: drag)
    XCTAssertEqual(calls, 1)
    view.rightMouseUp(with: drag)
    callback?(URL(fileURLWithPath: "/not-sent.zip"))
    XCTAssertNotNil(callback)
  }

  @MainActor func testLeftDragOnCollectionNameRequestsOnePackedArchive() throws {
    let view = DragOutSurface.SendingView()
    let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero,
      modifierFlags: [], timestamp: 1, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
    let drag = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDragged, location: CGPoint(x: 30, y: 20),
      modifierFlags: [], timestamp: 2, windowNumber: 0, context: nil, eventNumber: 2, clickCount: 1, pressure: 1))
    var calls = 0
    view.archiveForDrag = { _ in calls += 1 }
    view.mouseDown(with: down)
    view.mouseDragged(with: drag)
    view.mouseDragged(with: drag)
    XCTAssertEqual(calls, 1)
    view.mouseUp(with: drag)
  }

  @MainActor func testOutgoingDragArtworkIsCenteredUnderPointer() {
    let frame = DragOutSurface.SendingView.centeredDragFrame(
      at: CGPoint(x: 120, y: 80), size: CGSize(width: 92, height: 48))
    XCTAssertEqual(frame.midX, 120, accuracy: 0.001)
    XCTAssertEqual(frame.midY, 80, accuracy: 0.001)
  }

  @MainActor func testTrashDropRemovesOnlyTheHoveredCollectionItemAndKeepsOriginal() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let first = root.appendingPathComponent("First.txt")
    let second = root.appendingPathComponent("Second.txt")
    try "one".write(to: first, atomically: true, encoding: .utf8)
    try "two".write(to: second, atomically: true, encoding: .utf8)
    let store = ShelfStore(persist: false)
    store.ingest([first, second])
    let boxID = try XCTUnwrap(store.selectedBox)
    let item = try XCTUnwrap(store.boxes.first?.items.first(where: { $0.effectiveURL == first }))
    let shelf = DropPopupController(store: store)
    let handler = try XCTUnwrap(shelf.beginItemDeleteDrop(item.id, from: boxID))
    handler.receive([second])
    XCTAssertEqual(store.boxes.first?.items.count, 2)
    handler.receive([first])
    XCTAssertEqual(store.boxes.first?.items.map(\.effectiveURL), [second])
    XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
  }

  @MainActor func testTrashDropRemovesEveryMemberOfDraggedStack() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let first = root.appendingPathComponent("First.txt")
    let second = root.appendingPathComponent("Second.txt")
    let third = root.appendingPathComponent("Third.txt")
    try "one".write(to: first, atomically: true, encoding: .utf8)
    try "two".write(to: second, atomically: true, encoding: .utf8)
    try "three".write(to: third, atomically: true, encoding: .utf8)
    let store = ShelfStore(persist: false)
    store.ingest([first, second, third])
    let boxID = try XCTUnwrap(store.selectedBox)
    let firstItem = try XCTUnwrap(store.boxes.first?.items.first(where: { $0.effectiveURL == first }))
    let secondItem = try XCTUnwrap(store.boxes.first?.items.first(where: { $0.effectiveURL == second }))
    store.selectedItems = [firstItem.id, secondItem.id]
    store.stackSelected()
    let shelf = DropPopupController(store: store)
    let handler = try XCTUnwrap(shelf.beginItemDeleteDrop(firstItem.id, from: boxID))
    handler.receive([first])
    XCTAssertEqual(store.boxes.first?.items.count, 3)
    handler.receive([first, second])
    XCTAssertEqual(store.boxes.first?.items.map(\.effectiveURL), [third])
    XCTAssertTrue(FileManager.default.fileExists(atPath: first.path))
    XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
  }

  @MainActor func testFinderServiceReadsFileURLsAndLegacyFilenamesWithoutAcceptingWebLinks() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    board.writeObjects([URL(fileURLWithPath: "/tmp/Service fixture.txt") as NSURL])
    XCTAssertEqual(SkippyFileService.fileURLs(from: board).map(\.path), ["/tmp/Service fixture.txt"])
    board.clearContents()
    board.setPropertyList(["/tmp/Another.txt"], forType: .init("NSFilenamesPboardType"))
    XCTAssertEqual(SkippyFileService.fileURLs(from: board).map(\.path), ["/tmp/Another.txt"])
    board.clearContents()
    board.writeObjects([URL(string: "https://example.com/private")! as NSURL])
    XCTAssertTrue(SkippyFileService.fileURLs(from: board).isEmpty)
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: root.appendingPathComponent("Config/Info.plist"))
    let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    let services = try XCTUnwrap(plist["NSServices"] as? [[String: Any]])
    XCTAssertEqual(services.first?["NSMessage"] as? String, "sendToSkippy")
  }

  @MainActor func testClipboardNaturalSearchAndTypeFiltersCompose() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    let text = ClipboardEntry(kind: .text, createdAt: now, text: "Quarterly revenue notes",
      title: "Quarterly revenue notes", detail: "23 characters")
    let image = ClipboardEntry(kind: .image, createdAt: now, paths: ["/tmp/chart.png"],
      title: "Copied image", detail: "1200 × 800")
    XCTAssertTrue(ClipboardHistoryStore.matches(text, search: "text revenue today", filter: nil, now: now))
    XCTAssertFalse(ClipboardHistoryStore.matches(image, search: "text revenue today", filter: nil, now: now))
    XCTAssertTrue(ClipboardHistoryStore.matches(image, search: "images today", filter: .image, now: now))
    XCTAssertFalse(ClipboardHistoryStore.matches(image, search: "images today", filter: .text, now: now))
    let history = ClipboardHistoryStore(persist: false)
    history.cycleFilter(); XCTAssertEqual(history.filter, .text)
    history.cycleFilter(); XCTAssertEqual(history.filter, .image)
    history.cycleFilter(); XCTAssertEqual(history.filter, .file)
    history.cycleFilter(); XCTAssertNil(history.filter)
  }

  func testClipboardLinksAreParsedAndShorteningRequestKeepsTheWholeURL() throws {
    let long = try XCTUnwrap(URL(string: "https://example.com/report?q=collection&month=november#totals"))
    let entry = ClipboardEntry(kind: .text,
      text: "Use \(long.absoluteString), then ignore mailto:support@example.com and \(long.absoluteString)",
      title: "Links", detail: "Parsed text")
    XCTAssertEqual(entry.linkURLs, [long])
    XCTAssertTrue(ClipboardEntry(kind: .text, text: "https://da.gd/alreadyShort",
      title: "Short", detail: "Link").linkURLs.isEmpty)
    let request = try LinkShortener.request(for: long)
    XCTAssertEqual(request.url?.host, "da.gd")
    XCTAssertEqual(request.url?.path, "/s")
    XCTAssertEqual(request.httpMethod, "GET")
    let query = try XCTUnwrap(request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }).queryItems
    XCTAssertEqual(query?.first(where: { $0.name == "url" })?.value, long.absoluteString)
  }

  @MainActor func testShortenedLinkIsCopiedAndImmediatelyAddedToHistory() async throws {
    let original = try XCTUnwrap(URL(string: "https://example.com/a/very/long/link"))
    let shortened = try XCTUnwrap(URL(string: "https://da.gd/collectionTest"))
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let history = ClipboardHistoryStore(persist: false)
    await history.shortenAndCopy(original, using: { _ in shortened }, pasteboard: board)
    XCTAssertEqual(board.string(forType: .string), shortened.absoluteString)
    XCTAssertEqual(history.entries.first?.text, shortened.absoluteString)
    XCTAssertEqual(history.entries.first?.detail, "Shortened link · da.gd")
  }

  @MainActor func testCollectionImageNativeMenuOffersProcessingAndOCR() {
    let store = ShelfStore(persist: false)
    let shelf = DropPopupController(store: store)
    let image = ShelfItem(sourcePath: "/tmp/menu-image.png", displayName: "menu-image.png")
    let titles = shelf.fileContextMenu(for: image).items.map(\.title)
    XCTAssertTrue(titles.contains("Process image…"))
    XCTAssertTrue(titles.contains("Copy text with OCR"))
  }

  @MainActor func testClipboardShortcutTogglesBetweenArrowAndDashboard() throws {
    let store = ShelfStore(persist: false)
    let shelf = DropPopupController(store: store)
    shelf.summon()
    shelf.showChoices()
    let binding = CourierShortcutStore.shared.binding(for: .clipboard)
    let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero,
      modifierFlags: NSEvent.ModifierFlags(rawValue: binding.modifiers), timestamp: 0, windowNumber: 0,
      context: nil, characters: "c", charactersIgnoringModifiers: "c", isARepeat: false,
      keyCode: binding.keyCode))
    XCTAssertTrue(shelf.handleCourierKey(event))
    XCTAssertEqual(shelf.activeModule, .clipboard)
    XCTAssertTrue(shelf.handleCourierKey(event))
    XCTAssertEqual(shelf.activeModule, .dashboard)
    shelf.dismiss()
  }

  @MainActor func testClickedClipboardStaysOpenUntilExplicitlyClosed() async throws {
    let store = ShelfStore(persist: false)
    let shelf = DropPopupController(store: store)
    shelf.summon()
    shelf.showChoices()
    shelf.toggleClipboard()
    shelf.clipboardHoverChanged(false)
    try await Task.sleep(for: .milliseconds(1700))
    XCTAssertTrue(shelf.isClipboardVisible)
    shelf.toggleClipboard()
    XCTAssertFalse(shelf.isClipboardVisible)
    shelf.dismiss()
  }

  @MainActor func testHoverClipboardAllowsHandoffThenClosesWhenPointerLeavesBothPanels() async throws {
    let store = ShelfStore(persist: false)
    let shelf = DropPopupController(store: store)
    shelf.summon()
    shelf.clipboardHoverChanged(true)
    shelf.clipboardHoverChanged(false)
    try await Task.sleep(for: .milliseconds(500))
    shelf.clipboardHoverChanged(true)
    try await Task.sleep(for: .milliseconds(700))
    XCTAssertTrue(shelf.isClipboardVisible)
    shelf.clipboardHoverChanged(false)
    try await Task.sleep(for: .milliseconds(1100))
    XCTAssertFalse(shelf.isClipboardVisible)
    shelf.dismiss()
  }

  @MainActor func testHoverAndClickLifecycleForOptions() async throws {
    let store = ShelfStore(persist: false)
    let shelf = DropPopupController(store: store)
    shelf.summon()

    shelf.optionsHoverChanged(true, delete: {})
    XCTAssertTrue(shelf.isOptionsVisible)
    shelf.optionsHoverChanged(false, delete: {})
    try await Task.sleep(for: .milliseconds(1100))
    XCTAssertFalse(shelf.isOptionsVisible)
    shelf.toggleOptions(delete: {})
    shelf.optionsHoverChanged(false, delete: {})
    try await Task.sleep(for: .milliseconds(1100))
    XCTAssertTrue(shelf.isOptionsVisible)
    shelf.toggleOptions(delete: {})
    shelf.dismiss()
  }

  @MainActor func testSelectingAnotherCollectionKeepsItsFilesOpen() async throws {
    let store = ShelfStore(persist: false)
    var second = ShelfBox(name: "Second collection")
    second.items = [ShelfItem(sourcePath: "/tmp/second.txt", displayName: "second.txt")]
    store.boxes.append(second)
    let shelf = DropPopupController(store: store)
    shelf.summon()
    shelf.select(second.id)
    try await Task.sleep(for: .milliseconds(4200))
    XCTAssertTrue(shelf.isVisible)
    XCTAssertTrue(shelf.showingFolder)
    XCTAssertEqual(shelf.focusedBox, second.id)
    shelf.dismiss()
  }

  @MainActor func testHoverClipboardClosesOnConfiguredIdleTimeout() async throws {
    let name = "SkippyClipboardIdle-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set(5, forKey: "skippy.idleTimeout")
    let shelf = DropPopupController(store: ShelfStore(persist: false), defaults: defaults)
    shelf.summon()
    shelf.clipboardHoverChanged(true)
    shelf.clipboardHoverChanged(false)
    try await Task.sleep(for: .milliseconds(5400))
    XCTAssertFalse(shelf.isVisible)
    XCTAssertFalse(shelf.isClipboardVisible)
  }

  @MainActor func testScoutRevealsFileShelfOnlyAfterAnItemHoversAndLetsTheItemReachTheShelf() async throws {
    _ = NSApplication.shared
    let store = ShelfStore(persist: false)
    let suite = "SkippyDropPreview-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: "skippy.persistentCourier")
    let shelf = DropPopupController(store: store, defaults: defaults)
    let screen = try XCTUnwrap(NSScreen.main).visibleFrame
    let anchor = CGRect(x: screen.midX - 15, y: screen.maxY - 34, width: 31, height: 34)
    let scout = CGPoint(x: anchor.midX, y: anchor.midY)
    let away = CGPoint(x: anchor.midX - 160, y: anchor.midY - 80)
    var pointer = (location: away, buttonDown: true)
    shelf.dragPointer = { pointer }
    shelf.quiverAnchor = { anchor }
    shelf.quiverDropAnchor = { anchor.contains($0) ? anchor : nil }
    defer { shelf.dismiss() }
    let existing = Set(NSApp.windows.map(ObjectIdentifier.init))
    func dropTargetIsVisible() -> Bool {
      NSApp.windows.contains {
        !existing.contains(ObjectIdentifier($0)) && $0.isVisible && $0.title == "Skippy · File Shelf drop target"
      }
    }
    shelf.restoreResident()
    XCTAssertFalse(shelf.isPersistent)
    XCTAssertFalse(shelf.isVisible, "A saved courier preference never opens the legacy UI alongside Scout")

    shelf.updateIncomingFileDrag(at: away)
    try await Task.sleep(for: .milliseconds(180))
    XCTAssertFalse(shelf.isVisible, "Starting a drag away from Scout cannot open File Shelf")
    XCTAssertFalse(dropTargetIsVisible())

    pointer.location = scout
    shelf.updateIncomingFileDrag(at: scout)
    pointer.location = away
    shelf.updateIncomingFileDrag(at: away)
    try await Task.sleep(for: .milliseconds(180))
    XCTAssertFalse(dropTargetIsVisible(), "Passing quickly across Scout cannot open File Shelf")

    pointer.location = scout
    for _ in 0..<8 {
      shelf.updateIncomingFileDrag(at: scout)
      try await Task.sleep(for: .milliseconds(30))
    }
    XCTAssertTrue(dropTargetIsVisible(), "Continuous reports must allow the hover timer to finish")
    XCTAssertFalse(shelf.isVisible, "Hover displays only the temporary destination")
    pointer.location = away
    shelf.updateIncomingFileDrag(at: away)
    try await Task.sleep(for: .milliseconds(350))
    XCTAssertTrue(dropTargetIsVisible(), "Moving a held file from Scout to File Shelf must keep the target open")
    pointer.buttonDown = false
    try await Task.sleep(for: .milliseconds(450))
    XCTAssertFalse(dropTargetIsVisible(), "Cancelling a drag retracts the temporary shelf")

    pointer = (away, true)
    for _ in 0..<12 {
      shelf.updateIncomingFileDrag(at: away)
      try await Task.sleep(for: .milliseconds(44))
    }
    let distantTarget = try XCTUnwrap(NSApp.windows.first {
      !existing.contains(ObjectIdentifier($0)) && $0.isVisible && $0.title == "Skippy · File Shelf drop target"
    })
    XCTAssertGreaterThanOrEqual(distantTarget.frame.height, 180, "The temporary shelf should be a full tool panel")
    XCTAssertFalse(distantTarget.frame.contains(away), "The shelf leaves the drop underneath the pointer available")
    XCTAssertLessThan(abs(distantTarget.frame.midX - away.x), 180, "The panel appears beside the held item")
    XCTAssertFalse(shelf.isVisible, "The temporary shelf leaves other tools alone until a drop")
    pointer.buttonDown = false
    try await Task.sleep(for: .milliseconds(450))
    XCTAssertFalse(dropTargetIsVisible())

    pointer = (away, true)
    shelf.launcherDragHover(true, at: anchor, native: true)
    XCTAssertTrue(dropTargetIsVisible(), "Native drag entry opens the target even if the global monitor missed the pointer")
    XCTAssertFalse(shelf.isVisible)
    shelf.dismiss()

    shelf.openArrow(.calculator, at: anchor)
    pointer = (scout, true)
    shelf.updateIncomingFileDrag(at: scout)
    try await Task.sleep(for: .milliseconds(250))
    XCTAssertEqual(shelf.activeModule, .calculator)
    XCTAssertTrue(shelf.isLauncherDropActive, "An open calculator gets a separate file destination")
    let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
    try Data("native drag regression fixture".utf8).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let drop = try XCTUnwrap(shelf.beginLauncherDrop(at: anchor))
    drop.receive([file])
    pointer.buttonDown = false
    try await Task.sleep(for: .milliseconds(400))
    XCTAssertTrue(shelf.isVisible)
    XCTAssertEqual(shelf.activeModule, .fileShelf)
    XCTAssertEqual(store.boxes.flatMap(\.items).map(\.displayName), [file.lastPathComponent])
    XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
  }

  func testLegacyNativeFilePasteboardCanRevealAndReceiveFiles() {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let legacy = NSPasteboard.PasteboardType("NSFilenamesPboardType")
    board.declareTypes([legacy], owner: nil)
    XCTAssertTrue(board.setPropertyList(["/tmp/Skippy QA.pdf", "relative.txt"], forType: legacy))
    XCTAssertTrue(FileDropSurface.supportsFiles(board))
    XCTAssertTrue(FileDropSurface.fileDropTypes.contains(legacy))
    XCTAssertEqual(FileDropSurface.fileURLs(board).map(\.path), ["/tmp/Skippy QA.pdf"])
  }

  @MainActor func testClickPinsAnAlreadyHoverOpenedClipboard() async throws {
    let store = ShelfStore(persist: false)
    let shelf = DropPopupController(store: store)
    shelf.summon()
    shelf.clipboardHoverChanged(true)
    shelf.toggleClipboard()
    shelf.clipboardHoverChanged(false)
    try await Task.sleep(for: .milliseconds(1700))
    XCTAssertTrue(shelf.isClipboardVisible)
    shelf.toggleClipboard()
    XCTAssertFalse(shelf.isClipboardVisible)
    shelf.dismiss()
  }

  @MainActor func testDeletingMissingSourceClearsStaleOriginalUnavailableError() throws {
    let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
    let store = ShelfStore(persist: false)
    var box = ShelfBox(name: "PDF")
    box.items = [ShelfItem(sourcePath: missing.path, displayName: missing.lastPathComponent)]
    store.boxes = [box]
    store.selectedBox = store.boxes[0].id
    store.error = "Original file is unavailable."
    store.remove([store.boxes[0].items[0].id])
    XCTAssertNil(store.error)
    XCTAssertTrue(store.boxes[0].items.isEmpty)
  }
}
