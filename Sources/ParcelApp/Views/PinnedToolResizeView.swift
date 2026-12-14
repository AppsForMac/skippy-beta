import AppKit

enum PinnedToolResizeEdge: CaseIterable {
  case left, right, bottom, top, bottomLeft, bottomRight, topLeft, topRight

  static let inset: CGFloat = 9
  static let gripSize: CGFloat = 16

  private var pullsLeft: Bool { self == .left || self == .bottomLeft || self == .topLeft }
  private var pullsRight: Bool { self == .right || self == .bottomRight || self == .topRight }
  private var pullsBottom: Bool { self == .bottom || self == .bottomLeft || self == .bottomRight }
  private var pullsTop: Bool { self == .top || self == .topLeft || self == .topRight }

  func hitRect(in bounds: CGRect) -> CGRect {
    let padding = Self.inset
    if self == .bottomRight {
      let grip = Self.gripSize
      return CGRect(x: bounds.maxX - grip, y: bounds.minY, width: grip, height: grip)
    }
    let bottomPadding = self == .right ? Self.gripSize : padding
    let rightPadding = self == .bottom ? Self.gripSize : padding
    let x = pullsLeft ? bounds.minX : pullsRight ? bounds.maxX - padding : bounds.minX + padding
    let y = pullsBottom ? bounds.minY : pullsTop ? bounds.maxY - padding : bounds.minY + bottomPadding
    let width = pullsLeft || pullsRight ? padding : max(0, bounds.width - padding - rightPadding)
    let height = pullsBottom || pullsTop ? padding : max(0, bounds.height - padding - bottomPadding)
    return CGRect(x: x, y: y, width: width, height: height)
  }

  static func hit(at point: CGPoint, in bounds: CGRect) -> Self? {
    allCases.first { $0.hitRect(in: bounds).contains(point) }
  }

  func resizedFrame(from frame: CGRect, by delta: CGPoint, minimum: CGSize, maximum: CGSize) -> CGRect {
    let width = min(maximum.width, max(minimum.width, frame.width + (pullsRight ? delta.x : pullsLeft ? -delta.x : 0)))
    let height = min(maximum.height, max(minimum.height, frame.height + (pullsTop ? delta.y : pullsBottom ? -delta.y : 0)))
    return CGRect(x: pullsLeft ? frame.maxX - width : frame.minX,
                  y: pullsBottom ? frame.maxY - height : frame.minY, width: width, height: height)
  }

  @MainActor var cursor: NSCursor {
    if #available(macOS 15, *) {
      let position: NSCursor.FrameResizePosition
      switch self {
      case .left: position = .left
      case .right: position = .right
      case .bottom: position = .bottom
      case .top: position = .top
      case .bottomLeft: position = .bottomLeft
      case .bottomRight: position = .bottomRight
      case .topLeft: position = .topLeft
      case .topRight: position = .topRight
      }
      return .frameResize(position: position, directions: .all)
    }
    return pullsLeft || pullsRight ? .resizeLeftRight : .resizeUpDown
  }
}

final class PinnedToolResizeView: NSView {
  private struct Drag {
    let edge: PinnedToolResizeEdge
    let startingFrame: CGRect
    let startingPoint: CGPoint
  }

  private var drag: Drag?
  private var pointerArea: NSTrackingArea?
  private var hoverCursor: NSCursor?

  override var needsPanelToBecomeKey: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func hitTest(_ point: NSPoint) -> NSView? {
    guard let superview, PinnedToolResizeEdge.hit(at: convert(point, from: superview), in: bounds) != nil
    else { return nil }
    return self
  }

  override func resetCursorRects() {
    super.resetCursorRects()
    for edge in PinnedToolResizeEdge.allCases {
      addCursorRect(edge.hitRect(in: bounds), cursor: edge.cursor)
    }
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let pointerArea { removeTrackingArea(pointerArea) }
    // Cursor rectangles alone depend on a key window. Pinned panels also receive
    // pointer movement while the user is working in another app.
    let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    pointerArea = area
  }

  override func mouseEntered(with event: NSEvent) { updateHoverCursor(with: event) }
  override func mouseMoved(with event: NSEvent) { updateHoverCursor(with: event) }
  override func mouseExited(with event: NSEvent) {
    if drag == nil { clearHoverCursor() }
  }

  private func updateHoverCursor(with event: NSEvent) {
    guard drag == nil else { return }
    guard let edge = PinnedToolResizeEdge.hit(at: convert(event.locationInWindow, from: nil), in: bounds) else {
      clearHoverCursor()
      return
    }
    let cursor = edge.cursor
    cursor.set()
    hoverCursor = cursor
  }

  private func clearHoverCursor() {
    if let hoverCursor, NSCursor.current === hoverCursor { NSCursor.arrow.set() }
    hoverCursor = nil
  }

  override func mouseDown(with event: NSEvent) {
    guard let window, let edge = PinnedToolResizeEdge.hit(at: convert(event.locationInWindow, from: nil), in: bounds)
    else { return }
    drag = Drag(edge: edge, startingFrame: window.frame, startingPoint: window.convertPoint(toScreen: event.locationInWindow))
    edge.cursor.push()
  }

  override func mouseDragged(with event: NSEvent) {
    guard let window, let drag else { return }
    let point = window.convertPoint(toScreen: event.locationInWindow)
    let difference = CGPoint(x: point.x - drag.startingPoint.x, y: point.y - drag.startingPoint.y)
    let next = drag.edge.resizedFrame(from: drag.startingFrame, by: difference,
      minimum: window.minSize, maximum: window.maxSize)
    if window.frame != next { window.setFrame(next, display: true) }
  }

  override func mouseUp(with event: NSEvent) {
    finishDrag()
    updateHoverCursor(with: event)
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    if newWindow == nil {
      finishDrag()
      clearHoverCursor()
    }
    super.viewWillMove(toWindow: newWindow)
  }

  private func finishDrag() {
    guard drag != nil else { return }
    drag = nil
    NSCursor.pop()
  }
}
