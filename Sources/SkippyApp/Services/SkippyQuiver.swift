import AppKit
import Carbon
import Combine
import QuartzCore

import SkippyCore

extension NSWindow.Level {
  // Keep the workspace above app windows while allowing macOS menus and pickers to cover it.
  static let skippyLauncher = Self(rawValue: NSWindow.Level.statusBar.rawValue + 3)
  static let skippyTool = Self(rawValue: skippyLauncher.rawValue - 2)
}

enum SkippySize: String, CaseIterable {
  case small = "Small", standard = "Medium", large = "Large"
  var scale: CGFloat {
    switch self {
    case .small: 0.8
    case .standard: 1
    case .large: 1.25
    }
  }
}

/// Keep the primary mark at the outside end of the strip when secondary buttons appear.
/// The menu bar uses a native status button to open the shared Tool Drawer.
@MainActor final class SkippyQuiver: NSObject, ObservableObject {
  static let shared = SkippyQuiver(defaults: .standard, shelf: .shared, tools: .shared)
  @Published var surface: QuiverSurface {
    didSet { defaults.set(surface.rawValue, forKey: "skippy.surface"); if installed { attach() } }
  }
  /// Presets kept for older settings and the menu. `scale` is the source of truth.
  var size: SkippySize {
    get { SkippySize.allCases.min { abs($0.scale - scale) < abs($1.scale - scale) } ?? .standard }
    set { scale = newValue.scale }
  }
  static let scaleRange: ClosedRange<CGFloat> = 0.7...1.6
  @Published var scale: CGFloat {
    didSet {
      // Assigning inside didSet does not re-run the observer, so clamp and carry on.
      let clamped = Self.clampScale(scale)
      if clamped != scale { scale = clamped }
      defaults.set(Double(scale), forKey: "skippy.scale")
      defaults.set(size.rawValue, forKey: "skippy.size")
      if installed, oldValue != scale { scheduleScaleLayout() }
    }
  }
  private var scaleWork: DispatchWorkItem?
  /// How many tools Scout shows when opened. Pins fill these places first and always show, however many
  /// there are; every other tool waits in the Tool Drawer behind More.
  static let toolCountRange = 1...12
  static let defaultShownTools: [NotchModule] = [.fileShelf, .calculator, .timer, .color]
  static let moreID = "skippy.more"
  @Published var visibleToolCount: Int {
    didSet {
      let clamped = min(max(visibleToolCount, Self.toolCountRange.lowerBound), Self.toolCountRange.upperBound)
      if clamped != visibleToolCount { visibleToolCount = clamped }
      defaults.set(visibleToolCount, forKey: "skippy.visibleToolCount")
      if installed, oldValue != visibleToolCount { layout() }
    }
  }
  static func clampScale(_ value: CGFloat) -> CGFloat {
    min(max(value, scaleRange.lowerBound), scaleRange.upperBound)
  }
  private(set) var unfolded = false
  private(set) var strip = QuiverStrip()
  private var status: NSStatusItem?
  private var statusPress: Timer?
  private var statusDragMonitor: Any?
  private var floating: NSPanel?
  private var subscriptions = Set<AnyCancellable>()
  private var foldWork: DispatchWorkItem?
  private var dockHover: DockHover?
  private var dockTile: CGRect?
  private var settingsPresented = false
  var acceptsWorkspaceActions: Bool { !settingsPresented && !dragging }
  private var installed = false
  private var dragging = false
  private var draggedMark: CGRect?
  private var skipLandingMotion = false
  private var attachmentOrigin: CGRect?
  private var attachmentHint: NSPanel?
  private var handoffPanel: NSPanel?
  private var pinDiameter: CGFloat { (46 * scale).rounded() }
  private var regularDiameter: CGFloat { (38 * scale).rounded() }
  private var activePin: String?
  private var suppressedPreview: NotchModule?
  private var lastLaunchedApp: String?
  private var revealingPins = false
  private var launcherHeldOpen = false
  private var dismissedOutside = false
  private var clickMonitors: [Any] = []
  private var draggedToolOffsets: [String: [String: CGPoint]] = [:]
  private var lastPointer: CGPoint?
  private var progress: CGFloat = 0
  private var motion: Timer?
  private var pointerMonitor: Any?
  private var keyboardMonitor: Any?
  private var focusedIndex = 0
  private var previewWork: DispatchWorkItem?
  private var pinPreviewWork: DispatchWorkItem?
  private var satellites: [String: NSPanel] = [:]
  private var satelliteOrder: [String: Int] = [:]
  private var dragTimer: Timer?
  private var dockPullMonitor: Any?
  private var satelliteMotion: [String: Timer] = [:]
  private var satelliteHome: [String: CGRect] = [:]
  private var updatingSatellites = false
  private var quickPins: QuickPinStore { tools.launcherPins }
  private weak var previewTarget: NSButton?
  private var arrowModules: [NSButton: NotchModule] = [:]
  private var icons: [NSButton] = []
  private var inlinePinCount = 0
  private var collapsingCatalogue = false
  private var persistentInlineCount = 0
  private var mark: QuiverMark?
  private var center = CGPoint.zero
  private var height: CGFloat = 34
  private var growsRight = false
  /// Sidebars stack upward when Scout sits too low for its tools below it.
  private var growsUp = false
  private var screenBounds = CGRect.zero
  private let defaults: UserDefaults
  private let shelf: DropPopupController
  private let tools: NotchToolStore
  private var cell: CGFloat { QuiverGeometry.cell(for: surface, scale: scale) }
  var hoverPreviewsEnabled: Bool { defaults.object(forKey: "skippy.hoverArrowPreviews") as? Bool ?? true }
  /// Coalesce slider ticks so dragging the size control re-lays the launcher at most once per frame.
  private func scheduleScaleLayout() {
    scaleWork?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.scaleWork = nil
      self.layout()
      if self.surface == .floating {
        // Satellites keep their pixel size until rebuilt.
        self.resetSatelliteMotion()
        for panel in self.satellites.values { panel.orderOut(nil) }
        self.satellites.removeAll()
        self.rebuildSatellites()
      }
    }
    scaleWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60, execute: work)
  }

  func nudgeSize(_ step: CGFloat) {
    scale = Self.clampScale(((scale + step) * 20).rounded() / 20)
  }
  private var display: NSScreen? {
    NSScreen.screens.first { DropPopupController.displayID(for: $0) == defaults.string(forKey: "skippy.display") } ?? NSScreen.main
  }
  private var launcherScreen: NSScreen? {
    if surface == .menu, let screen = status?.button?.window?.screen { return screen }
    if surface == .dock, let dockTile {
      return NSScreen.screens.first { $0.frame.intersects(dockTile) } ?? display
    }
    return display
  }
  init(defaults: UserDefaults, shelf: DropPopupController, tools: NotchToolStore) {
    self.defaults = defaults; self.shelf = shelf; self.tools = tools
    draggedToolOffsets = defaults.data(forKey: "skippy.toolPositions").flatMap {
      try? JSONDecoder().decode([String: [String: CGPoint]].self, from: $0)
    } ?? [:]
    let legacy = SkippySize(rawValue: defaults.string(forKey: "skippy.size") ?? "") ?? .standard
    scale = Self.clampScale((defaults.object(forKey: "skippy.scale") as? Double).map { CGFloat($0) } ?? legacy.scale)
    surface = QuiverSurface(rawValue: defaults.string(forKey: "skippy.surface") ?? "") ?? .floating
    let storedCount = defaults.object(forKey: "skippy.visibleToolCount") as? Int ?? 4
    visibleToolCount = min(max(storedCount, Self.toolCountRange.lowerBound), Self.toolCountRange.upperBound)
    super.init()
  }

  func install() {
    guard !installed else { return }
    installed = true
    shelf.quiverFloating = { [weak self] in self?.surface == .floating }
    shelf.quiverSideRail = { [weak self] in self?.surface.isSideBar ?? false }
    shelf.quiverAnchor = { [weak self] in self?.anchor }
    shelf.quiverObstacles = { [weak self] essentialOnly in
      guard let self else { return [] }
      let frames = self.satellites.compactMap { id, panel -> CGRect? in
        guard panel.isVisible, !essentialOnly || id == self.shelf.arrowSourcePin else { return nil }
        return panel.frame
      }
      let protected = frames + [self.anchor].compactMap { $0 }
      if !essentialOnly, self.launcherHeldOpen, !protected.isEmpty {
        return [protected.reduce(CGRect.null) { $0.union($1) }]
      }
      return protected
    }
    shelf.quiverDropAnchor = { [weak self] point in
      guard let self, !self.settingsPresented else { return nil }
      let candidate = self.surface == .dock && self.floating?.isVisible != true ? self.dockTile : self.anchor
      // A generous catch zone: the shelf opens as soon as the held file reaches Scout's halo.
      // Dock neighbours sit close, so the Dock tile keeps a tight zone.
      let halo: CGFloat = candidate == self.dockTile ? -3 : -18
      return candidate.flatMap { $0.insetBy(dx: halo, dy: halo).contains(point) ? $0 : nil }
    }
    shelf.quiverProximity = { [weak self] point in
      guard let self, let mark = self.mark else { return }
      guard let point, let anchor = self.anchor else { mark.catching = false; mark.look = .zero; return }
      let distance = hypot(point.x - anchor.midX, point.y - anchor.midY)
      mark.catching = distance < 140
      if distance < 260, !SkippyMotion.reduced {
        mark.look = CGPoint(x: max(-1, min(1, (point.x - anchor.midX) / 120)), y: max(-1, min(1, (point.y - anchor.midY) / 120)))
      }
    }
    installOutsideClickMonitors()
    shelf.arrowGeometryChanged = { [weak self] in
      guard let self else { return }
      self.updateIndicators()
      self.showSatellites()
      if self.shelf.arrowSourcePin == nil && !self.stripContainsPointer { self.scheduleFold() }
    }
    shelf.quiverPanelPointer = { [weak self] inside in
      guard let self else { return }
      if inside { self.foldWork?.cancel(); self.foldWork = nil }
      else if !self.stripContainsPointer { self.hover(false) }
    }
    strip.pointer = { [weak self] inside in
      self?.hover(inside)
    }
    strip.pointerMoved = { [weak self] in
      self?.followPointer()
      self?.trackArrow(pointerMoved: true)
    }
    attach()
    quickPins.$pins.combineLatest(quickPins.$alwaysVisible).dropFirst()
      .receive(on: RunLoop.main).sink { [weak self] _ in self?.layout() }.store(in: &subscriptions)
    NotificationCenter.default.publisher(for: NSWindow.didMoveNotification)
      .sink { [weak self] notification in
        guard let self, !self.dragging, !self.updatingSatellites,
          let window = notification.object as? NSWindow, window.isVisible,
          let pin = self.satellites.first(where: { $0.value === window })?.key,
          self.satelliteHome[pin] == nil else { return }
        self.shelf.movePinAnchor(pin, to: window.frame)
      }.store(in: &subscriptions)
    SkinStore.shared.$skin.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.layout() }.store(in: &subscriptions)
    FileIcons.shared.changes.filter { $0.pathExtension == "app" }
      .debounce(for: .milliseconds(80), scheduler: RunLoop.main)
      .sink { [weak self] _ in self?.layout() }.store(in: &subscriptions)
    tools.$pinnedApps.receive(on: RunLoop.main).sink { [weak self] _ in self?.layout() }.store(in: &subscriptions)
    tools.$macros.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in self?.layout() }.store(in: &subscriptions)
    NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
      .sink { [weak self] _ in
        guard let self, self.keyboardMonitor != nil else { return }
        self.endKeyboardBrowsing(); self.closeLauncher()
      }.store(in: &subscriptions)
    NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
      .receive(on: RunLoop.main).sink { [weak self] _ in self?.layout() }.store(in: &subscriptions)
    NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
      .receive(on: RunLoop.main).sink { [weak self] _ in
        guard let self, !self.settingsPresented, !self.dragging else { return }
        if self.floating?.isVisible == true { self.floating?.orderFrontRegardless() }
        self.satellites.values.filter(\.isVisible).forEach { $0.orderFrontRegardless() }
      }.store(in: &subscriptions)
  }

  var anchor: CGRect? {
    if let draggedMark { return draggedMark }
    if surface == .menu { return menuBarAnchor() }
    if let mark, let window = mark.window, window.isVisible {
      return window.convertToScreen(mark.convert(mark.bounds, to: nil))
    }
    if surface == .dock, let dockTile { return dockTile }
    guard let screen = display else { return nil }
    let v = screen.visibleFrame, f = screen.frame
    let x = v.minX > f.minX + 8 ? v.minX : (v.maxX < f.maxX - 8 ? v.maxX : v.midX)
    let y = x == v.midX ? v.minY : v.midY
    return CGRect(x: x, y: y, width: 1, height: 1)
  }

  private func menuBarAnchor(at pointer: CGPoint? = nil) -> CGRect? {
    let buttonFrame = status?.button.flatMap { button in
      button.window.map { $0.convertToScreen(button.convert(button.bounds, to: nil)) }
    }
    let buttonScreen = buttonFrame.flatMap { rect in
      NSScreen.screens.first {
        rect.width > 0 && rect.height > 0 && rect.midX >= $0.frame.minX && rect.midX < $0.frame.maxX
          && rect.midY > $0.frame.maxY - max(64, $0.safeAreaInsets.top)
          && rect.midY <= $0.frame.maxY
      }
    }
    if let pointer, let screen = NSScreen.screens.first(where: {
      $0.frame.contains(pointer) && pointer.y >= $0.frame.maxY - max(NSStatusBar.system.thickness, $0.safeAreaInsets.top)
    }), screen != buttonScreen {
      return CGRect(x: pointer.x - 0.5, y: pointer.y - 0.5, width: 1, height: 1)
    }
    if buttonScreen != nil, let buttonFrame { return buttonFrame }
    guard let screen = display else { return nil }
    return CGRect(x: screen.visibleFrame.maxX - 1, y: screen.frame.maxY - 1, width: 1, height: 1)
  }

  private func attach() {
    let origin = attachmentOrigin
    attachmentOrigin = nil
    let movingGroup = skipLandingMotion
    skipLandingMotion = false
    endKeyboardBrowsing()
    statusPress?.invalidate(); statusPress = nil
    if let statusDragMonitor {
      NSEvent.removeMonitor(statusDragMonitor)
      self.statusDragMonitor = nil
    }
    foldWork?.cancel(); foldWork = nil; previewWork?.cancel(); pinPreviewWork?.cancel(); motion?.invalidate()
    if let pointerMonitor { NSEvent.removeMonitor(pointerMonitor); self.pointerMonitor = nil }
    unfolded = false; revealingPins = false; dismissedOutside = false; collapsingCatalogue = false; progress = 0
    shelf.dismiss()
    strip.removeFromSuperview()
    if let status { NSStatusBar.system.removeStatusItem(status); self.status = nil }
    floating?.orderOut(nil); floating = nil
    resetSatelliteMotion()
    for satellite in satellites.values { satellite.orderOut(nil) }
    activePin = nil
    dockHover?.stop(); dockHover = nil; dockTile = nil
    installDockPull()
    if surface == .dock {
      NSApp.setActivationPolicy(.regular)
      dockHover = DockHover(entered: { [weak self] tile in self?.enterDockTile(tile) },
                            left: { [weak self] in
                              self?.mark?.setDockEntry(false)
                              self?.hover(false)
                            })
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
        guard let self, self.surface == .dock, self.dockTile == nil,
          self.launcherHeldOpen || self.quickPins.pins.contains(where: self.quickPins.isAlwaysVisible),
          let tile = DockHover.tileFrame() else { return }
        self.dockTile = tile
        self.layout()
        if self.launcherHeldOpen { self.setUnfolded(true); self.floating?.orderFrontRegardless() }
      }
    } else { AppController.shared.restoreAccessoryPolicyIfPossible() }
    if surface == .menu {
      let item = NSStatusBar.system.statusItem(withLength: cell)
      if let button = item.button {
        let image = SkippyMascot.portrait.copy() as? NSImage
        let side = min(cell, NSStatusBar.system.thickness) * 0.84
        image?.size = CGSize(width: side, height: side)
        button.image = image
        button.target = self
        button.action = #selector(pressStatusItem(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.setAccessibilityLabel("Skippy, browse tools")
        statusDragMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self, weak button] event in
          if let button, let window = button.window, event.window === window {
            self?.watchStatusDrag(from: window.convertPoint(toScreen: event.locationInWindow), button: button)
          }
          return event
        }
      }
      status = item
    } else {
      let p = ShelfPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      p.title = "Skippy launcher"; p.level = .skippyLauncher; p.hidesOnDeactivate = false
      p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
      p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = surface != .floating; p.isReleasedWhenClosed = false
      p.acceptsMouseMovedEvents = true
      p.contentView = strip; floating = p
    }
    layout()
    if surface == .menu && launcherHeldOpen { holdLauncherOpen() }
    if let origin, !settingsPresented, surface == .menu || surface == .dock {
      animateSystemHandoff(from: origin)
    }
    if surface != .dock, !settingsPresented, let panel = floating {
      let animate = !movingGroup && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      let destination = panel.frame
      panel.alphaValue = animate && origin == nil ? 0 : 1
      if animate, let origin { panel.setFrame(origin, display: true) }
      panel.orderFrontRegardless()
      showSatellites()
      let revealAfterLanding = { [weak self, weak panel] in
        guard let self, let panel, self.floating === panel, panel.isVisible,
          origin != nil || self.launcherHeldOpen else { return }
        if self.launcherHeldOpen { self.holdLauncherOpen() }
        else if panel.frame.contains(NSEvent.mouseLocation) { self.hover(true) }
      }
      if animate {
        NSAnimationContext.runAnimationGroup({ context in
          context.duration = origin == nil ? 0.14 : 0.24
          context.timingFunction = CAMediaTimingFunction(name: .easeOut)
          if origin != nil { panel.animator().setFrame(destination, display: true) }
          panel.animator().alphaValue = 1
        }, completionHandler: {
          MainActor.assumeIsolated { revealAfterLanding() }
        })
      } else {
        revealAfterLanding()
      }
    }
  }

  func enterDockTile(_ tile: CGRect) {
    guard surface == .dock, !settingsPresented else { return }
    dockTile = tile
    if DragMonitor.shared.isDragging { return }
    layout()
    mark?.setDockEntry(true)
    hover(true)
    if unfolded || persistentInlineCount > 0 { floating?.orderFrontRegardless() }
  }

  func openFromDock() {
    guard installed, !dragging, NSApp.modalWindow == nil else { return }
    AppController.shared.closeSettingsForLauncher()
    let pointer = NSEvent.mouseLocation
    let edge = DockHover.edge
    let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? display
    let tile = DockHover.tileFrame(containing: pointer, searchAll: false)
      ?? DockHover.clickAnchor(at: pointer) ?? DockHover.tileFrame() ?? dockTile
    let source = tile ?? screen.map { screen in
      let frame = screen.frame
      switch edge {
      case .minXEdge: return CGRect(x: frame.minX, y: frame.midY, width: 1, height: 1)
      case .maxXEdge: return CGRect(x: frame.maxX - 1, y: frame.midY, width: 1, height: 1)
      default: return CGRect(x: frame.midX, y: frame.minY, width: 1, height: 1)
      }
    }
    guard let source else { return }
    dockTile = source
    endKeyboardBrowsing()
    previewWork?.cancel()
    pinPreviewWork?.cancel()
    shelf.toggleSystemToolDrawer(at: source, edge: edge)
  }

  @objc private func pressStatusItem(_ button: NSStatusBarButton) {
    guard !dragging else { return }
    if NSApp.currentEvent?.type == .rightMouseUp {
      menu().popUp(positioning: nil, at: CGPoint(x: 0, y: 0), in: button)
      return
    }
    openFromMenuBar(at: NSEvent.mouseLocation)
  }

  private func watchStatusDrag(from point: CGPoint, button: NSStatusBarButton) {
    statusPress?.invalidate()
    let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self, weak button] timer in
      MainActor.assumeIsolated {
        guard let self, let button, self.status?.button === button else { timer.invalidate(); return }
        let pointer = NSEvent.mouseLocation
        let moved = hypot(pointer.x - point.x, pointer.y - point.y) > 4
        let released = NSEvent.pressedMouseButtons & 1 == 0
        guard moved || released else { return }
        timer.invalidate()
        self.statusPress = nil
        if moved, !released, let frame = self.menuBarAnchor(at: point) {
          self.beginLauncherDrag(markFrame: frame, grip: point, window: button.window)
        }
      }
    }
    statusPress = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  private func openFromMenuBar(at pointer: CGPoint? = nil) {
    guard !dragging, NSApp.modalWindow == nil, let source = menuBarAnchor(at: pointer) else { return }
    AppController.shared.closeSettingsForLauncher()
    endKeyboardBrowsing()
    previewWork?.cancel()
    shelf.toggleSystemToolDrawer(at: source, edge: .maxYEdge)
  }

  func suspendForCapture() -> () -> Void {
    let hidden = settingsPresented
    let heldOpen = launcherHeldOpen
    setSettingsPresented(true)
    return { [weak self] in
      guard let self else { return }
      self.setSettingsPresented(hidden)
      if !hidden, heldOpen {
        self.holdLauncherOpen()
        self.floating?.orderFrontRegardless()
      }
    }
  }

  func setSettingsPresented(_ shown: Bool) {
    settingsPresented = shown
    guard installed else { return }
    if shown {
      endKeyboardBrowsing()
      launcherHeldOpen = false
      revealingPins = false
      previewWork?.cancel(); pinPreviewWork?.cancel(); foldWork?.cancel(); foldWork = nil
      setUnfolded(false)
      floating?.orderOut(nil)
      for satellite in satellites.values { satellite.orderOut(nil) }
    } else {
      if surface != .dock || persistentInlineCount > 0 { floating?.orderFrontRegardless() }
      showSatellites()
    }
  }

  func hover(_ inside: Bool) {
    guard !settingsPresented, !dragging, keyboardMonitor == nil else { return }
    if inside {
      if dismissedOutside {
        dismissedOutside = false
        render()
      }
      lastPointer = NSEvent.mouseLocation
      foldWork?.cancel()
      foldWork = nil
      revealingPins = true
      if surface != .floating, inlinePinCount > persistentInlineCount { setUnfolded(true) }
      else { showSatellites() }
    } else {
      (previewTarget as? ArrowButton)?.pointing = false
      previewTarget = nil
      previewWork?.cancel()
      scheduleFold()
    }
  }

  private func scheduleFold() {
    guard foldWork == nil, unfolded || revealingPins else { return }
    let work = DispatchWorkItem { [weak self] in
      guard let self else { return }
      self.foldWork = nil
      guard !DragMonitor.shared.isDragging, !self.shelf.isLauncherDropActive else { return }
      let pointer = NSEvent.mouseLocation
      if let frame = self.shelf.presentationFrame, frame.contains(pointer) { return }
      if self.stripContainsPointer { self.trackArrow(); return }
      self.shelf.dismissArrowPreview()
      if self.launcherHeldOpen || (self.surface != .floating && self.shelf.arrowSourcePin != nil
        && self.shelf.presentationFrame != nil && !self.shelf.isArrowPreview) { return }
      self.revealingPins = false
      self.setUnfolded(false)
      self.showSatellites()
    }
    foldWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: work)
  }

  func toggleLauncherRetention() {
    launcherHeldOpen ? closeLauncher() : holdLauncherOpen()
  }

  private func holdLauncherOpen() {
    launcherHeldOpen = true
    collapsingCatalogue = false
    dismissedOutside = false
    foldWork?.cancel(); foldWork = nil
    setUnfolded(true)
    render()
    showSatellites()
  }

  private func closeLauncher() {
    collapsingCatalogue = launcherHeldOpen && progress > 0
    launcherHeldOpen = false
    revealingPins = false
    foldWork?.cancel(); foldWork = nil
    pinPreviewWork?.cancel(); previewWork?.cancel()
    shelf.dismissArrowPreview()
    shelf.dismissFromLauncher()
    setUnfolded(false)
    showSatellites()
  }

  private func installOutsideClickMonitors() {
    let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] event in
      MainActor.assumeIsolated {
        guard let location = event.cgEvent?.location, let top = NSScreen.screens.first?.frame.maxY else { return }
        self?.outsideClick(at: CGPoint(x: location.x, y: top - location.y), timestamp: event.timestamp)
      }
    }) { clickMonitors.append(monitor) }
    if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
      if let window = event.window {
        self?.outsideClick(at: window.convertPoint(toScreen: event.locationInWindow), timestamp: event.timestamp)
      }
      return event
    }) { clickMonitors.append(monitor) }
  }

  func outsideClick(at point: CGPoint, timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime) {
    guard !settingsPresented, !dragging, !DragMonitor.shared.isDragging,
          anchor?.contains(point) != true, !satellites.values.contains(where: { $0.isVisible && $0.frame.contains(point) }),
          dockTile?.contains(point) != true,
          surface == .floating || floating?.isVisible != true || floating?.frame.contains(point) != true,
          shelf.dismissForOutsideClick(at: point, timestamp: timestamp) else { return }
    dismissedOutside = true
    endKeyboardBrowsing()
    closeLauncher()
    render()
  }

  private func setUnfolded(_ open: Bool) {
    guard open != unfolded else { return }
    unfolded = open
    showSatellites()
    if open {
      // A status item can receive pointer motion through the menu-bar hosting process.
      pointerMonitor = surface == .floating ? nil : NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
        MainActor.assumeIsolated { self?.trackArrow(pointerMoved: true) }
      }
    } else if let pointerMonitor {
      NSEvent.removeMonitor(pointerMonitor); self.pointerMonitor = nil
    }
    motion?.invalidate()
    let target: CGFloat = open ? 1 : 0
    let start = progress
    let began = ProcessInfo.processInfo.systemUptime
    let duration = max(0.06, Double(abs(target - start)) * (open ? 0.28 : 0.20))
    func finish() {
      if !open { collapsingCatalogue = false }
      progress = target; render(); motion?.invalidate(); motion = nil
      if !open && surface == .dock && (persistentInlineCount == 0 || dismissedOutside) { floating?.orderOut(nil) }
    }
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { finish(); return }
    let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { [weak self] timer in
      MainActor.assumeIsolated {
        guard let self else { timer.invalidate(); return }
        let t = min(1, (ProcessInfo.processInfo.systemUptime - began) / duration)
        if t == 1 {
          if !open { self.collapsingCatalogue = false }
          self.progress = target; self.render(); self.trackArrow(); timer.invalidate(); self.motion = nil
          if !open && self.surface == .dock && (self.persistentInlineCount == 0 || self.dismissedOutside) { self.floating?.orderOut(nil) }
        } else {
          let eased = open ? 1 - pow(1 - t, 3) : t * t * (3 - 2 * t)
          self.progress = start + (target - start) * CGFloat(eased)
          self.render()
        }
      }
    }
    motion = timer
    RunLoop.main.add(timer, forMode: .common)
  }

  private var stripContainsPointer: Bool {
    let pointer = NSEvent.mouseLocation
    if satellites.values.contains(where: { $0.isVisible && $0.frame.contains(pointer) }) { return true }
    guard let window = strip.window, window.isVisible else { return false }
    let local = strip.convert(window.convertPoint(fromScreen: pointer), from: nil)
    if surface != .floating { return strip.bounds.contains(local) }
    return mark?.frame.contains(local) == true
  }

  private func trackArrow(pointerMoved: Bool = false) {
    guard (unfolded || persistentInlineCount > 0), keyboardMonitor == nil, let window = strip.window else { return }
    let pointer = NSEvent.mouseLocation
    if pointerMoved, pointer != lastPointer {
      lastPointer = pointer
      if !stripContainsPointer, shelf.presentationFrame?.contains(pointer) != true { scheduleFold() }
    }
    let point = strip.convert(window.convertPoint(fromScreen: pointer), from: nil)
    let button = icons.first { !$0.isHidden && $0.isEnabled && $0.frame.contains(point) }
    if pointerMoved, button.flatMap({ arrowModules[$0] }) != suppressedPreview { suppressedPreview = nil }
    guard previewTarget !== button else { return }
    previewWork?.cancel()
    (previewTarget as? ArrowButton)?.pointing = false
    (button as? ArrowButton)?.pointing = true
    previewTarget = button
    guard hoverPreviewsEnabled, let button, let module = arrowModules[button],
      button.identifier != nil || !launcherHeldOpen, module != suppressedPreview else { return }
    let work = DispatchWorkItem { [weak self, weak button] in
      guard let self, let button, let window = button.window, button.isEnabled else { return }
      let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
      guard rect.contains(NSEvent.mouseLocation) else { return }
      self.shelf.previewArrow(module, at: self.toolAnchor(rect), source: rect, pin: button.identifier?.rawValue)
    }
    previewWork = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.13, execute: work)
  }

  private func show(_ module: NotchModule, from view: NSView? = nil) {
    let rect = view.flatMap { v in v.window.map { $0.convertToScreen(v.convert(v.bounds, to: nil)) } } ?? anchor
    endKeyboardBrowsing()
    let pin = view?.identifier?.rawValue
    pinPreviewWork?.cancel(); previewWork?.cancel()
    suppressedPreview = shelf.isVisible && shelf.activeModule == module && !shelf.isArrowPreview ? module : nil
    shelf.toggleLauncherTool(module, at: rect.map { pin == nil ? toolAnchor($0) : $0 }, source: rect, pin: pin)
  }

  func toolAnchor(_ button: CGRect) -> CGRect {
    guard let f = floating?.frame, surface == .floating else { return button }
    return CGRect(x: button.minX, y: f.minY, width: button.width, height: f.height)
  }

  func menu(fromDock: Bool = false) -> NSMenu {
    let menu = NSMenu()
    let openDrawer = {
      if fromDock || self.surface == .dock { self.openFromDock() }
      else { self.openArrowFinder() }
    }
    menu.addItem(CourierMenuAction("Open Skippy", action: openDrawer))
    menu.addItem(CourierMenuAction("Find a tool…", action: openDrawer))
    if launcherHeldOpen { menu.addItem(CourierMenuAction("Close launcher") { self.closeLauncher() }) }
    let arrows = NSMenu()
    for module in NotchModule.allCases where module != .dashboard {
      arrows.addItem(CourierMenuAction(module.title) { self.show(module) })
    }
    if !tools.launcherApps.isEmpty {
      arrows.addItem(.separator())
      for app in tools.launcherApps { arrows.addItem(CourierMenuAction(app.name) { self.toggleApp(app) }) }
    }
    let all = NSMenuItem(title: "All tools", action: nil, keyEquivalent: ""); all.submenu = arrows; menu.addItem(all)
    let places = NSMenu()
    for place in QuiverSurface.allCases {
      let item = CourierMenuAction(place.rawValue) {
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) {
          self.defaults.set(DropPopupController.displayID(for: screen), forKey: "skippy.display")
        }
        self.surface = place
      }
      item.state = surface == place ? .on : .off; places.addItem(item)
    }
    let position = NSMenuItem(title: "Attach to", action: nil, keyEquivalent: "")
    position.submenu = places; menu.addItem(position)
    menu.addItem(.separator())
    if surface != .floating {
      menu.addItem(CourierMenuAction("Detach to floating") { self.surface = .floating })
    }
    menu.addItem(CourierMenuAction("Reset Button Positions") { [weak self] in self?.resetButtonPositions() })
    let sizes = NSMenu()
    sizes.addItem(CourierMenuAction("Bigger") { self.nudgeSize(0.1) })
    sizes.addItem(CourierMenuAction("Smaller") { self.nudgeSize(-0.1) })
    sizes.addItem(.separator())
    for preset in SkippySize.allCases {
      let item = CourierMenuAction(preset.rawValue) { self.size = preset }
      item.state = abs(scale - preset.scale) < 0.01 ? .on : .off
      sizes.addItem(item)
    }
    let sizeItem = NSMenuItem(title: "Size", action: nil, keyEquivalent: ""); sizeItem.submenu = sizes; menu.addItem(sizeItem)
    menu.addItem(CourierMenuAction("Settings…") { AppController.shared.openPreferences() })
    menu.addItem(CourierMenuAction("Quit Skippy") { NSApp.terminate(nil) })
    return menu
  }

  func resetButtonPositions() {
    draggedToolOffsets.removeAll()
    defaults.removeObject(forKey: "skippy.toolPositions")
    quickPins.resetOffsets()
    rebuildSatellites()
  }

  private func layout() {
    guard !dragging else { return }
    if surface == .dock && dockTile == nil {
      guard quickPins.pins.contains(where: quickPins.isAlwaysVisible),
        let tile = DockHover.tileFrame() else { return }
      dockTile = tile
    }
    guard let screen = launcherScreen else { return }
    previewWork?.cancel()
    pinPreviewWork?.cancel()
    let visible = screen.visibleFrame
    let px = CGFloat(defaults.object(forKey: "skippy.x") as? Double ?? 0.72)
    let py = CGFloat(defaults.object(forKey: "skippy.y") as? Double ?? 0.70)
    center = CGPoint(x: visible.minX + visible.width * px, y: visible.minY + visible.height * py)
    let standardHeight = QuiverGeometry.barHeight
    height = surface == .menu ? NSStatusBar.system.thickness : (standardHeight * scale).rounded()
    switch surface {
    case .left: center.x = visible.minX + cell / 2
    case .right: center.x = visible.maxX - cell / 2
    case .top: center.y = visible.maxY - height / 2
    case .bottom: center.y = visible.minY + height / 2
    case .dock:
      if let tile = dockTile {
        center = CGPoint(x: min(max(tile.midX, visible.minX + cell / 2), visible.maxX - cell / 2),
          y: min(max(tile.midY, visible.minY + height / 2), visible.maxY - height / 2))
      }
    case .notch:
      let top = QuiverGeometry.notchTop(visible: visible, screen: screen.frame, safeTopInset: screen.safeAreaInsets.top)
      center = CGPoint(x: screen.frame.midX, y: top - height / 2)
    default: break
    }
    growsRight = surface != .menu && center.x <= visible.midX
    screenBounds = visible
    center.x = min(max(center.x, visible.minX + cell / 2), visible.maxX - cell / 2)
    center.y = min(max(center.y, screen.frame.minY + height / 2), screen.frame.maxY - height / 2)
    if surface == .floating {
      // Tools use an inward arc at the edges, so only Scout needs room on every side.
      let radius = (QuiverGeometry.floatingDiameter * scale).rounded() / 2
      center.x = min(max(center.x, visible.minX + radius), visible.maxX - radius)
      center.y = min(max(center.y, visible.minY + radius), visible.maxY - radius)
    }
    strip.wantsLayer = true
    strip.layer?.masksToBounds = surface != .floating
    strip.layer?.cornerCurve = .continuous
    strip.layer?.cornerRadius = surface == .menu ? 5 : height / 2
    strip.subviews.forEach { $0.removeFromSuperview() }
    let dark = SkinStore.shared.skin == .night
    strip.installBackdrop(surface == .menu || surface == .floating ? nil : {
      let glass = SkippyGlassView(frame: strip.bounds)
      glass.dark = dark || surface == .notch
      glass.solidBlack = surface == .notch
      return glass
    }())
    strip.vertical = surface.isSideBar
    icons.removeAll(); arrowModules.removeAll(); previewTarget = nil
    let directIDs = Set(quickPins.pins.map(\.id))
    let space = growsRight ? visible.maxX - center.x : center.x - visible.minX
    let capacity: Int
    growsUp = false
    if surface.isSideBar {
      let below = QuiverGeometry.sidebarPinCapacity(at: center.y, within: visible, cellHeight: height)
      let above = QuiverGeometry.sidebarPinCapacityAbove(at: center.y, within: visible, cellHeight: height)
      let wanted = max(visibleToolCount, quickPins.pins.count)
      growsUp = below < wanted && above > below
      capacity = growsUp ? above : below
    }
    else if surface == .menu { capacity = 0 }
    else if surface == .notch { capacity = max(0, 2 * Int((visible.width / 2 - cell / 2 - 8 * scale) / cell) - 1) }
    else { capacity = max(0, Int((space - cell / 2) / cell) - 1) }
    let barPins = surface == .floating ? [] : quickPins.pins.filter { pin in
      pin.module != nil || tools.pinnedApps.contains { $0.id == pin.id } || tools.macros.contains { $0.shortcutID == pin.id }
    }
    let permanent = barPins.filter(quickPins.isAlwaysVisible)
    let inlinePins = (permanent + barPins.filter { !quickPins.isAlwaysVisible($0) }).prefix(capacity)
    inlinePinCount = inlinePins.count
    persistentInlineCount = min(permanent.count, inlinePinCount)
    let tileSize = surface == .menu ? 18 : (min(cell, height) * 0.7).rounded()
    let indicator: ArrowButton.Edge = surface == .left ? .leading : surface == .right ? .trailing
      : surface == .top || surface == .notch || surface == .menu ? .top : .bottom
    func addTool(_ module: NotchModule, pin: QuickPin? = nil) {
      let image = surface == .menu ? NSImage(systemSymbolName: module.symbol, accessibilityDescription: nil)
        : SkippyIcon.tile(module, size: tileSize)
      let button = strip.addIcon(module.title, image: image,
        frame: .zero, inMenu: surface == .menu) { [weak self] view in self?.show(module, from: view) }
      button.identifier = pin.map { NSUserInterfaceItemIdentifier($0.id) }
      button.pinMenu = { [weak self] in self?.pinMenu(for: module.id) }
      button.indicatorEdge = indicator
      button.accent = module.hue.base
      arrowModules[button] = module
      icons.append(button)
    }
    for pin in inlinePins {
      if let module = pin.module { addTool(module, pin: pin) }
      else if let app = tools.pinnedApps.first(where: { $0.id == pin.id }) {
        let image = SkippyIcon.appTile(tools.icon(for: app), size: tileSize)
        let button = strip.addIcon(app.name, image: image, frame: .zero, inMenu: surface == .menu) { [weak self] _ in
          self?.toggleApp(app)
        }
        button.identifier = NSUserInterfaceItemIdentifier(pin.id)
        button.pinMenu = { [weak self] in self?.pinMenu(for: app.id) }
        button.indicatorEdge = indicator
        button.showsName = true
        icons.append(button)
      } else if let macro = tools.macros.first(where: { $0.shortcutID == pin.id }) {
        let button = strip.addIcon(macro.name, image: satelliteImage(module: nil, app: nil, diameter: tileSize, command: true),
          frame: .zero, inMenu: false) { [weak self] _ in self?.tools.runMacro(macro) }
        button.identifier = NSUserInterfaceItemIdentifier(pin.id)
        button.pinMenu = { [weak self] in self?.pinMenu(for: pin.id) }
        button.showsName = true
        icons.append(button)
      }
    }
    if surface != .floating && surface != .menu {
      let remaining = shownCatalog.filter { !directIDs.contains($0.id) }
      for entry in remaining.prefix(max(0, min(capacity, visibleToolCount) - inlinePinCount)) {
        if let module = entry.module { addTool(module) }
      }
      let more = strip.addIcon("More tools", image: surface == .menu
        ? NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
        : SkippyIcon.moreTile(size: tileSize, dark: dark || surface == .notch),
        frame: .zero, inMenu: surface == .menu) { [weak self] _ in self?.openArrowFinder() }
      more.showsName = true
      more.indicatorEdge = indicator
      icons.append(more)
    }
    for icon in icons where surface == .menu { icon.contentTintColor = .labelColor }
    strip.layer?.backgroundColor = NSColor.clear.cgColor
    strip.layer?.borderWidth = 0
    let mark = QuiverMark(frame: .zero)
    self.mark = mark
    mark.floating = surface == .floating
    mark.tracksPointer = true
    mark.hover = { [weak mark] inside in mark?.setPointerInside(inside) }
    mark.setAccessibilityElement(true)
    mark.setAccessibilityRole(.button)
    mark.setAccessibilityLabel("Skippy, browse tools")
    mark.tap = { [weak self, weak mark] in
      guard let self else { return }
      mark?.wink()
      if self.surface == .menu { self.openFromMenuBar(); return }
      self.toggleLauncherRetention()
    }
    mark.courierMenu = { [weak self] _ in self?.menu() ?? NSMenu() }
    mark.beginDrop = { [weak self] in
      guard let self, let anchor = self.anchor else { return nil }
      return self.shelf.beginLauncherDrop(at: anchor)
    }
    mark.dragHover = { [weak self, weak mark] inside in
      mark?.catching = inside
      guard let self, let anchor = self.anchor else { return }
      self.shelf.launcherDragHover(inside, at: anchor, native: true)
    }
    mark.registerForDraggedTypes(FileDropSurface.supportedDropTypes)
    mark.windowMovement = WindowMoveActions(begin: {}, drag: { [weak self, weak mark] press in
      guard let self, let mark else { return }
      self.dragLauncher(from: mark, press: press)
    }, end: {})
    strip.addSubview(mark)
    render()
    rebuildSatellites()
    if surface == .dock && persistentInlineCount > 0 && !dismissedOutside && !settingsPresented { floating?.orderFrontRegardless() }
    if unfolded { trackArrow() }
  }

  private func dragLauncher(from view: QuiverMark, press: NSEvent) {
    guard let window = view.window else { return }
    let start = window.convertToScreen(view.convert(view.bounds, to: nil))
    let grip = window.convertPoint(toScreen: press.locationInWindow)
    beginLauncherDrag(markFrame: start, grip: grip, window: window)
  }

  /// Carries Scout (and whatever is open with it) under the pointer until release, previewing the
  /// attachment under the pointer. The pointer is sampled rather than read from AppKit events so the
  /// same gesture works from a menu bar extra or the Dock, whose events Skippy does not own.
  private func beginLauncherDrag(markFrame start: CGRect, grip: CGPoint, window: NSWindow?) {
    guard !dragging else { return }
    let carriedPins = satellites.values.filter(\.isVisible).map { (panel: $0, frame: $0.frame) }
    let ownsWindow = window != nil && floating === window
    let pullsFromTop = surface == .menu || surface == .notch
    let hasVisibleInlinePins = ownsWindow && icons.prefix(inlinePinCount).contains { !$0.isHidden && $0.alphaValue >= 0.68 }
    let carriesStrip = ownsWindow && !pullsFromTop && ((surface != .floating && unfolded) || hasVisibleInlinePins)
    let badge = carriesStrip ? window! : movingBadge(at: start, fullSize: pullsFromTop)
    // The Dock draws its own drag image of the tile; showing Scout as well would double it.
    let systemDrag = window == nil
    if systemDrag { badge.alphaValue = 0 }
    let badgeOrigin = badge.frame.origin
    // Keep the grip point under the pointer, also when the badge is larger than the menu bar glyph.
    let badgeGrip = carriesStrip ? grip : CGPoint(x: badge.frame.midX + grip.x - start.midX,
                                                  y: badge.frame.midY + grip.y - start.midY)
    dragging = true
    hoverCleanup()
    SkippyHoverLabel.shared.hide()
    if !carriesStrip { floating?.orderOut(nil) }
    let statusImage = status?.button?.image
    if surface == .menu { status?.button?.image = nil }
    badge.orderFrontRegardless()
    if !carriesStrip, !pullsFromTop, !SkippyMotion.reduced, let face = badge.contentView {
      // Pop out of the bar or tile so the pick-up reads as a physical lift.
      face.wantsLayer = true
      let lift = CASpringAnimation(keyPath: "transform")
      lift.fromValue = NSValue(caTransform3D: SkippyMotion.centredScale(0.55, size: face.bounds.size))
      lift.toValue = NSValue(caTransform3D: CATransform3DIdentity)
      lift.stiffness = 360; lift.damping = 16; lift.duration = lift.settlingDuration
      face.layer?.add(lift, forKey: "skippy.lift")
    }
    func moveGroup(to point: CGPoint) {
      let dx = point.x - grip.x, dy = point.y - grip.y
      draggedMark = start.offsetBy(dx: dx, dy: dy)
      if carriesStrip { badge.setFrameOrigin(CGPoint(x: badgeOrigin.x + dx, y: badgeOrigin.y + dy)) }
      else { badge.setFrameOrigin(CGPoint(x: point.x - (badgeGrip.x - badgeOrigin.x), y: point.y - (badgeGrip.y - badgeOrigin.y))) }
      for (panel, frame) in carriedPins { panel.setFrameOrigin(CGPoint(x: frame.minX + dx, y: frame.minY + dy)) }
    }
    moveGroup(to: NSEvent.mouseLocation)
    var lastSurface = QuiverSurface.floating
    var lastDisplay = ""
    var target: (QuiverSurface, NSScreen)?
    let finish: @MainActor () -> Void = { [weak self] in
      guard let self else { return }
      self.dragTimer?.invalidate(); self.dragTimer = nil
      let landing = self.draggedMark ?? start
      self.draggedMark = nil
      self.dragging = false
      if self.surface == .menu { self.status?.button?.image = statusImage }
      self.attachmentHint?.orderOut(nil); self.attachmentHint = nil
      guard let (surface, screen) = target else {
        badge.orderOut(nil)
        if carriesStrip { window?.setFrameOrigin(badgeOrigin) }
        if !systemDrag { self.floating?.orderFrontRegardless() }
        self.rebuildSatellites()
        return
      }
      badge.orderOut(nil)
      let visible = screen.visibleFrame
      self.defaults.set(DropPopupController.displayID(for: screen), forKey: "skippy.display")
      self.defaults.set(min(1, max(0, (landing.midX - visible.minX) / visible.width)), forKey: "skippy.x")
      self.defaults.set(min(1, max(0, (landing.midY - visible.minY) / visible.height)), forKey: "skippy.y")
      self.attachmentOrigin = carriesStrip ? landing : badge.frame
      self.skipLandingMotion = systemDrag || !carriedPins.isEmpty || hasVisibleInlinePins
        || (pullsFromTop && surface == .floating)
      if self.surface == surface { self.attach() } else { self.surface = surface }
    }
    var lastPoint: CGPoint?
    var leftTopBand = false
    let step: @MainActor () -> Void = { [weak self] in
      guard let self else { return }
      let point = NSEvent.mouseLocation
      if NSEvent.pressedMouseButtons & 1 != 0, point == lastPoint { return }
      lastPoint = point
      moveGroup(to: point)
      if let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) {
        let visible = screen.visibleFrame
        let settled = QuiverSurface.snapped(at: point, screen: screen.frame, visible: visible)
        let inTopBand = point.y >= visible.maxY - 12
        let detachingFromTop = pullsFromTop && !leftTopBand && inTopBand && point.y < grip.y
        let surface = systemDrag || detachingFromTop ? .floating : settled
        if !inTopBand { leftTopBand = true }
        let display = DropPopupController.displayID(for: screen)
        target = (surface, screen)
        if surface != lastSurface || display != lastDisplay {
          self.showAttachmentHint(surface, on: screen, at: point)
          if surface != .floating { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
          lastSurface = surface; lastDisplay = display
        }
      }
      if NSEvent.pressedMouseButtons & 1 == 0 { finish() }
    }
    dragTimer?.invalidate()
    let timer = Timer(timeInterval: 1.0 / 120, repeats: true) { _ in MainActor.assumeIsolated { step() } }
    RunLoop.main.add(timer, forMode: .common)
    dragTimer = timer
    step()
  }

  /// In Dock mode, dragging Skippy's own Dock tile up and out of the Dock pulls Scout straight onto
  /// the desktop: no detach step first. The Dock keeps its own drag image; Scout lands where it is released.
  private func installDockPull() {
    if let dockPullMonitor { NSEvent.removeMonitor(dockPullMonitor); self.dockPullMonitor = nil }
    guard surface == .dock else { return }
    dockPullMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [weak self] _ in
      MainActor.assumeIsolated { self?.watchDockPull() }
    }
  }

  private func watchDockPull() {
    guard surface == .dock, !dragging, !settingsPresented else { return }
    let down = NSEvent.mouseLocation
    // Only clicks in the Dock's band are worth an Accessibility lookup.
    guard let display = NSScreen.screens.first(where: { $0.frame.contains(down) }) else { return }
    let band = display.visibleFrame, edge = display.frame
    // An auto-hidden Dock is not excluded from the visible frame, so also accept presses near the edges.
    let inDockBand = down.y < band.minY || down.x < band.minX || down.x > band.maxX
      || down.y < edge.minY + 90 || down.x < edge.minX + 90 || down.x > edge.maxX - 90
    guard inDockBand else { return }
    // Always ask the Dock: a cached frame goes stale after magnification or reordering.
    // Allow the list walk: some Dock versions hit-test to the list container rather than the tile.
    guard let tile = DockHover.tileFrame(containing: down),
      let screen = NSScreen.screens.first(where: { $0.frame.intersects(tile) }) else { return }
    dockTile = tile
    let visible = screen.visibleFrame
    let frame = screen.frame
    dragTimer?.invalidate()
    let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
      MainActor.assumeIsolated {
        guard let self else { timer.invalidate(); return }
        let released = NSEvent.pressedMouseButtons & 1 == 0
        let p = NSEvent.mouseLocation
        // Leave the Dock's band in the direction away from the screen edge it sits on.
        let pulled = tile.midX < visible.minX || tile.maxX <= frame.minX + tile.width * 1.5 ? p.x > tile.maxX + 40
          : tile.midX > visible.maxX || tile.minX >= frame.maxX - tile.width * 1.5 ? p.x < tile.minX - 40
          : p.y > tile.maxY + 40
        guard released || pulled else { return }
        timer.invalidate(); if self.dragTimer === timer { self.dragTimer = nil }
        guard pulled else { return }
        self.shelf.dismiss()
        self.beginLauncherDrag(markFrame: tile, grip: CGPoint(x: tile.midX, y: tile.midY), window: nil)
      }
    }
    RunLoop.main.add(timer, forMode: .common)
    dragTimer = timer
  }

  /// Scout glances toward the pointer while it is nearby.
  private func followPointer() {
    guard let mark, let window = mark.window, !SkippyMotion.reduced else { return }
    let rect = window.convertToScreen(mark.convert(mark.bounds, to: nil))
    let p = NSEvent.mouseLocation
    let reach: CGFloat = 90
    mark.look = CGPoint(x: max(-1, min(1, (p.x - rect.midX) / reach)), y: max(-1, min(1, (p.y - rect.midY) / reach)))
  }

  private func hoverCleanup() {
    endKeyboardBrowsing()
    foldWork?.cancel(); foldWork = nil
    previewWork?.cancel()
    pinPreviewWork?.cancel()
    motion?.invalidate()
    shelf.dismissArrowPreview()
  }

  private func movingBadge(at frame: CGRect, contents: NSImage? = nil, fullSize: Bool = false) -> NSPanel {
    let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .skippyLauncher; panel.isOpaque = false; panel.backgroundColor = .clear
    panel.hasShadow = true; panel.ignoresMouseEvents = true; panel.isReleasedWhenClosed = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    if let contents {
      let imageView = NSImageView(image: contents)
      imageView.imageScaling = .scaleAxesIndependently
      panel.contentView = imageView
      return panel
    }
    let side = max(min(frame.width, frame.height),
                   (QuiverGeometry.floatingDiameter * scale * (fullSize ? 1 : 0.8)).rounded())
    panel.setFrame(CGRect(x: frame.midX - side / 2, y: frame.midY - side / 2, width: side, height: side), display: false)
    let face = QuiverMark(frame: CGRect(origin: .zero, size: CGSize(width: side, height: side)))
    face.floating = true
    face.lit = true
    panel.hasShadow = false
    panel.contentView = face
    return panel
  }

  private func showAttachmentHint(_ target: QuiverSurface, on screen: NSScreen, at pointer: CGPoint) {
    attachmentHint?.orderOut(nil); attachmentHint = nil
    guard target != .floating else { return }
    let visible = screen.visibleFrame
    let side = target == .left || target == .right
    let verticalEdge = side ? (target == .left ? visible.minX + 6 : visible.maxX - 40) : nil
    let size = CGSize(width: side ? 34 : 142, height: side ? 142 : 34)
    let x = verticalEdge ?? min(max(visible.minX + 6, (target == .notch ? visible.midX : pointer.x) - size.width / 2),
      visible.maxX - size.width - 6)
    let y: CGFloat
    if side {
      y = min(max(visible.minY + 6, pointer.y - size.height / 2), visible.maxY - size.height - 6)
    } else if target == .bottom || target == .dock {
      y = visible.minY + 5
    } else {
      y = visible.maxY - size.height - 5
    }
    let panel = NSPanel(contentRect: CGRect(x: x, y: y, width: size.width, height: size.height),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    panel.level = .skippyLauncher; panel.isOpaque = false; panel.backgroundColor = .clear
    panel.ignoresMouseEvents = true; panel.isReleasedWhenClosed = false
    let bar = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
    bar.material = .popover; bar.state = .active; bar.wantsLayer = true
    bar.appearance = NSAppearance(named: SkinStore.shared.skin == .night ? .darkAqua : .aqua)
    bar.layer?.cornerRadius = 16; bar.layer?.masksToBounds = true
    bar.layer?.borderColor = NSColor.systemTeal.withAlphaComponent(0.7).cgColor
    bar.layer?.borderWidth = 1.1
    let symbols = ["shippingbox", "rectangle.dashed", "music.note", "ellipsis"]
    for (index, name) in symbols.enumerated() {
      let icon = NSImageView(image: NSImage(systemSymbolName: name, accessibilityDescription: nil) ?? NSImage())
      let position = CGFloat(index) * 33 + 12
      icon.frame = CGRect(x: side ? 9 : position, y: side ? position : 9, width: 16, height: 16)
      bar.addSubview(icon)
    }
    panel.title = "Attach Skippy · " + target.rawValue
    panel.contentView = bar
    attachmentHint = panel
    let animate = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    panel.alphaValue = animate ? 0 : 0.92
    panel.orderFrontRegardless()
    if animate {
      NSAnimationContext.runAnimationGroup { context in
        context.duration = 0.13
        panel.animator().alphaValue = 0.92
      }
    }
  }

  private func animateSystemHandoff(from origin: CGRect) {
    guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
      let target = anchor else { return }
    handoffPanel?.orderOut(nil)
    let badge = movingBadge(at: origin)
    handoffPanel = badge
    badge.orderFrontRegardless()
    let destination = CGRect(x: target.midX - origin.width / 2, y: target.midY - origin.height / 2,
      width: origin.width, height: origin.height)
    NSAnimationContext.runAnimationGroup({ context in
      context.duration = 0.22
      context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
      badge.animator().setFrame(destination, display: true)
      badge.animator().alphaValue = 0
    }, completionHandler: { [weak self, weak badge] in
      MainActor.assumeIsolated {
        badge?.orderOut(nil)
        if self?.handoffPanel === badge { self?.handoffPanel = nil }
      }
    })
  }

  private func toggleApp(_ app: PinnedNotchApp) {
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleIdentifier)
    if lastLaunchedApp == app.id, let visible = running.first(where: { !$0.isHidden && !$0.isTerminated }) {
      visible.hide()
      lastLaunchedApp = nil
      return
    }
    holdLauncherOpen()
    shelf.dismissArrowPreview()
    tools.launch(app)
    lastLaunchedApp = app.id
  }

  /// The catalogue with the default tools first, so unpinned places show File Shelf, Calculator,
  /// Temporal and Pick colour before anything else.
  private var shownCatalog: [QuickPin] {
    let all = catalog
    let firsts = Self.defaultShownTools.compactMap { m in all.first { $0.id == m.id } }
    return firsts + all.filter { entry in !Self.defaultShownTools.contains { $0.id == entry.id } }
  }

  private var catalog: [QuickPin] {
    let modules = NotchModule.allCases.filter { $0 != .dashboard }.map(\.id)
    let apps = tools.launcherApps.map(\.id)
    let commands = tools.macros.filter { quickPins.contains($0.shortcutID) }.map(\.shortcutID)
    var seen = Set<String>()
    let ids = (modules + apps + commands).filter { seen.insert($0).inserted }
    return ids.enumerated().map { index, id in
      QuickPin(id: id, position: QuickPinPosition.allCases[index % QuickPinPosition.allCases.count],
        alwaysVisible: false)
    }
  }

  private func pinMenu(for id: String) -> NSMenu {
    let menu = NSMenu()
    menu.addItem(CourierMenuAction(quickPins.contains(id) ? "Unpin from Skippy" : "Pin to Skippy") { [weak self] in
      self?.toggleQuickPin(id)
    })
    return menu
  }

  func toggleQuickPin(_ id: String) {
    quickPins.toggle(id)
    if quickPins.contains(id), let screen = launcherScreen {
      let display = DropPopupController.displayID(for: screen)
      if let offset = draggedToolOffsets[id]?[display] { quickPins.move(id, to: offset, on: display) }
    }
  }

  private var pinLayout: QuickPinLayout {
    let diameter = QuiverGeometry.floatingDiameter * scale
    let launcher = CGRect(x: center.x - diameter / 2, y: center.y - diameter / 2, width: diameter, height: diameter)
    return QuickPinLayout(center: center, bounds: screenBounds, launcher: launcher, diameter: pinDiameter)
  }

  private func rebuildSatellites() {
    let available = surface == .floating ? shownCatalog : []
    let entries = Dictionary(available.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    let pinned = quickPins.pins.filter { entries[$0.id] != nil }
    let pinnedOrder = pinned.filter(quickPins.isAlwaysVisible) + pinned.filter { !quickPins.isAlwaysVisible($0) }
    // Pins take the first places; default tools fill the rest up to the chosen count; More closes the ring.
    let fill = available.filter { !quickPins.contains($0.id) }.prefix(max(0, visibleToolCount - pinnedOrder.count))
    let more = surface == .floating ? [QuickPin(id: Self.moreID, position: .top, alwaysVisible: false)] : []
    let presentable = pinnedOrder + Array(fill) + more
    let layout = pinLayout
    let usable = screenBounds.insetBy(dx: pinDiameter / 2 + 4, dy: pinDiameter / 2 + 4)
    let ring = QuickPinLayout.wheel(count: presentable.count, center: layout.center, usable: usable,
      startRadius: 88 * scale, spacing: pinDiameter + 12 * scale, ringGap: 58 * scale)
    func wheelOffset(_ index: Int) -> CGPoint? { ring.offsets.indices.contains(index) ? ring.offsets[index] : nil }
    let displayID = launcherScreen.map(DropPopupController.displayID(for:))
    var keys = Set<String>()
    var occupied: [CGPoint] = []
    satelliteOrder.removeAll()
    for (index, pin) in presentable.enumerated() {
      let app = tools.pinnedApps.first { $0.id == pin.id }
      let macro = tools.macros.first { $0.shortcutID == pin.id }
      let isMore = pin.id == Self.moreID
      guard let title = isMore ? "More tools" : pin.module?.title ?? app?.name ?? macro?.name else { continue }
      let isPinned = quickPins.contains(pin.id)
      satelliteOrder[pin.id] = index
      let customOffset = displayID.flatMap { isPinned ? pin.displayOffsets?[$0] : draggedToolOffsets[pin.id]?[$0] }
      let desired: CGPoint
      var exact = false
      if let customOffset {
        desired = CGPoint(x: layout.center.x + customOffset.x * scale, y: layout.center.y + customOffset.y * scale)
      } else if let slot = wheelOffset(index) {
        desired = CGPoint(x: layout.center.x + slot.x, y: layout.center.y + slot.y)
        exact = true
      } else {
        let offset = QuickPinLayout.ringOffset(at: index, count: presentable.count)
        desired = CGPoint(x: layout.center.x + offset.x * scale, y: layout.center.y + offset.y * scale)
      }
      // Wheel slots are already evenly spaced and on screen; only dragged positions need resolving.
      let resolved: CGPoint? = exact && occupied.allSatisfy({ hypot($0.x - desired.x, $0.y - desired.y) >= pinDiameter })
        ? desired : layout.place(desired, avoiding: occupied)
      guard let point = resolved else { continue }
      keys.insert(pin.id)
      occupied.append(point)
      let diameter = regularDiameter
      let radius = diameter / 2
      // Round the origin only. AppKit can expand fractional window bounds
      // to the next pixel, changing a tool's diameter when it moves slots.
      let frame = CGRect(x: (point.x - radius).rounded(), y: (point.y - radius).rounded(),
                         width: diameter, height: diameter)
      if let existing = satellites[pin.id] {
        existing.title = (isPinned ? "Skippy pin · " : "Skippy tool · ") + title
        if satelliteMotion[pin.id] != nil { cancelSatelliteMotion(pin.id, existing) }
        if existing.frame != frame { existing.setFrame(frame, display: true) }
        if let button = existing.contentView as? QuickPinButton {
          button.image = satelliteImage(module: pin.module, app: app, diameter: diameter, more: isMore, command: macro != nil)
          button.setAccessibilityLabel(isPinned ? title + " quick pin" : title)
          applyPinAppearance(button, active: pin.id == shelf.arrowSourcePin || pin.id == activePin)
        }
        continue
      }
      let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
      panel.level = .skippyLauncher; panel.hidesOnDeactivate = false; panel.isReleasedWhenClosed = false
      panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
      panel.backgroundColor = .clear; panel.isOpaque = false; panel.hasShadow = false
      panel.title = (isPinned ? "Skippy pin · " : "Skippy tool · ") + title
      let button = QuickPinButton(frame: CGRect(origin: .zero, size: frame.size))
      button.identifier = NSUserInterfaceItemIdentifier(pin.id)
      button.image = satelliteImage(module: pin.module, app: app, diameter: diameter, more: isMore, command: macro != nil)
      button.accent = pin.module?.hue.base ?? NSColor.controlAccentColor
      button.imageScaling = .scaleProportionallyUpOrDown
      button.imagePosition = .imageOnly; button.isBordered = false
      button.wantsLayer = true
      applyPinAppearance(button, active: false)
      button.toolTip = title
      button.setAccessibilityLabel(isPinned ? title + " quick pin" : title)
      button.setAccessibilityHelp("Click to open. Drag to reposition. Right-click for pin options.")
      button.pinMenu = { [weak self] in isMore ? nil : self?.pinMenu(for: pin.id) }
      if isMore { button.setAccessibilityHelp("Open the Tool Drawer with every tool.") }
      button.target = button; button.action = #selector(QuickPinButton.activatePin)
      button.open = { [weak self, weak button] in
        guard let self else { return }
        self.pinPreviewWork?.cancel()
        if isMore { self.openArrowFinder(from: button) }
        else if let module = pin.module { self.show(module, from: button) }
        else if let app {
          self.toggleApp(app)
        } else if let macro {
          self.tools.runMacro(macro)
        }
      }
      button.hover = { [weak self, weak panel] inside in
        guard let self else { return }
        if inside { self.activePin = pin.id }
        else if self.activePin == pin.id { self.activePin = nil }
        self.updatePinAppearance()
        if inside, self.launcherHeldOpen { self.foldWork?.cancel(); self.foldWork = nil }
        else if inside { self.hover(true) }
        else { self.scheduleFold() }
        self.pinPreviewWork?.cancel()
        if !inside, self.suppressedPreview == pin.module, panel?.frame.contains(NSEvent.mouseLocation) == false {
          self.suppressedPreview = nil
        }
        guard inside, self.hoverPreviewsEnabled, self.quickPins.contains(pin.id) || !self.launcherHeldOpen,
          let module = pin.module, module != self.suppressedPreview else { return }
        let work = DispatchWorkItem { [weak self, weak panel] in
          guard let self, let panel, panel.frame.contains(NSEvent.mouseLocation) else { return }
          self.shelf.previewArrow(module, at: panel.frame, source: panel.frame, pin: pin.id)
        }
        self.pinPreviewWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13, execute: work)
      }
      button.movePin = { [weak self, weak panel] pointer, finished in
        guard let self, let panel else { return pointer }
        self.pinPreviewWork?.cancel()
        self.foldWork?.cancel(); self.foldWork = nil
        let occupied = self.satellites.compactMap { id, other in
          id == pin.id || !other.isVisible ? nil : other.frame.centerPoint
        }
        let layout = self.pinLayout
        let point = layout.place(pointer, avoiding: occupied) ?? panel.frame.centerPoint
        if finished, let screen = self.launcherScreen {
          let display = DropPopupController.displayID(for: screen)
          let offset = CGPoint(x: (point.x - layout.center.x) / self.scale,
            y: (point.y - layout.center.y) / self.scale)
          self.draggedToolOffsets[pin.id, default: [:]][display] = offset
          if let data = try? JSONEncoder().encode(self.draggedToolOffsets) {
            self.defaults.set(data, forKey: "skippy.toolPositions")
          }
          if self.quickPins.contains(pin.id) { self.quickPins.move(pin.id, to: offset, on: display) }
          else { self.rebuildSatellites() }
        }
        return point
      }
      panel.contentView = button
      satellites[pin.id] = panel
    }
    for id in Array(satellites.keys) where !keys.contains(id) {
      satelliteMotion.removeValue(forKey: id)?.invalidate()
      satelliteHome.removeValue(forKey: id)
      retracting.remove(id)
      satellites.removeValue(forKey: id)?.orderOut(nil)
    }
    showSatellites()
  }

  private func showSatellites() {
    // AppKit posts move notifications synchronously. A tool panel that follows a satellite
    // can report new geometry while its wheel is being positioned.
    guard !updatingSatellites else { return }
    updatingSatellites = true
    defer { updatingSatellites = false }
    let pins = Dictionary(uniqueKeysWithValues: quickPins.pins.map { ($0.id, $0) })
    let toolFrame = shelf.visibleToolFrame?.insetBy(dx: -8, dy: -8)
    for (id, panel) in satellites {
      let persistent = pins[id].map(quickPins.isAlwaysVisible) ?? false
      let canTuck = id != shelf.arrowSourcePin
      let covered = canTuck && toolFrame?.intersects(satelliteHome[id] ?? panel.frame) == true
      let show = surface == .floating && !settingsPresented && !dragging && !dismissedOutside && !shelf.isLauncherDropActive &&
        (launcherHeldOpen || (pins[id] != nil && (revealingPins || persistent)))
      if show && !covered {
        if !panel.isVisible || retracting.contains(id) {
          flyOut(id, panel, animate: !persistent)
        }
      } else if panel.isVisible {
        if dragging || settingsPresented || covered || persistent { cancelSatelliteMotion(id, panel); panel.orderOut(nil) }
        else if !retracting.contains(id) { retract(id, panel) }
      }
    }
    updatePinAppearance()
  }

  private var retracting: Set<String> = []

  /// Forget in-flight wheel motion whenever satellite panels are dropped or re-laid.
  private func resetSatelliteMotion() {
    satelliteMotion.values.forEach { $0.invalidate() }
    satelliteMotion.removeAll()
    satelliteHome.removeAll()
    retracting.removeAll()
  }

  private func cancelSatelliteMotion(_ id: String, _ panel: NSPanel) {
    (panel.contentView as? QuickPinButton)?.setMagnified(false)
    satelliteMotion.removeValue(forKey: id)?.invalidate()
    retracting.remove(id)
    if let home = satelliteHome[id] { panel.setFrameOrigin(home.origin) }
    satelliteHome.removeValue(forKey: id)
    panel.alphaValue = 1
  }

  /// Spring each tile out of Scout along its spoke, staggered around the wheel.
  private func flyOut(_ id: String, _ panel: NSPanel, animate: Bool) {
    cancelSatelliteMotion(id, panel)
    let home = panel.frame
    guard animate, !SkippyMotion.reduced else { panel.alphaValue = 1; panel.orderFrontRegardless(); return }
    satelliteHome[id] = home
    let start = CGPoint(x: center.x - home.width / 2, y: center.y - home.height / 2)
    let delay = CGFloat(min(satelliteOrder[id] ?? 0, 24)) * 0.012
    let span: CGFloat = 0.46
    panel.setFrameOrigin(start)
    panel.alphaValue = 0
    panel.orderFrontRegardless()
    if let button = panel.contentView, let layer = button.layer {
      let grow = CASpringAnimation(keyPath: "transform")
      grow.fromValue = NSValue(caTransform3D: SkippyMotion.centredScale(0.4, size: button.bounds.size))
      grow.toValue = NSValue(caTransform3D: layer.transform)
      grow.stiffness = 300; grow.damping = 18; grow.duration = grow.settlingDuration
      grow.beginTime = CACurrentMediaTime() + delay; grow.fillMode = .backwards
      layer.add(grow, forKey: "skippy.fly")
    }
    satelliteMotion[id] = SkippyMotion.drive(duration: TimeInterval(delay + span), { [weak panel] t in
      guard let panel else { return }
      let local = max(0, (t * (delay + span) - delay) / span)
      let p = SkippyMotion.spring(local, bounce: 0.22)
      panel.setFrameOrigin(CGPoint(x: start.x + (home.minX - start.x) * p, y: start.y + (home.minY - start.y) * p))
      panel.alphaValue = min(1, local * 3)
    }, completion: { [weak self, weak panel] in
      guard let self else { return }
      self.satelliteMotion[id] = nil
      panel?.setFrameOrigin(home.origin)
      self.satelliteHome[id] = nil
      panel?.alphaValue = 1
      if panel?.isVisible == true { self.shelf.movePinAnchor(id, to: home) }
    })
  }

  /// Draw the tile back into Scout, then hide it.
  private func retract(_ id: String, _ panel: NSPanel) {
    guard !SkippyMotion.reduced else { cancelSatelliteMotion(id, panel); panel.orderOut(nil); return }
    let home = satelliteHome[id] ?? panel.frame
    satelliteMotion.removeValue(forKey: id)?.invalidate()
    satelliteHome[id] = home
    retracting.insert(id)
    let from = panel.frame.origin
    let end = CGPoint(x: center.x - home.width / 2, y: center.y - home.height / 2)
    let fromAlpha = panel.alphaValue
    satelliteMotion[id] = SkippyMotion.drive(duration: 0.18, { [weak panel] t in
      let e = t * t
      panel?.setFrameOrigin(CGPoint(x: from.x + (end.x - from.x) * e, y: from.y + (end.y - from.y) * e))
      panel?.alphaValue = fromAlpha * (1 - t)
    }, completion: { [weak self, weak panel] in
      guard let self else { return }
      self.satelliteMotion[id] = nil
      self.retracting.remove(id)
      (panel?.contentView as? QuickPinButton)?.setMagnified(false)
      panel?.orderOut(nil)
      if let home = self.satelliteHome.removeValue(forKey: id) { panel?.setFrameOrigin(home.origin) }
      panel?.alphaValue = 1
    })
  }

  private func updatePinAppearance() {
    for (id, panel) in satellites where panel.isVisible {
      applyPinAppearance(panel.contentView as? QuickPinButton, active: id == (shelf.arrowSourcePin ?? activePin))
    }
  }

  private func applyPinAppearance(_ button: QuickPinButton?, active: Bool) {
    guard let button, let layer = button.layer else { return }
    // No layer or window shadow here: the orb image carries its own soft shadow, and a shadow
    // clipped by the small satellite window shows up as a dark square.
    layer.masksToBounds = false
    layer.backgroundColor = nil
    layer.shadowOpacity = 0
    layer.cornerRadius = button.bounds.width / 2
    layer.borderWidth = active ? 2 : 0
    layer.borderColor = (button.accent ?? .systemTeal).withAlphaComponent(0.9).cgColor
    button.isActivePin = active
  }

  private func satelliteImage(module: NotchModule?, app: PinnedNotchApp?, diameter: CGFloat, more: Bool = false, command: Bool = false) -> NSImage? {
    let side = (diameter * 0.9).rounded()
    if more { return SkippyIcon.moreTile(size: side, dark: SkinStore.shared.skin == .night) }
    if command { return SkippyIcon.tile(symbol: "terminal", hue: NotchModule.launcher.hue, size: side) }
    if let module { return SkippyIcon.tile(module, size: side) }
    return app.map { SkippyIcon.appTile(tools.icon(for: $0), size: side) }
  }

  func beginKeyboardBrowsing() {
    guard installed else { return }
    if settingsPresented {
      if let window = NSApp.windows.first(where: { $0.title == "Skippy Settings" && $0.isVisible }) {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
      }
      return
    }
    if surface == .menu || surface == .floating {
      if shelf.isVisible, shelf.choosingArrow { shelf.focusForKeyboard() }
      else { openArrowFinder() }
      return
    }
    foldWork?.cancel(); foldWork = nil
    previewWork?.cancel()
    endKeyboardBrowsing()
    if surface == .dock, dockTile == nil { dockTile = anchor }
    shelf.dismiss()
    layout()
    holdLauncherOpen()
    // Keyboard navigation needs the final interactive positions immediately.
    motion?.invalidate()
    motion = nil
    progress = 1
    render()
    guard let floating, let first = icons.firstIndex(where: { !$0.isHidden && $0.isEnabled }) else { return }
    NSApp.activate(ignoringOtherApps: true)
    floating.makeKeyAndOrderFront(nil)
    focusIcon(first)
    keyboardMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
      let handled = MainActor.assumeIsolated { self?.handleWheelKey(event) == true }
      return handled ? nil : event
    }
  }

  private func focusIcon(_ index: Int) {
    guard icons.indices.contains(index) else { return }
    focusedIndex = index
    for (i, button) in icons.enumerated() { (button as? ArrowButton)?.pointing = i == focusedIndex }
    if let floating { floating.makeFirstResponder(icons[focusedIndex]) }
    strip.setAccessibilityHelp(icons[focusedIndex].accessibilityLabel())
  }

  private func handleWheelKey(_ event: NSEvent) -> Bool {
    guard !icons.isEmpty, let floating, floating.isKeyWindow, event.window === floating else {
      endKeyboardBrowsing()
      return false
    }
    switch Int(event.keyCode) {
    case kVK_LeftArrow: focusIcon(in: .left)
    case kVK_RightArrow: focusIcon(in: .right)
    case kVK_UpArrow: focusIcon(in: .up)
    case kVK_DownArrow: focusIcon(in: .down)
    case kVK_Tab:
      let visible = icons.indices.filter { icons[$0].isEnabled && !icons[$0].isHidden }
      guard !visible.isEmpty else { return false }
      let start = visible.firstIndex(of: focusedIndex) ?? 0
      let step = event.modifierFlags.contains(.shift) ? -1 : 1
      focusIcon(visible[(start + step + visible.count) % visible.count])
    case kVK_Escape:
      endKeyboardBrowsing(); closeLauncher()
    case kVK_Return, kVK_Space:
      let button = icons[min(focusedIndex, icons.count - 1)]
      endKeyboardBrowsing()
      (button as? ArrowButton)?.openArrow()
    default: return false
    }
    return true
  }

  private func focusIcon(in direction: ToolNavigationDirection) {
    let visible = icons.indices.filter { icons[$0].isEnabled && !icons[$0].isHidden }
    guard let index = visible.firstIndex(of: focusedIndex) else {
      if let first = visible.first { focusIcon(first) }
      return
    }
    let centers = visible.map { CGPoint(x: icons[$0].frame.midX, y: icons[$0].frame.midY) }
    if let next = direction.next(in: centers, from: index) { focusIcon(visible[next]) }
  }

  private func endKeyboardBrowsing() {
    if let keyboardMonitor { NSEvent.removeMonitor(keyboardMonitor); self.keyboardMonitor = nil }
    strip.setAccessibilityHelp(nil)
  }

  func openArrowFinder(from button: QuickPinButton? = nil) {
    if surface == .menu { openFromMenuBar(); return }
    endKeyboardBrowsing()
    previewWork?.cancel()
    let source = button.flatMap { view in view.window?.convertToScreen(view.convert(view.bounds, to: nil)) } ?? anchor
    let pin = button?.identifier?.rawValue
    if shelf.isVisible && shelf.choosingArrow { shelf.dismiss(); return }
    shelf.openArrow(.dashboard, at: pin == nil ? source.map(toolAnchor) : source, source: source, pin: pin)
  }

  private func styleFloatingButton(_ view: NSView, fill: NSColor, ink: NSColor, radius: CGFloat) {
    view.wantsLayer = true
    view.layer?.cornerRadius = radius
    view.layer?.backgroundColor = fill.cgColor
    view.layer?.borderWidth = 0.7
    view.layer?.borderColor = ink.withAlphaComponent(0.18).cgColor
    view.layer?.shadowColor = NSColor(calibratedRed: 0.12, green: 0.27, blue: 0.43, alpha: 1).cgColor
    view.layer?.shadowOpacity = 0.28
    view.layer?.shadowRadius = 4
    view.layer?.shadowOffset = CGSize(width: 0, height: -2)
  }

  private func render() {
    let alwaysCount = dismissedOutside ? 0 : persistentInlineCount
    let visibleCount = surface == .floating ? 0 : (launcherHeldOpen ? icons.count : inlinePinCount)
    let count = max(alwaysCount, collapsingCatalogue && surface != .floating ? icons.count : visibleCount)
    let geometry = QuiverGeometry(surface: surface, center: center, bounds: screenBounds, count: count,
                                  progress: surface == .floating ? 0 : progress, height: height, growsRight: growsRight,
                                  persistentCount: alwaysCount, scale: scale, growsUp: growsUp)
    if let status, status.length != geometry.frame.width { status.length = geometry.frame.width }
    if let floating, floating.frame != geometry.frame { floating.setFrame(geometry.frame, display: false) }
    strip.frame = CGRect(origin: .zero, size: geometry.frame.size)
    let capsule = min(strip.frame.width, strip.frame.height) / 2
    let corner = surface == .menu ? 5 : (surface == .notch ? min(capsule, 14 * scale) : capsule)
    strip.layer?.cornerRadius = corner
    (strip.backdrop as? SkippyGlassView)?.cornerRadius = corner
    mark?.frame = geometry.mark
    mark?.lit = surface == .floating && (launcherHeldOpen || revealingPins)
    for (i, icon) in icons.enumerated() {
      guard i < count else { icon.isHidden = true; icon.isEnabled = false; continue }
      icon.frame = geometry.buttons[i]
      let permanent = i < alwaysCount
      let visible = strip.bounds.intersection(icon.frame)
      let fraction = visible.isNull ? 0 : visible.width * visible.height / (icon.frame.width * icon.frame.height)
      let reveal = fraction >= 0.995 ? progress : 0
      let wasHidden = icon.isHidden
      icon.alphaValue = permanent || reveal > 0 ? 1 : 0
      icon.isHidden = icon.alphaValue == 0
      if wasHidden, !icon.isHidden, !permanent, unfolded, progress < 1 { (icon as? ArrowButton)?.popIn() }
      icon.isEnabled = permanent || (unfolded && reveal >= 0.98)
      if !dragging, surface != .floating, icon.isEnabled, let id = icon.identifier?.rawValue,
         id == shelf.arrowSourcePin, let window = icon.window {
        shelf.movePinAnchor(id, to: window.convertToScreen(icon.convert(icon.bounds, to: nil)))
      }
    }
    updateIndicators()
  }

  /// Mark the cell whose tool is open, like a running app in the Dock.
  private func updateIndicators() {
    let open = shelf.isVisible && !shelf.isArrowPreview && shelf.toolsVisible
    for icon in icons {
      guard let button = icon as? ArrowButton else { continue }
      let module = arrowModules[icon]
      let pinned = icon.identifier?.rawValue
      button.active = open && ((pinned != nil && pinned == shelf.arrowSourcePin)
        || (module != nil && module == shelf.activeModule && !shelf.choosingArrow))
    }
  }
}

@MainActor final class QuiverStrip: NSView {
  var pointer: ((Bool) -> Void)?
  var pointerMoved: (() -> Void)?
  var vertical = false
  private(set) var backdrop: NSView?
  private var tracking: NSTrackingArea?
  func installBackdrop(_ view: NSView?) {
    backdrop?.removeFromSuperview()
    backdrop = view
    guard let view else { return }
    view.frame = bounds
    view.autoresizingMask = [.width, .height]
    addSubview(view, positioned: .below, relativeTo: nil)
  }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited], owner: self)
    addTrackingArea(area); tracking = area
  }
  override func mouseEntered(with event: NSEvent) { pointer?(true); pointerMoved?() }
  override func mouseMoved(with event: NSEvent) { pointerMoved?() }
  override func mouseExited(with event: NSEvent) { pointer?(false) }
  func addIcon(_ title: String, image: NSImage?, frame: CGRect, inMenu: Bool, action: @escaping (NSView) -> Void) -> ArrowButton {
    let button = ArrowButton(frame: frame)
    button.onHover = { [weak self] in self?.pointerMoved?() }
    button.actionHandler = action; button.image = image
    button.imagePosition = .imageOnly; button.isBordered = false; button.bezelStyle = .accessoryBarAction
    button.contentTintColor = inMenu ? .labelColor : nil
    button.imageScaling = .scaleProportionallyDown
    button.toolTip = inMenu ? title : nil; button.setAccessibilityLabel(title)
    button.title = title
    button.imagePosition = .imageOnly
    button.inMenu = inMenu
    button.target = button; button.action = #selector(ArrowButton.openArrow)
    addSubview(button); return button
  }
}

/// A launcher cell: a colour tile that lifts and magnifies under the pointer, pops in as the bar
/// unfolds and carries a small indicator while its tool is open.
final class ArrowButton: NSButton {
  enum Edge { case leading, trailing, top, bottom }
  var onHover: (() -> Void)?
  var inMenu = false
  var indicatorEdge: Edge = .bottom
  var accent: NSColor?
  var showsName = false
  private var tracking: NSTrackingArea?
  private var magnified = false
  var pointing = false {
    didSet {
      guard oldValue != pointing else { return }
      needsDisplay = true
      setMagnified(pointing && isEnabled)
      if showsName || !SkippyHoverLabel.previewsEnabled {
        if pointing, !inMenu { SkippyHoverLabel.shared.show(title, beside: self, edge: indicatorEdge) }
        else if !pointing { SkippyHoverLabel.shared.hide(from: self) }
      }
    }
  }
  var active = false { didSet { if oldValue != active { needsDisplay = true } } }
  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseMoved, .mouseEnteredAndExited], owner: self)
    addTrackingArea(area); tracking = area
  }
  override func mouseEntered(with event: NSEvent) { onHover?() }
  override func mouseMoved(with event: NSEvent) { onHover?() }
  override func mouseExited(with event: NSEvent) { onHover?() }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if window == nil { SkippyHoverLabel.shared.hide(from: self) }
  }

  private func setMagnified(_ on: Bool) {
    guard magnified != on, !inMenu else { return }
    magnified = on
    wantsLayer = true
    guard let layer else { return }
    let size = bounds.size
    let lift: CGFloat
    switch indicatorEdge {
    case .bottom: lift = 2
    case .top: lift = -2
    default: lift = 0
    }
    let target = on ? SkippyMotion.centredScale(1.16, size: size, lift: lift) : CATransform3DIdentity
    let from = layer.presentation()?.transform ?? layer.transform
    layer.transform = target
    guard !SkippyMotion.reduced else { return }
    let spring = CASpringAnimation(keyPath: "transform")
    spring.fromValue = NSValue(caTransform3D: from)
    spring.toValue = NSValue(caTransform3D: target)
    spring.mass = 1; spring.stiffness = 420; spring.damping = on ? 18 : 26
    spring.duration = spring.settlingDuration
    layer.add(spring, forKey: "skippy.magnify")
  }

  /// Bloom into place as the bar reveals this cell.
  func popIn(delay: CFTimeInterval = 0) {
    guard !SkippyMotion.reduced, !inMenu else { return }
    wantsLayer = true
    guard let layer else { return }
    let size = bounds.size
    let spring = CASpringAnimation(keyPath: "transform")
    spring.fromValue = NSValue(caTransform3D: SkippyMotion.centredScale(0.35, size: size))
    spring.toValue = NSValue(caTransform3D: layer.transform)
    spring.mass = 0.9; spring.stiffness = 360; spring.damping = 17
    spring.duration = spring.settlingDuration
    spring.beginTime = CACurrentMediaTime() + delay
    spring.fillMode = .backwards
    layer.add(spring, forKey: "skippy.pop")
    let fade = CABasicAnimation(keyPath: "opacity")
    fade.fromValue = 0; fade.toValue = 1; fade.duration = 0.14
    fade.beginTime = spring.beginTime; fade.fillMode = .backwards
    layer.add(fade, forKey: "skippy.pop.fade")
  }

  override func draw(_ dirtyRect: NSRect) {
    if inMenu {
      if pointing && isEnabled {
        NSColor.labelColor.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 2), xRadius: 5, yRadius: 5).fill()
      }
      super.draw(dirtyRect)
      return
    }
    if !inMenu, pointing, window?.firstResponder === self {
      // Keyboard focus: a soft ring in the tool's colour around the tile.
      let ring = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: bounds.width * 0.3, yRadius: bounds.width * 0.3)
      ring.lineWidth = 2
      (accent ?? .keyboardFocusIndicatorColor).withAlphaComponent(0.9).setStroke(); ring.stroke()
    }
    image?.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: isEnabled ? 1 : 0.4,
                respectFlipped: true, hints: nil)
    if active {
      let d: CGFloat = 4
      let c: CGPoint
      switch indicatorEdge {
      case .bottom: c = CGPoint(x: bounds.midX, y: isFlipped ? bounds.maxY - 2.5 : 2.5)
      case .top: c = CGPoint(x: bounds.midX, y: isFlipped ? 2.5 : bounds.maxY - 2.5)
      case .leading: c = CGPoint(x: 2.5, y: bounds.midY)
      case .trailing: c = CGPoint(x: bounds.maxX - 2.5, y: bounds.midY)
      }
      (accent ?? NSColor.controlAccentColor).setFill()
      NSBezierPath(ovalIn: CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d)).fill()
    }
  }
  private var imageRect: CGRect {
    guard let image else { return .zero }
    let side = min(image.size.width, bounds.width, bounds.height)
    let h = inMenu ? min(image.size.height, bounds.height - 6) : side
    let w = inMenu ? min(image.size.width, bounds.width - 6) : side
    return CGRect(x: bounds.midX - w / 2, y: bounds.midY - h / 2, width: w, height: h).integral
  }

  var pinMenu: (() -> NSMenu?)?
  override func menu(for event: NSEvent) -> NSMenu? { pinMenu?() ?? super.menu(for: event) }
  var actionHandler: ((NSView) -> Void)?
  @objc func openArrow() {
    SkippyMotion.press(self)
    SkippyHoverLabel.shared.hide(from: self)
    actionHandler?(self)
  }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The name bubble shown beside launcher cells that have no hover preview.
@MainActor final class SkippyHoverLabel {
  static let shared = SkippyHoverLabel()
  static var previewsEnabled: Bool { SkippyQuiver.shared.hoverPreviewsEnabled }
  private var panel: NSPanel?
  private let text = NSTextField(labelWithString: "")
  private weak var owner: NSView?

  func show(_ title: String, beside view: NSView, edge: ArrowButton.Edge) {
    guard !title.isEmpty, let window = view.window else { return }
    owner = view
    let panel = self.panel ?? make()
    text.stringValue = title
    text.sizeToFit()
    let size = CGSize(width: ceil(text.frame.width) + 20, height: 24)
    let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
    let gap: CGFloat = 8
    var origin: CGPoint
    switch edge {
    case .bottom: origin = CGPoint(x: rect.midX - size.width / 2, y: rect.maxY + gap)
    case .top: origin = CGPoint(x: rect.midX - size.width / 2, y: rect.minY - gap - size.height)
    case .leading: origin = CGPoint(x: rect.maxX + gap, y: rect.midY - size.height / 2)
    case .trailing: origin = CGPoint(x: rect.minX - gap - size.width, y: rect.midY - size.height / 2)
    }
    if let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame {
      origin.x = min(max(origin.x, screen.minX + 4), screen.maxX - size.width - 4)
      origin.y = min(max(origin.y, screen.minY + 4), screen.maxY - size.height - 4)
    }
    panel.setFrame(CGRect(origin: origin, size: size), display: true)
    text.frame = CGRect(x: 10, y: 4, width: size.width - 20, height: 16)
    if !panel.isVisible {
      panel.alphaValue = SkippyMotion.reduced ? 1 : 0
      panel.orderFrontRegardless()
      NSAnimationContext.runAnimationGroup { $0.duration = 0.12; panel.animator().alphaValue = 1 }
    }
  }

  func hide(from view: NSView? = nil) {
    guard let panel, panel.isVisible, view == nil || owner === view else { return }
    owner = nil
    panel.orderOut(nil)
  }

  private func make() -> NSPanel {
    let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.level = .skippyLauncher; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
    p.ignoresMouseEvents = true; p.isReleasedWhenClosed = false
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    p.title = "Skippy label"
    let glass = SkippyGlassView(frame: .zero)
    glass.dark = true
    glass.cornerRadius = 12
    p.contentView = glass
    text.font = .systemFont(ofSize: 11.5, weight: .semibold)
    text.textColor = .white
    text.alignment = .center
    glass.addSubview(text)
    panel = p
    return p
  }
}

/// Scout wakes under the pointer, winks when clicked and watches incoming drops.
final class QuiverMark: FileDropSurface.ReceivingView {
  var floating = false { didSet { needsDisplay = true; updateAurora() } }
  /// -1...1 in each axis.
  var look = CGPoint.zero { didSet { if look != oldValue { needsDisplay = true } } }
  var catching = false {
    didSet {
      guard catching != oldValue else { return }
      updateEyes()
      catchMotion()
    }
  }
  var lit = false { didSet { if lit != oldValue { updateAurora() } } }
  private var pointerInside = false
  private var dockEntry = false
  private var openness: CGFloat = 0
  private var winkAmount: CGFloat = 0
  private var eyeMotion: Timer?
  private var winkMotion: Timer?
  private var aurora: CAGradientLayer?

  func setPointerInside(_ inside: Bool) {
    guard inside != pointerInside else { return }
    pointerInside = inside
    if !inside { look = .zero }
    updateEyes()
  }

  func setDockEntry(_ inside: Bool) {
    dockEntry = inside
    updateEyes()
  }

  private func updateEyes() {
    eyeMotion?.invalidate()
    let target: CGFloat = pointerInside || dockEntry || catching || winkMotion != nil ? 1 : 0
    guard !SkippyMotion.reduced, target != openness else {
      openness = target
      needsDisplay = true
      return
    }
    let start = openness
    eyeMotion = SkippyMotion.drive(duration: target == 1 ? 0.18 : 0.24, { [weak self] progress in
      self?.openness = start + (target - start) * SkippyMotion.easeOut(progress)
      self?.needsDisplay = true
    }, completion: { [weak self] in self?.eyeMotion = nil })
  }

  func wink() {
    guard !SkippyMotion.reduced, winkMotion == nil else { return }
    winkMotion = SkippyMotion.drive(duration: 0.44, { [weak self] progress in
      let close = SkippyMotion.easeOut(progress / 0.3)
      let open = SkippyMotion.easeInOut((progress - 0.55) / 0.45)
      self?.winkAmount = close * (1 - open)
      self?.needsDisplay = true
    }, completion: { [weak self] in
      self?.winkAmount = 0
      self?.winkMotion = nil
      self?.updateEyes()
    })
    updateEyes()
  }

  deinit {
    eyeMotion?.invalidate()
    winkMotion?.invalidate()
  }

  override func layout() {
    super.layout()
    updateAurora()
  }

  private func updateAurora() {
    guard floating else { aurora?.removeFromSuperlayer(); aurora = nil; return }
    wantsLayer = true
    guard let host = layer else { return }
    let ring: CAGradientLayer
    if let aurora { ring = aurora } else {
      ring = CAGradientLayer()
      ring.type = .conic
      ring.startPoint = CGPoint(x: 0.5, y: 0.5)
      ring.endPoint = CGPoint(x: 0.5, y: 0)
      let hues: [NotchModule] = [.fileShelf, .extract, .screenshot, .draw, .color, .music, .timer, .calculator, .notes, .downloads, .fileShelf]
      ring.colors = hues.map { $0.hue.base.cgColor }
      let mask = CAShapeLayer()
      mask.fillColor = nil
      mask.strokeColor = NSColor.white.cgColor
      mask.lineWidth = 2.2
      ring.mask = mask
      host.insertSublayer(ring, at: 0)
      aurora = ring
    }
    CATransaction.begin(); CATransaction.setDisableActions(true)
    let side = min(bounds.width, bounds.height)
    let frame = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
    ring.anchorPoint = CGPoint(x: 0.5, y: 0.5)
    ring.bounds = CGRect(origin: .zero, size: frame.size)
    ring.position = CGPoint(x: frame.midX, y: frame.midY)
    (ring.mask as? CAShapeLayer)?.frame = ring.bounds
    (ring.mask as? CAShapeLayer)?.path = CGPath(ellipseIn: ring.bounds.insetBy(dx: 1.4, dy: 1.4), transform: nil)
    CATransaction.commit()
    let visible: Float = lit || catching ? 1 : 0
    if ring.opacity != visible {
      let fade = CABasicAnimation(keyPath: "opacity")
      fade.fromValue = ring.presentation()?.opacity ?? ring.opacity
      fade.toValue = visible; fade.duration = 0.25
      ring.opacity = visible
      if !SkippyMotion.reduced { ring.add(fade, forKey: "fade") }
    }
    if visible > 0, ring.animation(forKey: "spin") == nil, !SkippyMotion.reduced {
      let spin = CABasicAnimation(keyPath: "transform.rotation.z")
      spin.fromValue = 0; spin.toValue = -2 * Double.pi
      spin.duration = 6; spin.repeatCount = .infinity
      ring.add(spin, forKey: "spin")
    } else if visible == 0 || SkippyMotion.reduced {
      ring.removeAnimation(forKey: "spin")
    }
  }

  private func catchMotion() {
    updateAurora()
    guard floating, !SkippyMotion.reduced else { return }
    wantsLayer = true
    guard let layer else { return }
    let size = bounds.size
    let target = catching ? SkippyMotion.centredScale(1.1, size: size) : CATransform3DIdentity
    let spring = CASpringAnimation(keyPath: "transform")
    spring.fromValue = NSValue(caTransform3D: layer.presentation()?.transform ?? layer.transform)
    spring.toValue = NSValue(caTransform3D: target)
    spring.stiffness = 380; spring.damping = 15; spring.duration = spring.settlingDuration
    layer.transform = target
    layer.add(spring, forKey: "skippy.catch")
  }

  override func draw(_ dirtyRect: NSRect) {
    let side = min(bounds.width, bounds.height) * (floating ? 0.88 : 0.84)
    let artwork = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
    if SkippyMotion.reduced {
      SkippyMascot.portrait.draw(in: artwork)
    } else {
      SkippyMascot.draw(in: artwork, openness: openness, wink: winkAmount, look: look)
    }
  }
}

private extension CGRect {
  var centerPoint: CGPoint { CGPoint(x: midX, y: midY) }
}
