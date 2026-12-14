import SwiftUI

struct CourierUnfold: ViewModifier {
  var order: Int
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.courierStaticRendering) private var staticRendering
  @State private var unfolded = false
  func body(content: Content) -> some View {
    content
      .opacity(unfolded || reduceMotion || staticRendering ? 1 : 0)
      .offset(y: unfolded || reduceMotion || staticRendering ? 0 : -6)
      .scaleEffect(unfolded || reduceMotion || staticRendering ? 1 : 0.96, anchor: .top)
      .onAppear {
        withAnimation(Motion.bagOpen?.delay(Double(order) * 0.02)) { unfolded = true }
      }
  }
}

private struct CourierStaticRenderingKey: EnvironmentKey {
  static let defaultValue = false
}

extension EnvironmentValues {
  var courierStaticRendering: Bool {
    get { self[CourierStaticRenderingKey.self] }
    set { self[CourierStaticRenderingKey.self] = newValue }
  }
}
