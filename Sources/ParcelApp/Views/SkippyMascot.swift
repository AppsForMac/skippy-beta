import AppKit
import SwiftUI

@MainActor enum SkippyMascot {
  static let portrait = load("skippy-mascot")
  static let visor = load("skippy-mascot-visor")

  private static func load(_ name: String) -> NSImage {
    guard let url = ResourceLocator.url(name, extension: "png"),
          let image = NSImage(contentsOf: url) else { return NSImage() }
    return image
  }

  static func draw(in bounds: CGRect, openness: CGFloat, wink: CGFloat, look: CGPoint) {
    visor.draw(in: bounds)
    let scale = bounds.width / 766
    let eyeColor = NSColor(srgbRed: 0.95, green: 0.98, blue: 1, alpha: 1)
    let xOffset = look.x * 25
    let yOffset = look.y * 18
    for (index, x): (Int, CGFloat) in [271, 498].enumerated() {
      let center = CGPoint(x: bounds.minX + (x + xOffset) * scale,
                           y: bounds.minY + (336 + yOffset) * scale)
      let amount = index == 0 ? wink : 0
      let height = (16 + 99 * openness) * scale
      let width = (69 + 21 * (1 - openness)) * scale
      let eye = CGRect(x: center.x - width / 2, y: center.y - height / 2,
                       width: width, height: height)
      eyeColor.withAlphaComponent(1 - amount).setFill()
      let radius = min(width, height) / 2
      NSBezierPath(roundedRect: eye, xRadius: radius, yRadius: radius).fill()
      if amount > 0 {
        let arc = NSBezierPath()
        arc.move(to: CGPoint(x: center.x - 52 * scale, y: center.y - 20 * scale))
        arc.curve(to: CGPoint(x: center.x + 52 * scale, y: center.y - 20 * scale),
                  controlPoint1: CGPoint(x: center.x - 29 * scale, y: center.y + 32 * scale),
                  controlPoint2: CGPoint(x: center.x + 29 * scale, y: center.y + 32 * scale))
        arc.lineWidth = 33 * scale
        arc.lineCapStyle = .round
        eyeColor.withAlphaComponent(amount).setStroke()
        arc.stroke()
      }
    }
  }
}

struct ScoutPreview: View {
  var body: some View {
    Image(nsImage: SkippyMascot.portrait)
      .resizable()
      .scaledToFit()
      .accessibilityHidden(true)
  }
}
