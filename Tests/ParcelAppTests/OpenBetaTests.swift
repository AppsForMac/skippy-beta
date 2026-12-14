import AppKit
import ParcelCore
import XCTest
@testable import ParcelApp

@MainActor final class OpenBetaTests: XCTestCase {
  func testBetaToolInventory() {
    let tools = NotchModule.allCases.filter { $0 != .dashboard }
    XCTAssertEqual(Set(tools.map(\.title)), [
      "File Shelf", "Clipboard", "Extract text", "Pick colour", "Temporal", "Notes",
      "QR tools", "Search", "Quick Launch", "Music", "Downloads", "Stay awake",
      "Recent actions", "Mac", "Calendar", "Calculator", "Screenshots", "Draw on screen",
      "Convert files", "Compress files", "Extract archive"
    ])
    XCTAssertEqual(QuiverSurface.allCases.count, 8)
    XCTAssertEqual(WorkspaceCaptureMode.allCases, [.area, .window, .display, .multiple])
  }

  func testFreshShelfCanCopyLocalFile() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("Sample.txt")
    try "Skippy".write(to: file, atomically: true, encoding: .utf8)
    let store = ParcelStore(persist: false)
    var box = ParcelBox(name: "Documents")
    box.items = [ParcelItem(sourcePath: file.path, displayName: file.lastPathComponent)]
    store.boxes = [box]
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    XCTAssertEqual(try store.copyShelfFiles(in: box.id, to: board), 1)
    XCTAssertEqual(ParcelFileService.fileURLs(from: board).first?.lastPathComponent, "Sample.txt")
  }
}
