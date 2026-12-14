import AppKit
import Combine

enum QuickPinPosition: Int, CaseIterable, Codable, Identifiable {
  case upperLeft, top, upperRight, right, lowerRight, bottom, lowerLeft, left
  var id: Self { self }
  var title: String {
    switch self {
    case .upperLeft: "Top left"
    case .top: "Top"
    case .upperRight: "Top right"
    case .right: "Right"
    case .lowerRight: "Bottom right"
    case .bottom: "Bottom"
    case .lowerLeft: "Bottom left"
    case .left: "Left"
    }
  }
  var offset: CGPoint {
    let angle = 3 * CGFloat.pi / 4 - CGFloat(rawValue) * .pi / 4
    return CGPoint(x: 87 * cos(angle), y: 87 * sin(angle))
  }
}

struct QuickPin: Codable, Identifiable, Equatable {
  var id: String
  var position: QuickPinPosition
  var alwaysVisible: Bool?
  var displayOffsets: [String: CGPoint]? = nil
  var module: NotchModule? { NotchModule(rawValue: id) }
}

/// Places shortcuts in rings around Scout, preserving a dragged position when it fits.
struct QuickPinLayout {
  let center: CGPoint
  let bounds: CGRect
  let launcher: CGRect
  let diameter: CGFloat

  static func ringOffset(at index: Int, count: Int) -> CGPoint {
    var slot = index
    var remaining = count
    var radius: CGFloat = 92
    var capacity = 9
    while slot >= capacity {
      slot -= capacity
      remaining -= capacity
      radius += 64
      capacity = Int((2 * .pi * radius / 62).rounded(.down))
    }
    let angle = CGFloat.pi / 2 - 2 * .pi * CGFloat(slot) / CGFloat(min(remaining, capacity))
    return CGPoint(x: radius * cos(angle), y: radius * sin(angle))
  }

  /// Lays `count` items on concentric rings around `center`, starting at `startRadius`.
  /// A ring that would leave the usable area becomes an arc on the open side, so a Scout parked
  /// near an edge fans its tools away from it instead of crowding them against the edge.
  static func wheel(count: Int, center: CGPoint, usable: CGRect, startRadius: CGFloat,
                    spacing: CGFloat, ringGap: CGFloat) -> (offsets: [CGPoint], outerRadius: CGFloat) {
    guard count > 0 else { return ([], startRadius - ringGap) }
    var offsets: [CGPoint] = []
    var radius = startRadius
    var remaining = count
    var guardRings = 0
    while remaining > 0 && guardRings < 8 {
      guardRings += 1
      // Find the longest run of angles whose point stays on screen (sampled every 2°).
      let samples = 180
      let valid = (0..<samples).map { i -> Bool in
        let a = CGFloat(i) / CGFloat(samples) * 2 * .pi
        return usable.contains(CGPoint(x: center.x + radius * cos(a), y: center.y + radius * sin(a)))
      }
      var bestStart = 0, bestLength = 0
      if valid.allSatisfy({ $0 }) { bestLength = samples } else {
        var i = 0
        while i < samples * 2 {
          if valid[i % samples] {
            var j = i
            while j < i + samples && valid[j % samples] { j += 1 }
            if j - i > bestLength { bestLength = j - i; bestStart = i % samples }
            i = j
          } else { i += 1 }
        }
      }
      let full = bestLength == samples
      // The run ends on its last valid sample, so a partial arc spans one step less than its sample count.
      let arc = full ? 2 * .pi : CGFloat(max(0, bestLength - 1)) / CGFloat(samples) * 2 * .pi
      var capacity = Int((arc * radius / spacing).rounded(.down)) + (full ? 0 : 1)
      if full {
        // A single complete ring grows to hold everything rather than spilling into a second one.
        let needed = CGFloat(remaining) * spacing / (2 * .pi)
        if needed > radius, needed <= radius + ringGap * 2.2 {
          radius = needed
          continue
        }
        capacity = max(1, Int((2 * .pi * radius / spacing + 0.001).rounded(.down)))
      }
      guard capacity > 0, bestLength > 0 else { radius += ringGap; continue }
      let take = min(remaining, capacity)
      for k in 0..<take {
        let angle: CGFloat
        if full {
          angle = .pi / 2 - 2 * .pi * CGFloat(k) / CGFloat(take)
        } else {
          let startAngle = CGFloat(bestStart) / CGFloat(samples) * 2 * .pi
          let used = take > 1 ? min(arc, CGFloat(take - 1) * spacing / radius) : 0
          let first = startAngle + (arc - used) / 2
          angle = first + (take > 1 ? used * CGFloat(k) / CGFloat(take - 1) : 0)
        }
        offsets.append(CGPoint(x: radius * cos(angle), y: radius * sin(angle)))
      }
      remaining -= take
      if remaining > 0 { radius += ringGap }
    }
    return (offsets, radius)
  }

  func place(_ desired: CGPoint, avoiding occupied: [CGPoint]) -> CGPoint? {
    let inset = diameter / 2 + 3
    guard bounds.width >= 2 * inset, bounds.height >= 2 * inset else { return nil }
    let usable = bounds.insetBy(dx: inset, dy: inset)
    let spacing = diameter + 12
    let keepClear = launcher.insetBy(dx: -spacing / 2, dy: -spacing / 2)
    func clamp(_ point: CGPoint) -> CGPoint {
      CGPoint(x: min(max(point.x, usable.minX), usable.maxX),
              y: min(max(point.y, usable.minY), usable.maxY))
    }
    func fits(_ point: CGPoint) -> Bool {
      !keepClear.contains(point)
        && occupied.allSatisfy { hypot($0.x - point.x, $0.y - point.y) >= spacing }
    }
    let preferred = clamp(desired)
    if fits(preferred) { return preferred }

    let angle = atan2(desired.y - center.y, desired.x - center.x)
    for radius in stride(from: 87.0, through: hypot(bounds.width, bounds.height), by: spacing) {
      let count = max(16, Int(2 * .pi * radius / spacing))
      let candidates = (0..<count).map { step in
        let direction = angle + 2 * .pi * CGFloat(step) / CGFloat(count)
        return clamp(CGPoint(x: center.x + radius * cos(direction), y: center.y + radius * sin(direction)))
      }
      if let nearest = candidates.filter(fits).min(by: {
        hypot($0.x - desired.x, $0.y - desired.y) < hypot($1.x - desired.x, $1.y - desired.y)
      }) { return nearest }
    }
    return nil
  }
}

@MainActor final class QuickPinStore: ObservableObject {
  static let shared = QuickPinStore()
  @Published private(set) var pins: [QuickPin] = [] {
    didSet { if let data = try? JSONEncoder().encode(pins) { defaults.set(data, forKey: "skippy.quickPins") } }
  }
  @Published var alwaysVisible: Bool {
    didSet { defaults.set(alwaysVisible, forKey: "skippy.alwaysShowPins") }
  }
  private let defaults: UserDefaults
  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    alwaysVisible = defaults.bool(forKey: "skippy.alwaysShowPins")
    var seen = Set<String>()
    let stored = defaults.data(forKey: "skippy.quickPins").flatMap { try? JSONDecoder().decode([QuickPin].self, from: $0) } ?? []
    pins = stored.filter { !$0.id.isEmpty && seen.insert($0.id).inserted }
  }
  func contains(_ id: String) -> Bool { pins.contains { $0.id == id } }
  func isAlwaysVisible(_ pin: QuickPin) -> Bool { pin.alwaysVisible ?? alwaysVisible }
  func toggle(_ id: String) {
    if contains(id) { remove(id) } else { add(id) }
  }
  func remove(_ id: String) { pins.removeAll { $0.id == id } }
  func add(_ id: String) {
    guard !contains(id) else { return }
    let occupied = Set(pins.map(\.position))
    let slots: [QuickPinPosition] = [.upperRight, .upperLeft, .bottom, .right, .top, .lowerLeft, .left, .lowerRight]
    let position = slots.first { !occupied.contains($0) } ?? slots[pins.count % slots.count]
    pins.append(.init(id: id, position: position))
  }
  func position(_ id: String, at slot: QuickPinPosition) {
    guard let source = pins.firstIndex(where: { $0.id == id }) else { return }
    var revised = pins
    if revised[source].position != slot,
       let occupied = revised.firstIndex(where: { $0.position == slot }) {
      revised[occupied].position = revised[source].position
      revised[occupied].displayOffsets = nil
    }
    revised[source].position = slot
    revised[source].displayOffsets = nil
    pins = revised
  }
  func move(_ id: String, to offset: CGPoint, on display: String) {
    guard let index = pins.firstIndex(where: { $0.id == id }) else { return }
    var positions = pins[index].displayOffsets ?? [:]
    positions[display] = offset
    var pin = pins[index]
    pin.displayOffsets = positions
    pins[index] = pin
  }

  func setVisibility(_ id: String, always: Bool?) {
    guard let index = pins.firstIndex(where: { $0.id == id }) else { return }
    pins[index].alwaysVisible = always
  }
  func resetOffsets() {
    guard pins.contains(where: { $0.displayOffsets != nil }) else { return }
    pins = pins.map { pin in
      var restored = pin
      restored.displayOffsets = nil
      return restored
    }
  }
  func move(_ id: String, by amount: Int) {
    guard let index = pins.firstIndex(where: { $0.id == id }), pins.indices.contains(index + amount) else { return }
    pins.swapAt(index, index + amount)
  }
}

final class QuickPinButton: NSButton {
  var hover: ((Bool) -> Void)?
  var accent: NSColor?
  var isActivePin = false
  private var magnified = false
  /// Lift the tile under the pointer with a short spring.
  func setMagnified(_ on: Bool) {
    guard magnified != on else { return }
    magnified = on
    wantsLayer = true
    guard let layer else { return }
    let target = on ? SkippyMotion.centredScale(1.12, size: bounds.size) : CATransform3DIdentity
    let from = layer.presentation()?.transform ?? layer.transform
    layer.transform = target
    guard !SkippyMotion.reduced else { return }
    let spring = CASpringAnimation(keyPath: "transform")
    spring.fromValue = NSValue(caTransform3D: from)
    spring.toValue = NSValue(caTransform3D: target)
    spring.stiffness = 420; spring.damping = on ? 17 : 26
    spring.duration = spring.settlingDuration
    layer.add(spring, forKey: "skippy.magnify")
  }
  var pinMenu: (() -> NSMenu?)?
  override func menu(for event: NSEvent) -> NSMenu? { pinMenu?() ?? super.menu(for: event) }
  var open: (() -> Void)?
  var movePin: ((CGPoint, Bool) -> CGPoint)?
  private var tracking: NSTrackingArea?

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self)
    addTrackingArea(area)
    tracking = area
  }
  override func mouseEntered(with event: NSEvent) { setMagnified(true); hover?(true) }
  override func mouseExited(with event: NSEvent) { setMagnified(false); hover?(false) }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) {
    guard let window, let movePin else { super.mouseDown(with: event); return }
    let first = NSEvent.mouseLocation
    let origin = window.frame.origin
    var moved = false
    while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
      let pointer = NSEvent.mouseLocation
      let dx = pointer.x - first.x, dy = pointer.y - first.y
      if next.type == .leftMouseUp {
        if moved { _ = movePin(CGPoint(x: window.frame.midX, y: window.frame.midY), true) }
        else if window.frame.contains(pointer) { SkippyMotion.press(self); open?() }
        return
      }
      if moved || hypot(dx, dy) > 4 {
        if !moved { hover?(false) }
        moved = true
        let newCenter = movePin(CGPoint(x: origin.x + dx + bounds.midX, y: origin.y + dy + bounds.midY), false)
        window.setFrameOrigin(CGPoint(x: newCenter.x - bounds.midX, y: newCenter.y - bounds.midY))
      }
    }
  }
  @objc func activatePin() { open?() }
}
