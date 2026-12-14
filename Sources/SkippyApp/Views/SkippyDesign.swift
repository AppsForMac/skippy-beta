import AppKit
import QuartzCore
import SwiftUI

// MARK: - Tool colour

/// Each tool owns one hue. Hues are spread around the wheel by function and kept at a shared,
/// slightly muted saturation so the set reads as one family beside Skippy's blue-grey.
struct ToolHue: Equatable {
  var hue: CGFloat
  var saturation: CGFloat
  var brightness: CGFloat
  /// Notes and Calculator are light: white glyphs need a darker ink there to stay legible (3:1 or better).
  var darkGlyph = false

  static let brand = ToolHue(hue: 211 / 360, saturation: 0.32, brightness: 0.62)

  var top: NSColor { NSColor(calibratedHue: hue, saturation: max(0, saturation - 0.10), brightness: min(1, brightness + 0.08), alpha: 1) }
  var bottom: NSColor { NSColor(calibratedHue: hue, saturation: min(1, saturation + 0.10), brightness: max(0, brightness - 0.12), alpha: 1) }
  var base: NSColor { NSColor(calibratedHue: hue, saturation: saturation, brightness: brightness, alpha: 1) }
  var glyph: NSColor { darkGlyph ? NSColor(calibratedHue: hue, saturation: 0.85, brightness: 0.30, alpha: 1) : .white }
  var color: Color { Color(nsColor: base) }
  var gradient: LinearGradient {
    LinearGradient(colors: [Color(nsColor: top), Color(nsColor: bottom)], startPoint: .top, endPoint: .bottom)
  }
}

extension NotchModule {
  var hue: ToolHue {
    func h(_ degrees: CGFloat, _ s: CGFloat = 0.62, _ b: CGFloat = 0.86, dark: Bool = false) -> ToolHue {
      ToolHue(hue: degrees / 360, saturation: s, brightness: b, darkGlyph: dark)
    }
    switch self {
    case .dashboard: return .brand
    case .fileShelf: return h(176, 0.66, 0.64)          // File Shelf: Skippy teal
    case .clipboard: return h(196, 0.60, 0.74)
    case .extract: return h(214, 0.62, 0.88)
    case .search: return h(226, 0.58, 0.90)
    case .screenshot: return h(246, 0.52, 0.88)
    case .launcher: return h(266, 0.50, 0.86)
    case .draw: return h(288, 0.48, 0.84)
    case .color: return h(326, 0.56, 0.90)
    case .music: return h(348, 0.62, 0.92)
    case .calendar: return h(4, 0.64, 0.88)
    case .timer: return h(16, 0.66, 0.89)
    case .convert: return h(28, 0.70, 0.81)
    case .calculator: return h(37, 0.74, 0.96, dark: true)
    case .notes: return h(47, 0.66, 0.98, dark: true)
    case .compress: return h(78, 0.50, 0.61)
    case .extractArchive: return h(104, 0.46, 0.63)
    case .downloads: return h(146, 0.54, 0.65)
    case .awake: return h(26, 0.42, 0.62)
    case .recent: return h(206, 0.26, 0.62)
    case .system: return h(214, 0.14, 0.52)
    case .qr: return h(169, 0.31, 0.53)
    }
  }

  /// A filled glyph reads better on a coloured tile than the outline variant used in lists.
  var tileSymbol: String {
    switch self {
    case .clipboard: "list.clipboard.fill"
    case .notes: "note.text"
    case .downloads: "arrow.down.circle.fill"
    case .compress: "archivebox.fill"
    case .calendar: "calendar"
    case .recent: "clock.arrow.circlepath"
    default: symbol
    }
  }

  /// Function groups for the Tool Drawer.
  var group: ToolGroup {
    switch self {
    case .fileShelf, .convert, .compress, .extractArchive, .downloads: .files
    case .screenshot, .draw, .extract, .color, .qr: .capture
    case .notes, .calculator, .timer, .calendar, .clipboard, .search: .everyday
    case .launcher, .music, .awake, .recent, .system, .dashboard: .mac
    }
  }
}

enum ToolGroup: String, CaseIterable {
  case files = "Files", capture = "Capture", everyday = "Everyday", mac = "Mac"
}

// MARK: - Icon tiles

/// Draws Skippy's tool orbs: a circle with a vertical gradient, a lit top edge
/// and a white symbol. AppKit surfaces share these images with SwiftUI through `ToolTile`.
@MainActor enum SkippyIcon {
  private static var cache: [String: NSImage] = [:]

  static func tile(_ module: NotchModule, size: CGFloat, glyphScale: CGFloat = 0.5) -> NSImage {
    tile(symbol: module.tileSymbol, hue: module.hue, size: size, key: module.rawValue, glyphScale: glyphScale)
  }

  static func tile(symbol: String, hue: ToolHue, size: CGFloat, key: String? = nil, glyphScale: CGFloat = 0.5) -> NSImage {
    let id = "\(key ?? symbol)-\(Int(size * 10))-\(Int(glyphScale * 100))-\(hue.hue)"
    if let cached = cache[id] { return cached }
    let image = NSImage(size: CGSize(width: size, height: size), flipped: false) { rect in
      // A round orb, kept clear of the image edge so nothing is clipped into a square.
      let inset = rect.insetBy(dx: size * 0.07, dy: size * 0.07)
      let path = NSBezierPath(ovalIn: inset)
      NSGraphicsContext.saveGraphicsState()
      let shadow = NSShadow()
      shadow.shadowColor = hue.bottom.withAlphaComponent(0.35)
      shadow.shadowBlurRadius = size * 0.035
      shadow.shadowOffset = CGSize(width: 0, height: -size * 0.015)
      shadow.set()
      hue.bottom.setFill(); path.fill()
      NSGraphicsContext.restoreGraphicsState()
      NSGradient(starting: hue.top, ending: hue.bottom)?.draw(in: path, angle: -90)
      // Specular sheen on the upper half.
      NSGraphicsContext.saveGraphicsState()
      path.addClip()
      let sheen = NSBezierPath(ovalIn: CGRect(x: inset.minX + inset.width * 0.14, y: inset.midY + inset.height * 0.04,
                                               width: inset.width * 0.72, height: inset.height * 0.48))
      NSGradient(starting: NSColor.white.withAlphaComponent(0.26), ending: NSColor.white.withAlphaComponent(0))?
        .draw(in: sheen, angle: -90)
      NSGraphicsContext.restoreGraphicsState()
      let edge = NSBezierPath(ovalIn: inset.insetBy(dx: 0.35, dy: 0.35))
      edge.lineWidth = 0.7
      NSColor.white.withAlphaComponent(0.26).setStroke(); edge.stroke()
      let config = NSImage.SymbolConfiguration(pointSize: size * glyphScale * 0.74, weight: .semibold)
        .applying(.init(paletteColors: [hue.glyph]))
      if let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config) {
        let g = glyph.size
        let fit = min(size * glyphScale / max(g.width, 1), size * glyphScale / max(g.height, 1), 1.4)
        let w = g.width * fit, h = g.height * fit
        let target = CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
        NSGraphicsContext.saveGraphicsState()
        let lift = NSShadow()
        lift.shadowColor = NSColor.black.withAlphaComponent(hue.darkGlyph ? 0 : 0.22)
        lift.shadowBlurRadius = size * 0.03
        lift.shadowOffset = CGSize(width: 0, height: -size * 0.012)
        lift.set()
        glyph.draw(in: target)
        NSGraphicsContext.restoreGraphicsState()
      }
      return true
    }
    image.accessibilityDescription = nil
    cache[id] = image
    return image
  }

  /// An app icon sized to match a tile.
  static func appTile(_ icon: NSImage, size: CGFloat) -> NSImage {
    let image = NSImage(size: CGSize(width: size, height: size), flipped: false) { rect in
      icon.draw(in: rect.insetBy(dx: size * 0.02, dy: size * 0.02))
      return true
    }
    return image
  }

  static func moreTile(size: CGFloat, dark: Bool) -> NSImage {
    tile(symbol: "square.grid.2x2.fill", hue: ToolHue(hue: 211 / 360, saturation: 0.18, brightness: dark ? 0.46 : 0.70),
         size: size, key: "more-\(dark)")
  }
}

/// SwiftUI twin of `SkippyIcon`.
struct ToolTile: View {
  var module: NotchModule
  var size: CGFloat = 26
  var body: some View {
    let hue = module.hue
    ZStack {
      Circle().fill(hue.gradient)
      Circle().fill(LinearGradient(colors: [.white.opacity(0.24), .clear], startPoint: .top, endPoint: .center))
      Circle().strokeBorder(.white.opacity(0.26), lineWidth: 0.7)
      Image(systemName: module.tileSymbol)
        .font(.system(size: size * 0.42, weight: .semibold))
        .foregroundStyle(Color(nsColor: hue.glyph))
        .shadow(color: .black.opacity(hue.darkGlyph ? 0 : 0.2), radius: 0.6, y: 0.5)
    }
    .frame(width: size, height: size)
    .shadow(color: Color(nsColor: hue.bottom).opacity(0.35), radius: size * 0.08, y: size * 0.04)
    .accessibilityHidden(true)
  }
}

// MARK: - Materials

enum SkippyChrome {
  /// Ink used for Scout and neutral glyphs.
  static func ink(dark: Bool) -> NSColor {
    dark ? NSColor(white: 0.95, alpha: 1) : NSColor(calibratedRed: 0.16, green: 0.22, blue: 0.29, alpha: 1)
  }
  /// The brand tint laid over system blur so bars stay blue-grey on any wallpaper.
  static func tint(dark: Bool) -> NSColor {
    dark ? NSColor(calibratedRed: 0.10, green: 0.14, blue: 0.19, alpha: 0.62)
      : NSColor(calibratedRed: 0.93, green: 0.95, blue: 0.98, alpha: 0.58)
  }
  static func hairline(dark: Bool) -> NSColor {
    dark ? NSColor.white.withAlphaComponent(0.14) : NSColor(calibratedRed: 0.16, green: 0.22, blue: 0.29, alpha: 0.14)
  }
}

/// Glass behind launcher bars: system blur, a brand tint and a lit top hairline.
final class SkippyGlassView: NSView {
  private let blur = NSVisualEffectView()
  private let tintLayer = CALayer()
  private let rim = CAShapeLayer()
  var cornerRadius: CGFloat = 12 { didSet { needsLayout = true } }
  var solidBlack = false { didSet { applyStyle() } }
  var dark = true { didSet { applyStyle() } }

  override init(frame: NSRect) {
    super.init(frame: frame)
    wantsLayer = true
    blur.blendingMode = .behindWindow
    blur.state = .active
    blur.wantsLayer = true
    blur.autoresizingMask = [.width, .height]
    blur.frame = bounds
    addSubview(blur)
    layer?.addSublayer(tintLayer)
    rim.fillColor = nil
    rim.lineWidth = 0.8
    layer?.addSublayer(rim)
    applyStyle()
  }
  required init?(coder: NSCoder) { fatalError("Not supported") }
  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  private func applyStyle() {
    blur.material = dark ? .hudWindow : .popover
    blur.appearance = NSAppearance(named: dark ? .vibrantDark : .vibrantLight)
    blur.isHidden = solidBlack
    tintLayer.backgroundColor = solidBlack ? NSColor.black.cgColor : SkippyChrome.tint(dark: dark).cgColor
    rim.strokeColor = (solidBlack ? NSColor.white.withAlphaComponent(0.10) : SkippyChrome.hairline(dark: dark)).cgColor
    needsLayout = true
  }

  override func layout() {
    super.layout()
    CATransaction.begin(); CATransaction.setDisableActions(true)
    let r = min(cornerRadius, min(bounds.width, bounds.height) / 2)
    layer?.cornerRadius = r
    layer?.cornerCurve = .continuous
    layer?.masksToBounds = true
    blur.frame = bounds
    tintLayer.frame = bounds
    rim.frame = bounds
    rim.path = CGPath(roundedRect: bounds.insetBy(dx: 0.4, dy: 0.4), cornerWidth: max(0, r - 0.4),
                      cornerHeight: max(0, r - 0.4), transform: nil)
    CATransaction.commit()
  }
}

// MARK: - Motion

/// Motion tokens. Every helper respects Reduce Motion by jumping straight to the end state.
@MainActor enum SkippyMotion {
  static var reduced: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  /// A critically-tuned spring sampled over normalised time. `bounce` 0 is critically damped.
  static func spring(_ t: CGFloat, bounce: CGFloat = 0.18) -> CGFloat {
    guard t < 1 else { return 1 }
    guard t > 0 else { return 0 }
    let zeta = 1 - min(0.9, max(0, bounce))
    let omega: CGFloat = 9.5
    let x = t * 1.35
    if zeta >= 1 { return 1 - (1 + omega * x) * exp(-omega * x) }
    let wd = omega * sqrt(1 - zeta * zeta)
    return 1 - exp(-zeta * omega * x) * (cos(wd * x) + zeta * omega / wd * sin(wd * x))
  }

  static func easeOut(_ t: CGFloat) -> CGFloat { 1 - pow(1 - min(1, max(0, t)), 3) }
  static func easeInOut(_ t: CGFloat) -> CGFloat { let x = min(1, max(0, t)); return x * x * (3 - 2 * x) }

  /// Scale about the centre of a view-backed layer whose anchor AppKit keeps at the origin.
  static func centredScale(_ s: CGFloat, size: CGSize, lift: CGFloat = 0) -> CATransform3D {
    var t = CATransform3DMakeTranslation(size.width / 2, size.height / 2 + lift, 0)
    t = CATransform3DScale(t, s, s, 1)
    return CATransform3DTranslate(t, -size.width / 2, -size.height / 2, 0)
  }

  /// Scale about an arbitrary point in the layer's coordinates.
  static func scale(_ s: CGFloat, about p: CGPoint) -> CATransform3D {
    var t = CATransform3DMakeTranslation(p.x, p.y, 0)
    t = CATransform3DScale(t, s, s, 1)
    return CATransform3DTranslate(t, -p.x, -p.y, 0)
  }

  /// Blooms a panel's content out of `source` (screen coordinates): the content scales up from the
  /// edge nearest the source while the window fades in. The model value stays at identity.
  static func present(_ window: NSWindow, from source: CGRect?, scale from: CGFloat = 0.86) {
    guard let view = window.contentView else { return }
    view.wantsLayer = true
    guard let layer = view.layer else { return }
    layer.removeAnimation(forKey: "skippy.present")
    layer.removeAnimation(forKey: "skippy.dismiss")
    layer.removeAnimation(forKey: "skippy.dismiss.fade")
    layer.opacity = 1
    guard !reduced else { window.alphaValue = 1; return }
    let pivot = pivotPoint(in: window, toward: source)
    let spring = CASpringAnimation(keyPath: "transform")
    spring.fromValue = scale(from, about: pivot)
    spring.toValue = CATransform3DIdentity
    spring.mass = 1; spring.stiffness = 340; spring.damping = 26; spring.initialVelocity = 0
    spring.duration = spring.settlingDuration
    layer.add(spring, forKey: "skippy.present")
    window.alphaValue = 0
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.16
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      window.animator().alphaValue = 1
    }
  }

  /// Folds a panel back toward `source`, then calls `completion` (where callers order the window out).
  static func dismiss(_ window: NSWindow, toward source: CGRect?, duration: TimeInterval = 0.17,
                      completion: @escaping @MainActor () -> Void) {
    guard !reduced, window.isVisible, let view = window.contentView else { completion(); return }
    view.wantsLayer = true
    guard let layer = view.layer else { completion(); return }
    let pivot = pivotPoint(in: window, toward: source)
    let shrink = CABasicAnimation(keyPath: "transform")
    shrink.fromValue = CATransform3DIdentity
    shrink.toValue = scale(0.9, about: pivot)
    shrink.duration = duration
    shrink.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.9, 0.6)
    shrink.fillMode = .forwards
    shrink.isRemovedOnCompletion = false
    layer.add(shrink, forKey: "skippy.dismiss")
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = duration
      context.timingFunction = CAMediaTimingFunction(name: .easeIn)
      window.animator().alphaValue = 0
    }, completionHandler: {
      MainActor.assumeIsolated {
        window.contentView?.layer?.removeAnimation(forKey: "skippy.dismiss")
        completion()
      }
    })
  }

  private static func pivotPoint(in window: NSWindow, toward source: CGRect?) -> CGPoint {
    let size = window.frame.size
    guard let source else { return CGPoint(x: size.width / 2, y: size.height) }
    let local = CGPoint(x: source.midX - window.frame.minX, y: source.midY - window.frame.minY)
    return CGPoint(x: min(max(local.x, 0), size.width), y: min(max(local.y, 0), size.height))
  }

  /// A short press "squish" for buttons and pins.
  static func press(_ view: NSView) {
    guard !reduced else { return }
    view.wantsLayer = true
    guard let layer = view.layer else { return }
    let size = view.bounds.size
    let squish = CAKeyframeAnimation(keyPath: "transform")
    squish.values = [CATransform3DIdentity, centredScale(0.86, size: size), centredScale(1.06, size: size), CATransform3DIdentity]
      .map { NSValue(caTransform3D: $0) }
    squish.keyTimes = [0, 0.3, 0.7, 1]
    squish.duration = 0.32
    squish.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut),
                              CAMediaTimingFunction(name: .easeOut)]
    layer.add(squish, forKey: "skippy.press")
  }

  /// Drives a time-based animation on the main run loop at display rate.
  @discardableResult
  static func drive(duration: TimeInterval, _ step: @escaping @MainActor (CGFloat) -> Void,
                    completion: (@MainActor () -> Void)? = nil) -> Timer? {
    guard !reduced, duration > 0 else { step(1); completion?(); return nil }
    let began = ProcessInfo.processInfo.systemUptime
    let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { timer in
      MainActor.assumeIsolated {
        let t = CGFloat(min(1, (ProcessInfo.processInfo.systemUptime - began) / duration))
        step(t)
        if t >= 1 { timer.invalidate(); completion?() }
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    return timer
  }
}
