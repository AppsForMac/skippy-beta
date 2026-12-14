import Foundation
import XCTest
@testable import ParcelCore

final class QuiverGeometryTests: XCTestCase {
  func testKeyboardNavigationUsesScreenDirectionOnReversedStrips() {
    let rightToLeft = [CGPoint(x: 90, y: 5), CGPoint(x: 60, y: 5), CGPoint(x: 30, y: 5)]
    XCTAssertEqual(ToolNavigationDirection.left.next(in: rightToLeft, from: 0), 1)
    XCTAssertEqual(ToolNavigationDirection.right.next(in: rightToLeft, from: 2), 1)
    XCTAssertNil(ToolNavigationDirection.right.next(in: rightToLeft, from: 0))
    let growsUp = [CGPoint(x: 5, y: 30), CGPoint(x: 5, y: 60), CGPoint(x: 5, y: 90)]
    let growsDown = Array(growsUp.reversed())
    XCTAssertEqual(ToolNavigationDirection.up.next(in: growsUp, from: 0), 1)
    XCTAssertEqual(ToolNavigationDirection.up.next(in: growsDown, from: 2), 1)
    XCTAssertEqual(ToolNavigationDirection.down.next(in: growsUp, from: 2), 1)
    XCTAssertEqual(ToolNavigationDirection.down.next(in: growsDown, from: 0), 1)
  }

  func testDrawerArrowNavigationKeepsTheRowAndHandlesAPartialLastRow() {
    XCTAssertNil(ToolNavigationDirection.right.nextInGrid(from: 3, count: 6, columns: 4))
    XCTAssertNil(ToolNavigationDirection.left.nextInGrid(from: 4, count: 6, columns: 4))
    XCTAssertEqual(ToolNavigationDirection.left.nextInGrid(from: 5, count: 6, columns: 4), 4)
    XCTAssertEqual(ToolNavigationDirection.down.nextInGrid(from: 3, count: 6, columns: 4), 5)
    XCTAssertEqual(ToolNavigationDirection.up.nextInGrid(from: 5, count: 6, columns: 4), 1)
    XCTAssertNil(ToolNavigationDirection.down.nextInGrid(from: 5, count: 6, columns: 4))
    XCTAssertNil(ToolNavigationDirection.right.nextInGrid(from: 0, count: 0, columns: 4))
  }

  let screen = CGRect(x: -1512, y: 100, width: 1512, height: 920)
  var visible: CGRect { screen.insetBy(dx: 0, dy: 30) }

  func testFloatingWindowKeepsScoutCentred() {
    let center = CGPoint(x: -622.5, y: 502)
    for scale: CGFloat in [0.7, 1, 1.6] {
      // Floating tools have individual windows. QuiverGeometry positions Scout alone.
      let launcher = QuiverGeometry(surface: .floating, center: center, bounds: visible,
        count: 0, progress: 0, height: 40 * scale, growsRight: true, scale: scale)
      XCTAssertEqual(launcher.frame.midX, center.x, accuracy: 1)
      XCTAssertEqual(launcher.frame.midY, center.y, accuracy: 1)
      XCTAssertTrue(visible.contains(launcher.frame))
      XCTAssertEqual(launcher.mark.size, launcher.frame.size)
      XCTAssertTrue(launcher.buttons.isEmpty)
    }
  }

  func testSideBarsHaveOneColumnAndOpenTheirToolIntoTheDisplay() {
    for surface in [QuiverSurface.left, .right] {
      for y in [visible.minY + 20, visible.midY, visible.maxY - 20] {
        let x = surface == .left ? visible.minX + 15.5 : visible.maxX - 15.5
        for count in [1, 7, 19] {
          let center = CGPoint(x: x, y: y)
          let collapsed = QuiverGeometry(surface: surface, center: center, bounds: visible,
            count: count, progress: 0, height: 34, growsRight: surface == .left, persistentCount: 1)
          for fraction in [0.0, 0.19, 0.6, 0.97, 1.0] {
            let bar = QuiverGeometry(surface: surface, center: center, bounds: visible, count: count,
              progress: fraction, height: 34, growsRight: surface == .left, persistentCount: 1)
            XCTAssertTrue(visible.contains(bar.frame))
            XCTAssertEqual(bar.frame.width, QuiverGeometry.cellWidth)
            XCTAssertEqual(bar.frame.minY + bar.mark.midY, collapsed.frame.minY + collapsed.mark.midY, accuracy: 1)
            XCTAssertEqual(Set(bar.buttons.map(\.midX)).count, 1)
            for (index, button) in bar.buttons.enumerated() {
              XCTAssertEqual(bar.mark.midY - button.midY, CGFloat(index + 1) * 34, accuracy: 1)
              if fraction == 1 { XCTAssertTrue(CGRect(origin: .zero, size: bar.frame.size).contains(button)) }
              let source = button.offsetBy(dx: bar.frame.minX, dy: bar.frame.minY)
              let pane = QuiverSurface.panel(at: source, within: visible, size: CGSize(width: 5000, height: 340),
                                             sideRail: true, gap: 12)
              XCTAssertTrue(visible.contains(pane))
              XCTAssertFalse(bar.frame.intersects(pane))
            }
          }
        }
      }
    }
  }

  func testHorizontalAttachmentsKeepPinSpacingDuringRevealAndLeaveRoomForAPanel() {
    for surface in [QuiverSurface.menu, .notch, .top, .bottom, .dock] {
      let center = CGPoint(x: visible.midX, y: (surface == .bottom || surface == .dock) ? visible.minY + 17 : visible.maxY - 17)
      for growsRight in [false, true] {
        for fraction in [0.0, 0.45, 1.0] {
          let rail = QuiverGeometry(surface: surface, center: center, bounds: visible, count: 8, progress: fraction,
                                   height: 34, growsRight: growsRight, persistentCount: 2)
          XCTAssertTrue(visible.contains(rail.frame))
          XCTAssertEqual(rail.frame.minX + rail.mark.midX, center.x, accuracy: 1)
          let cell = QuiverGeometry.cell(for: surface, scale: 1)
          for (index, pin) in rail.buttons.enumerated() {
            let offset = surface == .notch ? CGFloat(index / 2 + 1) * (index.isMultiple(of: 2) ? -cell : cell)
              : CGFloat(index + 1) * (growsRight ? cell : -cell)
            XCTAssertEqual(pin.midX - rail.mark.midX, offset, accuracy: 1)
            XCTAssertEqual(pin.midY, rail.mark.midY)
          }
          let panel = QuiverSurface.panel(at: rail.frame, within: visible, size: CGSize(width: 350, height: 5000), gap: 12)
          XCTAssertTrue(visible.contains(panel))
          XCTAssertFalse(rail.frame.intersects(panel))
        }
      }
    }
  }

  func testLauncherSizesKeepTheNotchCenteredAndFloatingRadiusProportional() {
    for scale: CGFloat in [0.8, 1, 1.25] {
      for surface in [QuiverSurface.notch, .floating] {
        let center = CGPoint(x: visible.midX, y: visible.midY)
        let height = (34 * scale).rounded()
        let layout = QuiverGeometry(surface: surface, center: center, bounds: visible,
          count: 7, progress: 1, height: height, growsRight: true, persistentCount: 1, scale: scale)
        XCTAssertEqual(layout.frame.minX + layout.mark.midX, center.x, accuracy: 1)
        XCTAssertTrue(visible.contains(layout.frame))
        if surface == .floating {
          XCTAssertEqual(layout.mark.width, (60 * scale).rounded())
          for button in layout.buttons {
            XCTAssertEqual(hypot(button.midX - layout.mark.midX, button.midY - layout.mark.midY), 59 * scale, accuracy: 1)
          }
        } else {
          XCTAssertEqual(layout.mark.height, height)
          XCTAssertEqual(layout.frame.minX + layout.mark.midX, center.x, accuracy: 1)
        }
      }
    }
  }

  func testNotchClearsMenuBandAndKeepsIconEndcapsAtEverySize() {
    for safeInset: CGFloat in [0, 32, 46] {
      let top = QuiverGeometry.notchTop(visible: visible, screen: screen, safeTopInset: safeInset)
      XCTAssertEqual(min(visible.maxY, screen.maxY - safeInset) - top, 6)
      for scale: CGFloat in [0.8, 1, 1.25] {
        let height = (38 * scale).rounded()
        let center = CGPoint(x: visible.midX, y: top - height / 2)
        for count in [0, 1, 2, 11, 21] {
          let notch = QuiverGeometry(surface: .notch, center: center, bounds: visible, count: count,
            progress: 1, height: height, growsRight: true, scale: scale)
          XCTAssertEqual(notch.frame.maxY, top, accuracy: 1)
          XCTAssertEqual(notch.frame.minX + notch.mark.midX, center.x, accuracy: 1)
          let padding = count == 0 ? 0 : 2 * (8 * scale).rounded()
          XCTAssertEqual(notch.frame.width, CGFloat(count + 1) * QuiverGeometry.cell(for: .notch, scale: scale) + padding)
          for button in notch.buttons {
            XCTAssertGreaterThanOrEqual(button.minX, 6)
            XCTAssertGreaterThanOrEqual(notch.frame.width - button.maxX, 6)
          }
          let drawer = QuiverSurface.panel(at: notch.frame, within: visible,
            size: CGSize(width: 330, height: 328), gap: 12)
          XCTAssertLessThanOrEqual(drawer.maxY, notch.frame.minY - 12)
        }
      }
    }
  }

  func testDockSnapDistinguishesReservedDockSpaceFromDesktopEdge() {
    XCTAssertEqual(QuiverSurface.snapped(at: CGPoint(x: -700, y: 110), screen: screen, visible: visible), .dock)
    XCTAssertEqual(QuiverSurface.snapped(at: CGPoint(x: -700, y: 134), screen: screen, visible: visible), .bottom)
  }
  func testCompanionPanelOpensBesideThePinAndFlipsAtTheRightEdge() {
    let screen = CGRect(x: -1440, y: 0, width: 1440, height: 900)
    let size = CGSize(width: 278, height: 143)
    let center = CGRect(x: -600, y: 300, width: 28, height: 28)
    let left = QuiverSurface.companionPanel(at: center, within: screen, size: size)
    XCTAssertEqual(left.minX, center.maxX + 13)
    let outward = QuiverSurface.companionPanel(at: center, within: screen, size: size, preferRight: false)
    XCTAssertEqual(outward.maxX, center.minX - 13)
    let edge = CGRect(x: -38, y: 8, width: 28, height: 28)
    let right = QuiverSurface.companionPanel(at: edge, within: screen, size: size)
    XCTAssertEqual(right.maxX, edge.minX - 13)
    XCTAssertTrue(screen.contains(right))
  }

  func testCompanionChecksScoutAndOtherPinsBeforeFlipping() {
    let bounds = CGRect(x: 0, y: 0, width: 1024, height: 720)
    let scout = CGRect(x: 584, y: 525, width: 60, height: 60)
    let pin = CGRect(x: 656, y: 588, width: 42, height: 42)
    let secondPin = CGRect(x: 656, y: 468, width: 42, height: 42)
    let size = CGSize(width: 409, height: 346)
    let panel = QuiverSurface.companionPanel(at: pin, within: bounds, size: size, avoiding: [scout, secondPin])
    XCTAssertTrue(bounds.contains(panel))
    for rect in [scout, pin, secondPin] {
      XCTAssertFalse(panel.intersects(rect.insetBy(dx: -8, dy: -8)), "Leave room around Scout, the pins and their shadows")
    }
  }

  func testTallToolMovesBesideACenteredLauncherInsteadOfLosingControls() {
    let bounds = CGRect(x: 0, y: 0, width: 1280, height: 720)
    let anchor = CGRect(x: 551, y: 271, width: 178, height: 178)
    let calculator = CGSize(width: 430, height: 350)
    let panel = QuiverSurface.panel(at: anchor, within: bounds, size: calculator)
    XCTAssertEqual(panel.size, calculator)
    XCTAssertTrue(bounds.contains(panel))
    XCTAssertFalse(panel.intersects(anchor))
  }

  func testScientificPanelDoesNotCoverFloatingPinsOnSmallDisplay() {
    let bounds = CGRect(x: 0, y: 0, width: 1024, height: 704)
    let scout = CGRect(x: 482, y: 322, width: 60, height: 60)
    let pins = [
      CGRect(x: 404, y: 331, width: 42, height: 42),
      CGRect(x: 491, y: 418, width: 42, height: 42),
      CGRect(x: 491, y: 244, width: 42, height: 42),
      CGRect(x: 421, y: 384, width: 42, height: 42),
    ]
    let pin = CGRect(x: 578, y: 331, width: 42, height: 42)
    let protected = [scout, pin] + pins
    let panel = QuiverSurface.companionPanel(at: pin, within: bounds, size: CGSize(width: 430, height: 350),
      avoiding: protected)
    XCTAssertTrue(bounds.contains(panel))
    XCTAssertGreaterThanOrEqual(panel.width, 374)
    XCTAssertEqual(panel.height, 350)
    XCTAssertTrue(protected.allSatisfy { !$0.insetBy(dx: -8, dy: -8).intersects(panel) })
  }

  func testSidebarOverflowDoesNotMoveScout() {
    let bounds = CGRect(x: -1280, y: 0, width: 1280, height: 720)
    let center = CGPoint(x: bounds.minX + 12.5, y: 280)
    let capacity = QuiverGeometry.sidebarPinCapacity(at: center.y, within: bounds, cellHeight: 27)
    let sidebar = QuiverGeometry(surface: .left, center: center, bounds: bounds, count: capacity + 1,
      progress: 1, height: 27, growsRight: true, scale: 0.8)
    XCTAssertEqual(sidebar.frame.minY + sidebar.mark.midY, center.y, accuracy: 1)
    XCTAssertTrue(sidebar.buttons.allSatisfy { $0.maxY <= sidebar.mark.minY && $0.minY >= 0 })
  }

  func testLowSidebarStacksUpwardAndKeepsEveryCellOnScreen() {
    let bounds = CGRect(x: 0, y: 0, width: 1440, height: 870)
    for surface in [QuiverSurface.left, .right] {
      let center = CGPoint(x: surface == .left ? 20 : 1420, y: 60)
      let below = QuiverGeometry.sidebarPinCapacity(at: center.y, within: bounds, cellHeight: 40)
      let above = QuiverGeometry.sidebarPinCapacityAbove(at: center.y, within: bounds, cellHeight: 40)
      XCTAssertLessThan(below, 4)
      XCTAssertGreaterThanOrEqual(above, 6)
      let bar = QuiverGeometry(surface: surface, center: center, bounds: bounds, count: 7, progress: 1,
        height: 40, growsRight: surface == .left, growsUp: true)
      XCTAssertTrue(bounds.contains(bar.frame))
      XCTAssertEqual(bar.frame.minY + bar.mark.midY, center.y, accuracy: 1, "Scout stays where it was parked")
      for (index, button) in bar.buttons.enumerated() {
        XCTAssertEqual(button.midY - bar.mark.midY, CGFloat(index + 1) * 40, accuracy: 1)
        XCTAssertTrue(CGRect(origin: .zero, size: bar.frame.size).contains(button))
      }
    }
  }
}
