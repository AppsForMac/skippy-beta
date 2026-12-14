import Foundation

/// A deliberately small arithmetic parser; input is never evaluated as code.
struct NotchCalculator {
  private var input: [Character]
  private var index = 0

  init(_ expression: String) {
    input = expression.trimmingCharacters(in: .whitespacesAndNewlines).map { $0 == "−" ? "-" : $0 }
  }

  mutating func evaluate() -> Double? {
    guard input.count <= 256, let value = sum(), index == input.count, value.isFinite else { return nil }
    return value
  }

  private mutating func consume(_ character: Character) -> Bool {
    while index < input.count, input[index].isWhitespace { index += 1 }
    guard index < input.count, input[index] == character else { return false }
    index += 1
    return true
  }

  private mutating func sum() -> Double? {
    guard var value = product() else { return nil }
    while index < input.count {
      if consume("+") { guard let rhs = product() else { return nil }; value += rhs }
      else if consume("-") { guard let rhs = product() else { return nil }; value -= rhs }
      else { break }
    }
    return value
  }

  private mutating func product() -> Double? {
    guard var value = factor() else { return nil }
    while index < input.count {
      if consume("*") || consume("×") { guard let rhs = factor() else { return nil }; value *= rhs }
      else if consume("/") || consume("÷") {
        guard let rhs = factor(), rhs != 0 else { return nil }; value /= rhs
      } else { break }
    }
    return value
  }

  private mutating func factor() -> Double? {
    if consume("-") { return factor().map { -$0 } }
    if consume("+") { return factor() }
    guard var value = atom() else { return nil }
    if consume("%") { value /= 100 }
    if consume("^") {
      guard let exponent = factor() else { return nil }
      value = pow(value, exponent)
    }
    return value
  }

  private mutating func atom() -> Double? {
    if consume("π") { return .pi }
    if consume("(") {
      guard let value = sum(), consume(")") else { return nil }
      return value
    }
    let start = index
    while index < input.count, input[index].isLetter { index += 1 }
    if index > start {
      let function = String(input[start..<index]).lowercased()
      if function == "e", index == input.count || input[index] != "(" { return M_E }
      guard consume("("), let value = sum(), consume(")") else { return nil }
      switch function {
      case "sin": return sin(value)
      case "cos": return cos(value)
      case "tan": return tan(value)
      case "sqrt": return sqrt(value)
      case "log": return log10(value)
      case "ln": return log(value)
      case "fact":
        guard value >= 0, value <= 170, value == value.rounded() else { return nil }
        return (1..<(Int(value) + 1)).reduce(1.0) { $0 * Double($1) }
      default: return nil
      }
    }
    while index < input.count, input[index].isNumber || input[index] == "." { index += 1 }
    guard index > start else { return nil }
    if index < input.count, input[index] == "e" || input[index] == "E" {
      index += 1
      if index < input.count, input[index] == "+" || input[index] == "-" { index += 1 }
      let exponentStart = index
      while index < input.count, input[index].isNumber { index += 1 }
      guard exponentStart < index else { return nil }
    }
    return Double(String(input[start..<index]))
  }
}
