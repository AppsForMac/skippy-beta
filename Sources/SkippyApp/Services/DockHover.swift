import AppKit
import ApplicationServices

/// The Dock owns its tiles. Accessibility supplies the actual tile, including a magnified or side Dock.
@MainActor final class DockHover {
  private let entered: (CGRect) -> Void
  private let left: () -> Void
  private var poll: Timer?
  private var previousPoint: CGPoint?
  private var overTile = false
  init(entered: @escaping (CGRect) -> Void, left: @escaping () -> Void) {
    self.entered = entered; self.left = left
    // The Dock can consume mouse movement before AppKit's global monitor sees it.
    // While Dock mode is selected, sample the pointer and probe AX only after a move near the Dock.
    let timer = Timer(timeInterval: 0.12, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.moved() }
    }
    timer.tolerance = 0.03
    RunLoop.main.add(timer, forMode: .common)
    poll = timer
  }
  func stop() { poll?.invalidate(); poll = nil }
  private func moved() {
    let mouse = NSEvent.mouseLocation
    guard mouse != previousPoint else { return }
    previousPoint = mouse
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }),
      (mouse.y < screen.visibleFrame.minY + 64 || mouse.x < screen.visibleFrame.minX + 64 || mouse.x > screen.visibleFrame.maxX - 64),
      let rect = Self.tileFrame(containing: mouse) else {
      if overTile { overTile = false; left() }; return
    }
    if !overTile { overTile = true; entered(rect) }
  }
  static var edge: CGRectEdge {
    switch UserDefaults(suiteName: "com.apple.dock")?.string(forKey: "orientation") {
    case "left": .minXEdge
    case "right": .maxXEdge
    default: .minYEdge
    }
  }

  /// Use the actual Dock click to anchor the strip when the tile's AX frame is unavailable.
  static func clickAnchor(at point: CGPoint) -> CGRect? {
    guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) else { return nil }
    let visible = screen.visibleFrame
    let frame = screen.frame
    let onDock: Bool
    switch edge {
    case .minXEdge: onDock = point.x < max(visible.minX, frame.minX + 64)
    case .maxXEdge: onDock = point.x > min(visible.maxX, frame.maxX - 64)
    default: onDock = point.y < max(visible.minY, frame.minY + 64)
    }
    guard onDock else { return nil }
    return CGRect(x: point.x - 0.5, y: point.y - 0.5, width: 1, height: 1)
  }

  private static func attribute(_ item: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(item, key as CFString, &value) == .success ? value : nil
  }
  /// `searchAll` walks every Dock tile when the hit element is not Skippy's; pass false on hot paths.
  static func tileFrame(containing point: CGPoint? = nil, searchAll: Bool = true) -> CGRect? {
    guard AXIsProcessTrusted(), let top = NSScreen.screens.first?.frame.maxY,
      let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return nil }
    let app = AXUIElementCreateApplication(dock.processIdentifier)
    AXUIElementSetMessagingTimeout(app, 0.15)
    let location = point.map { CGPoint(x: $0.x, y: top - $0.y) }
    let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL.path
    func bounds(_ node: AXUIElement) -> CGRect? {
      guard let url = attribute(node, kAXURLAttribute) as? URL,
        url.resolvingSymlinksInPath().standardizedFileURL.path == bundle,
        let pos = attribute(node, kAXPositionAttribute), CFGetTypeID(pos) == AXValueGetTypeID(),
        let dim = attribute(node, kAXSizeAttribute), CFGetTypeID(dim) == AXValueGetTypeID() else { return nil }
      var origin = CGPoint.zero, size = CGSize.zero
      guard AXValueGetValue(pos as! AXValue, .cgPoint, &origin),
        AXValueGetValue(dim as! AXValue, .cgSize, &size), size.width > 0, size.height > 0,
        location.map(CGRect(origin: origin, size: size).contains) ?? true else { return nil }
      return CGRect(x: origin.x, y: top - origin.y - size.height, width: size.width, height: size.height)
    }
    var hit: AXUIElement?
    if let location, AXUIElementCopyElementAtPosition(app, Float(location.x), Float(location.y), &hit) == .success,
       let hit, let rect = bounds(hit) { return rect }
    // Some Dock versions expose the containing AXList as the hit element.
    guard searchAll || location == nil else { return nil }
    let lists = attribute(app, kAXChildrenAttribute) as? [AXUIElement] ?? []
    for list in lists {
      let tiles = attribute(list, kAXChildrenAttribute) as? [AXUIElement] ?? []
      for tile in tiles { if let rect = bounds(tile) { return rect } }
    }
    return nil
  }
}
