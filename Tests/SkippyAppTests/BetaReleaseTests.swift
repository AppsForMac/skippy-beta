import AppKit
import SwiftUI
import SkippyCore
import XCTest
@testable import SkippyApp

@MainActor final class BetaReleaseTests: XCTestCase {
  private func temporaryFolder() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    addTeardownBlock { try FileManager.default.removeItem(at: root) }
    return root
  }

  private func settings() throws -> UserDefaults {
    let name = "SkippyTest." + UUID().uuidString
    addTeardownBlock { UserDefaults.standard.removePersistentDomain(forName: name) }
    return try XCTUnwrap(UserDefaults(suiteName: name))
  }

  func testBuild25LibraryUpgradeKeepsSelectionBinAndOriginal() throws {
    let root = try temporaryFolder()
    let old = root.appendingPathComponent(BetaUpgrade.previousNamespace + "s.json")
    let current = root.appendingPathComponent("collections.json")
    var box = ShelfBox(name: "Project A")
    box.items = [ShelfItem(sourcePath: "/sample.txt", displayName: "sample.txt")]
    let trash = TrashedCollection(box: ShelfBox(name: "Project B"))
    try CollectionStore.save(.init(boxes: [box], selectedBox: box.id, trashedBoxes: [trash]), to: old)
    let bytes = try Data(contentsOf: old)
    try BetaUpgrade.copyLibrary(to: current)
    let copy = try CollectionStore.read(from: current)
    XCTAssertEqual(copy.selectedBox, box.id)
    XCTAssertEqual(copy.boxes, [box])
    XCTAssertEqual(copy.trashedBoxes, [trash])
    try CollectionStore.save(.init(boxes: [], selectedBox: nil), to: current)
    try BetaUpgrade.copyLibrary(to: current)
    XCTAssertTrue(try CollectionStore.read(from: current).boxes.isEmpty)
    XCTAssertEqual(try Data(contentsOf: old), bytes)
  }

  func testUnreadableLibraryDoesNotSilentlyBecomeEmpty() throws {
    let root = try temporaryFolder()
    let old = root.appendingPathComponent(BetaUpgrade.previousNamespace + "s.json")
    let current = root.appendingPathComponent("collections.json")
    try Data("not JSON".utf8).write(to: old)
    XCTAssertThrowsError(try BetaUpgrade.copyLibrary(to: current))
    XCTAssertFalse(FileManager.default.fileExists(atPath: current.path))
    XCTAssertEqual(try String(contentsOf: old), "not JSON")
  }

  func testUpgradePreservesUserContentAndRewritesOnlyIdentifiers() throws {
    let defaults = try settings()
    let old = BetaUpgrade.previousNamespace
    let note = "My " + old + " reference"
    defaults.set(note, forKey: old + ".notch.note")
    defaults.set(3, forKey: old + ".idleTimeout")
    defaults.set(10, forKey: "skippy.idleTimeout")
    let folderID = UUID()
    let watch = [["path": "/tmp/" + old, old + "ID": folderID.uuidString]]
    defaults.set(try JSONEncoder().encode(watch), forKey: old + ".watchedFolders")
    defaults.set(try JSONEncoder().encode([QuickPin(id: old, position: .top)]), forKey: "skippy.quickPins")
    defaults.set(try JSONSerialization.data(withJSONObject: [["kind": old, "pinned": true, "size": "2×2"]]),
                 forKey: old + "s.widgets.v2")
    defaults.set(Data([7]), forKey: "skippy.shortcut.arrow." + old)
    BetaUpgrade.copyPreferences(defaults)
    XCTAssertEqual(defaults.string(forKey: "skippy.notch.note"), note)
    XCTAssertEqual(defaults.integer(forKey: "skippy.idleTimeout"), 10)
    XCTAssertEqual(defaults.data(forKey: "skippy.shortcut.arrow.fileShelf"), Data([7]))
    XCTAssertEqual(QuickPinStore(defaults: defaults).pins.first?.module, .fileShelf)
    XCTAssertEqual(NotchWidgetStore(defaults: defaults).widgets.first?.kind, .fileShelf)
    let folder = try XCTUnwrap(WatchedFolders(defaults: defaults).folders.first)
    XCTAssertEqual(folder.collectionID, folderID)
    XCTAssertEqual(folder.path, "/tmp/" + old)
    defaults.removeObject(forKey: "skippy.notch.note")
    BetaUpgrade.copyPreferences(defaults)
    XCTAssertNil(defaults.string(forKey: "skippy.notch.note"))
  }

  func testDuplicatePinsAndRecentActionsCannotCrashRanking() throws {
    let defaults = try settings()
    let first = QuickPin(id: "notes", position: .right)
    let second = QuickPin(id: "notes", position: .left)
    defaults.set(try JSONEncoder().encode([first, second]), forKey: "skippy.quickPins")
    XCTAssertEqual(QuickPinStore(defaults: defaults).pins, [first])
    let action = RecentCollectionAction(id: "convert.png", title: "PNG", symbol: "photo", lastUsed: Date(), useCount: .max)
    defaults.set(try JSONEncoder().encode([action, action]), forKey: "skippy.recentActions.v1")
    let store = RecentActionStore(defaults: defaults)
    XCTAssertEqual(store.prioritize([.jpeg, .png]), [.png, .jpeg])
    store.record(id: action.id, title: action.title, symbol: action.symbol)
    XCTAssertEqual(store.actions.first?.useCount, Int.max)
  }

  func testOriginalActionsRequireUnchangedIndependentFiles() throws {
    let dir = try temporaryFolder()
    let input = dir.appendingPathComponent("source.txt")
    let output = dir.appendingPathComponent("result.txt")
    try Data("original".utf8).write(to: input)
    try Data("output".utf8).write(to: output)
    let state = ShelfFileActionState(urls: [input])
    state.result = [output]
    state.sourceIdentity = .init(input)
    state.resultIdentity = .init(output)
    XCTAssertTrue(state.canChangeOriginal)
    try Data("edited output".utf8).write(to: output, options: .atomic)
    XCTAssertFalse(state.canChangeOriginal)
    state.resultIdentity = .init(output)
    try Data("edited source".utf8).write(to: input, options: .atomic)
    XCTAssertFalse(state.canChangeOriginal)
    state.sourceIdentity = .init(input)
    state.result = [input]
    state.resultIdentity = .init(input)
    XCTAssertFalse(state.canChangeOriginal)
  }

  func testCleanupRejectsRootsAndRedirectedDirectories() throws {
    let dir = try temporaryFolder()
    let cache = dir.appendingPathComponent("cache", isDirectory: true)
    let elsewhere = dir.appendingPathComponent("other", isDirectory: true)
    for url in [cache, elsewhere] { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    let alias = cache.appendingPathComponent("alias")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: elsewhere)
    XCTAssertTrue(StoragePaths.owns(cache.appendingPathComponent("copy"), under: cache))
    XCTAssertFalse(StoragePaths.owns(cache, under: cache))
    XCTAssertFalse(StoragePaths.owns(cache.appendingPathComponent("child/.."), under: cache))
    XCTAssertFalse(StoragePaths.owns(alias.appendingPathComponent("copy"), under: alias))
    XCTAssertFalse(StoragePaths.owns(alias, under: cache))
  }

  #if SKIPPY_TESTING
  func testCleanupKeepsHistoryImagesAndRemovesAbandonedCopies() throws {
    try StoragePaths.createDirectories()
    let images = StoragePaths.received.appendingPathComponent("Clipboard", isDirectory: true)
    try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
    let image = images.appendingPathComponent(UUID().uuidString + ".png")
    let abandoned = StoragePaths.received.appendingPathComponent(UUID().uuidString)
    for url in [image, abandoned] { try Data([1]).write(to: url) }
    defer { try? FileManager.default.removeItem(at: image) }
    let expired = images.appendingPathComponent(UUID().uuidString + ".png")
    try Data([2]).write(to: expired)
    let history = [ClipboardEntry(kind: .image, paths: [image.path], title: "Image", detail: "Test")]
    try JSONEncoder().encode(history).write(to: StoragePaths.history)
    defer { try? FileManager.default.removeItem(at: StoragePaths.history) }
    let future = Date().addingTimeInterval(60)
    _ = try CacheCare.removeUnused(boxes: [], olderThan: future)
    XCTAssertTrue(FileManager.default.fileExists(atPath: image.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: abandoned.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: expired.path))
    try Data("unreadable".utf8).write(to: StoragePaths.history)
    XCTAssertThrowsError(try CacheCare.removeUnused(boxes: [], olderThan: future))
    XCTAssertTrue(FileManager.default.fileExists(atPath: image.path))
  }
  #endif

  func testShelfAndSettingsTextContrastInBothAppearances() {
    for scheme in [ColorScheme.light, .dark] {
      var environment = EnvironmentValues()
      environment.colorScheme = scheme
      func luminance(_ color: Color) -> Double {
        let rgb = color.resolve(in: environment)
        return 0.2126 * Double(rgb.linearRed) + 0.7152 * Double(rgb.linearGreen) + 0.0722 * Double(rgb.linearBlue)
      }
      let background = luminance(Ink.cream)
      XCTAssertEqual(luminance(Ink.text) > background, scheme == .dark)
      for label in [Ink.text, Ink.secondary] {
        let value = luminance(label)
        let ratio = (max(value, background) + 0.05) / (min(value, background) + 0.05)
        XCTAssertGreaterThanOrEqual(ratio, 4.5)
      }
    }
  }

  func testFinderServiceNamesMatchRuntimeSelectors() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let data = try Data(contentsOf: root.appendingPathComponent("Config/Info.plist"))
    let config = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    let services = try XCTUnwrap(config["NSServices"] as? [[String: Any]])
    XCTAssertEqual(services.count, 3)
    for service in services {
      let name = try XCTUnwrap(service["NSMessage"] as? String)
      XCTAssertTrue(SkippyFileService.shared.responds(to: NSSelectorFromString(name + ":userData:error:")), name)
    }
  }
}
