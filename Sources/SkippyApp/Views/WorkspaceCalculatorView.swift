import AppKit
import SwiftUI

enum WorkspaceCalculatorLayout {
  static let basicWidth: CGFloat = 272
  static let scienceWidth: CGFloat = 148
  static let bankGap: CGFloat = 10

  static func size(preview: Bool, scientific: Bool) -> CGSize {
    CGSize(width: basicWidth + (scientific && !preview ? scienceWidth + bankGap : 0),
           height: preview ? 112 : 350)
  }
}

@MainActor final class WorkspaceCalculation: ObservableObject {
  static let shared = WorkspaceCalculation()
  @Published private(set) var input = ""
  @Published private(set) var history: [Entry] = []
  @Published private(set) var committed: Entry?
  @Published private(set) var error = false

  struct Entry: Equatable {
    let expression: String
    let result: String
    let value: Double
  }

  private static let operators = "+-−×*÷/%^"

  var result: String? {
    if input.isEmpty { return committed?.result ?? "0" }
    return evaluatedInput.map(Self.display)
  }

  private var evaluatedInput: Double? {
    var parser = NotchCalculator(input)
    return parser.evaluate()
  }

  private static func display(_ number: Double) -> String {
    if number == 0 { return "0" }
    if number.rounded() == number, abs(number) < 1e17 { return String(format: "%.0f", number) }
    return String(format: "%.15g", number)
  }

  private var committedOperand: String {
    guard let committed else { return "0" }
    return Double(committed.result) == committed.value ? committed.result : String(committed.value)
  }

  func edit(_ text: String) {
    var next = text
    let trimmed = text.trimmingCharacters(in: .whitespaces)
    if input.isEmpty, committed != nil, let first = trimmed.first, Self.operators.contains(first) {
      next = committedOperand + text
    }
    committed = nil
    error = false
    input = next
  }

  func restore(_ entry: Entry) {
    committed = entry
    error = false
    input = ""
  }

  func evaluate() {
    guard !input.isEmpty else { return }
    guard let value = evaluatedInput else { error = true; return }
    let entry = Entry(expression: input, result: Self.display(value), value: value)
    if history.first != entry {
      history.insert(entry, at: 0)
      if history.count > 20 { history.removeLast() }
    }
    restore(entry)
  }

  func press(_ key: String) {
    switch key {
    case "AC":
      committed = nil
      edit("")
    case "=":
      evaluate()
    case "⌫":
      if !input.isEmpty { edit(String(input.dropLast())) }
    case "±":
      apply("-(\(operand))")
    case "x²":
      apply("(\(operand))^2")
    case "1/x":
      apply("1/(\(operand))")
    case "x!":
      apply("fact(\(operand))")
    case "xʸ":
      edit(input + "^")
    case "EE":
      edit(operand + "e")
    case "√":
      edit(input + "sqrt(")
    case "sin", "cos", "tan", "log", "ln":
      edit(input + key + "(")
    default:
      edit(input + key)
    }
  }

  private var operand: String { input.isEmpty ? committedOperand : input }

  private func apply(_ formula: String) {
    guard result != nil else { return }
    committed = nil
    edit(formula)
    evaluate()
  }

  func copy() {
    guard let result else { return }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(result, forType: .string)
  }
}

struct WorkspaceCalculatorView: View {
  @ObservedObject var shelf: DropPopupController
  let skin: SkippySkin
  @ObservedObject private var model = WorkspaceCalculation.shared
  @State private var editing = false

  private let keys = ["AC", "±", "%", "÷", "7", "8", "9", "×", "4", "5", "6", "−",
                      "1", "2", "3", "+", "0", ".", "⌫", "="]
  private let functions = ["sin", "cos", "tan", "log", "ln", "√", "x²", "xʸ", "1/x",
                           "π", "(", ")", "e", "EE", "x!"]
  private var palette: SkinPalette { skin.palette }

  var body: some View {
    VStack(spacing: 8) {
      header
      if shelf.isArrowPreview {
        preview
      } else {
        ViewThatFits(in: .vertical) {
          keypads.fixedSize(horizontal: false, vertical: true)
          ScrollView { keypads }
        }
      }
      Spacer(minLength: 0)
    }
    .padding(.top, shelf.isArrowPreview ? 0 : 1)
  }

  @ViewBuilder private var keypads: some View {
    let width = max(0, shelf.contentSize.width / shelf.interfaceScale - 24)
    let scienceSpace = WorkspaceCalculatorLayout.scienceWidth + WorkspaceCalculatorLayout.bankGap
    if !shelf.calculatorScientific { basicBank }
    else if width >= 216 + scienceSpace {
      HStack(alignment: .bottom, spacing: 0) {
        if !shelf.calculatorExpandsRight { scientificBank; bankDivider }
        basicBank.frame(width: width - scienceSpace)
        if shelf.calculatorExpandsRight { bankDivider; scientificBank }
      }
    } else {
      VStack(spacing: 9) {
        basicBank
        grid(functions, columns: 3, functions: true)
      }
    }
  }

  private var basicBank: some View {
    VStack(spacing: 9) {
      readout
      grid(keys, columns: 4, functions: false)
    }
  }

  private var header: some View {
    HStack(spacing: 3) {
      if !shelf.isArrowPreview { ToolWindowGrip(shelf: shelf) }
      Text("Calculator").font(.system(size: 13, weight: .semibold)).lineLimit(1)
      Spacer(minLength: 0)
      if shelf.isArrowPreview {
        Button { shelf.openArrow(.calculator, at: nil) } label: {
          Image(systemName: "return").frame(width: 25, height: 24)
        }.buttonStyle(.plain).foregroundStyle(palette.accent)
          .help("Open Calculator").accessibilityLabel("Open Calculator")
      } else {
        Button(action: shelf.toggleCalculatorMode) {
          Text("ƒx").font(.system(size: 14, weight: .semibold).italic())
            .frame(width: 24, height: 24)
            .foregroundStyle(palette.accent)
            .background(palette.accent.opacity(shelf.calculatorScientific ? 0.17 : 0),
              in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain)
          .accessibilityLabel(shelf.calculatorScientific ? "Basic mode" : "Scientific mode")
          .help(shelf.calculatorScientific ? "Switch to Basic" : "Switch to Scientific")
        Menu {
          ForEach(Array(model.history.enumerated()), id: \.offset) { _, entry in
            Button("\(entry.expression) = \(entry.result)") { model.restore(entry) }
          }
          if model.history.isEmpty { Text("No calculations yet") }
        } label: {
          Image(systemName: "clock").frame(width: 24, height: 24)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
          .accessibilityLabel("History").help("Calculation history")
        Button(action: model.copy) {
          Image(systemName: "doc.on.doc").frame(width: 24, height: 24)
        }.buttonStyle(.plain).accessibilityLabel("Copy").help("Copy result").disabled(model.result == nil)
        LauncherPinButton(module: .calculator)
        ToolWindowPinButton(shelf: shelf)
        ToolWindowClose(title: "Calculator", action: shelf.dismiss)
      }
    }
    .font(.system(size: 13, weight: .medium))
    .frame(height: 28)
  }

  private var preview: some View {
    let last = model.committed ?? model.history.first
    return VStack(alignment: .trailing, spacing: 0) {
      Text(last.map { "\($0.expression) =" } ?? " ")
        .font(.system(size: 12)).foregroundStyle(palette.secondary)
        .lineLimit(1).truncationMode(.head)
      result(last?.result ?? model.result ?? "0", size: 35)
    }
    .padding(.trailing, 6)
    .frame(maxWidth: .infinity, alignment: .trailing)
    .contentShape(Rectangle())
    .onTapGesture { shelf.openArrow(.calculator, at: nil) }
  }

  private var readout: some View {
    let placeholder = model.committed.map { "\($0.expression) =" } ?? "Enter expression"
    return VStack(alignment: .trailing, spacing: 0) {
      CalculatorInput(expression: model.input, placeholder: placeholder,
        focusRequest: shelf.calculatorFocusRequest, mayFocus: {
          shelf.activeModule == .calculator && shelf.toolsVisible && !shelf.choosingArrow && !shelf.isArrowPreview
        }, edit: model.edit, evaluate: model.evaluate, focusChanged: { editing = $0 })
        .frame(height: 18)
      if model.error {
        Text("Invalid expression").font(.system(size: 17, weight: .medium))
          .foregroundStyle(palette.text).frame(height: 44, alignment: .bottom)
      } else {
        result(model.result ?? "—", size: 39).frame(height: 44, alignment: .bottom)
      }
    }
    .padding(.horizontal, 12)
    .frame(height: 72)
    .background(palette.text.opacity(skin == .night ? 0.025 : 0.045), in: RoundedRectangle(cornerRadius: 12))
    .overlay {
      RoundedRectangle(cornerRadius: 12).strokeBorder(editing ? palette.accent.opacity(0.44) : palette.line, lineWidth: 1)
        .allowsHitTesting(false)
    }
  }

  private func result(_ value: String, size: CGFloat) -> some View {
    Text(value).font(.system(size: size, weight: .light).monospacedDigit())
      .foregroundStyle(palette.text).lineLimit(1).minimumScaleFactor(0.40)
      .accessibilityLabel("Result " + value)
  }

  private var bankDivider: some View {
    Rectangle().fill(palette.line).frame(width: 1, height: 200)
      .frame(width: WorkspaceCalculatorLayout.bankGap)
      .accessibilityHidden(true)
  }

  private var scientificBank: some View {
    grid(functions, columns: 3, functions: true)
      .frame(width: WorkspaceCalculatorLayout.scienceWidth)
  }

  private func grid(_ labels: [String], columns: Int, functions: Bool) -> some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 5), count: columns), spacing: 6) {
      ForEach(Array(labels.enumerated()), id: \.element) { index, key in
        let isOperator = !functions && index % 4 == 3
        let isEqual = key == "="
        let fill = isEqual ? palette.accent : isOperator ? palette.accent.opacity(0.16)
          : functions || index < columns ? palette.cream : palette.canvas
        Button {
          model.press(key)
          shelf.focusForKeyboard()
        } label: {
          Group {
            if key == "⌫" { Image(systemName: "delete.left") }
            else { Text(key) }
          }
          .font(.system(size: functions ? 13 : index < columns ? 15 : 18, weight: isEqual ? .semibold : .regular))
          .foregroundStyle(isEqual ? (skin == .night ? palette.paper : .white)
            : isOperator ? palette.accent : functions ? palette.secondary : palette.text)
          .frame(maxWidth: .infinity).frame(height: 36)
          .background(fill, in: RoundedRectangle(cornerRadius: functions ? 8 : 9))
          .contentShape(RoundedRectangle(cornerRadius: 9))
        }.buttonStyle(WorkspaceKeyStyle())
          .accessibilityLabel(key == "⌫" ? "Delete" : key)
      }
    }
  }
}

private struct CalculatorInput: NSViewRepresentable {
  let expression: String
  let placeholder: String
  let focusRequest: Int
  let mayFocus: () -> Bool
  let edit: (String) -> Void
  let evaluate: () -> Void
  let focusChanged: (Bool) -> Void

  final class Field: NSTextField {
    var mayFocus: () -> Bool = { false }

    override var needsPanelToBecomeKey: Bool { true }

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      requestFocus()
    }

    func requestFocus() {
      DispatchQueue.main.async { [weak self] in
        guard let self, self.mayFocus(), let window = self.window, window.isVisible, window.isKeyWindow,
          !self.isHiddenOrHasHiddenAncestor else { return }
        if let editor = self.currentEditor(), window.firstResponder === editor { return }
        window.makeFirstResponder(self)
      }
    }
  }

  final class Coordinator: NSObject, NSTextFieldDelegate {
    var parent: CalculatorInput
    var lastFocusRequest: Int?
    init(_ parent: CalculatorInput) { self.parent = parent }
    func controlTextDidBeginEditing(_ notification: Notification) { parent.focusChanged(true) }
    func controlTextDidEndEditing(_ notification: Notification) { parent.focusChanged(false) }
    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSTextField else { return }
      parent.edit(field.stringValue)
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
      guard command == #selector(NSResponder.insertNewline(_:)) else { return false }
      parent.evaluate()
      return true
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeNSView(context: Context) -> Field {
    let field = Field(frame: .zero)
    field.stringValue = expression
    field.isEditable = true
    field.isSelectable = true
    field.isBezeled = false
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.alignment = .right
    field.usesSingleLineMode = true
    field.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
    field.setAccessibilityLabel("Expression")
    field.delegate = context.coordinator
    field.mayFocus = mayFocus
    return field
  }

  func updateNSView(_ field: Field, context: Context) {
    let coordinator = context.coordinator
    coordinator.parent = self
    field.mayFocus = mayFocus
    if field.stringValue != expression {
      field.stringValue = expression
      if let editor = field.currentEditor() as? NSTextView {
        editor.string = expression
        editor.setSelectedRange(NSRange(location: expression.utf16.count, length: 0))
      }
    }
    field.placeholderString = placeholder
    field.textColor = .secondaryLabelColor
    guard coordinator.lastFocusRequest != focusRequest else { return }
    coordinator.lastFocusRequest = focusRequest
    field.requestFocus()
  }
}

struct WorkspaceKeyStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .opacity(configuration.isPressed ? 0.68 : 1)
  }
}
