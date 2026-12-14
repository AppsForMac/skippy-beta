import XCTest
@testable import SkippyApp
import SkippyCore

final class ShelfNameSuggesterTests: XCTestCase {
  func testUsesMeaningfulSharedPrefixWithoutReadingFileContents() {
    let items = ["Launch hero.png", "Launch hero mobile.png"].map {
      ShelfItem(sourcePath: "/private/\($0)", displayName: $0)
    }
    XCTAssertEqual(ShelfNameSuggester.suggest(for: items), "Launch hero · 2 files")
  }

  func testFallsBackToTypeAndStableLocalDate() {
    let items = ["IMG_1.jpg", "DSC_2.png"].map {
      ShelfItem(sourcePath: "/private/\($0)", displayName: $0)
    }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let date = Date(timeIntervalSince1970: 1_767_225_600)
    XCTAssertEqual(ShelfNameSuggester.suggest(for: items, date: date, calendar: calendar), "Images · Jan 1")
  }

  func testEmptyCollectionHasNoSuggestion() {
    XCTAssertNil(ShelfNameSuggester.suggest(for: []))
  }
}
