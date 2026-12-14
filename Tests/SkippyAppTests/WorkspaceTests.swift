import AppKit
import SkippyCore
import ScreenCaptureKit
import XCTest
@testable import SkippyApp

final class WorkspaceTests: XCTestCase {
  @MainActor func testCalculatorKeysWorkWithoutAnActiveTextEditor() throws {
    let model = WorkspaceCalculation.shared
    model.press("AC")
    defer { model.press("AC") }
    let shelf = DropPopupController(store: ShelfStore(persist: false))
    for key in ["1", "2", "*", "3", "="] {
      let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
        timestamp: 0, windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key,
        isARepeat: false, keyCode: 0))
      XCTAssertTrue(shelf.handleCalculatorInput(event, editing: false))
    }
    XCTAssertEqual(model.result, "36")
  }

  func testScientificCalculatorHasRightAssociativePowersAndRejectsInvalidFunctions() throws {
    var expression = NotchCalculator("-2^2 + 2^3^2 + sqrt(16) + cos(π)")
    XCTAssertEqual(expression.evaluate(), 511)
    var invalid = NotchCalculator("sqrt(-1)")
    XCTAssertNil(invalid.evaluate())
    var factorial = NotchCalculator("fact(5) + e")
    XCTAssertEqual(try XCTUnwrap(factorial.evaluate()), 120 + M_E, accuracy: 0.0001)
    var nonIntegerFactorial = NotchCalculator("fact(2.5)")
    XCTAssertNil(nonIntegerFactorial.evaluate())
  }

  @MainActor func testCalculatorStartsFreshAfterEqualsAndContinuesWithAnOperator() {
    let calculator = WorkspaceCalculation()
    calculator.edit("420*1.19")
    calculator.evaluate()
    XCTAssertEqual(calculator.committed?.expression, "420*1.19")
    XCTAssertEqual(calculator.result, "499.8")
    XCTAssertTrue(calculator.input.isEmpty)
    calculator.press("7")
    XCTAssertEqual(calculator.result, "7")
    calculator.evaluate()
    calculator.edit("+")
    XCTAssertEqual(calculator.input, "7+")
    calculator.press("3")
    calculator.evaluate()
    calculator.press("±")
    XCTAssertEqual(calculator.result, "-10")
    calculator.press("AC")
    XCTAssertEqual(calculator.result, "0")
  }

  func testGridKeepsNativePixelDimensions() throws {
    func image(_ width: Int, _ height: Int) throws -> CGImage {
      let buffer = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      buffer.fill(CGRect(x: 0, y: 0, width: width, height: height))
      return try XCTUnwrap(buffer.makeImage())
    }
    let images = try [image(81, 40), image(59, 66), image(40, 27), image(87, 74)]
    let result = try XCTUnwrap(CaptureComposition.combine(images, columns: 2))
    XCTAssertEqual(result.width, 168)
    XCTAssertEqual(result.height, 140)
    XCTAssertEqual(CaptureComposition.pixelRect(CGRect(x: 5, y: 2, width: 9, height: 8),
      canvas: CGSize(width: 40.5, height: 20), image: images[0]), CGRect(x: 10, y: 4, width: 18, height: 16))
  }

  @MainActor func testCalculatorKeepsChainedPrecisionAndNormalizesKeypadMinus() {
    let calculator = WorkspaceCalculation()
    calculator.edit("1000000000001")
    calculator.evaluate()
    calculator.edit("−1000000000000")
    XCTAssertEqual(calculator.result, "1")
    calculator.edit("0.1 + 0.2")
    XCTAssertEqual(calculator.result, "0.3")
    calculator.edit("1e−3")
    XCTAssertEqual(calculator.result, "0.001")
    calculator.edit("1 2")
    XCTAssertNil(calculator.result)
  }

  @MainActor func testClipboardRoundTripsWhitespaceAndPreservesExistingCopyForMissingFile() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let store = ClipboardHistoryStore(persist: false)
    let text = "  indented\n\n"
    board.setString(text, forType: .string)
    store.capture(board)
    let original = try XCTUnwrap(store.entries.first)
    board.clearContents()
    store.copy(original, to: board)
    XCTAssertEqual(board.string(forType: .string), text)
    store.copy(ClipboardEntry(kind: .file, paths: ["/private/tmp/\(UUID())"], title: "Missing", detail: ""), to: board)
    XCTAssertEqual(board.string(forType: .string), text)
  }

  @MainActor func testDirectCaptureRequestsPermissionOnlyOnceAndReusesTheGrant() throws {
    let suite = "CapturePermission-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var prompts = 0
    let request = { prompts += 1; return false }
    XCTAssertFalse(ScreenCaptureWorkspace.requestDirectCapture(defaults: defaults, preflight: { false }, request: request))
    XCTAssertFalse(ScreenCaptureWorkspace.requestDirectCapture(defaults: defaults, preflight: { false }, request: request))
    XCTAssertTrue(ScreenCaptureWorkspace.requestDirectCapture(defaults: defaults, preflight: { true }, request: request))
    XCTAssertEqual(prompts, 1)
  }

  @MainActor func testExtractorShowsPlainClipboardTextAndSkipsConcealedItems() async {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let tools = NotchToolStore()
    let text = "  Copy from anywhere\nSecond line  "
    board.setString(text, forType: .string)
    await tools.extractFromClipboard(board)
    XCTAssertEqual(tools.ocrText, text)
    XCTAssertEqual(board.string(forType: .string), text)

    board.addTypes([.init("org.nspasteboard.ConcealedType")], owner: nil)
    await tools.extractFromClipboard(board)
    XCTAssertTrue(tools.ocrText.isEmpty)
    XCTAssertNotNil(tools.ocrMessage)
  }

  @MainActor func testCaptureDenialLeavesExistingImagesAndProvidesRecovery() throws {
    let store = NotchToolStore()
    let context = try XCTUnwrap(CGContext(data: nil, width: 10, height: 10, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    store.acceptCaptures(.success([try XCTUnwrap(context.makeImage())]))
    let denied = NSError(domain: SCStreamErrorDomain, code: SCStreamError.userDeclined.rawValue)
    store.acceptCaptures(.failure(ScreenCaptureWorkspace.captureFailure(denied)))
    XCTAssertEqual(store.captures.count, 1)
    XCTAssertTrue(store.captureFailed)
    XCTAssertTrue(store.captureNeedsPermission)
    store.resetCaptureFeedback()
    store.acceptCaptures(.success([]))
    XCTAssertNil(store.captureMessage)
    XCTAssertEqual(store.captures.count, 1)
  }

  @MainActor func testQuickPinsPersistVisibilityAndSwapOverlappingSlots() throws {
    let name = "Skippy.Workspace." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let store = QuickPinStore(defaults: defaults)
    store.toggle(NotchModule.music.id)
    store.toggle(NotchModule.color.id)
    store.position(NotchModule.music.id, at: .upperLeft)
    store.setVisibility(NotchModule.music.id, always: true)
    let reopened = QuickPinStore(defaults: defaults)
    XCTAssertEqual(reopened.pins.map(\.position), [.upperLeft, .upperRight])
    XCTAssertTrue(reopened.isAlwaysVisible(reopened.pins[0]))
    XCTAssertFalse(reopened.isAlwaysVisible(reopened.pins[1]))
    reopened.move(NotchModule.music.id, to: CGPoint(x: 132, y: -72), on: "display-A")
    reopened.move(NotchModule.music.id, to: CGPoint(x: 85, y: -20), on: "display-B")
    let moved = QuickPinStore(defaults: defaults)
    XCTAssertEqual(moved.pins[0].displayOffsets?["display-A"], CGPoint(x: 132, y: -72))
    XCTAssertEqual(moved.pins[0].displayOffsets?["display-B"], CGPoint(x: 85, y: -20))
    moved.resetOffsets()
    let reset = QuickPinStore(defaults: defaults)
    XCTAssertTrue(reset.pins.allSatisfy { $0.displayOffsets == nil })
    XCTAssertEqual(reset.pins.map(\.id), reopened.pins.map(\.id))
    XCTAssertTrue(reset.isAlwaysVisible(reset.pins[0]))
  }

  func testQuickPinsFillAdditionalRingsWithoutOverlappingScoutOrAnAttachedBar() throws {
    let bounds = CGRect(x: -1280, y: 0, width: 1280, height: 720)
    let launchers = [
      CGRect(x: -140, y: 330, width: 60, height: 60),
      CGRect(x: -31, y: 245, width: 31, height: 170),
      CGRect(x: -180, y: 686, width: 155, height: 34)
    ]
    for launcher in launchers {
      let center = CGPoint(x: launcher.midX, y: launcher.midY)
      let layout = QuickPinLayout(center: center, bounds: bounds, launcher: launcher, diameter: 42)
      var occupied: [CGPoint] = []
      for index in 0..<25 {
        let slots = QuickPinPosition.allCases
        let offset = slots[index % slots.count].offset
        let desired = CGPoint(x: center.x + offset.x, y: center.y + offset.y)
        let pin = try XCTUnwrap(layout.place(desired, avoiding: occupied))
        let frame = CGRect(x: pin.x - 21, y: pin.y - 21, width: 42, height: 42)
        XCTAssertTrue(bounds.contains(frame))
        XCTAssertFalse(frame.intersects(launcher))
        XCTAssertTrue(occupied.allSatisfy { hypot($0.x - pin.x, $0.y - pin.y) >= 54 })
        occupied.append(pin)
      }
    }
  }

  @MainActor func testQuickLaunchMigratesSavedAppsAndPersistsOrdering() throws {
    let name = "Skippy.QuickLaunch." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let previous = PinnedNotchApp(bundleIdentifier: "com.apple.TextEdit", name: "TextEdit")
    defaults.set(try JSONEncoder().encode([previous]), forKey: NotchToolStore.pinnedAppsPreference)
    let tools = NotchToolStore(defaults: defaults)
    XCTAssertEqual(tools.quickLaunchApps.prefix(2), [.defaultMail, .defaultBrowser])
    XCTAssertEqual(tools.quickLaunchApps.last, previous)
    tools.moveQuickLaunchApp(previous, by: -1)
    tools.removeQuickLaunchApp(.defaultMail)
    let reopened = NotchToolStore(defaults: defaults)
    XCTAssertEqual(reopened.quickLaunchApps, tools.quickLaunchApps)
    XCTAssertEqual(reopened.pinnedApps, [previous])
  }

  @MainActor func testPreviouslyAddedAppsMigrateToLauncherPinsOnlyOnce() throws {
    let name = "Skippy.AppPins." + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let app = PinnedNotchApp(bundleIdentifier: "com.apple.TextEdit", name: "TextEdit")
    defaults.set(try JSONEncoder().encode([app]), forKey: NotchToolStore.pinnedAppsPreference)
    let tools = NotchToolStore(defaults: defaults)
    XCTAssertTrue(tools.launcherPins.contains(app.id))
    tools.launcherPins.remove(app.id)
    let reopened = NotchToolStore(defaults: defaults)
    XCTAssertFalse(reopened.launcherPins.contains(app.id))
    reopened.pinApp(app)
    reopened.pinApp(app)
    XCTAssertEqual(reopened.launcherPins.pins.map(\.id), [app.id])
  }

  func testZIPRoundTripThroughShelfPreparation() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
    defer { try? FileManager.default.removeItem(at: url) }
    let bytes = Data("Archive fixture".utf8)
    try bytes.write(to: url)
    let token = CancellationToken()
    let zip = try ShelfArchivePipeline.compress([url], format: .zip, strength: .balanced, token: token) { _, _ in }
    defer { _ = StoragePaths.deleteOwned(zip.ownedRoot) }
    let restored = try ShelfArchivePipeline.extractZIP(zip.url, token: token)
    defer { _ = StoragePaths.deleteOwned(restored.ownedRoot) }
    XCTAssertEqual(try Data(contentsOf: restored.url.appendingPathComponent(url.lastPathComponent)), bytes)
  }

  func testEveryArrowHasADistinctDefaultGlobalShortcut() {
    let keys = WorkspaceShortcut.all.map { $0.defaultValue }
    let combinations = Set(keys.map { "\($0.keyCode):\($0.modifiers)" })
    XCTAssertEqual(combinations.count, keys.count)
    XCTAssertTrue(keys.allSatisfy(\.isValid))
  }
}
