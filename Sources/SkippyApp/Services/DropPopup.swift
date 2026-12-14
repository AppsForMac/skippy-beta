import AppKit
import Combine
import SkippyCore
import SwiftUI

final class ShelfPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
}

struct CourierMoveHandle: NSViewRepresentable {
  var move: (NSEvent) -> Void
  func makeNSView(context: Context) -> HandleView { HandleView() }
  func updateNSView(_ view: HandleView, context: Context) { view.move = move }
  final class HandleView: NSView {
    var move: (NSEvent) -> Void = { _ in }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { move(event) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
  }
}

private final class CourierHostingView: NSHostingView<AnyView> {
  var pointerChanged: (() -> Void)?
  var keyHandler: ((NSEvent) -> Bool)?
  private var pointerArea: NSTrackingArea?
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let pointerArea { removeTrackingArea(pointerArea) }
    let area = NSTrackingArea(rect: .zero,
      options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect, .enabledDuringMouseDrag],
      owner: self, userInfo: nil)
    addTrackingArea(area)
    pointerArea = area
  }
  override func mouseEntered(with event: NSEvent) { pointerChanged?() }
  override func mouseExited(with event: NSEvent) { pointerChanged?() }
  override func mouseMoved(with event: NSEvent) { pointerChanged?() }
  override var acceptsFirstResponder: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func keyDown(with event: NSEvent) {
    if keyHandler?(event) != true { super.keyDown(with: event) }
  }
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    keyHandler?(event) == true || super.performKeyEquivalent(with: event)
  }
}

@MainActor final class DropPopupController: NSObject, ObservableObject, NSWindowDelegate {
  static let shared = DropPopupController()
  @Published private(set) var expanded = false
  @Published private(set) var showingFolder = false
  @Published private(set) var controlsVisible = false
  @Published private(set) var parkedInMenuBar = false
  @Published var showingBin = false
  @Published var mediaEditor = false
  @Published private(set) var toolsVisible = false
  @Published private(set) var activeModule: NotchModule = .dashboard
  @Published private(set) var visible = false
  @Published private(set) var reveal = 0
  @Published private(set) var destinations: [ShelfBox] = []
  @Published private(set) var focusedBox: UUID?
  @Published private(set) var message = "Put files down. Pick them up anywhere."
  @Published private(set) var failed = false
  @Published private(set) var statusVisible = false
  @Published private(set) var receiving = false
  @Published private(set) var incoming = false
  @Published private(set) var courierHovered = false
  @Published private(set) var intakeEvent = 0
  @Published private(set) var intakeCount = 0
  @Published private(set) var intakeBox: UUID?
  @Published private(set) var keyboardFocusedItem: UUID?
  let filePreview = CourierHoverPreview()
  private let sidePreview = CourierSidePreviewController()
  private let clipboard = CourierClipboardController()
  private let optionsPanel = CourierOptionsPanelController()
  private var filePreviewObserver: AnyCancellable?
  private weak var store: ShelfStore?
  private var panel: ShelfPanel?
  private weak var host: CourierHostingView?
  private var hideWork: DispatchWorkItem?
  private var trackedMenus: Set<ObjectIdentifier> = []
  private var confirmingAction = false
  private var selectingOnScreen = false
  var acceptsWorkspaceActions: Bool { !selectingOnScreen && !confirmingAction && !moving }
  private var selectionEndedAt: TimeInterval = 0
  private var expandWork: DispatchWorkItem?
  private var folderWork: DispatchWorkItem?
  private var observers: [NSObjectProtocol] = []
  private var eventMonitors: [Any] = []
  private var phaseObserver: AnyCancellable?
  private var boxesObserver: AnyCancellable?
  private var previewWork: DispatchWorkItem?
  private var pendingPreview: UUID?
  private var waitForPointerExit = false
  private var awaitingSummonedPointerEntry = false
  private var generation = 0
  private var moveCompletion: Timer?
  private var movingCourierFrame: CGRect?
  private var hasReceipt = false
  private var sharingPicker: NSSharingServicePicker?
  private var idleWork: DispatchWorkItem?
  private var lastActivity = ProcessInfo.processInfo.systemUptime
  private var pointerInside = false
  private var topRight: CGPoint?
  private var moving = false
  private var pendingMoveLayout = false
  private var suspendedForQuickConvert = false
  private var restoreAfterQuickConvert = false
  private var launcherDropWork: DispatchWorkItem?
  private var launcherDropAnchor: CGRect?
  private var dragDwell: (point: CGPoint, started: TimeInterval)?
  private var launcherDropReleaseMonitor: Timer?
  private var launcherDropCloseWork: DispatchWorkItem?
  private var receivedShelfFrame: CGRect?
  var isLauncherDropActive: Bool { launcherDropAnchor != nil || fileDropCompanion != nil }
  private var fileDropCompanion: NSPanel?
  private var clipboardHideWork: DispatchWorkItem?
  private var clipboardHoverActive = false
  private var clipboardPinnedOpen = false
  private var optionsPinnedOpen = false
  private var optionsHideWork: DispatchWorkItem?
  private let defaults: UserDefaults
  private let displayPositions: CourierDisplayPositions
  private let hoverDelay: TimeInterval
  private let folderHoverDelay: TimeInterval
  @Published private(set) var choosingArrow = false
  private var choosingFromLauncher = false
  @Published var arrowQuery = ""
  @Published var arrowIndex = 0
  @Published private(set) var arrowFocusRequest = 0
  private var pinnedTools: [NotchModule: DropPopupController] = [:]
  private weak var pinOwner: DropPopupController?
  private var applicationBeforeToolFocus: NSRunningApplication?
  private var isDetachedTool = false
  @Published private var detachedContentSize: CGSize?
  var keepArrowOpen: Bool { isDetachedTool }
  @Published private(set) var isArrowPreview = false
  var quiverAnchor: (() -> CGRect?)?
  var quiverDropAnchor: ((CGPoint) -> CGRect?)?
  var dragPointer: () -> (location: CGPoint, buttonDown: Bool) = {
    (NSEvent.mouseLocation, NSEvent.pressedMouseButtons & 1 != 0)
  }
  var quiverPanelPointer: ((Bool) -> Void)?
  var arrowGeometryChanged: (() -> Void)?
  private(set) var arrowSource: CGRect?
  private(set) var arrowSourcePin: String?
  @Published private(set) var calculatorScientific = false
  @Published private(set) var calculatorFocusRequest = 0
  var calculatorExpandsRight: Bool {
    guard let source = arrowSource else { return false }
    let frame = arrangement.frame
    if frame.minX >= source.maxX { return true }
    if frame.maxX <= source.minX { return false }
    return source.midX < frame.midX
  }
  @Published private var quickLaunchCommands = false
  @Published private(set) var notesSummaryVisible = false
  @Published private(set) var fileSearchFocusRequest = 0
  @Published private(set) var musicLyricsExpanded = false
  private var quiverPointerInside = false
  var presentationFrame: CGRect? { panel?.isVisible == true ? panel?.frame : nil }
  private var menuAnchor: CGRect?
  private var launcherEdge: CGRectEdge?
  private var restoredAnchor: CGPoint?
  private var placementScreen: CGRect?
  private var placementPhysicalScreen: CGRect?
  var primaryBox: ShelfBox? { store?.rankedBoxes.first }
  var idleTimeout: TimeInterval {
    get {
      let value = defaults.object(forKey: "skippy.idleTimeout") as? Double ?? 30
      return value == 0 ? 0 : (value.isFinite ? min(3600, max(5, value)) : 30)
    }
    set {
      objectWillChange.send()
      defaults.set(newValue == 0 ? 0 : (newValue.isFinite ? min(3600, max(5, newValue)) : 30), forKey: "skippy.idleTimeout")
      idleWork?.cancel(); idleWork = nil; recordActivity()
    }
  }
  var dialRadius: CGFloat { max(150, courierSize.width / 2 + 52) }
  var interfaceScale: CGFloat {
    get { isDetachedTool ? 1 : CourierLayout.boundedInterfaceScale(CGFloat(defaults.object(forKey: "skippy.interfaceScale") as? Double ?? 1)) }
    set {
      objectWillChange.send()
      defaults.set(Double(CourierLayout.boundedInterfaceScale(newValue)), forKey: "skippy.interfaceScale")
      clampAnchor(); fitContents(); recordActivity()
    }
  }
  var iconSize: CGFloat {
    get { CourierLayout.boundedIconSize(CGFloat(defaults.object(forKey: "skippy.courierIconSize") as? Double ?? Double(CourierLayout.defaultIconSize))) }
    set {
      objectWillChange.send()
      defaults.set(Double(CourierLayout.boundedIconSize(newValue)), forKey: "skippy.courierIconSize")
      clampAnchor()
      fitContents()
    }
  }
  var closeControlScale: CGFloat {
    get { CourierLayout.boundedControlScale(CGFloat(defaults.object(forKey: "skippy.closeControlScale") as? Double ?? 1)) }
    set { objectWillChange.send(); defaults.set(Double(CourierLayout.boundedControlScale(newValue)), forKey: "skippy.closeControlScale"); clampAnchor(); fitContents() }
  }
  var expandControlScale: CGFloat {
    get { CourierLayout.boundedControlScale(CGFloat(defaults.object(forKey: "skippy.expandControlScale") as? Double ?? 1)) }
    set { objectWillChange.send(); defaults.set(Double(CourierLayout.boundedControlScale(newValue)), forKey: "skippy.expandControlScale"); clampAnchor(); fitContents() }
  }
  var closeControlSize: CGFloat { max(32 / interfaceScale, CourierLayout.buttonSize(iconSize: iconSize, scale: closeControlScale)) }
  var expandControlSize: CGFloat { max(32 / interfaceScale, CourierLayout.buttonSize(iconSize: iconSize, scale: expandControlScale)) }
  var courierSize: CGSize { CGSize(width: max(iconSize + 16, closeControlSize + expandControlSize + 24), height: iconSize + max(closeControlSize, expandControlSize) + 8) }
  var physicalCourierSize: CGSize { CGSize(width: courierSize.width * interfaceScale, height: courierSize.height * interfaceScale) }
  var viewStyle: CourierViewStyle {
    get { CourierViewStyle(rawValue: defaults.string(forKey: "skippy.courierPresentationStyle") ?? "dial") ?? .dial }
    set { objectWillChange.send(); defaults.set(newValue.rawValue, forKey: "skippy.courierPresentationStyle"); fitContents() }
  }
  var side: CourierSide {
    get { CourierSide(rawValue: defaults.string(forKey: "skippy.courierSide") ?? "left") ?? .left }
    set { objectWillChange.send(); defaults.set(newValue.rawValue, forKey: "skippy.courierSide"); fitContents() }
  }
  var remembersPositionPerDisplay: Bool {
    get { defaults.object(forKey: "skippy.rememberPositionPerDisplay") as? Bool ?? true }
    set {
      objectWillChange.send()
      defaults.set(newValue, forKey: "skippy.rememberPositionPerDisplay")
      place(on: pointerScreen(), useSaved: true)
    }
  }
  init(store: ShelfStore? = nil, defaults: UserDefaults = .standard, hoverDelay: TimeInterval = 1,
       folderHoverDelay: TimeInterval = 0.04) {
    self.store = store
    self.defaults = defaults
    displayPositions = CourierDisplayPositions(defaults: defaults)
    self.hoverDelay = hoverDelay
    self.folderHoverDelay = folderHoverDelay
    destinations = []
    super.init()
    filePreviewObserver = filePreview.$item.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
      guard let self else { return }
      self.resizeKeepingAnchor()
      if self.filePreview.item == nil, self.visible { self.scheduleHide(after: 0.08) }
    }
    if let store { observe(store) }
  }
  private func observe(_ store: ShelfStore) {
    boxesObserver = store.$boxes.receive(on: RunLoop.main).sink { [weak self, weak store] _ in
      guard let self, let store else { return }
      let boxes = store.boxes
      if !DragMonitor.shared.isDragging && !self.receiving {
        self.destinations = []
      } else {
        self.destinations = self.destinations.compactMap { old in boxes.first { $0.id == old.id } }
      }
      if let focused = self.focusedBox, !boxes.contains(where: { $0.id == focused }) {
        self.focusedBox = nil
      }
    }
    phaseObserver = store.$phase.dropFirst().receive(on: RunLoop.main).sink { [weak self] phase in
      self?.recordActivity()
      guard let self, self.visible, self.focusedBox != nil else { return }
      if phase == .ready {
        self.message = "Packed. Ready for the next stop."
        self.failed = false
        self.statusVisible = true
        self.reveal += 1
      }
      if phase == .open || phase == .ready { self.scheduleHide(after: 1.2) }
      else { self.cancelHide() }
    }
  }
  /// A panel folding away is already closed as far as the workspace is concerned.
  var isVisible: Bool { panel?.isVisible == true && !dismissingPanel }
  var isClipboardVisible: Bool { clipboard.panel?.isVisible == true }
  var isOptionsVisible: Bool { optionsPanel.panel?.isVisible == true }
  var contentSize: CGSize {
    detachedContentSize ?? arrangement.frame.size
  }
  var arrangement: CourierPlacement {
    if let frame = receivedShelfFrame, activeModule == .fileShelf, !choosingArrow {
      return CourierPlacement(frame: frame, courier: .zero, pane: CGRect(origin: .zero, size: frame.size), side: .bottom)
    }
    let visibleScreen = placementScreen ?? panel?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    // The notch occupies the menu bar itself; visibleFrame starts below it.
    let screen = parkedInMenuBar ? (placementPhysicalScreen ?? panel?.screen?.frame ?? NSScreen.main?.frame ?? visibleScreen) : visibleScreen
    if let quiverAnchor {
      let launcher = quiverAnchor()
      let anchor = menuAnchor ?? launcher ?? CGRect(x: visibleScreen.midX, y: visibleScreen.maxY - 1, width: 1, height: 1)
      let bounds = NSScreen.screens.first { $0.frame.intersects(anchor) }?.visibleFrame ?? visibleScreen
      let dimensions: CGSize
      if choosingArrow || activeModule == .dashboard { dimensions = CGSize(width: 352, height: 404) }
      else if toolsVisible && activeModule == .calculator {
        dimensions = WorkspaceCalculatorLayout.size(preview: isArrowPreview, scientific: calculatorScientific)
      }
      else if toolsVisible && activeModule == .launcher {
        dimensions = quickLaunchCommands ? CGSize(width: 380, height: 322) : CGSize(width: 320, height: 161)
      }
      else if toolsVisible && activeModule == .color { dimensions = CGSize(width: 262, height: 145) }
      else if toolsVisible && activeModule == .timer { dimensions = CGSize(width: 236, height: 176) }
      else if toolsVisible && activeModule == .clipboard { dimensions = CGSize(width: 302, height: 214) }
      else if toolsVisible && activeModule == .music {
        dimensions = musicLyricsExpanded && !isArrowPreview ? CGSize(width: 320, height: 342) : CGSize(width: 278, height: 143)
      }
      else if toolsVisible && activeModule == .system { dimensions = CGSize(width: 418, height: 380) }
      else if toolsVisible && activeModule == .fileShelf { dimensions = CGSize(width: 340, height: 246) }
      else if toolsVisible && activeModule == .notes && notesSummaryVisible {
        dimensions = CGSize(width: 640, height: 340)
      }
      else if toolsVisible && activeModule == .qr { dimensions = CGSize(width: 347, height: 228) }
      else if toolsVisible && activeModule == .draw { dimensions = CGSize(width: 265, height: 133) }
      else if toolsVisible && [.convert, .compress, .extractArchive].contains(activeModule) {
        dimensions = CGSize(width: 372, height: 298)
      } else { dimensions = CGSize(width: 460, height: 340) }
      let size = CGSize(width: dimensions.width * interfaceScale, height: dimensions.height * interfaceScale)
      let companion = arrowSourcePin != nil && quiverFloating()
      let scoutCenter = launcher?.midX ?? anchor.midX
      let preferRight = anchor.midX >= scoutCenter
      let regular = QuiverSurface.panel(at: anchor, within: bounds, size: size, sideRail: quiverSideRail(),
                                        gap: quiverFloating() && launcherEdge == nil ? 3 : 12, edge: launcherEdge)
      let obstacles = launcherEdge == nil && quiverFloating() && !incoming ? quiverObstacles(false) : []
      var frame = regular
      if companion || obstacles.contains(where: { $0.insetBy(dx: -8, dy: -8).intersects(regular) }) {
        let source = companion ? anchor : (arrowSource ?? anchor)
        frame = QuiverSurface.companionPanel(at: source, within: bounds, size: size,
          preferRight: preferRight, avoiding: obstacles)
        if frame.width < size.width * 0.9 || frame.height < size.height * 0.75 {
          // Temporarily tuck only pins the larger card would cover behind More tools.
          let roomy = QuiverSurface.companionPanel(at: source, within: bounds, size: size,
            preferRight: preferRight, avoiding: quiverObstacles(true))
          let minimumHeight = min(size.height, 200 * interfaceScale)
          if roomy.width >= frame.width && roomy.height >= frame.height ||
            roomy.width > frame.width + 16 && roomy.height >= minimumHeight {
            frame = roomy
          }
        }
      }
      return CourierPlacement(frame: frame, courier: .zero, pane: CGRect(origin: .zero, size: frame.size), side: .bottom)
    }
    if parkedInMenuBar && !expanded {
      let ambientCount = NotchWidgetStore.shared.pinned.count + NotchToolStore.shared.pinnedApps.count
      let size = CGSize(width: min(screen.width - 24, CGFloat(160 + min(3, ambientCount) * 29) * interfaceScale),
        height: 36 * interfaceScale)
      let frame = CGRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height,
        width: size.width, height: size.height)
      return CourierPlacement(frame: frame, courier: CGRect(origin: .zero, size: size), pane: nil, side: .bottom)
    }
    if parkedInMenuBar && expanded {
      if toolsVisible && activeModule != .fileShelf {
        let width = activeModule == .notes && notesSummaryVisible ? min(640, screen.width)
          : min(460, max(410, screen.width * 0.24))
        let size = CGSize(width: width,
          height: min(340, screen.height * 0.4))
        let frame = CGRect(x: screen.midX - size.width / 2, y: screen.maxY - size.height,
          width: size.width, height: size.height)
        return CourierPlacement(frame: frame,
          courier: CGRect(x: frame.width / 2, y: frame.height, width: 1, height: 1),
          pane: CGRect(origin: .zero, size: size), side: .bottom)
      }
      let size: CGSize
      switch viewStyle {
      case .dial: size = CGSize(width: min(390, max(350, screen.width * 0.20)), height: 174)
      case .grid: size = CGSize(width: min(370, max(340, screen.width * 0.19)), height: 238)
      case .list: size = CGSize(width: min(310, max(286, screen.width * 0.16)), height: 278)
      }
      let width = size.width
      let height = min(size.height, screen.height * 0.4)
      let frame = CGRect(x: screen.midX - width / 2, y: screen.maxY - height, width: width, height: height)
      let local = CGRect(origin: .zero, size: frame.size)
      return CourierPlacement(frame: frame, courier: CGRect(x: frame.width / 2, y: frame.height, width: 1, height: 1),
        pane: local, side: .bottom)
    }
    let anchor = topRight ?? topCenterAnchor(in: screen)
    let size = physicalCourierSize
    let courier = menuAnchor ?? CGRect(x: anchor.x - size.width, y: anchor.y - size.height, width: size.width, height: size.height)
    let count = store?.boxes.first(where: { $0.id == focusedBox })?.items.count ?? 0
    if expanded && toolsVisible {
      let width: CGFloat = activeModule == .notes && notesSummaryVisible ? 640 : 460
      return CourierSideLayout.placement(courier: courier, screen: screen,
        pane: CGSize(width: width * interfaceScale, height: min(330 * interfaceScale, screen.height * 0.4)),
        side: side)
    }
    let rows = max(1, (count + 2) / 3)
    let fanSize = side.isVertical ? CGSize(width: count > 3 ? 500 : 340, height: count > 3 ? 330 : 260) : CourierSideLayout.fanSize(itemCount: count)
    let folderSize = viewStyle == .dial ? fanSize : CGSize(width: CourierSideLayout.folder.width,
      height: viewStyle == .grid ? min(390, 145 + CGFloat(rows) * 72) : CourierSideLayout.folder.height)
    if expanded && !showingFolder && !showingBin && !mediaEditor && !toolsVisible && !parkedInMenuBar {
      return CourierSideLayout.newOptionPlacement(courier: courier, screen: screen,
        size: CGSize(width: CourierSideLayout.choices.width * interfaceScale, height: CourierSideLayout.choices.height * interfaceScale))
    }
    if expanded && showingFolder && viewStyle == .dial && !showingBin && !mediaEditor {
      let center = CGPoint(x: courier.midX, y: courier.maxY - (max(closeControlSize, expandControlSize) + iconSize / 2) * interfaceScale)
      let query = store?.fileQuery
      let header: CGFloat = 48 + ((statusVisible || failed) ? 26 : 0) + ((store?.busy == true || receiving) ? 26 : 0)
        + ((query?.dateDescription != nil || query?.warning != nil) ? 14 : 0)
      if parkedInMenuBar {
        return CourierSideLayout.menuDialPlacement(courier: courier, screen: screen,
          count: count, scale: interfaceScale, headerHeight: header)
      }
      return CourierSideLayout.dialPlacement(courier: courier, iconCenter: center, screen: screen,
        side: parkedInMenuBar ? .bottom : side, radius: dialRadius * interfaceScale, scale: interfaceScale, count: count, headerHeight: header)
    }
    let desired = (showingBin || mediaEditor) ? CourierSideLayout.folder : (showingFolder ? folderSize : CourierSideLayout.choices)
    return CourierSideLayout.placement(courier: courier, screen: screen,
      pane: expanded ? CGSize(width: desired.width * interfaceScale, height: desired.height * interfaceScale) : nil,
      side: parkedInMenuBar ? .bottom : side)
  }
  var logicalArrangement: CourierPlacement {
    let physical = arrangement
    func unscale(_ rect: CGRect) -> CGRect {
      CGRect(x: rect.minX / interfaceScale, y: rect.minY / interfaceScale,
        width: rect.width / interfaceScale, height: rect.height / interfaceScale)
    }
    return CourierPlacement(frame: CGRect(origin: physical.frame.origin, size: unscale(physical.frame).size),
      courier: unscale(physical.courier), pane: physical.pane.map(unscale), side: physical.side)
  }
  func fitContents() { resizeKeepingAnchor() }
  var isEnabled: Bool {
    get { defaults.object(forKey: "skippy.dropPopupEnabled") as? Bool ?? true }
    set {
      objectWillChange.send()
      defaults.set(newValue, forKey: "skippy.dropPopupEnabled")
      if !newValue { closeFileDropCompanion(); closeLauncherDropPreview() }
    }
  }
  var isPersistent: Bool {
    get { quiverAnchor == nil && (defaults.object(forKey: "skippy.persistentCourier") as? Bool ?? true) }
    set {
      guard quiverAnchor == nil else { return }
      objectWillChange.send()
      defaults.set(newValue, forKey: "skippy.persistentCourier")
      if newValue { restoreResident() }
      else if !expanded { hideIsland() }
    }
  }
  var shiftConvertEnabled: Bool {
    get { defaults.object(forKey: "skippy.shiftConvertEnabled") as? Bool ?? true }
    set { objectWillChange.send(); defaults.set(newValue, forKey: "skippy.shiftConvertEnabled") }
  }
  var shiftConvertAppearance: QuickConvertAppearance {
    get { QuickConvertAppearance(rawValue: defaults.string(forKey: "skippy.shiftConvertAppearance") ?? "glass") ?? .glass }
    set {
      objectWillChange.send(); defaults.set(newValue.rawValue, forKey: "skippy.shiftConvertAppearance")
      DragConvertController.shared.appearance = newValue
    }
  }

  func install(store: ShelfStore) {
    guard self.store == nil else { return }
    if quiverAnchor == nil, defaults.object(forKey: "skippy.referenceFanEnabled") == nil {
      defaults.set(CourierViewStyle.dial.rawValue, forKey: "skippy.courierPresentationStyle")
      defaults.set(true, forKey: "skippy.referenceFanEnabled")
    }
    self.store = store
    if !defaults.bool(forKey: "skippy.topCenterPlacement.v1") {
      displayPositions.reset()
      defaults.set(true, forKey: "skippy.topCenterPlacement.v1")
    }
    DragConvertController.shared.install(store: store)
    DragConvertController.shared.appearance = shiftConvertAppearance
    DragConvertController.shared.onVisibilityChanged = { [weak self] visible in
      if visible { self?.suspendForQuickConvert() }
      else { self?.resumeAfterQuickConvert() }
    }
    observe(store)
    DragMonitor.shared.onDragState = { [weak self] dragging in
      guard let self else { return }
      if dragging {
        if self.launcherDropCloseWork != nil { self.closeFileDropCompanion() }
        return
      }
      self.quiverProximity?(nil)
      self.incoming = false
      self.destinations = []
      self.closeLauncherDropPreview()
    }
    DragMonitor.shared.onIncomingDrop = { [weak self] point in self?.updateIncomingFileDrag(at: point) }
    DragMonitor.shared.onShiftFileDrag = { urls, point in
      if let urls, SkippyQuiver.shared.acceptsWorkspaceActions,
        DropPopupController.shared.acceptsWorkspaceActions, DropPopupController.shared.shiftConvertEnabled {
        DragConvertController.shared.present(urls: urls, at: point)
      }
      else { DragConvertController.shared.dragEnded() }
    }
    let workspace = NSWorkspace.shared.notificationCenter
    observers.append(workspace.addObserver(
      forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        if let self, self.visible, !self.selectingOnScreen { self.panel?.orderFrontRegardless() }
      }
    })
    observers.append(NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated {
        guard let self, self.visible else { return }
        self.place(on: self.pointerScreen(), useSaved: false)
      }
    })
    if let monitor = NSEvent.addGlobalMonitorForEvents(
      matching: [.leftMouseDown, .rightMouseDown],
      handler: { [weak self] event in
        let timestamp = event.timestamp
        Task { @MainActor in
          guard let self, self.quiverAnchor == nil else { return }
          _ = self.dismissForOutsideClick(at: NSEvent.mouseLocation, timestamp: timestamp)
        }
      }) {
      eventMonitors.append(monitor)
    }
    if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
      // A local click belongs to Skippy (the notch, a child tool, Settings, or a native menu).
      // Do not infer that it was outside from the global cursor position: keyboard and
      // Accessibility-driven activation can legitimately click without moving the pointer.
      if let self, event.window === self.panel, self.isArrowPreview, self.activeModule != .calculator {
        self.isArrowPreview = false
        self.fitContents()
      }
      self?.recordActivity()
      return event
    }) { eventMonitors.append(monitor) }
    if let monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
      guard let self else { return event }
      if let pinned = self.pinnedTools.values.first(where: { $0.panel === event.window }),
        pinned.handleToolNavigationShortcut(event) { return nil }
      return self.handleEditorShortcut(event) ? nil : event
    }) { eventMonitors.append(monitor) }
    DragMonitor.shared.start()
    parkedInMenuBar = true
    hideIsland()
  }

  private func suspendForQuickConvert() {
    guard !suspendedForQuickConvert else { return }
    dragDwell = nil
    suspendedForQuickConvert = true
    restoreAfterQuickConvert = visible && !isArrowPreview
    launcherDropWork?.cancel(); launcherDropWork = nil; launcherDropAnchor = nil
    launcherDropReleaseMonitor?.invalidate(); launcherDropReleaseMonitor = nil
    closeFileDropCompanion()
    closeFilePreview()
    cancelHide()
    cancelExpansion()
    cancelFolderHover()
    panel?.orderOut(nil)
    visible = false
  }

  private func resumeAfterQuickConvert() {
    guard suspendedForQuickConvert else { return }
    suspendedForQuickConvert = false
    let shouldRestore = restoreAfterQuickConvert
    restoreAfterQuickConvert = false
    guard shouldRestore, store != nil, let panel else { return }
    visible = true
    fitContents()
    cancelPendingDismiss()
    panel.alphaValue = 1
    panel.orderFrontRegardless()
    recordActivity()
  }

  func restoreResident() {
    if quiverAnchor != nil { hideIsland(); return }
    parkedInMenuBar = true
    guard isPersistent, isEnabled, let store else { hideIsland(); return }
    closeFilePreview()
    cancelHide()
    ensurePanel(store: store)
    expanded = false
    showingFolder = false
    showingBin = false
    mediaEditor = false
    focusedBox = nil
    visible = true
    place(on: pointerScreen(), useSaved: false)
    cancelPendingDismiss()
    panel?.alphaValue = 1
    panel?.orderFrontRegardless()
  }
  private func hideIsland() {
    cancelHide()
    idleWork?.cancel(); idleWork = nil
    expanded = false
    visible = false
    defer { arrowGeometryChanged?() }
    guard let panel, panel.isVisible else { return }
    // Fold back toward whatever opened the panel; a reopen during the fold cancels it.
    let stamp = generation
    dismissingPanel = true
    SkippyMotion.dismiss(panel, toward: presentationSource) { [weak self, weak panel] in
      guard let self, let panel else { return }
      guard self.generation == stamp, !self.visible else { return }
      self.dismissingPanel = false
      panel.orderOut(nil)
      panel.alphaValue = 1
    }
  }
  private var presentationSource: CGRect?
  private var dismissingPanel = false
  /// Stops a fold-away in flight so a reopen is never ordered out by the old completion.
  private func cancelPendingDismiss() {
    guard dismissingPanel, let panel else { return }
    dismissingPanel = false
    generation += 1
    panel.contentView?.layer?.removeAnimation(forKey: "skippy.dismiss")
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0
      panel.animator().alphaValue = 1
    }
  }
  func togglePopup() {
    expanded && isVisible ? dismiss() : summon()
  }
  func toggleDashboard() {
    if focusPinnedTool(.dashboard) { return }
    if visible, expanded, toolsVisible, activeModule == .dashboard { dismiss() }
    else { showModule(.dashboard); focusForKeyboard() }
  }
  func tapCourier() {
    recordActivity()
    cancelFolderHover()
    cancelExpansion()
    controlsVisible.toggle()
    waitForPointerExit = true
    cancelHide()
  }
  func openMainApp() {
    guard !moving, !receiving, store?.busy != true else { return }
    dismiss()
    AppController.shared.openPreferences()
  }
  func openPrimaryFiles() {
    showModule(.fileShelf)
  }
  func showModule(_ module: NotchModule) {
    guard store != nil else { return }
    if isDetachedTool {
      if module != activeModule { Self.shared.openArrow(module, at: nil) }
      return
    }
    recordActivity()
    closeFilePreview()
    if !visible {
      menuAnchor = quiverAnchor?()
      arrowSource = menuAnchor
      arrowSourcePin = nil
      parkedInMenuBar = true
      show(expand: true)
    }
    if module != .fileShelf { receivedShelfFrame = nil }
    if activeModule != module { quickLaunchCommands = false; musicLyricsExpanded = false; fileSearchFocusRequest = 0 }
    activeModule = module
    panel?.title = "Skippy · " + module.title
    choosingArrow = module == .dashboard && quiverAnchor != nil
    if choosingArrow { choosingFromLauncher = true; arrowFocusRequest += 1 }
    toolsVisible = true
    showingFolder = false
    showingBin = false
    mediaEditor = false
    focusedBox = module == .fileShelf ? primaryBox?.id : nil
    expand()
    fitContents()
  }
  func beginPrimaryDrop() -> FileDropHandler? {
    beginDrop(into: primaryBox?.id, openFiles: showingFolder)
  }
  func showChoices() {
    if parkedInMenuBar || quiverAnchor != nil { showModule(.dashboard); return }
    closeFilePreview()
    focusedBox = nil
    showingFolder = false
    toolsVisible = false
    expand()
    fitContents()
  }
  func presentMediaEditor(itemID: UUID? = nil) {
    guard let store, !store.busy, !receiving else { return }
    if !visible { summon() }
    if let itemID { store.selectedItems = [itemID] }
    if let selected = store.selectedBox { select(selected) }
    if let itemID { store.selectedItems = [itemID] }
    toolsVisible = false
    mediaEditor = true
    fitContents()
  }
  func parkInMenuBar() {
    guard !moving, !receiving, store?.busy != true, store?.phase != .receiving else { return }
    closeFilePreview()
    cancelFolderHover()
    courierHovered = false
    parkedInMenuBar = true
    dismiss()
    if !isPersistent { hideIsland() }
    idleWork?.cancel(); idleWork = nil
  }
  func toggleMenuBar() {
    togglePopup()
  }
  func menuHover(_ inside: Bool, anchor: CGRect, dragging: Bool = false) {
    guard parkedInMenuBar else { return }
    if inside {
      if dragging { showForDrag() }
      else if !visible || !expanded { summon() }
    } else if !pointerInside {
      scheduleHide(after: 0.35)
    }
  }
  func returnFromMenuBar() {
    summon()
  }
  func summon() {
    guard acceptsWorkspaceActions, !receiving, store != nil, store?.busy != true else { return }
    if focusPinnedTool(.dashboard) { return }
    choosingArrow = false; isArrowPreview = false
    menuAnchor = quiverAnchor?()
    arrowSource = menuAnchor
    arrowSourcePin = nil
    parkedInMenuBar = true
    waitForPointerExit = false
    show(expand: true)
    activeModule = .dashboard
    panel?.title = "Skippy · " + activeModule.title
    if quiverAnchor != nil {
      choosingArrow = true
      choosingFromLauncher = true
      arrowFocusRequest += 1
    }
    toolsVisible = true
    showingFolder = false
    showingBin = false
    mediaEditor = false
    focusedBox = primaryBox?.id
    fitContents()
    animateNotchIn()
    awaitingSummonedPointerEntry = panel?.frame.contains(NSEvent.mouseLocation) != true
    panel?.makeKey()
    if !choosingArrow, let host { panel?.makeFirstResponder(host) }
  }
  var quiverFloating: () -> Bool = { false }
  var quiverSideRail: () -> Bool = { false }
  var quiverObstacles: (_ essentialOnly: Bool) -> [CGRect] = { _ in [] }
  var visibleToolFrame: CGRect? {
    guard isVisible, expanded, toolsVisible, quiverAnchor != nil else { return nil }
    return arrangement.frame
  }

  func toggleLauncherTool(_ module: NotchModule, at anchor: CGRect?, source: CGRect?, pin: String?) {
    if isVisible && activeModule == module && toolsVisible && !isArrowPreview && !choosingArrow {
      dismissFromLauncher()
      return
    }
    openArrow(module, at: anchor, source: source, pin: pin)
  }

  func toggleSystemToolDrawer(at anchor: CGRect, edge: CGRectEdge) {
    if isVisible, choosingArrow, launcherEdge == edge,
      let previous = menuAnchor, NSScreen.screens.contains(where: {
        $0.frame.intersects(previous) && $0.frame.intersects(anchor)
      }) {
      dismissFromLauncher()
      return
    }
    openArrow(.dashboard, at: anchor, source: anchor, edge: edge)
  }

  func openArrow(_ module: NotchModule, at anchor: CGRect?, source: CGRect? = nil, pin: String? = nil,
                 edge: CGRectEdge? = nil) {
    guard acceptsWorkspaceActions, !receiving, store != nil, store?.busy != true else { return }
    if isDetachedTool {
      if module == activeModule { focusForKeyboard() }
      else { pinOwner?.openArrow(module, at: anchor, source: source, pin: pin, edge: edge) }
      return
    }
    if focusPinnedTool(module) { return }
    if visible && expanded && activeModule == module && toolsVisible && !isArrowPreview && !choosingArrow
      && edge == nil && (pin == nil || pin == arrowSourcePin) {
      focusForKeyboard()
      return
    }
    let preserveAnchor = visible && toolsVisible && module == activeModule && anchor == nil
    presentArrow(module, at: preserveAnchor ? menuAnchor : anchor, source: preserveAnchor ? arrowSource : source,
                 pin: preserveAnchor ? arrowSourcePin : pin, preview: false, edge: preserveAnchor ? launcherEdge : edge)
    focusForKeyboard()
  }

  @discardableResult private func focusPinnedTool(_ module: NotchModule) -> Bool {
    guard let pinned = pinnedTools[module] else { return false }
    if visible { dismiss() }
    pinned.focusForKeyboard()
    return true
  }

  func previewArrow(_ module: NotchModule, at anchor: CGRect, source: CGRect? = nil, pin: String? = nil) {
    guard pinnedTools[module] == nil, !isLauncherDropActive, !isVisible || !expanded || isArrowPreview else { return }
    presentArrow(module, at: anchor, source: source, pin: pin, preview: true)
  }

  private func presentArrow(_ module: NotchModule, at anchor: CGRect?, source: CGRect?, pin: String?, preview: Bool,
                            receivedFrame: CGRect? = nil, edge: CGRectEdge? = nil) {
    guard acceptsWorkspaceActions, !receiving, store != nil, store?.busy != true else { return }
    let wasVisible = visible
    let promotingCalculator = module == .calculator && wasVisible && activeModule == module && isArrowPreview && !preview
    let switchingTools = wasVisible && expanded && toolsVisible && activeModule != module && !preview
    let oldFrame = panel?.frame
    let oldAnchor = menuAnchor
    receivedShelfFrame = receivedFrame
    menuAnchor = anchor ?? quiverAnchor?()
    launcherEdge = edge
    arrowSource = source ?? anchor ?? quiverAnchor?()
    arrowSourcePin = pin
    parkedInMenuBar = true
    isArrowPreview = preview
    if !wasVisible { show(expand: true) }
    showModule(module)
    isArrowPreview = preview
    if promotingCalculator, let oldFrame { animateCalculator(from: oldFrame) }
    else if switchingTools, oldAnchor == menuAnchor, let oldFrame, let frame = panel?.frame, oldFrame.intersects(frame) {
      animateArrowResize(from: oldFrame)
    }
    if panel != nil { presentationSource = arrowSource ?? menuAnchor }
    if !wasVisible || dismissingPanel, let panel {
      // Bloom out of the cell, pin or Scout that opened it.
      dismissingPanel = false
      SkippyMotion.present(panel, from: arrowSource ?? menuAnchor, scale: preview ? 0.9 : 0.84)
    }
    arrowGeometryChanged?()
  }

  func setQuickLaunchCommands(_ shown: Bool) {
    quickLaunchCommands = shown
    if let frame = panel?.frame { animateArrowResize(from: frame) }
  }

  func setNotesSummaryVisible(_ shown: Bool) {
    guard activeModule == .notes, notesSummaryVisible != shown else { return }
    notesSummaryVisible = shown
    fitContents()
    arrowGeometryChanged?()
  }

  func toggleMusicLyrics() {
    guard activeModule == .music, !isArrowPreview else { return }
    musicLyricsExpanded.toggle()
    if let frame = panel?.frame { animateArrowResize(from: frame) }
  }

  func toggleCalculatorMode() {
    guard let frame = panel?.frame else { return }
    calculatorScientific.toggle()
    animateArrowResize(from: frame)
    recordActivity()
  }

  private func animateCalculator(from before: CGRect) {
    guard let panel, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
    let target = panel.frame
    let dx = min(5, max(-5, before.midX - target.midX))
    let dy = min(5, max(-5, before.midY - target.midY))
    panel.setFrameOrigin(CGPoint(x: target.minX + dx, y: target.minY + dy))
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.16
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      panel.animator().setFrameOrigin(target.origin)
    }
  }

  private func animateArrowResize(from before: CGRect) {
    guard !isDetachedTool, let panel else { return }
    let target = arrangement.frame
    guard before != target, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
      fitContents()
      return
    }
    panel.setFrame(before, display: false)
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.20
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      panel.animator().setFrame(target, display: true)
    }
  }

  func movePinAnchor(_ id: String, to frame: CGRect) {
    guard arrowSourcePin == id, visible, arrowSource != frame else { return }
    menuAnchor = frame
    arrowSource = frame
    fitContents()
  }

  func toggleArrowRetention(draft: ToolPanelDraft = .init()) {
    if isDetachedTool { dismiss(); return }
    guard let store, let panel, toolsVisible, !receiving, !selectingOnScreen else { return }
    let module = choosingArrow ? .dashboard : activeModule
    if focusPinnedTool(module) { return }

    let detached = DropPopupController(store: store, defaults: defaults)
    detached.isDetachedTool = true
    detached.pinOwner = self
    detached.activeModule = module
    detached.toolsVisible = true
    detached.expanded = true
    detached.visible = true
    detached.calculatorScientific = calculatorScientific
    detached.musicLyricsExpanded = musicLyricsExpanded
    detached.quickLaunchCommands = quickLaunchCommands
    detached.notesSummaryVisible = module == .notes && notesSummaryVisible
    detached.focusedBox = focusedBox
    if module == .dashboard {
      detached.arrowQuery = arrowQuery
      detached.arrowIndex = arrowIndex
    }

    let initialFrame = panel.frame
    // The tool already draws its own header. A titled frame can mask that header
    // even with a transparent title bar and full-size content.
    let window = ShelfPanel(contentRect: initialFrame, styleMask: [.borderless, .resizable, .nonactivatingPanel],
      backing: .buffered, defer: false)
    window.title = "Skippy · " + module.title
    window.backgroundColor = .clear
    window.isOpaque = false
    window.hasShadow = true
    window.isFloatingPanel = true
    window.becomesKeyOnlyIfNeeded = true
    window.level = NSWindow.Level(rawValue: NSWindow.Level.skippyLauncher.rawValue + 1)
    window.hidesOnDeactivate = false
    window.isReleasedWhenClosed = false
    window.isRestorable = false
    window.acceptsMouseMovedEvents = true
    window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
    let minimumWidth: CGFloat = switch module {
    case .dashboard: 320
    case .screenshot: 280
    default: 220
    }
    window.contentMinSize = CGSize(width: minimumWidth, height: 140)
    window.delegate = detached
    let host = CourierHostingView(rootView: AnyView(
      DetachedToolView(shelf: detached, draft: draft).environmentObject(store)))
    host.safeAreaRegions = []
    host.sizingOptions = []
    host.keyHandler = { [weak detached] event in
      guard let detached, let panel = detached.panel, panel.isKeyWindow, event.window === panel else { return false }
      let plainEscape = event.keyCode == 53 && event.modifierFlags.intersection([.command, .option, .shift, .control]).isEmpty
      let closeWindow = event.charactersIgnoringModifiers == "w" && event.modifierFlags.intersection([.command, .option, .shift, .control]) == .command
      if plainEscape || closeWindow || CourierShortcutStore.shared.command(for: event) == .close {
        detached.dismiss()
        return true
      }
      return detached.activeModule == .calculator &&
        detached.handleCalculatorInput(event, editing: panel.firstResponder is NSTextView)
    }
    let content = NSView(frame: CGRect(origin: .zero, size: initialFrame.size))
    host.frame = content.bounds
    host.autoresizingMask = [.width, .height]
    content.addSubview(host)
    let resize = PinnedToolResizeView(frame: content.bounds)
    resize.autoresizingMask = [.width, .height]
    content.addSubview(resize, positioned: .above, relativeTo: host)
    window.contentView = content
    detached.panel = window
    detached.host = host
    let bounds = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? initialFrame
    let frame = window.frame
    window.setFrameOrigin(CGPoint(
      x: min(max(initialFrame.minX, bounds.minX), max(bounds.minX, bounds.maxX - frame.width)),
      y: min(max(initialFrame.minY, bounds.minY), max(bounds.minY, bounds.maxY - frame.height))))
    detached.detachedContentSize = window.contentView?.bounds.size
    pinnedTools[module] = detached
    let returnFocusTo = panel.isKeyWindow ? applicationBeforeToolFocus : nil
    dismissContents()
    window.orderFrontRegardless()
    if NSApp.isActive, let returnFocusTo, !returnFocusTo.isTerminated {
      NSApp.yieldActivation(to: returnFocusTo)
      returnFocusTo.activate(options: [])
    }
  }

  func moveTool(with event: NSEvent, draft: ToolPanelDraft) {
    guard let panel else { return }
    if isDetachedTool {
      panel.performDrag(with: event)
      return
    }
    let module = choosingArrow ? .dashboard : activeModule
    let press = panel.convertPoint(toScreen: event.locationInWindow)
    toggleArrowRetention(draft: draft)
    guard let detached = pinnedTools[module]?.panel else { return }
    let origin = detached.frame.origin
    // AppKit's drag event remains owned by the original panel after detaching.
    // Follow the held pointer until it releases, as Scout does when changing placement.
    let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak detached] timer in
      MainActor.assumeIsolated {
        guard let detached, detached.isVisible else { timer.invalidate(); return }
        let point = NSEvent.mouseLocation
        detached.setFrameOrigin(CGPoint(x: origin.x + point.x - press.x, y: origin.y + point.y - press.y))
        if NSEvent.pressedMouseButtons & 1 == 0 { timer.invalidate() }
      }
    }
    RunLoop.main.add(timer, forMode: .common)
  }

  func windowDidResize(_ notification: Notification) {
    guard isDetachedTool, let panel else { return }
    detachedContentSize = panel.contentView?.bounds.size
  }

  func windowWillClose(_ notification: Notification) {
    guard isDetachedTool, let panel else { return }
    visible = false
    generation += 1
    closeFilePreview()
    hideClipboard()
    hideOptions()
    cancelHide()
    panel.contentView = nil
    self.panel = nil
    if let pinOwner, pinOwner.pinnedTools[activeModule] === self {
      if activeModule == .dashboard {
        pinOwner.arrowQuery = arrowQuery
        pinOwner.arrowIndex = arrowIndex
      }
      pinOwner.pinnedTools.removeValue(forKey: activeModule)
    }
  }

  static func beginToolScreenSelection() -> @MainActor () -> Void {
    let restorePinned = shared.pinnedTools.values.map { $0.beginScreenSelection() }
    let restoreLauncher = shared.beginScreenSelection()
    return {
      for restore in restorePinned { restore() }
      restoreLauncher()
    }
  }

  func dismissArrowPreview() {
    if isArrowPreview { dismiss() }
  }

  func chooseArrow(fromLauncher: Bool = false) {
    if isDetachedTool {
      if activeModule == .dashboard { focusForKeyboard() }
      else { pinOwner?.chooseArrow(fromLauncher: true) }
      return
    }
    if focusPinnedTool(.dashboard) { return }
    choosingFromLauncher = fromLauncher
    isArrowPreview = false
    if !toolsVisible { showModule(.dashboard) }
    if let host { panel?.makeFirstResponder(host) }
    choosingArrow = true
    focusForKeyboard()
    fitContents()
    arrowGeometryChanged?()
  }
  func cancelChoosingArrow() {
    if choosingFromLauncher || activeModule == .dashboard { dismiss(); return }
    if let host { panel?.makeFirstResponder(host) }
    choosingArrow = false
    fitContents()
    focusForKeyboard()
  }
  func focusForKeyboard() {
    guard let panel else { return }
    if !isDetachedTool {
      if let frontmost = NSWorkspace.shared.frontmostApplication,
        frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier {
        applicationBeforeToolFocus = frontmost
      }
      NSApp.activate(ignoringOtherApps: true)
    }
    panel.makeKeyAndOrderFront(nil)
    if choosingArrow || activeModule == .dashboard { arrowFocusRequest += 1 }
    else {
      if activeModule == .calculator && toolsVisible { calculatorFocusRequest += 1 }
      else if let host { panel.makeFirstResponder(host) }
    }
    recordActivity()
  }
  /// Lets Scout react while a file is carried toward it (nil when the drag ends).
  var quiverProximity: ((CGPoint?) -> Void)?
  func updateIncomingFileDrag(at point: CGPoint) {
    let available = canPreviewIncomingFiles
    quiverProximity?(available ? point : nil)
    guard available, fileDropCompanion == nil, dragPointer().buttonDown else {
      dragDwell = nil
      return
    }
    if let anchor = quiverDropAnchor?(point) {
      dragDwell = nil
      launcherDragHover(true, at: anchor)
      return
    }
    if let pending = launcherDropAnchor { launcherDragHover(false, at: pending) }
    let openShelf = activeModule == .fileShelf ? visibleToolFrame : nil
    let pinnedShelf = pinnedTools[.fileShelf]
    let pinnedFrame = pinnedShelf?.isVisible == true ? pinnedShelf?.panel?.frame : nil
    if [openShelf, pinnedFrame].compactMap({ $0 }).contains(where: { $0.contains(point) }) {
      dragDwell = nil
      return
    }
    // A deliberate pause during a supported drag opens the shelf near the pointer.
    // Allow a little hand motion without restarting the dwell.
    let now = ProcessInfo.processInfo.systemUptime
    guard let dwell = dragDwell, hypot(point.x - dwell.point.x, point.y - dwell.point.y) <= 14 else {
      dragDwell = (point, now)
      return
    }
    guard now - dwell.started >= 0.42 else { return }
    dragDwell = nil
    let anchor = CGRect(x: point.x - 10, y: point.y - 10, width: 20, height: 20)
    revealLauncherDrop(at: anchor, nearPointer: true)
  }

  func launcherDragHover(_ inside: Bool, at anchor: CGRect, native: Bool = false) {
    guard inside else {
      if let pending = launcherDropAnchor, pending == anchor {
        launcherDropAnchor = nil
        launcherDropWork?.cancel(); launcherDropWork = nil
      }
      // Keep the revealed destination available while crossing the gap from Scout.
      if !dragPointer().buttonDown {
        closeLauncherDropPreview()
      }
      return
    }
    guard canPreviewIncomingFiles, fileDropCompanion == nil,
      !(isVisible && !isArrowPreview && activeModule == .fileShelf),
      native || launcherDropAnchor != anchor else { return }
    launcherDropWork?.cancel()
    launcherDropAnchor = anchor
    if native {
      launcherDropWork = nil
      revealLauncherDrop(at: anchor)
      return
    }
    let work = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.launcherDropWork = nil
      guard self.launcherDropAnchor == anchor else { return }
      let pointer = self.dragPointer()
      guard self.canPreviewIncomingFiles, pointer.buttonDown, self.quiverDropAnchor?(pointer.location) == anchor
        else { self.launcherDropAnchor = nil; return }
      self.revealLauncherDrop(at: anchor)
    }
    launcherDropWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: work)
  }

  private func revealLauncherDrop(at anchor: CGRect, nearPointer: Bool = false) {
    defer { launcherDropAnchor = nil; arrowGeometryChanged?() }
    dismissArrowPreview()
    showFileDropCompanion(at: anchor, nearPointer: nearPointer)
    if fileDropCompanion != nil { watchLauncherDropRelease() }
  }

  private func watchLauncherDropRelease() {
    guard launcherDropReleaseMonitor == nil else { return }
    let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
      MainActor.assumeIsolated {
        guard let self else { timer.invalidate(); return }
        if !self.dragPointer().buttonDown {
          self.closeLauncherDropPreview()
        }
      }
    }
    launcherDropReleaseMonitor = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  private var canPreviewIncomingFiles: Bool {
    isEnabled && !suspendedForQuickConvert && acceptsWorkspaceActions && !receiving &&
      store?.busy == false && store?.needsLibraryRecovery == false && store != nil &&
      SkippyQuiver.shared.acceptsWorkspaceActions && NSApp.modalWindow == nil && !DragMonitor.shared.isSending
  }

  // The temporary drop target never opens or replaces a tool until a drop is accepted.
  private func showFileDropCompanion(at anchor: CGRect, nearPointer: Bool) {
    guard fileDropCompanion == nil, let store,
      let bounds = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: anchor.midX, y: anchor.midY)) })?.visibleFrame
        ?? NSScreen.screens.first(where: { $0.frame.intersects(anchor) })?.visibleFrame else { return }
    let size = CGSize(width: 340, height: 246)
    let openWindows = pinnedTools.values.compactMap { $0.isVisible ? $0.panel?.frame : nil }
    let obstacles = [visibleToolFrame].compactMap { $0 } + quiverObstacles(true) + openWindows
    let preferred = QuiverSurface.panel(at: anchor, within: bounds, size: size,
      sideRail: !nearPointer && quiverSideRail(), gap: 8)
    let usablePreferred = preferred.width >= 280 && preferred.height >= 180
      && !obstacles.contains { $0.intersects(preferred) }
    let frame = usablePreferred ? preferred : QuiverSurface.companionPanel(at: anchor, within: bounds, size: size,
      avoiding: obstacles)
    guard frame.width >= 240, frame.height >= 155, !frame.intersects(anchor),
      !obstacles.contains(where: { $0.intersects(frame) }) else { return }
    let target = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    target.title = "Skippy · File Shelf drop target"
    target.isReleasedWhenClosed = false
    target.hidesOnDeactivate = false
    target.backgroundColor = .clear
    target.isOpaque = false
    target.hasShadow = true
    target.level = .skippyTool
    target.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
    let host = NSHostingView(rootView: UniversalInterface {
      FileShelfDragPreview(shelf: self, store: store, beginDrop: { [weak self] in
        self?.beginLauncherDrop(at: anchor)
      })
    }.environmentObject(store))
    host.sizingOptions = []
    target.contentView = host
    fileDropCompanion = target
    target.orderFrontRegardless()
    SkippyMotion.present(target, from: anchor, scale: 0.92)
  }

  private func closeFileDropCompanion() {
    launcherDropCloseWork?.cancel()
    launcherDropCloseWork = nil
    fileDropCompanion?.orderOut(nil)
    fileDropCompanion = nil
  }

  func dragHoverFileShelf(_ inside: Bool) {
    dragHoverChanged(inside)
    if inside { launcherDropWork?.cancel(); launcherDropWork = nil; launcherDropAnchor = nil }
    else if !DragMonitor.shared.isDragging { closeLauncherDropPreview() }
  }

  func beginLauncherDrop(at anchor: CGRect) -> FileDropHandler? {
    guard canPreviewIncomingFiles else { return nil }
    let target = fileDropCompanion
    let destination: DropPopupController
    if let pinned = pinnedTools[.fileShelf], pinned.isVisible {
      destination = pinned
    } else {
      if target != nil || !isVisible || isArrowPreview || activeModule != .fileShelf {
        presentArrow(.fileShelf, at: anchor, source: anchor, pin: nil, preview: false, receivedFrame: target?.frame)
      }
      destination = self
    }
    guard let handler = destination.beginPrimaryDrop() else { return nil }
    if let target {
      DispatchQueue.main.async { [weak self] in
        guard let self, self.fileDropCompanion === target else { return }
        self.closeFileDropCompanion()
        self.arrowGeometryChanged?()
      }
    }
    return handler
  }

  private func closeLauncherDropPreview() {
    dragDwell = nil
    launcherDropReleaseMonitor?.invalidate(); launcherDropReleaseMonitor = nil
    launcherDropAnchor = nil
    launcherDropWork?.cancel(); launcherDropWork = nil
    guard let target = fileDropCompanion, launcherDropCloseWork == nil else { return }
    // AppKit can deliver the drop after the mouse-up monitor reports the drag ended.
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.fileDropCompanion === target else { return }
      self.closeFileDropCompanion()
      self.arrowGeometryChanged?()
    }
    launcherDropCloseWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: work)
  }
  func showForDrag() {
    guard isEnabled else { return }
    if isVisible && (receiving || store?.busy == true) { return }
    // A panel that is folding away counts as closed: reopen it properly.
    if isVisible && !dismissingPanel {
      if !expanded { showModule(.fileShelf); animateNotchIn(); return }
      cancelHide()
      followDisplay(NSEvent.mouseLocation)
      panel?.orderFrontRegardless()
    } else {
      parkedInMenuBar = true
      menuAnchor = quiverAnchor?()
      show(expand: true)
      openPrimaryFiles()
      animateNotchIn()
    }
  }
  private func animateNotchIn() {
    guard let panel else { return }
    let target = arrangement.frame
    panel.setFrame(target, display: false)
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
      panel.alphaValue = 1; panel.orderFrontRegardless(); return
    }
    if quiverAnchor == nil { panel.setFrame(target.offsetBy(dx: 0, dy: 14), display: false) }
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0.14
      context.timingFunction = CAMediaTimingFunction(name: .easeOut)
      panel.animator().setFrame(target, display: true)
      panel.animator().alphaValue = 1
    }
  }
  private func show(expand: Bool) {
    guard !moving, let store else { return }
    closeFilePreview()
    if receiving || store.busy || store.phase == .receiving {
      self.expand()
      panel?.orderFrontRegardless()
      return
    }
    cancelHide()
    cancelPreview()
    ensurePanel(store: store)
    cancelPendingDismiss()
    generation += 1
    intakeCount = 0
    intakeBox = nil
    hasReceipt = false
    controlsVisible = false
    focusedBox = nil
    showingFolder = false
    showingBin = false
    mediaEditor = false
    toolsVisible = false
    activeModule = .dashboard
    failed = false
    statusVisible = false
    message = "Put files down. Pick them up anywhere."
    destinations = []
    expanded = expand
    visible = true
    waitForPointerExit = false
    courierHovered = false
    reveal += 1
    pointerInside = false
    place(on: pointerScreen(), useSaved: true)
    panel?.alphaValue = 1
    panel?.orderFrontRegardless()
    pointerInside = panel?.frame.contains(NSEvent.mouseLocation) == true
    recordActivity()
  }

  func expand() {
    guard !moving else { return }
    cancelExpansion()
    cancelHide()
    guard !expanded else { return }
    expanded = true
    reveal += 1
    resizeKeepingAnchor()
  }
  func hoverChanged(_ inside: Bool) {
    guard !moving else { return }
    if inside {
      awaitingSummonedPointerEntry = false
      recordActivity()
      pointerInside = true
      cancelHide()
      guard !waitForPointerExit, (!expanded || showingFolder), expandWork == nil, incoming || DragMonitor.shared.isDragging else { return }
      let work = DispatchWorkItem { [weak self] in
        guard let self, self.pointerInside, !self.waitForPointerExit else { return }
        self.showChoices()
      }
      expandWork = work
      DispatchQueue.main.asyncAfter(deadline: .now() + hoverDelay, execute: work)
    } else {
      guard !awaitingSummonedPointerEntry else { return }
      guard panel?.frame.contains(NSEvent.mouseLocation) != true else { return }
      pointerInside = false
      courierHovered = false
      cancelFolderHover()
      waitForPointerExit = false
      cancelExpansion()
      cancelPreview()
      scheduleHide(after: 0.35)
    }
  }
  func dragHoverChanged(_ inside: Bool) {
    incoming = inside
    cancelFolderHover()
    hoverChanged(inside)
  }
  func courierHoverChanged(_ inside: Bool) {
    guard !moving else { return }
    let entered = inside && !courierHovered
    courierHovered = inside
    hoverChanged(inside)
    if !inside { cancelFolderHover(); return }
    if parkedInMenuBar, entered, !incoming, !DragMonitor.shared.isDragging,
      !receiving, store?.busy == false {
      showModule(.dashboard)
      return
    }
    guard entered, !controlsVisible, !showingFolder, !showingBin, !mediaEditor, !receiving,
      store?.busy == false, !incoming, !DragMonitor.shared.isDragging, let primaryID = primaryBox?.id else { return }
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.courierHovered, !self.waitForPointerExit, !self.moving,
        !self.receiving, self.store?.busy == false, !self.incoming, !DragMonitor.shared.isDragging,
        !self.showingFolder, !self.showingBin, !self.mediaEditor,
        self.primaryBox?.id == primaryID else { return }
      self.select(primaryID)
    }
    folderWork = work
    if folderHoverDelay <= 0 { work.perform() }
    else { DispatchQueue.main.asyncAfter(deadline: .now() + folderHoverDelay, execute: work) }
  }
  private func cancelFolderHover() { folderWork?.cancel(); folderWork = nil }
  private func trackPointer() {
    guard let panel, visible, !moving else { return }
    let inside = panel.frame.contains(NSEvent.mouseLocation)
    if quiverPointerInside != inside {
      quiverPointerInside = inside
      quiverPanelPointer?(inside)
    }
    if waitForPointerExit {
      if !inside { waitForPointerExit = false }
      pointerInside = inside
      return
    }
    if inside {
      hoverChanged(true)
    } else {
      hoverChanged(false)
    }
    pointerInside = inside
  }
  private func cancelExpansion() { expandWork?.cancel(); expandWork = nil }
  private func followDisplay(_ point: NSPoint) {
    guard visible, !pointerInside, !receiving, !hasReceipt, let screen = NSScreen.screens.first(where: {
      $0.frame.contains(point)
    }), screen != panel?.screen else { return }
    place(on: screen, useSaved: true)
    panel?.orderFrontRegardless()
  }

  func beginDrop(into destination: UUID?, openFiles: Bool = true) -> FileDropHandler? {
    guard let store, !store.busy, !receiving, !store.needsLibraryRecovery else { return nil }
    closeFilePreview()
    cancelPreview()
    cancelFolderHover()
    guard let boxID = store.shelfDestination(destination) else { return nil }
    focusedBox = boxID
    showingFolder = openFiles
    hasReceipt = true
    failed = false
    expand()
    resizeKeepingAnchor()
    var errors: [String] = []
    return FileDropHandler(
      receive: { [weak self, weak store] urls in
        guard let self, let store else { return }
        let before = store.boxes.first(where: { $0.id == boxID })?.items.count ?? 0
        store.error = nil
        store.ingest(urls, into: boxID)
        let after = store.boxes.first(where: { $0.id == boxID })?.items.count ?? before
        if let error = store.error { errors.append(error) }
        store.error = nil
        self.finishIntake(added: after - before, error: errors.isEmpty ? nil : errors.joined(separator: "\n"))
      },
      receiveText: { [weak self, weak store] text in
        guard let self, let store else { return }
        store.error = nil
        store.ingestText(text, into: boxID)
        if let error = store.error { errors.append(error) }
        store.error = nil
        self.finishIntake(added: 1, error: errors.isEmpty ? nil : errors.joined(separator: "\n"))
      },
      receiving: { [weak self, weak store] started in
        self?.receiving = started
        if started {
          self?.cancelHide()
          self?.showingFolder = true
          self?.fitContents()
          self?.message = "Receiving your pieces…"
          store?.beginReceiving()
        } else {
          store?.endReceiving()
          if self?.message == "Receiving your pieces…" {
            self?.message = "Received. Pick up your pieces, or pack them together."
          }
          self?.scheduleHide(after: 1.2)
        }
      },
      failure: { [weak self] error in
        errors.append(error)
        self?.finishIntake(added: 0, error: errors.joined(separator: "\n"))
      })
  }
  private func finishIntake(added: Int, error: String?) {
    if added > 0 {
      intakeCount = min(3, added)
      intakeBox = focusedBox
      intakeEvent += 1
    }
    failed = error != nil
    if error != nil { showingFolder = true; fitContents() }
    statusVisible = true
    message = error ?? (added == 0 ? "Already tucked safely in this collection." : "Tucked in. Keep going, or pack it up.")
    reveal += 1
    if added > 0 { Toaster.shared.tip("drag-name", "Drag the collection name to pack a ZIP and send it anywhere.") }
    scheduleHide(after: 1.2)
  }
  func select(_ boxID: UUID) {
    closeFilePreview()
    cancelPreview()
    cancelFolderHover()
    guard let store, !store.busy, !receiving, store.phase != .receiving,
      store.boxes.contains(where: { $0.id == boxID }) else { return }
    if store.selectedBox != boxID { store.selectBox(boxID) }
    store.selectedItems = []
    keyboardFocusedItem = nil
    focusedBox = boxID
    showingFolder = true
    hasReceipt = true
    failed = false
    statusVisible = false
    message = "Pick up your pieces, or pack them together."
    expand()
    resizeKeepingAnchor()
    recordActivity()
  }
  func preview(_ boxID: UUID, hovering: Bool) {
    guard showingFolder else { return }
    if !hovering {
      if pendingPreview == boxID { cancelPreview() }
      return
    }
    if pendingPreview == boxID { return }
    cancelPreview()
    guard boxID != focusedBox, !receiving, store?.busy == false else { return }
    pendingPreview = boxID
    let stamp = generation
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.generation == stamp, self.pendingPreview == boxID else { return }
      self.select(boxID)
    }
    previewWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
  }
  private func cancelPreview() { previewWork?.cancel(); previewWork = nil; pendingPreview = nil }
  func togglePin(_ boxID: UUID) {
    store?.toggleCollectionPin(boxID)
    cancelFolderHover()
    destinations = []
  }
  func moveToBin(_ boxID: UUID) {
    guard let store, !receiving, !store.busy, store.phase != .receiving,
      !store.needsLibraryRecovery else { return }
    store.error = nil
    store.moveToBin(boxID)
    if let error = store.error { store.error = nil; report(error); return }
    if focusedBox == boxID { focusedBox = nil }
    resizeKeepingAnchor()
    destinations = []
    message = "Moved to Bin. Restore it within 30 days. Originals are untouched."
    failed = false
    statusVisible = true
  }
  func removeItem(_ itemID: UUID, from boxID: UUID) {
    removeItems([itemID], from: boxID)
  }
  func removeItems(_ itemIDs: Set<UUID>, from boxID: UUID) {
    guard let store, !receiving, !store.busy, store.phase != .receiving,
      store.boxes.contains(where: { box in box.id == boxID && box.items.contains(where: { itemIDs.contains($0.id) }) }) else { return }
    if store.selectedBox != boxID { store.selectBox(boxID) }
    store.remove(itemIDs)
    keyboardFocusedItem = nil
    closeFilePreview()
    message = itemIDs.count == 1
      ? "Removed from this collection. The original file is untouched."
      : "Stack removed from this collection. The original files are untouched."
    failed = false
    statusVisible = true
    fitContents()
  }
  func beginItemDeleteDrop(_ itemID: UUID, from boxID: UUID) -> FileDropHandler? {
    guard let store, let box = store.boxes.first(where: { $0.id == boxID }),
      let item = box.items.first(where: { $0.id == itemID }),
      !store.busy, !receiving else { return nil }
    let members = store.stackMembers(of: item, in: box)
    let expected = Set(members.map { $0.effectiveURL.standardizedFileURL })
    let memberIDs = Set(members.map(\.id))
    return FileDropHandler(receive: { [weak self] urls in
      guard Set(urls.map { $0.standardizedFileURL }).isSuperset(of: expected) else {
        self?.feedback("Drop the highlighted collection item here to remove it.", isError: true)
        return
      }
      self?.removeItems(memberIDs, from: boxID)
    }, receiveText: { [weak self] _ in
      self?.feedback("Only collection items can be removed here.", isError: true)
    }, receiving: { _ in }, failure: { [weak self] error in self?.feedback(error, isError: true) })
  }
  func copyFiles(item: UUID? = nil) {
    guard let store, let focusedBox, !receiving else { return }
    if item == nil, store.selectedBox == focusedBox, store.ready {
      if store.copyArchiveToClipboard() {
        failed = false; statusVisible = true
        message = "Packed collection copied as one ZIP. Paste it into another collection or app."
        reveal += 1
      } else { report("The packed collection could not be copied.") }
      return
    }
    do {
      let count = try store.copyShelfFiles(in: focusedBox, itemID: item, matchingSearch: item == nil && store.isSearching)
      failed = false
      statusVisible = true
      message = "Copied \(count) piece\(count == 1 ? "" : "s"). Pack first to copy one collection ZIP."
      reveal += 1
    } catch { report(error.localizedDescription) }
  }
  private func handleToolNavigationShortcut(_ event: NSEvent) -> Bool {
    guard let panel, panel.isKeyWindow, event.window === panel, visible, expanded,
      let command = CourierShortcutStore.shared.command(for: event) else { return false }
    switch command {
    case .chooseArrow, .tools:
      if choosingArrow && command == .chooseArrow { cancelChoosingArrow() }
      else { chooseArrow(fromLauncher: command == .tools) }
      return true
    case .browsePins:
      SkippyQuiver.shared.beginKeyboardBrowsing()
      return true
    default: return false
    }
  }

  private func handleEditorShortcut(_ event: NSEvent) -> Bool {
    guard let panel, panel.isKeyWindow, event.window === panel else { return false }
    if handleToolNavigationShortcut(event) { return true }
    if activeModule == .calculator, toolsVisible, !choosingArrow, !isArrowPreview {
      if event.keyCode == 53 { dismiss(); return true }
      if handleCalculatorInput(event, editing: panel.firstResponder is NSTextView) { return true }
    }
    guard let editor = panel.firstResponder as? NSTextView,
          event.modifierFlags.intersection([.command, .shift, .control, .option]) == .command else { return false }
    switch event.charactersIgnoringModifiers?.lowercased() {
    case "a": editor.selectAll(nil)
    case "c": editor.copy(nil)
    case "x" where editor.isEditable: editor.cut(nil)
    case "v" where editor.isEditable: editor.paste(nil)
    default: return false
    }
    return true
  }

  func handleCalculatorInput(_ event: NSEvent, editing: Bool) -> Bool {
    guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
      let key = event.characters else { return false }
    if key == "=" || key == "\r" || key == "\u{3}" {
      WorkspaceCalculation.shared.evaluate()
      return true
    }
    guard !editing else { return false }
    if key == "\u{7f}" { WorkspaceCalculation.shared.press("⌫"); return true }
    guard key.count == 1, let character = key.first,
      character.isASCII && character.isLetter || "0123456789.+-−×*÷/%^()π√".contains(character) else { return false }
    WorkspaceCalculation.shared.press(key)
    return true
  }

  @discardableResult func handleCourierKey(_ event: NSEvent) -> Bool {
    guard visible, expanded, !showingBin, !mediaEditor,
      let command = CourierShortcutStore.shared.command(for: event) else { return false }
    if choosingArrow {
      if command == .close || command == .chooseArrow { cancelChoosingArrow(); return true }
      return false
    }
    switch command {
    case .browsePins:
      SkippyQuiver.shared.beginKeyboardBrowsing()
      return true
    case .cycleTheme:
      return false
    case .chooseArrow: chooseArrow(); return true
    default: break
    }
    if panel?.firstResponder is NSTextView {
      switch command {
      case .search, .filters, .nextFile, .previousFile, .open, .copy, .paste: return false
      default: break
      }
    }
    if toolsVisible {
      if (command == .copy || command == .paste) && activeModule != .fileShelf && activeModule != .dashboard { return false }
      switch command {
      case .chooseArrow, .cycleTheme, .browsePins: break
      case .nextFile, .previousFile: return false
      case .search:
        if activeModule == .fileShelf { showSearch() }
        else { showModule(.search) }
      case .filters:
        if activeModule == .fileShelf { showSearch(showFilters: true) }
        else { ClipboardHistoryStore.shared.cycleFilter(); showModule(.clipboard) }
      case .pack:
        focusedBox = primaryBox?.id
        pack()
      case .copy:
        focusedBox = primaryBox?.id
        copyFiles()
      case .paste:
        focusedBox = primaryBox?.id
        pasteFiles()
      case .clipboard: showModule(activeModule == .clipboard ? .dashboard : .clipboard)
      case .tools: chooseArrow(fromLauncher: true)
      case .processMedia:
        focusedBox = primaryBox?.id
        presentMediaEditor()
      case .ocr: showModule(.extract)
      case .settings: AppController.shared.openPreferences()
      case .open:
        guard activeModule == .dashboard || activeModule == .fileShelf else { return false }
        showModule(.fileShelf)
      case .close: dismiss()
      }
      return true
    }
    if isClipboardVisible {
      switch command {
      case .clipboard, .close: hideClipboard(); return true
      case .search:
        NotificationCenter.default.post(name: .fileShelfFocusClipboardSearch, object: nil); return true
      case .filters: ClipboardHistoryStore.shared.cycleFilter(); return true
      default: break
      }
    }
    if command == .clipboard { toggleClipboard(); return true }
    if command == .tools { chooseArrow(fromLauncher: true); return true }
    if command == .search { showSearch(); return true }
    if command == .filters { showSearch(showFilters: true); return true }
    guard showingFolder else { return false }
    if command == .paste, panel?.firstResponder is NSTextView { return false }
    recordActivity()
    switch command {
    case .cycleTheme, .browsePins: break
    case .chooseArrow: chooseArrow()
    case .nextFile: moveKeyboardFocus(1)
    case .previousFile: moveKeyboardFocus(-1)
    case .search, .filters: break
    case .pack: pack()
    case .copy: copyFiles(item: keyboardFocusedItem)
    case .paste: pasteFiles()
    case .clipboard: break
    case .tools: chooseArrow(fromLauncher: true)
    case .processMedia: presentMediaEditor(itemID: keyboardFocusedItem)
    case .ocr: store?.extractTextFromImages(itemIDs: keyboardFocusedItem.map { [$0] })
    case .settings: AppController.shared.openPreferences()
    case .open:
      if let item = keyboardFocusedCollectionItem { openFile(item) }
    case .close: dismiss()
    }
    return true
  }
  private var keyboardFocusedCollectionItem: ShelfItem? {
    guard let store, let focusedBox, let id = keyboardFocusedItem else { return nil }
    return store.boxes.first(where: { $0.id == focusedBox })?.items.first(where: { $0.id == id })
  }
  private func moveKeyboardFocus(_ step: Int) {
    guard let store, let focusedBox, let box = store.boxes.first(where: { $0.id == focusedBox }) else { return }
    let items = store.filteredItems(in: box)
    guard !items.isEmpty else { keyboardFocusedItem = nil; store.selectedItems = []; filePreview.clear(); return }
    let current = keyboardFocusedItem.flatMap { id in items.firstIndex(where: { $0.id == id }) }
    let index = current.map { ($0 + step % items.count + items.count) % items.count } ?? (step < 0 ? items.count - 1 : 0)
    let item = items[index]
    keyboardFocusedItem = item.id
    store.selectedItems = [item.id]
    filePreview.focus(item)
  }
  func openFile(_ item: ShelfItem) {
    guard let store, let focusedBox, !store.busy, !receiving else { return }
    do {
      let url = try store.shelfFileURLs(in: focusedBox, itemID: item.id)[0]
      if !NSWorkspace.shared.open(url) { report("No application could open \(item.effectiveName). Try Reveal in Finder.") }
    } catch { report(error.localizedDescription) }
  }
  func pasteFiles() {
    let destination = toolsVisible && activeModule == .fileShelf ? primaryBox?.id : focusedBox
    guard let store, let destination, !receiving, !store.busy, store.phase != .receiving else { return }
    store.selectBox(destination)
    store.error = nil
    store.paste()
    if let error = store.error { store.error = nil; report(error) }
    else { message = store.notice ?? "Clipboard pieces tucked into your collection."; failed = false }
  }
  private func report(_ error: String) { failed = true; statusVisible = true; message = error; expand() }
  func feedback(_ text: String, isError: Bool = false) {
    failed = isError; statusVisible = true; message = text
  }
  func clipboardHoverChanged(_ inside: Bool) {
    clipboardHoverActive = inside
    clipboardHideWork?.cancel(); clipboardHideWork = nil
    guard inside else {
      guard !clipboardPinnedOpen else { return }
      let work = DispatchWorkItem { [weak self] in
        guard let self, !self.clipboardHoverActive else { return }
        self.hideClipboard()
      }
      clipboardHideWork = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
      return
    }
    guard let panel else { return }
    recordActivity()
    guard clipboard.panel?.isVisible != true else { return }
    clipboard.show(parent: panel, skin: SkinStore.shared.skin,
      hover: { [weak self] in self?.clipboardHoverChanged($0) }, close: { [weak self] in self?.hideClipboard() },
      addToCollection: { [weak self] in self?.addClipboardEntry($0) },
      processImage: { [weak self] in self?.processClipboardImage($0) },
      keyHandler: { [weak self] in self?.handleCourierKey($0) == true })
  }
  func hideClipboard() {
    clipboardPinnedOpen = false
    clipboardHideWork?.cancel(); clipboardHideWork = nil
    clipboard.hide()
  }
  func toggleClipboard() {
    if clipboard.panel?.isVisible == true, clipboardPinnedOpen { hideClipboard() }
    else { clipboardPinnedOpen = true; clipboardHoverChanged(true) }
  }
  func showSearch(showFilters: Bool = false) {
    if !isVisible || activeModule != .fileShelf || choosingArrow { showModule(.fileShelf) }
    focusForKeyboard()
    fileSearchFocusRequest += 1
    if showFilters {
      DispatchQueue.main.async { NotificationCenter.default.post(name: .fileShelfShowCourierFilters, object: nil) }
    }
  }
  func optionsHoverChanged(_ inside: Bool, delete: @escaping () -> Void) {
    optionsHideWork?.cancel(); optionsHideWork = nil
    if inside {
      recordActivity()
      guard !isOptionsVisible else { return }
      guard let store, let focusedBox, let panel else { return }
      optionsPanel.show(store: store, boxID: focusedBox, parent: panel, skin: SkinStore.shared.skin,
        viewStyle: viewStyle, setViewStyle: { [weak self] in self?.viewStyle = $0 },
        hover: { [weak self] in self?.optionsHoverChanged($0, delete: delete) },
        paste: { [weak self] in self?.pasteFiles() },
        openBin: { [weak self] in self?.showingBin = true; self?.fitContents() }, delete: delete,
        settings: { AppController.shared.openPreferences() }, close: { [weak self] in self?.hideOptions() })
    } else {
      guard !optionsPinnedOpen else { return }
      let work = DispatchWorkItem { [weak self] in
        guard let self, self.optionsPanel.panel?.frame.contains(NSEvent.mouseLocation) != true else { return }
        self.hideOptions()
      }
      optionsHideWork = work
      DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: work)
    }
  }
  func toggleOptions(delete: @escaping () -> Void) {
    if isOptionsVisible, optionsPinnedOpen { hideOptions() }
    else { optionsPinnedOpen = true; optionsHoverChanged(true, delete: delete) }
  }
  func hideOptions() {
    optionsPinnedOpen = false
    optionsHideWork?.cancel(); optionsHideWork = nil
    optionsPanel.hide()
  }
  func addClipboardEntry(_ entry: ClipboardEntry) {
    guard let handler = beginDrop(into: focusedBox ?? primaryBox?.id) else { return }
    if let text = entry.dragText { handler.receiveText(text) }
    else if !entry.dragURLs.isEmpty { handler.receive(entry.dragURLs) }
  }
  func processClipboardImage(_ entry: ClipboardEntry) {
    guard entry.kind == .image, let url = entry.dragURLs.first,
      let handler = beginDrop(into: focusedBox ?? primaryBox?.id) else { return }
    handler.receive([url])
    guard let store, let boxID = focusedBox,
      let item = store.boxes.first(where: { $0.id == boxID })?.items.first(where: {
        $0.sourceURL.standardizedFileURL == url.standardizedFileURL
      }) else { return }
    store.selectBox(boxID)
    presentMediaEditor(itemID: item.id)
    hideClipboard()
  }

  func fileContextMenu(for item: ShelfItem) -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    let available = FileManager.default.fileExists(atPath: item.effectiveURL.path)
    menu.addItem(CourierMenuAction("Open", enabled: available) { [weak self] in self?.openFile(item) })
    menu.addItem(CourierMenuAction("Quick Look", enabled: available) {
      QuickLookController.shared.show([item.effectiveURL])
    })
    let box = store?.boxes.first(where: { $0.items.contains { $0.id == item.id } })
    let members = box.flatMap { store?.stackMembers(of: item, in: $0) } ?? [item]
    let memberURLs = members.map(\.effectiveURL).filter { FileManager.default.fileExists(atPath: $0.path) }
    let stackCount = box.map { store?.stackCount(of: item, in: $0) ?? 1 } ?? 1
    menu.addItem(CourierMenuAction(stackCount > 1 ? "Copy stack (\(stackCount) items)" : "Copy item",
      enabled: available && store != nil) { [weak self] in
      if stackCount > 1 {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(memberURLs.map { $0 as NSURL })
      } else { self?.copyFiles(item: item.id) }
    })
    menu.addItem(CourierMenuAction("Copy all collection items", enabled: store != nil) { [weak self] in
      self?.copyFiles()
    })
    menu.addItem(CourierMenuAction("Save packed collection to Desktop", enabled: !receiving && store?.busy == false) { [weak self] in
      self?.savePackedCollectionToDesktop()
    })
    let writable = !receiving && store?.busy == false && !memberURLs.isEmpty
    if !QuickConvertAction.available(for: memberURLs).isEmpty {
      menu.addItem(CourierMenuAction("Convert…", enabled: writable) { ShelfFileActions.shared.open(.convert, urls: memberURLs) })
    }
    menu.addItem(CourierMenuAction("Compress…", enabled: writable) { ShelfFileActions.shared.open(.compress, urls: memberURLs) })
    if memberURLs.allSatisfy({ $0.pathExtension.lowercased() == "zip" }) && !memberURLs.isEmpty {
      menu.addItem(CourierMenuAction("Extract…", enabled: writable) { ShelfFileActions.shared.open(.extract, urls: memberURLs) })
    }
    if ImagePipeline.canPrepare(item.effectiveURL) {
      menu.addItem(.separator())
      menu.addItem(CourierMenuAction("Process image…", enabled: !receiving && store?.busy == false) { [weak self] in
        self?.presentMediaEditor(itemID: item.id)
      })
      menu.addItem(CourierMenuAction("Copy text with OCR", enabled: !receiving && store?.busy == false) { [weak self] in
        self?.store?.extractTextFromImages(itemIDs: [item.id])
      })
    }
    if VideoPipeline.canPrepare(item.effectiveURL) {
      menu.addItem(.separator())
      menu.addItem(CourierMenuAction("Process video…", enabled: !receiving && store?.busy == false) { [weak self] in
        self?.presentMediaEditor(itemID: item.id)
      })
    }
    menu.addItem(.separator())
    if stackCount > 1 {
      menu.addItem(CourierMenuAction("Unstack items", enabled: store?.busy == false) { [weak self] in
        if let box, let store = self?.store {
          if store.selectedBox != box.id { store.selectBox(box.id) }
          store.unstack(item.id)
        }
      })
    }
    if let box {
      menu.addItem(CourierMenuAction("Remove from File Shelf", enabled: !receiving && store?.busy == false) { [weak self] in
        self?.removeItems(Set(members.map(\.id)), from: box.id)
      })
    }
    menu.addItem(CourierMenuAction("Reveal in Finder", enabled: available) {
      NSWorkspace.shared.activateFileViewerSelecting([item.effectiveURL])
    })
    return menu
  }
  func renameCollection(_ boxID: UUID) {
    guard let store, let box = store.boxes.first(where: { $0.id == boxID }), !store.busy, !receiving else { return }
    let alert = NSAlert()
    alert.messageText = "Rename shelf collection"
    alert.addButton(withTitle: "Rename")
    alert.addButton(withTitle: "Cancel")
    let field = NSTextField(string: box.name)
    field.frame = CGRect(x: 0, y: 0, width: 260, height: 26)
    alert.accessoryView = field
    alert.window.initialFirstResponder = field
    guard runModal(alert.runModal) == .alertFirstButtonReturn else { return }
    store.selectBox(boxID)
    store.renameBox(field.stringValue)
    if let error = store.error { store.error = nil; report(error) }
  }
  func preparePrimaryArchive(_ completion: @escaping (URL?) -> Void) {
    guard let primary = primaryBox else { completion(nil); return }
    prepareArchive(for: primary.id, completion)
  }
  func prepareArchive(for boxID: UUID, _ completion: @escaping (URL?) -> Void) {
    guard let store, let box = store.boxes.first(where: { $0.id == boxID }),
      !store.busy, !receiving, !box.items.isEmpty else {
      completion(nil); return
    }
    if store.selectedBox != box.id { store.selectBox(box.id) }
    var options = store.packaging
    options.saveToDesktop = false
    if store.ready, let archive = store.archiveURL,
      archive.pathExtension.lowercased() == options.format.fileExtension,
      FileManager.default.fileExists(atPath: archive.path) { completion(archive); return }
    focusedBox = box.id
    store.seal(reportError: { [weak self] in self?.feedback($0, isError: true) }, options: options, finished: completion)
  }
  func contextMenu(for view: NSView) -> NSMenu {
    let menu = NSMenu()
    menu.autoenablesItems = false
    let canPack = !receiving && store?.busy == false && primaryBox?.items.isEmpty == false
    menu.addItem(CourierMenuAction("Share collection…", enabled: canPack) { [weak self, weak view] in
      self?.preparePrimaryArchive { [weak self, weak view] archive in
        guard let self, let view, let archive else { return }
        let picker = NSSharingServicePicker(items: [archive])
        self.sharingPicker = picker
        picker.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
      }
    })
    menu.addItem(CourierMenuAction("Copy ZIP to WhatsApp…", enabled: canPack) { [weak self] in
      self?.preparePrimaryArchive { [weak self] archive in
        guard archive != nil else { return }
        self?.store?.shareViaWhatsApp()
      }
    })
    menu.addItem(CourierMenuAction("Copy packed collection", enabled: canPack) { [weak self] in
      self?.preparePrimaryArchive { [weak self] archive in
        guard archive != nil else { return }
        self?.store?.copyArchiveToClipboard()
      }
    })
    menu.addItem(.separator())
    menu.addItem(CourierMenuAction("Open files", action: openPrimaryFiles))
    menu.addItem(CourierMenuAction("Open Settings", action: openMainApp))
    menu.addItem(CourierMenuAction("Skippy Settings…") { AppController.shared.openPreferences() })
    menu.addItem(CourierMenuAction("Collapse Skippy", action: parkInMenuBar))
    menu.addItem(CourierMenuAction("Quit Skippy") { NSApp.terminate(nil) })
    return menu
  }
  func pack() {
    guard let store, let focusedBox, !receiving, !store.busy else { return }
    store.selectBox(focusedBox)
    store.error = nil
    store.seal(reportError: { [weak self] error in
      self?.failed = true
      self?.message = error
    })
    Toaster.shared.tip("copy-packed", "After packing, ⌘C copies the collection as one ZIP.")
    cancelHide()
  }
  func saveArchive() {
    guard let store else { return }
    store.saveArchive()
    if let error = store.error {
      store.error = nil
      failed = true
      message = error
    } else { message = store.notice ?? "Saved. Ready for the next stop." }
  }
  func savePackedCollectionToDesktop() {
    guard let boxID = focusedBox else { return }
    prepareArchive(for: boxID) { [weak self] archive in
      guard let self, let archive,
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first else { return }
      var destination = desktop.appendingPathComponent(archive.lastPathComponent)
      var suffix = 2
      while FileManager.default.fileExists(atPath: destination.path) {
        let stem = (archive.lastPathComponent as NSString).deletingPathExtension
        destination = desktop.appendingPathComponent("\(stem) (\(suffix)).\(archive.pathExtension)")
        suffix += 1
      }
      do {
        try FileManager.default.copyItem(at: archive, to: destination)
        self.feedback("Saved \(destination.lastPathComponent) to Desktop.")
      } catch { self.feedback(error.localizedDescription, isError: true) }
    }
  }

  func beginPopupMove() {
    guard !moving else { return }
    closeFilePreview()
    movingCourierFrame = arrangement.courier
    moving = true
    cancelHide()
    cancelExpansion()
    cancelFolderHover()
    courierHovered = false
    cancelPreview()
  }
  func movePopup(with event: NSEvent) {
    guard let panel, moveCompletion == nil else { return }
    beginPopupMove()
    NSAnimationContext.runAnimationGroup { context in
      context.duration = 0
      panel.animator().setFrame(panel.frame, display: false)
    }
    let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated {
        if NSEvent.pressedMouseButtons & 1 == 0 { self?.finishPopupMove() }
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    moveCompletion = timer
    panel.performDrag(with: event)
  }
  func finishPopupMove() {
    guard moving else { return }
    moveCompletion?.invalidate()
    moveCompletion = nil
    if let frame = panel?.frame {
      let courier = (movingCourierFrame ?? arrangement.courier).offsetBy(dx: frame.minX, dy: frame.minY)
      topRight = CGPoint(x: courier.maxX, y: courier.maxY)
      if let screen = panel?.screen {
        displayPositions.save(topRight!, displayID: Self.displayID(for: screen), separate: remembersPositionPerDisplay)
      }
      placementScreen = panel?.screen?.visibleFrame
    }
    moving = false
    movingCourierFrame = nil
    if pendingMoveLayout {
      pendingMoveLayout = false
      resizeKeepingAnchor()
    }
    pointerInside = panel?.frame.contains(NSEvent.mouseLocation) == true
    waitForPointerExit = pointerInside
    if !pointerInside { scheduleHide(after: 0.45) }
  }
  func dismiss() {
    if isDetachedTool { panel?.close(); return }
    guard !moving, !receiving, store?.busy != true, store?.phase != .receiving,
      !DragMonitor.shared.isSending else { return }
    dismissContents()
  }

  private func dismissContents() {
    applicationBeforeToolFocus = nil
    launcherDropReleaseMonitor?.invalidate(); launcherDropReleaseMonitor = nil
    closeFileDropCompanion()
    closeFilePreview()
    dragDwell = nil
    receivedShelfFrame = nil
    launcherDropWork?.cancel(); launcherDropWork = nil; launcherDropAnchor = nil
    isArrowPreview = false; choosingArrow = false
    launcherEdge = nil
    notesSummaryVisible = false
    musicLyricsExpanded = false
    fileSearchFocusRequest = 0
    arrowSource = nil; arrowSourcePin = nil
    arrowGeometryChanged?()
    if quiverPointerInside { quiverPointerInside = false; quiverPanelPointer?(false) }
    awaitingSummonedPointerEntry = false
    hideClipboard()
    hideOptions()
    cancelHide()
    cancelExpansion()
    cancelFolderHover()
    cancelPreview()
    generation += 1
    focusedBox = nil
    controlsVisible = false
    showingFolder = false
    showingBin = false
    mediaEditor = false
    toolsVisible = false
    activeModule = .dashboard
    hasReceipt = false
    failed = false
    statusVisible = false
    if quiverAnchor != nil { hideIsland(); return }
    if parkedInMenuBar, isPersistent, isEnabled {
      expanded = false
      visible = true
      waitForPointerExit = false
      guard let panel else { return }
      let target = arrangement.frame
      panel.orderFrontRegardless()
      if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
        panel.setFrame(target, display: true); panel.alphaValue = 1
      } else {
        NSAnimationContext.runAnimationGroup { context in
          context.duration = 0.16
          context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
          panel.animator().setFrame(target, display: true)
          panel.animator().alphaValue = 1
        }
      }
      return
    }
    if !parkedInMenuBar {
      expanded = false
      waitForPointerExit = pointerInside
      resizeKeepingAnchor()
      return
    }
    let stamp = generation
    visible = false
    guard let panel else { return }
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
      panel.orderOut(nil)
    } else {
      NSAnimationContext.runAnimationGroup({ context in
        context.duration = 0.13
        panel.animator().alphaValue = 0
      }, completionHandler: { [weak self] in
        MainActor.assumeIsolated {
          if self?.generation == stamp { panel.orderOut(nil) }
        }
      })
    }
  }
  private func cancelHide() { hideWork?.cancel(); hideWork = nil }
  func recordActivity() {
    lastActivity = ProcessInfo.processInfo.systemUptime
    guard !isDetachedTool, visible, idleTimeout > 0, idleWork == nil else { return }
    scheduleIdle(after: idleTimeout)
  }
  private func scheduleIdle(after delay: TimeInterval) {
    let work = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.idleWork = nil
      guard self.visible, self.idleTimeout > 0 else { return }
      let usingAuxiliaryPanel = (self.activeModule == .calculator && self.toolsVisible && !self.isArrowPreview) || self.clipboardPinnedOpen || self.optionsPinnedOpen
      if self.receiving || self.store?.busy == true || self.confirmingAction || self.selectingOnScreen || self.fileDropCompanion != nil || self.moving || !self.trackedMenus.isEmpty || DragMonitor.shared.isSending || self.filePreview.isInsidePreview || usingAuxiliaryPanel {
        self.recordActivity(); return
      }
      let remaining = self.idleTimeout - (ProcessInfo.processInfo.systemUptime - self.lastActivity)
      if remaining > 0 { self.scheduleIdle(after: remaining) } else { self.dismiss() }
    }
    idleWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
  }
  /// A system picker owns the next click. Keep the tool's contents and uncover the target pixel.
  func beginScreenSelection() -> @MainActor () -> Void {
    guard isVisible else { return {} }
    selectingOnScreen = true
    closeFileDropCompanion()
    isArrowPreview = false
    let stamp = generation
    panel?.orderOut(nil)
    arrowGeometryChanged?()
    return { [weak self] in
      guard let self else { return }
      self.selectingOnScreen = false
      self.selectionEndedAt = ProcessInfo.processInfo.systemUptime
      guard self.visible, self.generation == stamp else { return }
      self.panel?.orderFrontRegardless()
      self.arrowGeometryChanged?()
      if !self.isDetachedTool { self.focusForKeyboard() }
    }
  }

  func confirmationChanged(_ presented: Bool) {
    recordActivity()
    confirmingAction = presented
    if presented {
      closeFilePreview()
      cancelHide()
      cancelExpansion()
      cancelFolderHover()
    } else { scheduleHide(after: 0.45) }
  }

  func runModal(_ present: () -> NSApplication.ModalResponse) -> NSApplication.ModalResponse {
    let wasConfirming = confirmingAction
    confirmationChanged(true)
    // The system save panel can ignore .level, so keep our overlays below the modal session.
    let raised = NSApp.windows.filter { $0.isVisible && $0.level.rawValue >= NSWindow.Level.modalPanel.rawValue }
      .map { (window: $0, level: $0.level) }
    raised.forEach { $0.window.level = .floating }
    defer {
      raised.forEach { $0.window.level = $0.level }
      confirmationChanged(wasConfirming)
    }
    NSApp.activate(ignoringOtherApps: true)
    return present()
  }
  func menuTrackingChanged(_ menu: NSMenu, active: Bool) {
    recordActivity()
    let identity = ObjectIdentifier(menu)
    if active {
      guard visible || expanded else { return }
      trackedMenus.insert(identity)
      cancelFolderHover()
      cancelExpansion()
      cancelHide()
    } else if trackedMenus.remove(identity) != nil, trackedMenus.isEmpty {
      scheduleHide(after: 0.45)
    }
  }
  private func scheduleHide(after delay: TimeInterval) {
    guard !isDetachedTool else { return }
    cancelHide()
    guard !toolsVisible, !awaitingSummonedPointerEntry, !confirmingAction, trackedMenus.isEmpty,
      !moving, !receiving, store?.busy != true else { return }
    let stamp = generation
    let work = DispatchWorkItem { [weak self] in
      guard let self, self.generation == stamp else { return }
      if self.awaitingSummonedPointerEntry || self.pointerInside || self.filePreview.item != nil || self.panel?.isKeyWindow == true
        || self.clipboard.panel?.isVisible == true
        || self.optionsPanel.panel?.isVisible == true
        || DragMonitor.shared.isDragging || DragMonitor.shared.isSending {
        self.scheduleHide(after: 0.45)
        return
      }
      self.dismiss()
    }
    hideWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
  }
  private func pointerScreen() -> NSScreen? {
    NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
      ?? NSScreen.main ?? NSScreen.screens.first
  }
  static func displayID(for screen: NSScreen) -> String {
    if let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
      return number.stringValue
    }
    return "\(screen.localizedName)|\(Int(screen.frame.minX)),\(Int(screen.frame.minY)),\(Int(screen.frame.width)),\(Int(screen.frame.height))"
  }
  var connectedDisplayNames: [String] { NSScreen.screens.map(\.localizedName) }
  func resetDisplayPositions() {
    displayPositions.reset()
    topRight = nil
    place(on: pointerScreen(), useSaved: false)
  }
  private func place(on screen: NSScreen?, useSaved: Bool) {
    guard let screen else { return }
    let frame = screen.visibleFrame
    placementScreen = frame
    placementPhysicalScreen = screen.frame
    objectWillChange.send()
    topRight = topCenterAnchor(in: frame)
    if useSaved, let anchor = displayPositions.anchor(
      displayID: Self.displayID(for: screen), frame: frame, separate: remembersPositionPerDisplay) {
      topRight = anchor
    }
    clampAnchor()
    resizeKeepingAnchor()
  }
  private func topCenterAnchor(in frame: CGRect) -> CGPoint {
    CGPoint(x: frame.midX + physicalCourierSize.width / 2, y: frame.maxY - 12)
  }
  func dismissFromLauncher() {
    guard !selectingOnScreen, !confirmingAction, trackedMenus.isEmpty, NSApp.modalWindow == nil else { return }
    if visible { dismiss() }
  }

  @discardableResult
  func dismissForOutsideClick(at point: CGPoint, timestamp: TimeInterval) -> Bool {
    guard !selectingOnScreen, timestamp > selectionEndedAt, !moving, !confirmingAction,
      trackedMenus.isEmpty, NSApp.modalWindow == nil, !receiving, store?.busy != true,
      !DragMonitor.shared.isSending else { return false }
    guard visible, expanded else { return true }
    let windows = [panel, sidePreview.panel, clipboard.panel, optionsPanel.panel, fileDropCompanion]
    if windows.contains(where: { $0?.isVisible == true && $0?.frame.contains(point) == true }) {
      recordActivity()
      return false
    }
    if toolsVisible && quiverAnchor == nil { return false }
    dismiss()
    return true
  }
  private func clampAnchor() {
    guard let anchor = topRight,
      let frame = placementScreen ?? panel?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
    topRight = CGPoint(x: min(max(anchor.x, frame.minX + physicalCourierSize.width + 8), frame.maxX - 8),
      y: min(max(anchor.y, frame.minY + physicalCourierSize.height + 8), frame.maxY - 8))
  }
  private func resizeKeepingAnchor() {
    guard !isDetachedTool else { return }
    if moving { pendingMoveLayout = true; return }
    guard let panel else { return }
    let target = arrangement.frame
    let screen = placementScreen ?? panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? target
    if visible, expanded, showingFolder, !showingBin, !mediaEditor, !confirmingAction,
      let item = filePreview.item, let pair = CourierPreviewLayout.placement(shelf: target, screen: screen,
        desired: CGSize(width: 360 * interfaceScale, height: 320 * interfaceScale), preferRight: side != .left) {
      if panel.frame != pair.shelf { panel.setFrame(pair.shelf, display: true) }
      sidePreview.show(item, frame: pair.preview, scale: interfaceScale, parent: panel,
        hover: { [weak self] inside in
          self?.filePreview.previewHover(inside)
          if inside { self?.recordActivity() }
        }, activity: { [weak self] in self?.recordActivity() }, close: { [weak self] in self?.closeFilePreview() })
    } else {
      filePreview.previewHover(false)
      sidePreview.hide()
      if panel.frame != target { panel.setFrame(target, display: true) }
    }
  }
  func closeFilePreview() {
    filePreview.clear()
    sidePreview.hide()
    if !isDetachedTool, !moving, let panel, panel.frame != arrangement.frame { panel.setFrame(arrangement.frame, display: true) }
  }
  private func ensurePanel(store: ShelfStore) {
    guard panel == nil else { return }
    let panel = ShelfPanel(contentRect: .zero, styleMask: [.borderless],
                           backing: .buffered, defer: false)
    panel.isFloatingPanel = true
    panel.level = quiverAnchor == nil ? .popUpMenu : .skippyTool
    panel.becomesKeyOnlyIfNeeded = false
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.isRestorable = false
    panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
    panel.backgroundColor = .clear
    panel.isOpaque = false
    panel.hasShadow = quiverAnchor != nil
    let host = CourierHostingView(rootView: AnyView(DropPopupView(shelf: self).environmentObject(store)))
    host.pointerChanged = { [weak self] in self?.trackPointer() }
    host.keyHandler = { [weak self] event in self?.handleCourierKey(event) == true }
    host.sizingOptions = []
    panel.contentView = host
    for notification in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
      observers.append(NotificationCenter.default.addObserver(forName: notification, object: panel, queue: .main) { [weak self] _ in
        MainActor.assumeIsolated { self?.arrowGeometryChanged?() }
      })
    }
    self.host = host
    self.panel = panel
    for (name, active) in [(NSMenu.didBeginTrackingNotification, true), (NSMenu.didEndTrackingNotification, false)] {
      observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
        guard let menu = notification.object as? NSMenu else { return }
        MainActor.assumeIsolated { self?.menuTrackingChanged(menu, active: active) }
      })
    }
  }
}

struct DropPopupView: View {
  @ObservedObject var shelf: DropPopupController
  var skin: SkippySkin? = nil
  var solidSurface = false
  var strongBorder = false
  @EnvironmentObject private var store: ShelfStore
  @StateObject private var skins = SkinStore.shared
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var deleteCandidate: ShelfBox?
  @State private var hoveredFile: ShelfItem?
  @State private var draggingFile: ShelfItem?
  private var filePreview: CourierHoverPreview { shelf.filePreview }
  @State private var confirmBinRemoval = false
  @State private var removingFromBin: UUID?
  private var focused: ShelfBox? { store.boxes.first { $0.id == shelf.focusedBox } }
  private var locked: Bool { store.busy || shelf.receiving || store.phase == .receiving }
  private var activeSkin: SkippySkin { skin ?? skins.skin }
  private var palette: SkinPalette { activeSkin.palette }
  private var showsPaneSurface: Bool {
    shelf.parkedInMenuBar || shelf.showingBin || shelf.mediaEditor || shelf.toolsVisible || deleteCandidate != nil
      || (shelf.showingFolder && shelf.viewStyle != .dial)
  }
  var body: some View {
    let layout = shelf.logicalArrangement
    ZStack(alignment: .topLeading) {
      if let pane = layout.pane {
        ZStack {
          Color.clear.contentShape(Rectangle()).onTapGesture(count: 2, perform: shelf.openMainApp)
            .accessibilityLabel("Open Skippy settings")
          Group {
          if shelf.toolsVisible { NotchToolsView(shelf: shelf, skin: activeSkin) }
          else if shelf.showingBin { bin }
          else if let candidate = deleteCandidate { confirmation(candidate) }
          else if shelf.mediaEditor { MediaPreparationView(close: { shelf.mediaEditor = false }) }
          else if shelf.showingFolder, let focused {
            if shelf.viewStyle == .dial {
              CourierDialView(shelf: shelf, box: focused, skin: activeSkin, delete: { deleteCandidate = focused }).id(focused.id)
            } else { folder(focused) }
          }
          else { choices }
          }
        }
        .id(shelf.toolsVisible ? "tools-\(shelf.activeModule.rawValue)" :
          (shelf.showingBin ? "bin" : (shelf.mediaEditor ? "media" : (shelf.showingFolder ? "folder" : "choices"))))
        .modifier(CourierUnfold(order: 0))
        .frame(width: pane.width, height: pane.height)
        .background {
          if showsPaneSurface {
            ZStack {
              if reduceTransparency || solidSurface || shelf.toolsVisible { palette.paper }
              else { CourierGlass(); palette.paper.opacity(activeSkin == .night ? 0.58 : 0.35) }
            }.clipShape(SkippyNotchShape(attachedToMenuBar: shelf.parkedInMenuBar && shelf.quiverAnchor == nil))
          }
        }
        .overlay {
          if showsPaneSurface {
            SkippyNotchShape(attachedToMenuBar: shelf.parkedInMenuBar && shelf.quiverAnchor == nil)
              .stroke(palette.line, lineWidth: strongBorder || contrast == .increased ? 2 : 0.8)
              .allowsHitTesting(false)
          }
        }
        .position(x: pane.midX, y: layout.frame.height - pane.midY)
        .transition(.opacity.combined(with: .offset(x: layout.side == .left ? 8 : -8)))
      }
      if shelf.quiverAnchor == nil, !layout.courier.isEmpty {
        courier.frame(width: layout.courier.width, height: layout.courier.height)
          .position(x: layout.courier.midX, y: layout.frame.height - layout.courier.midY)
      }
    }
    .frame(width: layout.frame.width, height: layout.frame.height)
    .scaleEffect(shelf.interfaceScale, anchor: .topLeading)
    .frame(width: shelf.arrangement.frame.width, height: shelf.arrangement.frame.height, alignment: .topLeading)
    .foregroundStyle(palette.text).preferredColorScheme(activeSkin == .night ? .dark : .light)
    .onHover { shelf.hoverChanged($0) }
    .onChange(of: shelf.contentSize) { _, _ in shelf.fitContents() }
    .onChange(of: shelf.side) { _, _ in shelf.fitContents() }
    .onChange(of: shelf.focusedBox) { _, _ in hoveredFile = nil; draggingFile = nil; filePreview.clear() }
    .onChange(of: store.error) { _, error in
      if shelf.expanded, let error { shelf.feedback(error, isError: true); store.error = nil }
    }
    .onChange(of: store.notice) { _, notice in
      if shelf.expanded, let notice { shelf.feedback(notice) }
    }
    .onChange(of: store.searchText) { _, _ in shelf.recordActivity() }
    .onChange(of: shelf.expanded) { _, expanded in
      if !expanded { deleteCandidate = nil; confirmBinRemoval = false; removingFromBin = nil; hoveredFile = nil; draggingFile = nil; filePreview.clear() }
    }
    .onChange(of: shelf.showingBin) { _, showing in
      if showing { shelf.closeFilePreview() }
      if !showing { confirmBinRemoval = false; removingFromBin = nil }
    }
    .onChange(of: shelf.mediaEditor) { _, showing in if showing { shelf.closeFilePreview() } }
    .onChange(of: shelf.toolsVisible) { _, showing in if showing { shelf.closeFilePreview() } }
    .onChange(of: deleteCandidate?.id) { _, _ in shelf.confirmationChanged(deleteCandidate != nil || confirmBinRemoval) }
    .onChange(of: confirmBinRemoval) { _, _ in shelf.confirmationChanged(deleteCandidate != nil || confirmBinRemoval) }
  }
  @ViewBuilder private var courier: some View {
    if !shelf.parkedInMenuBar {
    VStack(spacing: 0) {
      HStack(spacing: 2) {
        Color.clear.frame(width: shelf.expandControlSize, height: shelf.expandControlSize)
        Capsule().fill(palette.secondary.opacity(0.7)).frame(width: 18, height: 2)
          .frame(maxWidth: .infinity, minHeight: max(shelf.closeControlSize, shelf.expandControlSize)).contentShape(Rectangle())
          .overlay(CourierMoveHandle(move: shelf.movePopup(with:)))
        Button(action: shelf.parkInMenuBar) { Image(systemName: "xmark") }
          .buttonStyle(CourierControlStyle(size: shelf.closeControlSize))
          .help("Move Skippy to the menu bar").accessibilityLabel("Move Skippy to the menu bar")
      }.disabled(locked).frame(height: max(shelf.closeControlSize, shelf.expandControlSize))
        .opacity(shelf.controlsVisible ? 1 : 0).allowsHitTesting(shelf.controlsVisible)
        .accessibilityHidden(!shelf.controlsVisible)
        .animation(Motion.hoverLift, value: shelf.controlsVisible)
        .shadow(color: activeSkin == .night ? .black : .white, radius: 1)
      Image(nsImage: NSApp.applicationIconImage)
        .resizable().scaledToFit()
        .frame(width: shelf.iconSize, height: shelf.iconSize).allowsHitTesting(false)
        .overlay {
          FileDropSurface(enabled: !locked, tap: shelf.parkedInMenuBar ? shelf.returnFromMenuBar : shelf.tapCourier,
            receive: { _ in }, receiving: { _ in }, hover: shelf.courierHoverChanged, failure: { _ in },
            beginDrop: shelf.beginPrimaryDrop,
            tracksPointer: true, dragHover: shelf.dragHoverChanged,
            doubleTap: shelf.openMainApp, courierMenu: shelf.contextMenu, archiveForDrag: shelf.preparePrimaryArchive)
            .accessibilityLabel("Skippy File Shelf. Double-click for Settings.")
        }
        .overlay(alignment: .bottomLeading) {
          if shelf.primaryBox?.isShelfPinned == true {
            Image(systemName: "pin.fill").font(.system(size: 10, weight: .semibold))
              .padding(5).background(palette.canvas, in: Circle()).allowsHitTesting(false)
          }
        }
      Spacer(minLength: 0)
    }
      .contextMenu {
        Button("Open files", action: shelf.openPrimaryFiles).disabled(locked)
        Button("Open Settings", action: shelf.openMainApp).disabled(locked)
        Button("Skippy Settings…") { AppController.shared.openPreferences() }
        Button("Quit Skippy") { NSApp.terminate(nil) }
      }
    }
  }
  private var choices: some View { NotchToolsView(shelf: shelf, skin: activeSkin) }
  private func folder(_ box: ShelfBox) -> some View {
    VStack(spacing: 8) {
      CourierToolbar(shelf: shelf, box: box, skin: activeSkin, hoveredItem: draggingFile ?? hoveredFile,
        delete: { deleteCandidate = box })
      ScrollViewReader { proxy in
        ScrollView {
          CourierFileLayouts(items: store.compactItems(store.filteredItems(in: box)), style: shelf.viewStyle) { item in fileTile(item, box: box) }
          if store.filteredItems(in: box).isEmpty {
            Text(store.isSearching ? "No files match your search." : "Drop files here, or use Paste above.").font(.system(size: 12)).padding(25)
              .frame(maxWidth: .infinity)
          }
        }.frame(maxHeight: .infinity)
          .background {
            FileDropSurface(enabled: !locked, receive: { _ in }, receiving: { _ in }, hover: shelf.hoverChanged,
              failure: { _ in }, beginDrop: { shelf.beginDrop(into: box.id) })
          }
          .onChange(of: shelf.keyboardFocusedItem) { _, item in
            if let item { withAnimation(Motion.layoutRelayout) { proxy.scrollTo(item, anchor: .center) } }
          }
      }
    }.padding(8).onDisappear { filePreview.clear() }
  }
  private func fileTile(_ item: ShelfItem, box: ShelfBox) -> some View {
    let isList = shelf.viewStyle == .list
    let members = store.stackMembers(of: item, in: box)
    let URLs = members.map(\.effectiveURL)
    let selected = members.contains { store.selectedItems.contains($0.id) }
    let layout = isList ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 4))
    return layout {
      layout {
        ZStack(alignment: .bottomTrailing) {
          FileTypeIcon(url: item.effectiveURL, size: isList ? 26 : 34)
          if members.count > 1 {
            Text("\(members.count)").font(.system(size: 7, weight: .bold)).padding(3)
              .background(palette.accent, in: Circle()).foregroundStyle(.white)
          }
        }.frame(width: isList ? 28 : 36, height: isList ? 28 : 36).allowsHitTesting(false)
        Text(item.compactDisplayName).font(.system(size: isList ? 10 : 9)).lineLimit(isList ? 1 : 2)
          .frame(maxWidth: .infinity, minHeight: isList ? 28 : 22, maxHeight: isList ? 28 : 22,
            alignment: isList ? .leading : .center).help(item.effectiveName)
      }.overlay {
        FileDropSurface(enabled: !locked, outgoing: URLs,
          outgoingText: members.count == 1 ? item.inlineText : nil,
          tap: {
            if NSApp.currentEvent?.modifierFlags.contains(.command) == true { store.toggleSelection(item.id) }
            else { shelf.openFile(item) }
          }, receive: { _ in }, receiving: { _ in }, hover: { inside in
            shelf.hoverChanged(inside)
            filePreview.hover(item, inside: inside)
            if inside { hoveredFile = item } else if hoveredFile?.id == item.id { hoveredFile = nil }
          }, failure: { _ in }, beginDrop: { shelf.beginDrop(into: box.id) }, tracksPointer: true,
          courierMenu: { _ in shelf.fileContextMenu(for: item) },
          outgoingDragChanged: { dragging in
            if dragging { draggingFile = item }
            else if draggingFile?.id == item.id { draggingFile = nil }
          })
          .accessibilityLabel("Open or drag \(item.effectiveName)")
      }
    }.padding(3).frame(maxWidth: .infinity)
      .background(hoveredFile?.id == item.id || shelf.keyboardFocusedItem == item.id || selected
        ? palette.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 10))
      .contextMenu {
        Button("Open") { shelf.openFile(item) }.disabled(locked)
        Button("Copy file") { shelf.copyFiles(item: item.id) }.disabled(locked)
        Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.effectiveURL]) }
      }
  }
  private func confirmation(_ box: ShelfBox) -> some View {
    VStack(spacing: 12) {
      Text("Move ‘\(box.name)’ to Bin?").font(.system(size: 14, weight: .medium)).lineLimit(2)
      Text("Restore within 30 days. Originals stay safe.").font(.system(size: 11))
      HStack {
        Button("Cancel") { deleteCandidate = nil }
        Button("Move to Bin", role: .destructive) { shelf.moveToBin(box.id); deleteCandidate = nil; shelf.showChoices() }
      }.buttonStyle(.bordered)
    }.padding(20)
  }
  private var bin: some View {
    VStack(spacing: 12) {
      HStack { Text("File Shelf Bin").font(.headline); Spacer(); Button("Back") { shelf.showingBin = false; shelf.showChoices() } }
      Text("Restore for 30 days. Originals are never deleted.").font(.system(size: 11))
      ScrollView {
        ForEach(store.trashedBoxes) { entry in
          HStack {
            Text(entry.box.name).lineLimit(1); Spacer()
            Button("Restore") { store.restoreFromBin(entry.id) }
            Button {
              removingFromBin = entry.id; confirmBinRemoval = true
            } label: { Image(systemName: "trash") }.accessibilityLabel("Delete \(entry.box.name) permanently")
          }.font(.system(size: 11)).padding(8)
        }
      }
      if confirmBinRemoval {
        Text("Remove permanently? This cannot be undone. Original files stay untouched.").font(.system(size: 11))
        HStack {
          Button("Cancel") { confirmBinRemoval = false }
          Button(removingFromBin == nil ? "Empty Bin" : "Delete permanently", role: .destructive) {
            store.emptyBin(removingFromBin); confirmBinRemoval = false
          }
        }.buttonStyle(.bordered)
      } else {
        Button("Empty Bin…", role: .destructive) { removingFromBin = nil; confirmBinRemoval = true }
          .disabled(store.trashedBoxes.isEmpty)
      }
      Text("Entries expire after 30 days. Only collection entries are removed.").font(.system(size: 10)).foregroundStyle(palette.secondary)
    }.padding(16).disabled(locked)
  }
}

struct CourierGlass: NSViewRepresentable {
  func makeNSView(context: Context) -> NSVisualEffectView {
    let view = NSVisualEffectView()
    view.material = .hudWindow; view.blendingMode = .behindWindow; view.state = .active
    return view
  }
  func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
