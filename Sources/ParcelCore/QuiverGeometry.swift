import Foundation

public enum QuiverSurface: String, CaseIterable, Identifiable {
  case menu = "Menu bar", notch = "Notch", floating = "Floating", left = "Left edge"
  case right = "Right edge", top = "Top edge", bottom = "Bottom edge", dock = "Dock"
  public var id: Self { self }
  public var isSideBar: Bool { self == .left || self == .right }

  public static func snapped(at point: CGPoint, screen: CGRect, visible: CGRect) -> Self {
    if (visible.minY - screen.minY > 6 && point.y < visible.minY) ||
       (visible.minX - screen.minX > 6 && point.x < visible.minX) ||
       (screen.maxX - visible.maxX > 6 && point.x > visible.maxX) { return .dock }
    if point.y >= visible.maxY - 12 {
      if abs(point.x - screen.midX) < 75 { return .notch }
      if point.y >= visible.maxY || point.x >= screen.maxX - 100 { return .menu }
      return .top
    }
    if point.x < visible.minX + 16 { return .left }
    if point.x > visible.maxX - 16 { return .right }
    if point.y < visible.minY + 16 { return .bottom }
    return .floating
  }

  public static func companionPanel(at anchor: CGRect, within bounds: CGRect, size: CGSize,
                                    preferRight: Bool = true, avoiding obstacles: [CGRect] = []) -> CGRect {
    let w = min(size.width, bounds.width), h = min(size.height, bounds.height)
    let right = anchor.maxX + 13
    let left = anchor.minX - w - 13
    let rightFits = right + w <= bounds.maxX
    let leftFits = left >= bounds.minX
    let useRight = rightFits && (preferRight || !leftFits)
    let y = min(max(anchor.midY - h * 0.5, bounds.minY), bounds.maxY - h)
    let x = useRight ? right : left
    let preferred = CGRect(x: min(max(x, bounds.minX), bounds.maxX - w), y: y, width: w, height: h)

    let protected = obstacles.map { $0.insetBy(dx: -8, dy: -8) } + [anchor.insetBy(dx: -8, dy: -8)]
    func fits(_ frame: CGRect) -> Bool {
      bounds.contains(frame) && !protected.contains { $0.intersects(frame) }
    }
    if fits(preferred) { return preferred }
    let other = CGRect(x: useRight ? left : right, y: y, width: w, height: h)
    if fits(other) { return other }

    let midX = min(max(anchor.midX - w / 2, bounds.minX), bounds.maxX - w)
    let xs = [midX, left, right, bounds.minX, bounds.maxX - w]
      + protected.flatMap { [$0.minX - w - 1, $0.maxX + 1] }
    let ys = [y, bounds.minY, bounds.maxY - h]
      + protected.flatMap { [$0.minY - h - 1, $0.maxY + 1] }
    let full = xs.flatMap { x in ys.map { CGRect(x: x, y: $0, width: w, height: h) } }
      .filter(fits).min {
        hypot($0.midX - anchor.midX, $0.midY - anchor.midY) <
          hypot($1.midX - anchor.midX, $1.midY - anchor.midY)
      }
    if let full { return full }

    // Keep the launcher accessible on displays too small for an uncompressed panel.
    // These strips leave every launcher control visible and give scrollable cards room to adapt.
    let occupied = protected.reduce(CGRect.null) { $0.union($1) }
    let strips: [CGRect] = [
      CGRect(x: bounds.minX, y: bounds.minY, width: occupied.minX - bounds.minX - 1, height: bounds.height),
      CGRect(x: occupied.maxX + 1, y: bounds.minY, width: bounds.maxX - occupied.maxX - 1, height: bounds.height),
      CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width, height: occupied.minY - bounds.minY - 1),
      CGRect(x: bounds.minX, y: occupied.maxY + 1, width: bounds.width, height: bounds.maxY - occupied.maxY - 1),
    ]
    return strips.filter { $0.size.width > 0 && $0.size.height > 0 }.map { strip in
      let width = min(w, strip.width), height = min(h, strip.height)
      return CGRect(x: min(max(preferred.minX, strip.minX), strip.maxX - width),
        y: min(max(y, strip.minY), strip.maxY - height), width: width, height: height)
    }.filter(fits).max {
      $0.width * $0.height < $1.width * $1.height
    } ?? preferred
  }

  public static func panel(at anchor: CGRect, within bounds: CGRect, size: CGSize, sideRail: Bool = false,
                           gap: CGFloat = 3, edge: CGRectEdge? = nil) -> CGRect {
    let w = min(size.width, bounds.width), h = min(size.height, bounds.height)
    if let edge {
      let centeredX = min(max(anchor.midX - w / 2, bounds.minX), bounds.maxX - w)
      let centeredY = min(max(anchor.midY - h / 2, bounds.minY), bounds.maxY - h)
      switch edge {
      case .minXEdge:
        let x = min(max(anchor.maxX + gap, bounds.minX), bounds.maxX - w)
        return CGRect(x: x, y: centeredY, width: w, height: h)
      case .maxXEdge:
        let x = max(min(anchor.minX - gap - w, bounds.maxX - w), bounds.minX)
        return CGRect(x: x, y: centeredY, width: w, height: h)
      case .minYEdge:
        let y = min(max(anchor.maxY + gap, bounds.minY), bounds.maxY - h)
        return CGRect(x: centeredX, y: y, width: w, height: h)
      case .maxYEdge:
        let y = max(min(anchor.minY - gap - h, bounds.maxY - h), bounds.minY)
        return CGRect(x: centeredX, y: y, width: w, height: h)
      }
    }
    if (sideRail || (anchor.height > anchor.width * 2 && anchor.width <= 34)),
       (anchor.minX <= bounds.minX + 1 || anchor.maxX >= bounds.maxX - 1) {
      let onLeft = anchor.midX < bounds.midX
      let edge = onLeft ? anchor.maxX + gap : anchor.minX - gap
      let width = min(w, max(0, onLeft ? bounds.maxX - edge : edge - bounds.minX))
      return CGRect(x: onLeft ? edge : edge - width,
                    y: min(max(anchor.midY - h / 2, bounds.minY), bounds.maxY - h), width: width, height: h)
    }
    let lowerEdge = min(bounds.maxY, anchor.minY - gap)
    let upperEdge = max(bounds.minY, anchor.maxY + gap)
    let roomBelow = max(0, lowerEdge - bounds.minY)
    let roomAbove = max(0, bounds.maxY - upperEdge)
    if max(roomBelow, roomAbove) < h,
       max(anchor.minX - bounds.minX, bounds.maxX - anchor.maxX) >= w + 13 {
      return companionPanel(at: anchor, within: bounds, size: size, preferRight: anchor.midX <= bounds.midX)
    }
    let below = roomBelow >= h || (roomAbove < h && roomBelow >= roomAbove)
    let height = min(h, below ? roomBelow : roomAbove)
    let y = below ? lowerEdge - height : upperEdge
    return CGRect(x: min(max(anchor.midX - w / 2, bounds.minX), bounds.maxX - w),
      y: y, width: w, height: height)
  }
}

public struct QuiverGeometry {
  public static let floatingDiameter: CGFloat = 60
  public static let wheelRadius: CGFloat = 59
  public static let cellWidth: CGFloat = 40
  public static let barHeight: CGFloat = 40
  /// Menu bar extras keep the system's compact metrics; every other surface follows Skippy's size.
  public static func cell(for surface: QuiverSurface, scale: CGFloat) -> CGFloat {
    surface == .menu ? 28 : (cellWidth * scale).rounded()
  }
  public static func notchTop(visible: CGRect, screen: CGRect, safeTopInset: CGFloat) -> CGFloat {
    min(visible.maxY, screen.maxY - safeTopInset) - 6
  }

  public static func sidebarPinCapacity(at centerY: CGFloat, within bounds: CGRect, cellHeight: CGFloat) -> Int {
    let space = centerY - bounds.minY - cellHeight / 2
    // Reserve the final cell for More tools.
    return max(0, Int((space / cellHeight + 0.001).rounded(.down)) - 1)
  }

  /// Room for a sidebar that stacks upward from Scout, used when Scout sits low on the display.
  public static func sidebarPinCapacityAbove(at centerY: CGFloat, within bounds: CGRect, cellHeight: CGFloat) -> Int {
    let space = bounds.maxY - centerY - cellHeight / 2
    return max(0, Int((space / cellHeight + 0.001).rounded(.down)) - 1)
  }


  public let frame: CGRect
  public let mark: CGRect
  public let buttons: [CGRect]

  public init(surface: QuiverSurface, center: CGPoint, bounds: CGRect, count: Int, progress: CGFloat, height: CGFloat,
              growsRight: Bool, persistentCount: Int = 0, scale: CGFloat = 1, growsUp: Bool = false) {
    let cell = Self.cell(for: surface, scale: scale)
    let wheel = surface == .floating
    let vertical = surface.isSideBar
    let notch = surface == .notch
    let radius = Self.wheelRadius * scale
    let markWidth: CGFloat = wheel ? (Self.floatingDiameter * scale).rounded() : cell
    let markHeight: CGFloat = wheel ? markWidth : height
    let fixed = min(persistentCount, count)
    func revealed(_ slots: Int) -> CGFloat {
      CGFloat(min(fixed, slots)) + CGFloat(max(0, slots - fixed)) * progress
    }
    let notchLeftSlots = CGFloat((fixed + 1) / 2) + CGFloat((count + 1) / 2 - (fixed + 1) / 2) * progress
    let notchPadding = (8 * scale).rounded()
    let sidePadding = fixed > 0 ? notchPadding : notchPadding * (count > 0 ? progress : 0)
    let barWidth = cell * (1 + revealed(count)) + (notch ? 2 * sidePadding : 0)
    let width = wheel ? markWidth + 2 * radius * progress : (vertical ? cell : barWidth)
    let h = wheel ? markHeight + 2 * radius * progress : (vertical ? height * (1 + revealed(count)) : height)
    let mx = wheel ? (width - markWidth) / 2
      : notch ? cell * notchLeftSlots + sidePadding
      : (vertical || growsRight ? 0 : width - cell)
    let up = vertical && growsUp
    let my = wheel ? (h - markHeight) / 2 : (vertical && !up ? h - height : 0)
    let markY = !vertical ? center.y
      : up ? min(center.y, bounds.maxY - height * (CGFloat(count) + 0.5))
      : max(center.y, bounds.minY + height * (CGFloat(count) + 0.5))
    frame = CGRect(x: min(max(center.x - markWidth / 2 - mx, bounds.minX), bounds.maxX - width),
                   y: min(max(markY - markHeight / 2 - my, bounds.minY), bounds.maxY - h),
                   width: width.rounded(), height: h.rounded())
    mark = CGRect(x: mx.rounded(), y: my.rounded(), width: markWidth, height: markHeight)
    buttons = (0..<count).map { i in
      let angle = CGFloat.pi / 2 - 2 * .pi * CGFloat(i) / CGFloat(max(1, count))
      let delta = (vertical ? height : cell) * CGFloat(i + 1)
      let barX = notch ? CGFloat(i / 2 + 1) * cell * (i.isMultiple(of: 2) ? -1 : 1) : (growsRight ? delta : -delta)
      let dx = wheel ? cos(angle) * radius * progress : (vertical ? 0 : barX)
      let dy = wheel ? sin(angle) * radius * progress : (vertical ? (up ? delta : -delta) : 0)
      return CGRect(x: (mx + (markWidth - cell) / 2 + dx).rounded(),
        y: (my + (markHeight - height) / 2 + dy).rounded(), width: cell, height: height)
    }
  }
}

public enum ToolNavigationDirection {
  case left, right, up, down

  public func next(in centers: [CGPoint], from index: Int) -> Int? {
    guard centers.indices.contains(index) else { return nil }
    let start = centers[index]
    var closest: (index: Int, distance: CGFloat)?
    for (candidate, center) in centers.enumerated() where candidate != index {
      let dx = center.x - start.x
      let dy = center.y - start.y
      let advance: CGFloat
      switch self {
      case .left: advance = -dx
      case .right: advance = dx
      case .up: advance = dy
      case .down: advance = -dy
      }
      guard advance > 1 else { continue }
      let distance: CGFloat = hypot(dx, dy)
      if distance < (closest?.distance ?? .infinity) {
        closest = (candidate, distance)
      }
    }
    return closest?.index
  }

  public func nextInGrid(from index: Int, count: Int, columns: Int) -> Int? {
    guard index >= 0, index < count, columns > 0 else { return nil }
    let column = index % columns
    switch self {
    case .left: return column > 0 ? index - 1 : nil
    case .right: return column + 1 < columns && index + 1 < count ? index + 1 : nil
    case .up: return index >= columns ? index - columns : nil
    case .down:
      let nextRow = index - column + columns
      return nextRow < count ? min(nextRow + column, count - 1) : nil
    }
  }
}
