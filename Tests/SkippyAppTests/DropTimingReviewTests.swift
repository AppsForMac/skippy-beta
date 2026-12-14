import AppKit
import XCTest
@testable import SkippyApp

@MainActor final class DropTimingReviewTests: XCTestCase {
  func testReleaseLatency() async throws {
    _ = NSApplication.shared
    let store = ShelfStore(persist: false)
    let suite = "SkippyDropProbe-" + UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let shelf = DropPopupController(store: store, defaults: defaults)
    defer { shelf.dismiss() }
    let screen = try XCTUnwrap(NSScreen.main).visibleFrame
    let anchor = CGRect(x: screen.midX - 15, y: screen.maxY - 34, width: 31, height: 34)
    let scout = CGPoint(x: anchor.midX, y: anchor.midY)
    let away = CGPoint(x: anchor.midX - 160, y: anchor.midY - 80)
    var pointer = (location: away, buttonDown: true)
    shelf.dragPointer = { pointer }
    shelf.quiverAnchor = { anchor }
    shelf.quiverDropAnchor = { anchor.contains($0) ? anchor : nil }
    func visible() -> Bool {
      NSApp.windows.contains { $0.isVisible && $0.title == "Skippy · File Shelf drop target" }
    }
    for i in 0..<16 {
      let near = i % 2 == 0
      pointer = (near ? scout : away, true)
      for _ in 0..<(near ? 8 : 12) {
        shelf.updateIncomingFileDrag(at: pointer.location)
        try await Task.sleep(for: .milliseconds(near ? 30 : 44))
      }
      if near {
        pointer.location = away
        shelf.updateIncomingFileDrag(at: away)
        try await Task.sleep(for: .milliseconds(350))
      }
      XCTAssertTrue(visible(), "Missing destination before release")
      let t0 = ProcessInfo.processInfo.systemUptime
      pointer.buttonDown = false
      func elapsed() -> Double { (ProcessInfo.processInfo.systemUptime - t0) * 1000 }
      while visible() && elapsed() < 2500 { try await Task.sleep(for: .milliseconds(10)) }
      let measured = Int(elapsed().rounded())
      print("CANCEL_MS", i, near ? "scout" : "dwell", measured, visible() ? "still-visible" : "closed")
      XCTAssertFalse(visible(), "Destination remained visible after the observation period")
      XCTAssertTrue(store.boxes.flatMap(\.items).isEmpty)
      XCTAssertFalse(shelf.isVisible)
    }
  }
}
