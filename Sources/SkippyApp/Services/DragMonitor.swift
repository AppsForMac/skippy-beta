import AppKit
import SkippyCore

@MainActor final class DragMonitor {
  static let shared = DragMonitor()
  private var dragStateHandlers: [(Bool) -> Void] = []
  var onDragState: (Bool) -> Void {
    get { { [weak self] dragging in self?.dragStateHandlers.forEach { $0(dragging) } } }
    set { dragStateHandlers.append(newValue) }
  }
  var onIncomingDrop: ((NSPoint) -> Void)?
  var onShiftFileDrag: (([URL]?, NSPoint) -> Void)?
  var isDragging: Bool { session.isDragging }
  private(set) var isSending = false
  private var convertsOwnDrag = false
  private let board = NSPasteboard(name: .drag)
  private var session = ExternalDragSession(pasteboardGeneration: 0)
  private var timer: Timer?
  private var idlePoll: Timer?
  private var monitors: [Any] = []
  private var shiftPresented = false

  func suppressNextOwnDrag(allowQuickConvert: Bool = false) {
    isSending = true
    convertsOwnDrag = allowQuickConvert
    let wasDragging = isDragging
    session.suppress()
    endShiftGesture()
    if wasDragging { onDragState(false) }
  }
  func finishOwnDrag() { isSending = false; convertsOwnDrag = false; endShiftGesture() }

  func start() {
    guard idlePoll == nil else { return }
    session = ExternalDragSession(pasteboardGeneration: board.changeCount)
    if let monitor = NSEvent.addGlobalMonitorForEvents(
      matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp], handler: { [weak self] _ in
        MainActor.assumeIsolated { self?.tick() }
      }) {
      monitors.append(monitor)
    }
    if let monitor = NSEvent.addLocalMonitorForEvents(
      matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp], handler: { [weak self] event in
        self?.tick()
        return event
      }) { monitors.append(monitor) }
    // Some apps enter their own drag loop before sending mouse events to global monitors.
    // Detect the held button independently, and let the faster drag timer take over.
    let fallback = Timer(timeInterval: 0.08, repeats: true) { [weak self] fallback in
      MainActor.assumeIsolated {
        guard let self else { fallback.invalidate(); return }
        if self.timer == nil { self.tick() }
      }
    }
    fallback.tolerance = 0.02
    RunLoop.main.add(fallback, forMode: .common)
    idlePoll = fallback
  }
  private func tick() {
    let wasDragging = isDragging
    let buttonDown = NSEvent.pressedMouseButtons & 1 != 0
    if buttonDown && timer == nil {
      let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
        MainActor.assumeIsolated { self?.tick() }
      }
      timer.tolerance = 0.008
      RunLoop.main.add(timer, forMode: .common)
      self.timer = timer
    } else if !buttonDown {
      timer?.invalidate()
      timer = nil
    }
    session.update(
      buttonDown: buttonDown,
      pasteboardGeneration: board.changeCount,
      supported: buttonDown && !wasDragging && FileDropSurface.supports(board))
    if isDragging != wasDragging { onDragState(isDragging) }
    updateShiftGesture()
    if isDragging { onIncomingDrop?(NSEvent.mouseLocation) }
  }

  private func updateShiftGesture() {
    let point = NSEvent.mouseLocation
    let shift = NSEvent.modifierFlags.contains(.shift)
    let convertibleDrag = isDragging || (isSending && convertsOwnDrag && NSEvent.pressedMouseButtons & 1 != 0)
    if convertibleDrag, shift {
      let urls = Self.fileURLs(on: board)
      guard !urls.isEmpty else { return }
      if !shiftPresented {
        shiftPresented = true
        onShiftFileDrag?(urls, point)
      }
    } else { endShiftGesture(at: point) }
  }
  private func endShiftGesture(at point: NSPoint = NSEvent.mouseLocation) {
    guard shiftPresented else { return }
    shiftPresented = false
    onShiftFileDrag?(nil, point)
  }
  static func fileURLs(on board: NSPasteboard) -> [URL] {
    let urls = FileDropSurface.fileURLs(board)
    return urls.filter { url in
      var directory: ObjCBool = false
      return url.isFileURL && FileManager.default.fileExists(atPath: url.path, isDirectory: &directory)
        && !directory.boolValue
    }.map(\.standardizedFileURL)
  }
}
