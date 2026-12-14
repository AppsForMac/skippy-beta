import AppKit
import ParcelCore
import QuickLookThumbnailing

enum QuickConvertAppearance: String, CaseIterable, Identifiable {
  case glass, black
  var id: String { rawValue }
  var label: String { self == .glass ? "Glass" : "Pure black" }
}

enum QuickConvertAction: String, CaseIterable, Identifiable, Sendable {
  case jpeg, png, heic, pdf, searchableWord, recognizedText, pngPages, jpegPages, compactVideo
  case excelWorkbook, csv, tsv, spreadsheetPDF, numbersExcel
  var id: String { rawValue }
  var label: String {
    switch self {
    case .jpeg: return "JPEG"
    case .png: return "PNG"
    case .heic: return "HEIC"
    case .pdf: return "PDF"
    case .searchableWord: return "Word"
    case .recognizedText: return "Text"
    case .pngPages: return "PNG pages"
    case .jpegPages: return "JPEG pages"
    case .compactVideo: return "Smaller MP4"
    case .excelWorkbook: return "Excel"
    case .numbersExcel: return "Excel via Numbers"
    case .csv: return "CSV"
    case .tsv: return "TSV"
    case .spreadsheetPDF: return "Table PDF"
    }
  }
  var symbol: String {
    switch self {
    case .jpeg, .png, .heic: return "photo"
    case .pdf: return "doc.richtext"
    case .searchableWord: return "doc.text"
    case .recognizedText: return "text.viewfinder"
    case .pngPages, .jpegPages: return "photo.stack"
    case .compactVideo: return "film"
    case .excelWorkbook, .numbersExcel: return "tablecells"
    case .csv, .tsv: return "text.alignleft"
    case .spreadsheetPDF: return "doc.richtext"
    }
  }
  static func available(for urls: [URL]) -> [QuickConvertAction] {
    guard !urls.isEmpty else { return [] }
    let images = urls.allSatisfy(ImagePipeline.canPrepare)
    let pdfs = urls.allSatisfy { $0.pathExtension.lowercased() == "pdf" }
    let readable = urls.allSatisfy { ImagePipeline.canPrepare($0) || $0.pathExtension.lowercased() == "pdf" }
    let videos = urls.allSatisfy(VideoPipeline.canPrepare)
    let documents = urls.allSatisfy { ["doc", "docx", "rtf", "rtfd", "txt"].contains($0.pathExtension.lowercased()) }
    let spreadsheets = urls.allSatisfy(SpreadsheetTransformPipeline.canTransform)
    let formats = Set(urls.map { $0.pathExtension.lowercased() })
    func excludingCurrent(_ actions: [QuickConvertAction]) -> [QuickConvertAction] {
      guard formats.count == 1, let source = formats.first else { return actions }
      return actions.filter { action in
        switch action {
        case .jpeg: return !["jpg", "jpeg"].contains(source)
        case .png: return source != "png"
        case .heic: return !["heic", "heif"].contains(source)
        case .pdf: return source != "pdf"
        case .excelWorkbook: return source != "xlsx"
        case .csv: return source != "csv"
        case .tsv: return source != "tsv"
        default: return true
        }
      }
    }
    if images { return excludingCurrent([.jpeg, .png, .heic, .pdf, .searchableWord, .recognizedText]) }
    if pdfs { return [.searchableWord, .recognizedText, .pngPages, .jpegPages] }
    if readable { return [.searchableWord, .recognizedText] }
    if videos { return [.compactVideo] }
    if formats == ["numbers"] { return [.numbersExcel] }
    if documents { return [.pdf] }
    if spreadsheets {
      return excludingCurrent([.excelWorkbook, .csv, .tsv, .spreadsheetPDF])
    }
    return []
  }
}

struct QuickConversionResult: Sendable {
  let url: URL
  let ownedRoot: URL
}

enum QuickConversionPipeline {
  static func convert(
    source: URL, action: QuickConvertAction, token: CancellationToken
  ) async throws -> QuickConversionResult {
    switch action {
    case .jpeg, .png, .heic:
      var recipe = ImageRecipe()
      recipe.format = action == .jpeg ? .jpeg : action == .png ? .png : .heic
      recipe.maximumDimension = 0
      recipe.quality = 0.9
      recipe.flattenTransparency = action == .jpeg
      let result = try ImagePipeline.prepare(source: source, recipe: recipe, token: token)
      return QuickConversionResult(url: result.url, ownedRoot: result.url.deletingLastPathComponent())
    case .numbersExcel:
      return try await NumbersExport.convert(source, token: token)
    case .compactVideo:
      let root = StoragePaths.prepared.appendingPathComponent(UUID().uuidString, isDirectory: true)
      do {
        let result = try await VideoPipeline.prepare(
          source: source, recipe: VideoRecipe(maximumDimension: 1280, quality: .balanced),
          token: token, directory: root)
        let ext = result.url.pathExtension
        let stem = NamePolicy.safeArchiveStem(source.deletingPathExtension().lastPathComponent)
        let named = root.appendingPathComponent(stem + " smaller." + ext)
        try FileManager.default.moveItem(at: result.url, to: named)
        return QuickConversionResult(url: named, ownedRoot: root)
      } catch {
        _ = StoragePaths.deleteOwned(root)
        throw error
      }
    case .pdf, .searchableWord, .recognizedText, .pngPages, .jpegPages,
      .excelWorkbook, .csv, .tsv, .spreadsheetPDF:
      let kind: DocumentTransformKind
      switch action {
      case .pdf:
        kind = ["doc", "docx", "rtf", "rtfd", "txt"].contains(source.pathExtension.lowercased())
          ? .documentToPDF : .imagesToPDF
      case .searchableWord: kind = .searchableWord
      case .recognizedText: kind = .recognizedText
      case .pngPages: kind = .pdfToPNG
      case .jpegPages: kind = .pdfToJPEG
      case .excelWorkbook: kind = .spreadsheetXLSX
      case .csv: kind = .spreadsheetCSV
      case .tsv: kind = .spreadsheetTSV
      case .spreadsheetPDF: kind = .spreadsheetPDF
      default: fatalError("Mapped above")
      }
      let result = try await DocumentTransformPipeline.transform(source: source, kind: kind, token: token)
      return QuickConversionResult(url: result.url, ownedRoot: result.ownedRoot)
    }
  }
}

extension QuickConvertAction {
  /// The format colour used on its card. Families share a hue: images warm, documents red/blue, tables green.
  var hue: ToolHue {
    func h(_ d: CGFloat, _ s: CGFloat = 0.62, _ b: CGFloat = 0.9) -> ToolHue { ToolHue(hue: d / 360, saturation: s, brightness: b) }
    switch self {
    case .jpeg, .jpegPages: return h(28, 0.70, 0.95)
    case .png, .pngPages: return h(210, 0.60, 0.92)
    case .heic: return h(266, 0.50, 0.88)
    case .pdf, .spreadsheetPDF: return h(4, 0.66, 0.90)
    case .searchableWord: return h(222, 0.66, 0.88)
    case .recognizedText: return h(176, 0.62, 0.76)
    case .compactVideo: return h(326, 0.56, 0.90)
    case .excelWorkbook, .numbersExcel: return h(146, 0.60, 0.70)
    case .csv: return h(84, 0.52, 0.72)
    case .tsv: return h(110, 0.46, 0.70)
    }
  }
  var badge: String {
    switch self {
    case .jpeg: "JPG"
    case .png: "PNG"
    case .heic: "HEIC"
    case .pdf, .spreadsheetPDF: "PDF"
    case .searchableWord: "DOCX"
    case .recognizedText: "TXT"
    case .pngPages: "PNG"
    case .jpegPages: "JPG"
    case .compactVideo: "MP4"
    case .excelWorkbook, .numbersExcel: "XLSX"
    case .csv: "CSV"
    case .tsv: "TSV"
    }
  }
  var detail: String {
    switch self {
    case .jpeg: "Small and universal"
    case .png: "Lossless, transparent"
    case .heic: "Compact Apple photo"
    case .pdf: "Shareable document"
    case .searchableWord: "Editable Word file"
    case .recognizedText: "Plain text from OCR"
    case .pngPages: "Every page as PNG"
    case .jpegPages: "Every page as JPEG"
    case .compactVideo: "Smaller 1280p video"
    case .excelWorkbook: "Excel workbook"
    case .numbersExcel: "Via Apple Numbers"
    case .csv: "Comma-separated"
    case .tsv: "Tab-separated"
    case .spreadsheetPDF: "Printable table"
    }
  }
}

/// Layout of the Shift-drag convert sheet: a header naming the file, a row of format cards and a hint line.
/// Only the cards accept a drop; the header and the hint cancel.
struct DragConvertGeometry {
  var count: Int
  static let headerHeight: CGFloat = 54
  static let footerHeight: CGFloat = 24
  static let inset: CGFloat = 10
  static let gap: CGFloat = 8
  static let cardWidth: CGFloat = 118
  static let height: CGFloat = 186
  static func width(for count: Int) -> CGFloat {
    min(780, max(440, CGFloat(count) * cardWidth + CGFloat(max(0, count - 1)) * gap + inset * 2))
  }
  func center(for index: Int, in bounds: CGRect) -> CGPoint {
    let rect = targetRect(for: index, in: bounds)
    return CGPoint(x: rect.midX, y: rect.midY)
  }
  func targetRect(for index: Int, in bounds: CGRect) -> CGRect {
    guard count > 0 else { return .zero }
    let available = bounds.width - Self.inset * 2 - Self.gap * CGFloat(max(0, count - 1))
    let width = available / CGFloat(count)
    let height = max(0, bounds.height - Self.headerHeight - Self.footerHeight - Self.inset)
    return CGRect(x: bounds.minX + Self.inset + CGFloat(index) * (width + Self.gap),
      y: bounds.minY + Self.footerHeight, width: width, height: height)
  }
  static func centerRect(in bounds: CGRect) -> CGRect {
    bounds.insetBy(dx: 12, dy: 12)
  }
  func index(at point: CGPoint, in bounds: CGRect) -> Int? {
    (0..<count).first { targetRect(for: $0, in: bounds).contains(point) }
  }
  func sectorPath(for index: Int, in bounds: CGRect) -> NSBezierPath {
    NSBezierPath(roundedRect: targetRect(for: index, in: bounds), xRadius: 16, yRadius: 16)
  }
}

@MainActor final class DragConvertController {
  static let shared = DragConvertController()
  private var panel: NSPanel?
  private var wheel: DragConvertView?
  private weak var store: ParcelStore?
  private weak var material: NSVisualEffectView?
  private var generation = 0
  private var announcedVisible = false
  private(set) var converting = false
  var onVisibilityChanged: ((Bool) -> Void)?
  var appearance: QuickConvertAppearance = .glass { didSet { applyAppearance() } }

  func install(store: ParcelStore) { self.store = store }

  @discardableResult func present(urls: [URL], at point: CGPoint) -> Bool {
    guard !converting, !urls.isEmpty else { return false }
    // Invalidate any close animation still running so it cannot hide this sheet.
    generation += 1
    let actions = RecentActionStore.shared.prioritize(QuickConvertAction.available(for: urls))
    guard !actions.isEmpty else { dismiss(); return false }
    let panel = panel ?? makePanel()
    applyAppearance()
    let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    guard let frame = screen?.visibleFrame else { return false }
    let size = CGSize(width: min(DragConvertGeometry.width(for: actions.count), frame.width - 16),
                      height: DragConvertGeometry.height)
    // Sit just above the pointer so the held file lands straight on the cards.
    let origin = CGPoint(
      x: min(max(point.x - size.width / 2, frame.minX + 8), frame.maxX - size.width - 8),
      y: min(max(point.y - size.height * 0.62, frame.minY + 8), frame.maxY - size.height - 8))
    panel.setFrame(CGRect(origin: origin, size: size), display: false)
    wheel?.configure(urls: urls, actions: actions, recent: actions.first.flatMap {
      RecentActionStore.shared.isRecent($0) ? $0 : nil
    })
    wheel?.onChoose = { [weak self] action, files in self?.choose(action, files: files) }
    setAnnouncedVisible(true)
    panel.orderFrontRegardless()
    SkippyMotion.present(panel, from: CGRect(x: point.x - 1, y: point.y - 1, width: 2, height: 2), scale: 0.8)
    return true
  }

  func dragEnded() {
    guard !converting else { return }
    dismiss()
  }

  private func choose(_ action: QuickConvertAction, files: [URL]) {
    guard let store, !converting else { return }
    converting = true
    RecentActionStore.shared.record(
      id: "convert.\(action.rawValue)", title: action.label, symbol: action.symbol)
    generation += 1
    let stamp = generation
    wheel?.showWorking(action: action, count: files.count)
    store.quickConvert(files, action: action) { [weak self] count, error in
      guard let self, self.generation == stamp else { return }
      self.converting = false
      if let error {
        self.wheel?.showFailure(error)
        self.retract(after: 4)
      } else {
        self.wheel?.showSuccess(count: count)
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .drawCompleted)
        self.retract(after: 1.6)
      }
    }
  }

  private func retract(after delay: TimeInterval) {
    generation += 1
    let stamp = generation
    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
      guard let self, self.generation == stamp else { return }
      self.dismiss()
    }
  }

  private func dismiss() {
    generation += 1
    converting = false
    guard let panel, panel.isVisible else {
      setAnnouncedVisible(false)
      return
    }
    let stamp = generation
    SkippyMotion.dismiss(panel, toward: nil, duration: 0.16) { [weak self] in
      guard let self, self.generation == stamp else { return }
      panel.orderOut(nil)
      panel.alphaValue = 1
      self.wheel?.stopClock()
      self.setAnnouncedVisible(false)
    }
  }

  private func setAnnouncedVisible(_ visible: Bool) {
    guard announcedVisible != visible else { return }
    announcedVisible = visible
    onVisibilityChanged?(visible)
  }

  private func makePanel() -> NSPanel {
    let panel = NSPanel(
      contentRect: CGRect(x: 0, y: 0, width: 500, height: DragConvertGeometry.height),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = true
    panel.level = .skippyTool
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    panel.hidesOnDeactivate = false
    panel.title = "Skippy · Convert"
    let host = NSView(frame: panel.contentView?.bounds ?? .zero)
    host.wantsLayer = true
    let material = NSVisualEffectView(frame: host.bounds)
    material.material = .hudWindow
    material.blendingMode = .behindWindow
    material.state = .active
    material.appearance = NSAppearance(named: .vibrantDark)
    material.wantsLayer = true
    material.layer?.cornerRadius = 24
    material.layer?.cornerCurve = .continuous
    material.layer?.masksToBounds = true
    material.autoresizingMask = [.width, .height]
    let wheel = DragConvertView(frame: material.bounds)
    wheel.autoresizingMask = [.width, .height]
    material.addSubview(wheel)
    host.addSubview(material)
    panel.contentView = host
    self.material = material
    self.wheel = wheel
    self.panel = panel
    return panel
  }
  private func applyAppearance() {
    material?.material = appearance == .glass ? .hudWindow : .underWindowBackground
    material?.layer?.backgroundColor = appearance == .black
      ? NSColor.black.cgColor : NSColor.clear.cgColor
    wheel?.solidBlack = appearance == .black
  }
}

/// The Shift-drag convert sheet. Cards rise in, the one under the held file lifts and glows in its
/// format colour, and the sheet morphs into progress and a check mark once a format is chosen.
@MainActor final class DragConvertView: NSView {
  var onChoose: ((QuickConvertAction, [URL]) -> Void)?
  private var urls: [URL] = []
  private var actions: [QuickConvertAction] = []
  private var recent: QuickConvertAction?
  private var highlighted: Int? {
    didSet {
      guard oldValue != highlighted else { return }
      feedback()
      // Without motion the clock never runs, so settle the lift at once.
      if SkippyMotion.reduced { for i in lift.indices { lift[i] = highlighted == i ? 1 : 0 } }
      startClock()
    }
  }
  private enum State { case choosing, working(QuickConvertAction, String), success(Int), failure(String) }
  private var state = State.choosing { didSet { stateChanged = CACurrentMediaTime(); startClock() } }
  var solidBlack = false { didSet { needsDisplay = true } }
  private var lift: [CGFloat] = []
  private var configured = CACurrentMediaTime()
  private var stateChanged = CACurrentMediaTime()
  private var clock: Timer?
  private var thumbnail: NSImage?
  private var frameSkip = false
  private var spinnerRect: CGRect {
    CGRect(x: bounds.midX - 34, y: bounds.midY + 14 - 34, width: 68, height: 68)
  }
  private var summary = ""

  override init(frame frameRect: NSRect) {
    super.init(frame: frameRect)
    wantsLayer = true
    registerForDraggedTypes([.fileURL, NSPasteboard.PasteboardType("com.apple.finder.node")])
  }
  required init?(coder: NSCoder) { fatalError("Not supported") }
  override var isFlipped: Bool { false }

  func configure(urls: [URL], actions: [QuickConvertAction], recent: QuickConvertAction?) {
    self.urls = urls
    self.actions = actions
    self.recent = recent
    lift = Array(repeating: 0, count: actions.count)
    highlighted = nil
    state = .choosing
    configured = CACurrentMediaTime()
    thumbnail = urls.first.map { NSWorkspace.shared.icon(forFile: $0.path) }
    summary = Self.summary(for: urls)
    if let first = urls.first {
      let request = QLThumbnailGenerator.Request(fileAt: first, size: CGSize(width: 88, height: 88),
        scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
      QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { [weak self] rep, _ in
        guard let image = rep?.nsImage else { return }
        DispatchQueue.main.async {
          guard let self, self.urls.first == first else { return }
          self.thumbnail = image
          self.needsDisplay = true
        }
      }
    }
    startClock()
    needsDisplay = true
  }
  func showWorking(action: QuickConvertAction, count: Int) {
    state = .working(action, "Making \(count == 1 ? "a" : "\(count)") \(action.label) \(count == 1 ? "copy" : "copies")…")
  }
  func showSuccess(count: Int) { state = .success(count) }
  func showFailure(_ message: String) { state = .failure(message) }

  /// Kept for callers that animate the sheet themselves.
  func animateIn() { configured = CACurrentMediaTime(); startClock() }

  private static func summary(for urls: [URL]) -> String {
    let bytes = urls.reduce(Int64(0)) { total, url in
      total + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }
    let size = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    if urls.count == 1, let url = urls.first {
      let kind = url.pathExtension.uppercased()
      return kind.isEmpty ? size : "\(kind) · \(size)"
    }
    return "\(urls.count) files · \(size)"
  }

  // MARK: Clock

  private func startClock() {
    needsDisplay = true
    guard clock == nil, !SkippyMotion.reduced else { return }
    let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    RunLoop.main.add(timer, forMode: .common)
    clock = timer
  }
  func stopClock() { clock?.invalidate(); clock = nil }

  private func tick() {
    var settling = false
    for i in lift.indices {
      let target: CGFloat = highlighted == i ? 1 : 0
      let next = lift[i] + (target - lift[i]) * 0.24
      if abs(next - target) > 0.002 { settling = true; lift[i] = next } else { lift[i] = target }
    }
    let now = CACurrentMediaTime()
    let entering = now - configured < 0.7
    let animatingState: Bool
    switch state {
    case .working:
      // A long conversion only needs the spinner repainted, and at half rate.
      frameSkip.toggle()
      if !frameSkip { setNeedsDisplay(spinnerRect) }
      return
    case .success, .failure: animatingState = now - stateChanged < 0.8
    case .choosing: animatingState = false
    }
    needsDisplay = true
    if !settling && !entering && !animatingState { stopClock() }
  }

  // MARK: Drawing

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    let surface = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 23, yRadius: 23)
    (solidBlack ? NSColor.black : NSColor(calibratedRed: 0.06, green: 0.09, blue: 0.13, alpha: 0.38)).setFill()
    surface.fill()
    NSColor.white.withAlphaComponent(0.10).setStroke(); surface.lineWidth = 1; surface.stroke()
    switch state {
    case .choosing: drawChoices()
    case .working(let action, let text): drawWorking(action, text)
    case .success(let count):
      drawResult(symbol: "checkmark", title: "Ready in File Shelf",
        detail: "\(count) \(count == 1 ? "copy" : "copies") added. Your original is untouched.", color: .systemGreen)
    case .failure(let text):
      drawResult(symbol: "exclamationmark", title: "Needs a look", detail: text, color: .systemOrange)
    }
  }

  private func drawHeader() {
    let top = bounds.maxY - DragConvertGeometry.headerHeight
    let thumbRect = CGRect(x: 16, y: top + 9, width: 36, height: 36)
    if let thumbnail {
      NSGraphicsContext.saveGraphicsState()
      NSBezierPath(roundedRect: thumbRect, xRadius: 7, yRadius: 7).addClip()
      thumbnail.draw(in: thumbRect, from: .zero, operation: .sourceOver, fraction: 1)
      NSGraphicsContext.restoreGraphicsState()
      if urls.count > 1 {
        let badge = CGRect(x: thumbRect.maxX - 12, y: thumbRect.minY - 3, width: 18, height: 14)
        NSColor.systemOrange.setFill(); NSBezierPath(roundedRect: badge, xRadius: 7, yRadius: 7).fill()
        text("\(urls.count)", in: badge.offsetBy(dx: 0, dy: -1), size: 9, weight: .bold, color: .white, align: .center)
      }
    }
    let name = urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"
    text("Convert \(name)", in: CGRect(x: 62, y: top + 25, width: bounds.width - 230, height: 18),
         size: 13, weight: .semibold, color: .white, align: .left)
    text(summary + "  →  drop on a format", in: CGRect(x: 62, y: top + 9, width: bounds.width - 230, height: 15),
         size: 10.5, weight: .regular, color: NSColor.white.withAlphaComponent(0.62), align: .left)
    let lock = CGRect(x: bounds.maxX - 162, y: top + 17, width: 148, height: 20)
    NSColor.white.withAlphaComponent(0.08).setFill()
    NSBezierPath(roundedRect: lock, xRadius: 10, yRadius: 10).fill()
    symbol("lock.fill", in: CGRect(x: lock.minX + 8, y: lock.midY - 5.5, width: 11, height: 11),
           size: 9, color: NSColor.white.withAlphaComponent(0.7))
    text("Original stays untouched", in: CGRect(x: lock.minX + 22, y: lock.minY + 3, width: lock.width - 26, height: 14),
         size: 9.5, weight: .medium, color: NSColor.white.withAlphaComponent(0.72), align: .left)
  }

  private func drawChoices() {
    drawHeader()
    let geometry = DragConvertGeometry(count: actions.count)
    let now = CACurrentMediaTime()
    let anyLift = lift.max() ?? 0
    for index in actions.indices {
      let action = actions[index]
      let hue = action.hue
      let entrance = SkippyMotion.reduced ? 1 : SkippyMotion.spring(CGFloat((now - configured - Double(index) * 0.035) / 0.42), bounce: 0.25)
      let l = lift.indices.contains(index) ? lift[index] : 0
      let base = geometry.targetRect(for: index, in: bounds)
      let scale = (0.82 + 0.18 * entrance) * (1 + 0.06 * l)
      let rect = CGRect(x: base.midX - base.width * scale / 2, y: base.midY - base.height * scale / 2 + 4 * l - 10 * (1 - entrance),
                        width: base.width * scale, height: base.height * scale)
      let dim: CGFloat = anyLift > 0.05 && l < 0.5 ? 1 - 0.35 * anyLift : 1
      let alpha = min(1, max(0, entrance * 1.4)) * dim
      NSGraphicsContext.saveGraphicsState()
      let card = NSBezierPath(roundedRect: rect, xRadius: 16, yRadius: 16)
      if l > 0.01 {
        let glow = NSShadow()
        glow.shadowColor = hue.base.withAlphaComponent(0.65 * l)
        glow.shadowBlurRadius = 18 * l
        glow.set()
      }
      NSColor.white.withAlphaComponent((0.07 + 0.06 * l) * alpha).setFill(); card.fill()
      NSGraphicsContext.restoreGraphicsState()
      if l > 0.01 {
        NSGraphicsContext.saveGraphicsState()
        card.addClip()
        NSGradient(starting: hue.base.withAlphaComponent(0.42 * l * alpha), ending: hue.base.withAlphaComponent(0.06 * l * alpha))?
          .draw(in: rect, angle: -90)
        NSGraphicsContext.restoreGraphicsState()
      }
      card.lineWidth = 1
      (l > 0.01 ? hue.top.withAlphaComponent((0.35 + 0.5 * l) * alpha) : NSColor.white.withAlphaComponent(0.10 * alpha)).setStroke()
      card.stroke()
      // Document glyph with a folded corner, filled in the format colour.
      let docW = min(40, rect.width * 0.42) * (1 + 0.08 * l), docH = docW * 1.24
      let doc = CGRect(x: rect.midX - docW / 2, y: rect.maxY - 12 - docH, width: docW, height: docH)
      drawDocument(doc, hue: hue, badge: action.badge, alpha: alpha, stacked: action == .pngPages || action == .jpegPages)
      text(action.label, in: CGRect(x: rect.minX + 4, y: doc.minY - 22, width: rect.width - 8, height: 16),
           size: 11.5, weight: .semibold, color: NSColor.white.withAlphaComponent(alpha), align: .center)
      text(action.detail, in: CGRect(x: rect.minX + 4, y: doc.minY - 36, width: rect.width - 8, height: 13),
           size: 9, weight: .regular, color: NSColor.white.withAlphaComponent(0.6 * alpha), align: .center)
      if action == recent {
        let tag = CGRect(x: rect.maxX - 50, y: rect.maxY - 18, width: 42, height: 13)
        NSColor.white.withAlphaComponent(0.92 * alpha).setFill()
        NSBezierPath(roundedRect: tag, xRadius: 6.5, yRadius: 6.5).fill()
        text("RECENT", in: tag.offsetBy(dx: 0, dy: -0.5), size: 7.5, weight: .heavy,
             color: NSColor(calibratedHue: hue.hue, saturation: 0.8, brightness: 0.32, alpha: 1), align: .center)
      }
    }
    let hint = highlighted.map { "Release to make \(actions[$0].label) \(urls.count == 1 ? "copy" : "copies") in File Shelf" }
      ?? "Hold the file over a format and release · Release elsewhere to cancel"
    text(hint, in: CGRect(x: 16, y: 6, width: bounds.width - 32, height: 14), size: 10, weight: .medium,
         color: NSColor.white.withAlphaComponent(0.55), align: .center)
  }

  private func drawDocument(_ rect: CGRect, hue: ToolHue, badge: String, alpha: CGFloat, stacked: Bool) {
    let fold = rect.width * 0.28
    func page(_ r: CGRect) -> NSBezierPath {
      let p = NSBezierPath()
      p.move(to: CGPoint(x: r.minX + 4, y: r.minY))
      p.line(to: CGPoint(x: r.maxX - 4, y: r.minY))
      p.curve(to: CGPoint(x: r.maxX, y: r.minY + 4), controlPoint1: CGPoint(x: r.maxX - 1.5, y: r.minY), controlPoint2: CGPoint(x: r.maxX, y: r.minY + 1.5))
      p.line(to: CGPoint(x: r.maxX, y: r.maxY - fold))
      p.line(to: CGPoint(x: r.maxX - fold, y: r.maxY))
      p.line(to: CGPoint(x: r.minX + 4, y: r.maxY))
      p.curve(to: CGPoint(x: r.minX, y: r.maxY - 4), controlPoint1: CGPoint(x: r.minX + 1.5, y: r.maxY), controlPoint2: CGPoint(x: r.minX, y: r.maxY - 1.5))
      p.line(to: CGPoint(x: r.minX, y: r.minY + 4))
      p.curve(to: CGPoint(x: r.minX + 4, y: r.minY), controlPoint1: CGPoint(x: r.minX, y: r.minY + 1.5), controlPoint2: CGPoint(x: r.minX + 1.5, y: r.minY))
      p.close()
      return p
    }
    if stacked {
      let back = page(rect.offsetBy(dx: 5, dy: 4))
      hue.bottom.withAlphaComponent(0.45 * alpha).setFill(); back.fill()
    }
    let shape = page(rect)
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow(); shadow.shadowColor = NSColor.black.withAlphaComponent(0.3 * alpha)
    shadow.shadowBlurRadius = 4; shadow.shadowOffset = CGSize(width: 0, height: -2); shadow.set()
    hue.bottom.withAlphaComponent(alpha).setFill(); shape.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting: hue.top.withAlphaComponent(alpha), ending: hue.bottom.withAlphaComponent(alpha))?.draw(in: shape, angle: -90)
    let corner = NSBezierPath()
    corner.move(to: CGPoint(x: rect.maxX - fold, y: rect.maxY))
    corner.line(to: CGPoint(x: rect.maxX - fold, y: rect.maxY - fold + 3))
    corner.curve(to: CGPoint(x: rect.maxX - fold + 3, y: rect.maxY - fold), controlPoint1: CGPoint(x: rect.maxX - fold, y: rect.maxY - fold + 1),
                 controlPoint2: CGPoint(x: rect.maxX - fold + 1, y: rect.maxY - fold))
    corner.line(to: CGPoint(x: rect.maxX, y: rect.maxY - fold))
    corner.close()
    NSColor.white.withAlphaComponent(0.38 * alpha).setFill(); corner.fill()
    // A dark pill behind the format name keeps it legible on light hues.
    let pillWidth = min(rect.width - 4, CGFloat(badge.count) * 7 + 8)
    let pill = CGRect(x: rect.midX - pillWidth / 2, y: rect.minY + rect.height * 0.2, width: pillWidth, height: 14)
    NSColor(calibratedHue: hue.hue, saturation: 0.75, brightness: 0.28, alpha: 0.78 * alpha).setFill()
    NSBezierPath(roundedRect: pill, xRadius: 4, yRadius: 4).fill()
    text(badge, in: pill.offsetBy(dx: 0, dy: 0.5), size: badge.count > 3 ? 8.5 : 9.5, weight: .heavy,
         color: NSColor.white.withAlphaComponent(alpha), align: .center)
  }

  private func drawWorking(_ action: QuickConvertAction, _ detail: String) {
    let t = CGFloat(CACurrentMediaTime() - stateChanged)
    let center = CGPoint(x: spinnerRect.midX, y: spinnerRect.midY)
    let radius: CGFloat = 24
    let track = NSBezierPath(); track.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
    track.lineWidth = 4; NSColor.white.withAlphaComponent(0.12).setStroke(); track.stroke()
    let start = -t * 300
    let arc = NSBezierPath()
    arc.appendArc(withCenter: center, radius: radius, startAngle: start, endAngle: start - 110 - 40 * sin(t * 3), clockwise: true)
    arc.lineWidth = 4; arc.lineCapStyle = .round
    action.hue.top.setStroke(); arc.stroke()
    text(action.badge, in: CGRect(x: center.x - 30, y: center.y - 7, width: 60, height: 14), size: 10, weight: .heavy,
         color: .white, align: .center)
    text("Converting", in: CGRect(x: 20, y: center.y - radius - 30, width: bounds.width - 40, height: 18),
         size: 13, weight: .semibold, color: .white, align: .center)
    text(detail, in: CGRect(x: 20, y: center.y - radius - 46, width: bounds.width - 40, height: 15),
         size: 10.5, weight: .regular, color: NSColor.white.withAlphaComponent(0.62), align: .center)
  }

  private func drawResult(symbol name: String, title: String, detail: String, color: NSColor) {
    let t = SkippyMotion.reduced ? 1 : CGFloat(CACurrentMediaTime() - stateChanged)
    let pop = SkippyMotion.spring(t / 0.45, bounce: 0.35)
    let center = CGPoint(x: bounds.midX, y: bounds.midY + 14)
    // A ring bursts outward behind the badge.
    if t < 0.6 {
      let ring = NSBezierPath(); ring.appendArc(withCenter: center, radius: 26 + 30 * min(1, t / 0.6), startAngle: 0, endAngle: 360)
      ring.lineWidth = 2; color.withAlphaComponent(0.5 * (1 - min(1, t / 0.6))).setStroke(); ring.stroke()
    }
    let r = 24 * pop
    let disc = NSBezierPath(ovalIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
    color.setFill(); disc.fill()
    if name == "checkmark" {
      let draw = min(1, max(0, (t - 0.12) / 0.3))
      let path = NSBezierPath()
      let a = CGPoint(x: center.x - 10, y: center.y), b = CGPoint(x: center.x - 3, y: center.y - 7), c = CGPoint(x: center.x + 11, y: center.y + 8)
      path.move(to: a)
      if draw < 0.4 { let k = draw / 0.4; path.line(to: CGPoint(x: a.x + (b.x - a.x) * k, y: a.y + (b.y - a.y) * k)) }
      else { path.line(to: b); let k = (draw - 0.4) / 0.6; path.line(to: CGPoint(x: b.x + (c.x - b.x) * k, y: b.y + (c.y - b.y) * k)) }
      path.lineWidth = 3.4; path.lineCapStyle = .round; path.lineJoinStyle = .round
      NSColor.white.setStroke(); path.stroke()
    } else {
      symbol("exclamationmark", in: CGRect(x: center.x - 8, y: center.y - 9, width: 16, height: 18), size: 16, color: .white)
    }
    text(title, in: CGRect(x: 20, y: center.y - 54, width: bounds.width - 40, height: 18), size: 13, weight: .semibold,
         color: .white, align: .center)
    text(detail, in: CGRect(x: 20, y: center.y - 70, width: bounds.width - 40, height: 15), size: 10.5, weight: .regular,
         color: NSColor.white.withAlphaComponent(0.62), align: .center)
  }

  private func symbol(_ name: String, in rect: CGRect, size: CGFloat, color: NSColor) {
    let config = NSImage.SymbolConfiguration(pointSize: size, weight: .bold).applying(.init(paletteColors: [color]))
    NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)?.draw(in: rect)
  }

  private func text(_ string: String, in rect: CGRect, size: CGFloat, weight: NSFont.Weight, color: NSColor,
                    align: NSTextAlignment) {
    let style = NSMutableParagraphStyle(); style.alignment = align; style.lineBreakMode = .byTruncatingMiddle
    string.draw(in: rect, withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: style])
  }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender); return highlighted == nil ? [] : .copy }
  override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { update(sender); return highlighted == nil ? [] : .copy }
  override func draggingExited(_ sender: NSDraggingInfo?) { highlighted = nil }
  override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool { highlighted != nil }
  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    guard case .choosing = state, let highlighted, actions.indices.contains(highlighted) else { return false }
    onChoose?(actions[highlighted], urls)
    return true
  }
  private func update(_ sender: NSDraggingInfo) {
    guard case .choosing = state else { return }
    highlighted = DragConvertGeometry(count: actions.count).index(at: convert(sender.draggingLocation, from: nil), in: bounds)
  }
  private func feedback() {
    guard highlighted != nil else { return }
    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
  }

  override func isAccessibilityElement() -> Bool { true }
  override func accessibilityRole() -> NSAccessibility.Role? { .group }
  override func accessibilityLabel() -> String? {
    switch state {
    case .choosing: return "Convert \(urls.count == 1 ? urls[0].lastPathComponent : "\(urls.count) files"). Formats: "
      + actions.map(\.label).joined(separator: ", ")
    case .working(_, let text): return text
    case .success(let count): return "\(count) converted copies added to File Shelf"
    case .failure(let text): return text
    }
  }
}
