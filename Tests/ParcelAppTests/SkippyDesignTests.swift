import AppKit
import XCTest
@testable import ParcelApp

@MainActor final class SkippyDesignTests: XCTestCase {
  private let screen = CGRect(x: 0, y: 0, width: 1920, height: 1050)

  private func points(_ center: CGPoint, _ offsets: [CGPoint]) -> [CGPoint] {
    offsets.map { CGPoint(x: center.x + $0.x, y: center.y + $0.y) }
  }

  func testOpenWheelIsOneEvenRingAwayFromEdges() {
    let center = CGPoint(x: screen.midX, y: screen.midY)
    let usable = screen.insetBy(dx: 27, dy: 27)
    let wheel = QuickPinLayout.wheel(count: 20, center: center, usable: usable, startRadius: 92, spacing: 50, ringGap: 54)
    XCTAssertEqual(wheel.offsets.count, 20)
    let radii = wheel.offsets.map { hypot($0.x, $0.y) }
    for r in radii { XCTAssertEqual(r, radii[0], accuracy: 0.5, "A complete wheel keeps one radius") }
    let angles = wheel.offsets.map { atan2($0.y, $0.x) }
    let steps = zip(angles, angles.dropFirst() + [angles[0]]).map { a, b -> CGFloat in
      var d = a - b
      while d < 0 { d += 2 * .pi }
      return d
    }
    for step in steps { XCTAssertEqual(step, 2 * .pi / 20, accuracy: 0.01, "Tools are evenly spaced") }
  }

  func testWheelNearEveryEdgeFansIntoAnEvenOnScreenArc() {
    let usable = screen.insetBy(dx: 27, dy: 27)
    let spots = [CGPoint(x: 60, y: screen.midY), CGPoint(x: screen.maxX - 60, y: screen.midY),
                 CGPoint(x: screen.midX, y: 60), CGPoint(x: screen.midX, y: screen.maxY - 60),
                 CGPoint(x: 70, y: 70), CGPoint(x: screen.maxX - 70, y: screen.maxY - 70)]
    for center in spots {
      for count in [3, 9, 21] {
        let wheel = QuickPinLayout.wheel(count: count, center: center, usable: usable, startRadius: 92, spacing: 50, ringGap: 54)
        XCTAssertEqual(wheel.offsets.count, count, "All \(count) tools are placed at \(center)")
        let placed = points(center, wheel.offsets)
        for p in placed { XCTAssertTrue(usable.insetBy(dx: -1, dy: -1).contains(p), "\(p) stays on screen from \(center)") }
        for (i, a) in placed.enumerated() {
          for b in placed[(i + 1)...] {
            XCTAssertGreaterThanOrEqual(hypot(a.x - b.x, a.y - b.y), 44, "Tiles never overlap near \(center)")
          }
        }
        // Within each ring, neighbours sit the same distance apart.
        let rings = Dictionary(grouping: wheel.offsets) { Int((hypot($0.x, $0.y)).rounded()) }
        for ring in rings.values where ring.count > 2 {
          let gaps = zip(ring, ring.dropFirst()).map { hypot($0.x - $1.x, $0.y - $1.y) }
          for g in gaps { XCTAssertEqual(g, gaps[0], accuracy: 1.5, "Even spacing on an arc near \(center)") }
        }
      }
    }
  }

  func testEveryToolHasItsOwnColour() {
    let tools = NotchModule.allCases.filter { $0 != .dashboard }
    for (i, a) in tools.enumerated() {
      for b in tools[(i + 1)...] {
        let ha = a.hue, hb = b.hue
        let hueGap = min(abs(ha.hue - hb.hue), 1 - abs(ha.hue - hb.hue))
        let distinct = hueGap > 0.02 || abs(ha.saturation - hb.saturation) > 0.1 || abs(ha.brightness - hb.brightness) > 0.1
        XCTAssertTrue(distinct, "\(a) and \(b) need different colours")
      }
    }
  }

  func testToolOrbsRenderWithoutSquareCorners() throws {
    let image = SkippyIcon.tile(.calculator, size: 40)
    let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
    // Corners of an orb image stay transparent; a square tile or clipped shadow would fill them.
    for (x, y) in [(1, 1), (rep.pixelsWide - 2, 1), (1, rep.pixelsHigh - 2), (rep.pixelsWide - 2, rep.pixelsHigh - 2)] {
      XCTAssertLessThan(rep.colorAt(x: x, y: y)?.alphaComponent ?? 0, 0.05)
    }
    let middle = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 4)
    XCTAssertGreaterThan(middle?.alphaComponent ?? 0, 0.9)
  }

  func testConvertSheetKeepsHeaderAndHintAsCancelZones() {
    for count in 1...6 {
      let bounds = CGRect(x: 0, y: 0, width: DragConvertGeometry.width(for: count), height: DragConvertGeometry.height)
      let geometry = DragConvertGeometry(count: count)
      for index in 0..<count {
        let card = geometry.targetRect(for: index, in: bounds)
        XCTAssertGreaterThanOrEqual(card.width, 80, "Cards stay large enough to aim at")
        XCTAssertEqual(geometry.index(at: CGPoint(x: card.midX, y: card.midY), in: bounds), index)
      }
      XCTAssertNil(geometry.index(at: CGPoint(x: bounds.midX, y: bounds.maxY - 10), in: bounds))
      XCTAssertNil(geometry.index(at: CGPoint(x: bounds.midX, y: 6), in: bounds))
    }
  }
}
