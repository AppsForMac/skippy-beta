import Combine
import AppKit
import AVFoundation
import CoreImage.CIFilterBuiltins
import EventKit
import PDFKit
import SkippyCore
import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import Vision
#if canImport(FoundationModels)
import FoundationModels
#endif

enum NotchModule: String, CaseIterable, Identifiable {
  case dashboard, fileShelf, clipboard, extract, color, timer, notes, qr, search, launcher, music, downloads, awake, recent, system, calendar, calculator, screenshot, draw, convert, compress, extractArchive
  var id: String { rawValue }
  var title: String {
    switch self {
    case .dashboard: "Tool Drawer"
    case .fileShelf: "File Shelf"
    case .clipboard: "Clipboard"
    case .extract: "Extract text"
    case .color: "Pick colour"
    case .timer: "Temporal"
    case .notes: "Notes"
    case .qr: "QR tools"
    case .search: "Search"
    case .launcher: "Quick Launch"
    case .music: "Music"
    case .downloads: "Downloads"
    case .awake: "Stay awake"
    case .recent: "Recent actions"
    case .system: "Mac"
    case .calendar: "Calendar"
    case .calculator: "Calculator"
    case .screenshot: "Screenshots"
    case .draw: "Draw on screen"
    case .convert: "Convert files"
    case .compress: "Compress files"
    case .extractArchive: "Extract archive"
    }
  }
  var symbol: String {
    switch self {
    case .dashboard: "square.grid.2x2.fill"
    case .fileShelf: "shippingbox.fill"
    case .clipboard: "list.clipboard"
    case .extract: "text.viewfinder"
    case .color: "eyedropper.halffull"
    case .timer: "timer"
    case .notes: "note.text"
    case .qr: "qrcode.viewfinder"
    case .search: "magnifyingglass"
    case .launcher: "macwindow.on.rectangle"
    case .music: "waveform"
    case .downloads: "arrow.down.circle"
    case .awake: "cup.and.saucer.fill"
    case .recent: "clock.arrow.circlepath"
    case .system: "gauge.with.dots.needle.67percent"
    case .calendar: "calendar"
    case .calculator: "plus.forwardslash.minus"
    case .screenshot: "rectangle.dashed.badge.record"
    case .draw: "pencil.tip.crop.circle"
    case .convert: "arrow.trianglehead.clockwise"
    case .compress: "archivebox"
    case .extractArchive: "shippingbox.and.arrow.backward"
    }
  }
}

struct PinnedNotchApp: Codable, Identifiable, Equatable {
  var bundleIdentifier: String
  var name: String
  var id: String { bundleIdentifier }
}

@MainActor extension PinnedNotchApp {
  static let defaultMail = PinnedNotchApp(bundleIdentifier: "skippy.defaultMail", name: "Mail")
  static let defaultBrowser = PinnedNotchApp(bundleIdentifier: "skippy.defaultBrowser", name: "Safari")

  var installedURL: URL? {
    let workspace = NSWorkspace.shared
    switch self {
    case .defaultMail:
      return workspace.urlForApplication(toOpen: URL(string: "mailto:")!)
        ?? workspace.urlForApplication(withBundleIdentifier: "com.apple.mail")
    case .defaultBrowser:
      return workspace.urlForApplication(toOpen: URL(string: "https://example.com")!)
        ?? workspace.urlForApplication(withBundleIdentifier: "com.apple.Safari")
    default:
      return workspace.urlForApplication(withBundleIdentifier: bundleIdentifier)
    }
  }

  var installedName: String {
    guard let url = installedURL else { return name }
    let bundle = Bundle(url: url)
    return bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
      ?? bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String
      ?? url.deletingPathExtension().lastPathComponent
  }
}

struct NotchMacro: Codable, Identifiable {
  var id = UUID()
  var name: String
  var command: String
  var shortcutID: String { "command." + id.uuidString }
}

enum ToolTextSummary: Equatable {
  case idle, working, ready(String), failed(String)
}

@MainActor final class NotchToolStore: NSObject, ObservableObject, AVAudioPlayerDelegate {
  enum MediaAction { case previous, toggle, next }
  static let shared = NotchToolStore()
  @Published var note: String { didSet { defaults.set(note, forKey: "skippy.notch.note") } }
  @Published var timerMinutes = 25
  @Published var keepAwakeDuringTimer = false { didSet { updateAwakeActivity() } }
  @Published private(set) var timerEnd: Date?
  @Published private(set) var timerPaused = false
  @Published private(set) var remaining: TimeInterval = 0
  @Published private(set) var ocrText = "" {
    didSet { if ocrText != oldValue { intelligenceResult = "" } }
  }
  @Published private(set) var qrText = ""
  @Published private(set) var pickedColour = "#729CBB"
  @Published private(set) var recentColours: [String] = []
  @Published private(set) var audioTitle = "Choose an audio file"
  @Published private(set) var isPlaying = false
  @Published private(set) var mediaTitle = "Nothing playing"
  @Published private(set) var mediaArtist = "Music and Spotify appear here"
  @Published private(set) var mediaSource: String?
  @Published private(set) var mediaIsPlaying = false
  @Published private(set) var mediaArtwork: NSImage?
  @Published private(set) var mediaLyrics: String?
  @Published private(set) var downloads: [URL] = []
  @Published private(set) var isKeepingAwake = false
  static let pinnedAppsPreference = "skippy.notch.pinnedApps.v1"
  @Published private(set) var pinnedApps: [PinnedNotchApp] {
    didSet {
      if let data = try? JSONEncoder().encode(pinnedApps) { defaults.set(data, forKey: Self.pinnedAppsPreference) }
    }
  }
  @Published private(set) var quickLaunchApps: [PinnedNotchApp] = [] {
    didSet {
      if let data = try? JSONEncoder().encode(quickLaunchApps) { defaults.set(data, forKey: "skippy.quickLaunch") }
    }
  }
  @Published private(set) var status = "Ready"
  @Published private(set) var calendarEvents: [EKEvent] = []
  @Published private(set) var calendarMessage = "Connect Calendar to see upcoming events."
  @Published private(set) var captures: [NSImage] = []
  @Published var captureColumns = 1
  @Published private(set) var macros: [NotchMacro] {
    didSet { if let data = try? JSONEncoder().encode(macros) { defaults.set(data, forKey: "skippy.macros.v1") } }
  }
  @Published private(set) var intelligenceResult = ""
  @Published private(set) var intelligenceWorking = false
  @Published private(set) var noteSummary: ToolTextSummary = .idle
  private let defaults: UserDefaults
  let launcherPins: QuickPinStore
  private var clock: Timer?
  private var player: AVAudioPlayer?
  private var mediaRefreshInFlight = false
  private var localAudioURL: URL?
  private var localMediaDetails = MediaDetails()
  private var mediaKey: String?
  private var importedLyrics: [String: String] = [:]
  private var awakeActivity: NSObjectProtocol?
  private let eventStore = EKEventStore()
  private var iconRefresh: AnyCancellable?

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    launcherPins = defaults === UserDefaults.standard ? .shared : QuickPinStore(defaults: defaults)
    note = defaults.string(forKey: "skippy.notch.note") ?? ""
    let savedColours = defaults.stringArray(forKey: "skippy.sampledColours") ?? []
    recentColours = savedColours
    pickedColour = savedColours.first ?? "#729CBB"
    let existingPins = defaults.data(forKey: Self.pinnedAppsPreference)
      .flatMap { try? JSONDecoder().decode([PinnedNotchApp].self, from: $0) } ?? []
    pinnedApps = existingPins
    macros = defaults.data(forKey: "skippy.macros.v1")
      .flatMap { try? JSONDecoder().decode([NotchMacro].self, from: $0) } ?? [
        NotchMacro(name: "Open Downloads", command: "open ~/Downloads"),
        NotchMacro(name: "Open Calculator", command: "open -a Calculator")
      ]
    let defaultsForLaunch: [PinnedNotchApp] = [.defaultMail, .defaultBrowser,
      .init(bundleIdentifier: "com.apple.iCal", name: "Calendar"), .init(bundleIdentifier: "com.apple.Notes", name: "Notes"),
      .init(bundleIdentifier: "com.apple.Music", name: "Music"), .init(bundleIdentifier: "com.apple.Preview", name: "Preview")]
    var seen = Set<String>()
    let initialLaunch = (defaultsForLaunch + existingPins).filter { seen.insert($0.id).inserted }
    quickLaunchApps = defaults.data(forKey: "skippy.quickLaunch")
      .flatMap { try? JSONDecoder().decode([PinnedNotchApp].self, from: $0) } ?? initialLaunch
    super.init()
    iconRefresh = FileIcons.shared.changes.filter { $0.pathExtension == "app" }
      .sink { [weak self] _ in self?.objectWillChange.send() }
    if !defaults.bool(forKey: "skippy.migratedLauncherAppPins") {
      existingPins.forEach { launcherPins.add($0.id) }
      defaults.set(true, forKey: "skippy.migratedLauncherAppPins")
    }
  }

  func startTimer() {
    timerPaused = false
    runTimer(for: TimeInterval(max(1, min(180, timerMinutes)) * 60))
    status = "Timer started"
  }

  private func runTimer(for seconds: TimeInterval) {
    timerEnd = Date().addingTimeInterval(seconds)
    updateAwakeActivity()
    remaining = seconds
    clock?.invalidate()
    let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
      MainActor.assumeIsolated { self?.tick() }
    }
    RunLoop.main.add(timer, forMode: .common)
    clock = timer
    requestNotificationPermission()
  }

  func toggleTimerPause() {
    if let end = timerEnd {
      remaining = max(1, end.timeIntervalSinceNow)
      timerPaused = true
      stopClock()
    } else if timerPaused {
      timerPaused = false
      runTimer(for: remaining)
    }
  }

  func adjustTimer(by minutes: Int) {
    timerMinutes = max(1, min(180, timerMinutes + minutes))
    if let end = timerEnd {
      remaining = max(1, min(10_800, end.timeIntervalSinceNow + Double(minutes) * 60))
      timerEnd = Date().addingTimeInterval(remaining)
      requestNotificationPermission()
    } else if timerPaused {
      remaining = max(1, min(10_800, remaining + Double(minutes) * 60))
    }
  }

  func stopTimer() {
    stopClock()
    timerPaused = false
    remaining = 0
    status = "Timer stopped"
  }

  private func stopClock() {
    clock?.invalidate(); clock = nil; timerEnd = nil
    updateAwakeActivity()
    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["skippy-notch-timer"])
  }

  private func tick() {
    guard let end = timerEnd else { return }
    remaining = max(0, end.timeIntervalSinceNow)
    guard remaining == 0 else { return }
    stopClock()
    NSSound(named: "Glass")?.play()
    Toaster.shared.note("Timer finished")
    status = "Timer finished"
  }

  private func requestNotificationPermission() {
    let center = UNUserNotificationCenter.current()
    center.requestAuthorization(options: [.alert, .sound]) { [weak self] granted, _ in
      guard granted else { return }
      Task { @MainActor in self?.scheduleTimerNotification() }
    }
  }

  private func scheduleTimerNotification() {
    guard let end = timerEnd else { return }
    let content = UNMutableNotificationContent()
    content.title = "Skippy timer"
    content.body = "Time is up."
    content.sound = .default
    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, end.timeIntervalSinceNow), repeats: false)
    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["skippy-notch-timer"])
    UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "skippy-notch-timer", content: content, trigger: trigger))
  }

  func copyColour(_ hex: String) {
    pickedColour = hex
    recentColours = Array(([hex] + recentColours.filter { $0 != hex }).prefix(6))
    defaults.set(recentColours, forKey: "skippy.sampledColours")
    copyText(hex, label: "Colour")
  }

  func pickColour() {
    let restore = DropPopupController.beginToolScreenSelection()
    let restoreLauncher = SkippyQuiver.shared.suspendForCapture()
    NSColorSampler().show { [weak self] colour in
      Task { @MainActor in
        defer { restore(); restoreLauncher() }
        guard let colour, let hex = Self.hexValue(for: colour) else { return }
        self?.copyColour(hex)
      }
    }
  }

  nonisolated static func hexValue(for colour: NSColor) -> String? {
    guard let rgb = colour.usingColorSpace(.sRGB) else { return nil }
    func byte(_ fraction: CGFloat) -> Int { Int((min(1, max(0, fraction)) * 255).rounded()) }
    return String(format: "#%02X%02X%02X", byte(rgb.redComponent), byte(rgb.greenComponent), byte(rgb.blueComponent))
  }

  @Published private(set) var ocrMessage: String?
  @Published private(set) var extractingText = false
  @Published private(set) var ocrIsClipboardText = false

  func extractFromClipboard(_ board: NSPasteboard = .general) async {
    guard beginOCR() else { return }
    defer { extractingText = false }
    guard ClipboardHistoryStore.canRead(board) else {
      ocrMessage = "This clipboard item is marked private."
      return
    }
    if let image = NSImage(pasteboard: board),
      let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) {
      publishOCR(await TextRecognition.recognizeText(in: cg), to: board)
    } else if let text = board.string(forType: .string), !text.isEmpty {
      ocrIsClipboardText = true
      ocrText = text
      ocrMessage = "Already on the clipboard."
    } else {
      ocrMessage = "Copy text or an image, then try again."
    }
  }

  func extractFromScreen() {
    guard beginOCR() else { return }
    ScreenCaptureWorkspace.shared.capture(.area) { [weak self] result in
      guard let self else { return }
      switch result {
      case .success(let images):
        guard let image = images.first else {
          self.extractingText = false
          self.ocrMessage = "Screen selection cancelled."
          return
        }
        Task {
          self.publishOCR(await TextRecognition.recognizeText(in: image))
          self.extractingText = false
        }
      case .failure(let error):
        self.extractingText = false
        self.reportCaptureError(error)
      }
    }
  }

  private func beginOCR() -> Bool {
    guard !extractingText else { return false }
    resetCaptureFeedback()
    ocrText = ""
    ocrIsClipboardText = false
    ocrMessage = nil
    extractingText = true
    return true
  }

  func connectCalendar() {
    Task {
      do {
        guard try await eventStore.requestFullAccessToEvents() else {
          calendarMessage = "Calendar access is off. Allow it in System Settings."
          return
        }
        refreshCalendar()
      } catch { calendarMessage = "Could not access Calendar: \(error.localizedDescription)" }
    }
  }

  func refreshCalendar() {
    guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
      calendarMessage = "Connect Calendar to see upcoming events."
      return
    }
    let start = Date()
    guard let end = Calendar.current.date(byAdding: .day, value: 14, to: start) else { return }
    let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
    calendarEvents = eventStore.events(matching: predicate).sorted { $0.startDate < $1.startDate }
    calendarMessage = calendarEvents.isEmpty ? "No upcoming events in the next two weeks." : "Upcoming events"
  }

  func captureAnother() {
    captureWorkspace(.area)
  }

  func addCapture(from url: URL) {
    guard let data = try? Data(contentsOf: url), let image = NSImage(data: data), image.isValid else {
      status = "Could not read the screenshot"; return
    }
    captures.append(image)
    status = "Screenshot added"
  }

  func captureForLens() {
    captureScreenArea { [weak self] cgImage in
      let image = NSImage(cgImage: cgImage, size: .zero)
      NSPasteboard.general.clearContents()
      guard NSPasteboard.general.writeObjects([image]), let address = URL(string: "https://lens.google.com/") else {
        self?.captureMessage = "Could not copy the screenshot"; return
      }
      NSWorkspace.shared.open(address)
      self?.captureMessage = "Screenshot copied. Paste it into Google Lens."
    }
  }

  @Published private(set) var captureMessage: String?
  @Published private(set) var captureNeedsPermission = false
  @Published private(set) var captureFailed = false

  func clearCaptures() { captures.removeAll(); resetCaptureFeedback() }

  func resetCaptureFeedback() {
    captureMessage = nil
    captureNeedsPermission = false
    captureFailed = false
  }

  func captureWorkspace(_ mode: WorkspaceCaptureMode) {
    resetCaptureFeedback()
    ScreenCaptureWorkspace.shared.capture(mode) { [weak self] result in self?.acceptCaptures(result) }
  }

  func acceptCaptures(_ result: Result<[CGImage], Error>) {
    switch result {
    case .success(let images):
      guard !images.isEmpty else { return }
      captures.append(contentsOf: images.map { NSImage(cgImage: $0, size: .zero) })
      captureMessage = images.count == 1 ? "Screenshot added" : "\(images.count) screenshots added"
    case .failure(let error): reportCaptureError(error)
    }
  }

  private func reportCaptureError(_ error: Error) {
    captureMessage = error.localizedDescription
    captureNeedsPermission = (error as? ScreenCaptureWorkspace.CaptureError) == .permission
    captureFailed = true
    status = error.localizedDescription
  }

  func moveCapture(_ index: Int, by step: Int) {
    guard captures.indices.contains(index), captures.indices.contains(index + step) else { return }
    captures.swapAt(index, index + step)
  }

  func removeCapture(_ index: Int) {
    if captures.indices.contains(index) { captures.remove(at: index) }
  }

  private func combinedCapturePNG() -> Data? {
    let images = captures.compactMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
    guard images.count == captures.count, !images.isEmpty,
      let combined = CaptureComposition.combine(images, columns: captureColumns) else {
      captureMessage = "The combined image is too large. Remove a region or switch layouts."
      return nil
    }
    let png = NSBitmapImageRep(cgImage: combined).representation(using: .png, properties: [:])
    if png == nil { captureMessage = "Could not encode the image as PNG." }
    return png
  }

  func copyCombinedCaptures() {
    resetCaptureFeedback()
    guard let png = combinedCapturePNG() else { return }
    NSPasteboard.general.clearContents()
    captureMessage = NSPasteboard.general.setData(png, forType: .png) ? "Combined image copied" : "Could not copy the image"
  }

  func saveCombinedCaptures() {
    resetCaptureFeedback()
    guard let png = combinedCapturePNG() else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    panel.nameFieldStringValue = "Skippy capture.png"
    guard DropPopupController.shared.runModal(panel.runModal) == .OK, let url = panel.url else { return }
    do { try png.write(to: url, options: .atomic); captureMessage = "Combined image saved" }
    catch { captureMessage = error.localizedDescription }
  }

  private func captureScreenArea(_ completion: @escaping (CGImage) -> Void) {
    resetCaptureFeedback()
    ScreenCaptureWorkspace.shared.capture(.area) { [weak self] result in
      switch result {
      case .success(let images): if let image = images.first { completion(image) }
      case .failure(let error): self?.reportCaptureError(error)
      }
    }
  }

  func chooseImageForOCR(using shelf: DropPopupController) {
    guard !extractingText else { return }
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.image, .pdf]
    panel.allowsMultipleSelection = false
    panel.message = "Choose an image or a PDF to read"
    guard shelf.runModal(panel.runModal) == .OK, let url = panel.url, beginOCR() else { return }
    Task {
      let text = await TextRecognition.recognizeDocument(in: url)
      publishOCR(text)
      extractingText = false
    }
  }

  private func publishOCR(_ text: String?, to board: NSPasteboard = .general) {
    guard let text else {
      ocrMessage = "No readable text found. Try a clearer image or a larger selection."
      return
    }
    ocrText = text
    board.clearContents()
    ocrMessage = board.setString(text, forType: .string) ? "Copied to clipboard." : "Could not copy automatically."
  }

  func generateQR(_ value: String) -> NSImage? {
    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(trimmed.utf8)
    filter.correctionLevel = "M"
    guard let output = filter.outputImage?.transformed(by: .init(scaleX: 8, y: 8)) else { return nil }
    let rep = NSCIImageRep(ciImage: output)
    let image = NSImage(size: rep.size)
    image.addRepresentation(rep)
    return image
  }

  func copyQR(_ value: String) {
    guard let image = generateQR(value) else { status = "Enter text or a link"; return }
    NSPasteboard.general.clearContents(); NSPasteboard.general.writeObjects([image])
    status = "QR code copied"
  }

  func scanQR() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.image]
    panel.message = "Choose an image containing a QR code"
    guard DropPopupController.shared.runModal(panel.runModal) == .OK, let url = panel.url else { return }
    readQR(at: url)
  }

  func scanScreenQR() {
    captureScreenArea { [weak self] image in
      self?.readQR(using: VNImageRequestHandler(cgImage: image))
    }
  }

  func scanClipboardQR() {
    guard let image = NSImage(pasteboard: .general), let data = image.tiffRepresentation else {
      status = "Copy an image containing a QR code first"; return
    }
    readQR(using: VNImageRequestHandler(data: data))
  }

  private func readQR(at url: URL) { readQR(using: VNImageRequestHandler(url: url)) }

  private func readQR(using handler: VNImageRequestHandler) {
    let request = VNDetectBarcodesRequest { [weak self] request, _ in
      let value = (request.results as? [VNBarcodeObservation])?.first?.payloadStringValue
      Task { @MainActor in
        guard let value else { self?.status = "No QR code found"; return }
        self?.qrText = value
        self?.copyText(value, label: "QR result")
      }
    }
    request.symbologies = [.qr]
    do { try handler.perform([request]) }
    catch { status = "Could not read that image" }
  }

  func searchGoogle(_ query: String) {
    guard let url = Self.searchURL(for: query),
          let browser = NSWorkspace.shared.urlForApplication(toOpen: url) else { return }
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.activates = true
    NSWorkspace.shared.open([url], withApplicationAt: browser, configuration: configuration) { app, error in
      Task { @MainActor in
        if let error { self.status = error.localizedDescription; return }
        let shelf = DropPopupController.shared
        if shelf.activeModule == .search { shelf.dismiss() }
        app?.activate(options: [])
      }
    }
  }

  static func searchURL(for query: String) -> URL? {
    let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return nil }
    var components = URLComponents(string: "https://www.google.com/search")!
    components.queryItems = [URLQueryItem(name: "q", value: value)]
    components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
    return components.url
  }

  func addMacro(name: String, command: String) {
    let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
    let script = command.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !title.isEmpty, !script.isEmpty else { status = "Enter a name and command"; return }
    macros.append(NotchMacro(name: title, command: script))
    status = "Command saved"
  }

  func removeMacro(_ macro: NotchMacro) {
    launcherPins.remove(macro.shortcutID)
    macros.removeAll { $0.id == macro.id }
  }

  func runMacro(_ macro: NotchMacro) {
    let alert = NSAlert()
    alert.messageText = "Run \(macro.name)?"
    alert.informativeText = "This runs the following command with your account permissions:\n\n\(macro.command)"
    alert.addButton(withTitle: "Run")
    alert.addButton(withTitle: "Cancel")
    guard DropPopupController.shared.runModal(alert.runModal) == .alertFirstButtonReturn else { return }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/zsh")
    process.arguments = ["-c", macro.command]
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    process.terminationHandler = { [weak self] process in
      DispatchQueue.main.async {
        self?.status = process.terminationStatus == 0 ? "Command finished" : "Command failed (\(process.terminationStatus))"
      }
    }
    do { try process.run(); status = "Running \(macro.name)…" }
    catch { status = "Could not start command" }
  }

  var launchableApps: [NSRunningApplication] {
    NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
      .reduce(into: [String: NSRunningApplication]()) { result, app in
        result[app.bundleIdentifier ?? app.localizedName ?? UUID().uuidString] = app
      }.values.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
  }

  func activate(_ app: NSRunningApplication) {
    app.activate(options: [])
  }

  var launcherApps: [PinnedNotchApp] {
    pinnedApps.filter { launcherPins.contains($0.id) }
  }

  func togglePinned(_ app: NSRunningApplication) {
    guard let bundleIdentifier = app.bundleIdentifier else { return }
    let pin = PinnedNotchApp(bundleIdentifier: bundleIdentifier, name: app.localizedName ?? "App")
    if launcherPins.contains(pin.id) { launcherPins.remove(pin.id) }
    else { pinApp(pin) }
  }

  func choosePinnedApp() -> PinnedNotchApp? {
    guard let app = chooseApplication(message: "Choose an app to pin to Skippy") else { return nil }
    pinApp(app)
    status = "App pinned"
    return app
  }

  func pinApp(_ app: PinnedNotchApp) {
    if !pinnedApps.contains(where: { $0.id == app.id }) { pinnedApps.append(app) }
    launcherPins.add(app.id)
  }
  func addQuickLaunchApp(replacing old: PinnedNotchApp? = nil) {
    guard let app = chooseApplication(message: old == nil ? "Choose an app for Quick Launch" : "Choose a replacement app") else { return }
    if app.id != old?.id && quickLaunchApps.contains(where: { $0.id == app.id }) {
      status = "\(app.name) is already in Quick Launch"
      return
    }
    if let old, let index = quickLaunchApps.firstIndex(where: { $0.id == old.id }) {
      quickLaunchApps[index] = app
    } else {
      quickLaunchApps.append(app)
    }
  }

  private func chooseApplication(message: String) -> PinnedNotchApp? {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.applicationBundle]
    panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
    panel.message = message
    panel.prompt = "Choose"
    guard DropPopupController.shared.runModal(panel.runModal) == .OK, let url = panel.url,
      let bundle = Bundle(url: url), let id = bundle.bundleIdentifier else { return nil }
    return PinnedNotchApp(bundleIdentifier: id, name: url.deletingPathExtension().lastPathComponent)
  }

  func removeQuickLaunchApp(_ app: PinnedNotchApp) { quickLaunchApps.removeAll { $0.id == app.id } }

  func moveQuickLaunchApp(_ app: PinnedNotchApp, by step: Int) {
    guard let index = quickLaunchApps.firstIndex(where: { $0.id == app.id }),
      quickLaunchApps.indices.contains(index + step) else { return }
    quickLaunchApps.swapAt(index, index + step)
  }

  func isPinned(_ app: NSRunningApplication) -> Bool {
    guard let id = app.bundleIdentifier else { return false }
    return launcherPins.contains(id)
  }

  func icon(for app: PinnedNotchApp) -> NSImage {
    guard let url = app.installedURL else { return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage() }
    return FileIcons.shared.image(for: url)
  }

  func launch(_ app: PinnedNotchApp, onOpen: (@MainActor () -> Void)? = nil) {
    guard let url = app.installedURL else {
      status = "\(app.name) is no longer installed"; return
    }
    NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, error in
      Task { @MainActor in
        if let error { self?.status = "Could not open \(app.name): \(error.localizedDescription)" }
        else { onOpen?() }
      }
    }
  }

  func refreshDownloads() async {
    guard let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
    let files = await Task.detached(priority: .utility) { Self.recentDownloads(in: folder) }.value
    if !Task.isCancelled { downloads = files }
  }

  nonisolated static func recentDownloads(in folder: URL) -> [URL] {
    let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isDirectoryKey]
    let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys),
                                                              options: [.skipsHiddenFiles])) ?? []
    let dated: [(URL, Date)] = urls.compactMap { url in
      guard let info = try? url.resourceValues(forKeys: keys), info.isDirectory == false else { return nil }
      return (url, info.contentModificationDate ?? .distantPast)
    }
    return dated.sorted { $0.1 > $1.1 }.prefix(12).map { $0.0 }
  }

  func openDownloads() {
    guard let folder = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { return }
    NSWorkspace.shared.open(folder)
  }

  func toggleStayAwake() {
    isKeepingAwake.toggle()
    updateAwakeActivity()
    status = isKeepingAwake ? "Mac will stay awake" : awakeActivity != nil ? "The running timer is keeping the Mac awake" : "Normal sleep restored"
  }

  private func updateAwakeActivity() {
    let needed = isKeepingAwake || (timerEnd != nil && keepAwakeDuringTimer)
    if needed, awakeActivity == nil {
      awakeActivity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .idleSystemSleepDisabled],
        reason: "Skippy is keeping this Mac awake")
    } else if !needed, let activity = awakeActivity {
      ProcessInfo.processInfo.endActivity(activity)
      awakeActivity = nil
    }
  }

  func chooseAudio() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.audio]
    guard let url = chooseMusicFile(panel) else { return }
    playAudio(at: url)
  }

  func playAudio(at url: URL) {
    do {
      let opened = try AVAudioPlayer(contentsOf: url)
      player = opened
      player?.delegate = self
      localAudioURL = url
      localMediaDetails = MediaDetails()
      audioTitle = url.deletingPathExtension().lastPathComponent
      isPlaying = opened.play(); status = isPlaying ? "Playing" : "Audio output unavailable"
      displayLocalAudio()
      Task {
        let details = await Self.readLocalMedia(at: url)
        guard localAudioURL == url else { return }
        localMediaDetails = details
        if mediaKey == url.absoluteString { applyMediaDetails(details) }
      }
    } catch { status = "That audio file could not be played" }
  }

  func toggleAudio() {
    guard let player else { chooseAudio(); return }
    if player.isPlaying { player.pause(); isPlaying = false; status = "Paused" }
    else { isPlaying = player.play(); status = isPlaying ? "Playing" : "Audio output unavailable" }
  }

  /// Music and Spotify expose stable AppleScript dictionaries; this avoids private MediaRemote APIs.
  func refreshMedia() {
    guard !mediaRefreshInFlight else { return }
    if player?.isPlaying == true { displayLocalAudio(); return }
    let running = [("com.apple.Music", "Music"), ("com.spotify.client", "Spotify")]
      .filter { NSRunningApplication.runningApplications(withBundleIdentifier: $0.0).first != nil }
      .map(\.1)
    mediaRefreshInFlight = true
    Task {
      let snapshot = await Task.detached(priority: .utility) { Self.readMedia(from: running) }.value
      mediaRefreshInFlight = false
      if player?.isPlaying == true { displayLocalAudio(); return }
      if let snapshot, snapshot.playing || player == nil {
        mediaIsPlaying = snapshot.playing; mediaTitle = snapshot.title
        mediaArtist = snapshot.artist; mediaSource = snapshot.source
        guard mediaKey != snapshot.key else { return }
        mediaKey = snapshot.key
        applyMediaDetails(MediaDetails())
        let details = await Self.readSystemMediaDetails(snapshot)
        guard mediaKey == snapshot.key else { return }
        applyMediaDetails(details)
      } else { displayLocalAudio() }
    }
  }

  private func displayLocalAudio() {
    mediaSource = nil
    mediaIsPlaying = false
    mediaTitle = player == nil ? "Nothing playing" : audioTitle
    mediaArtist = player == nil ? "Music and Spotify appear here" : "Local audio"
    mediaKey = localAudioURL?.absoluteString
    applyMediaDetails(localMediaDetails)
  }

  private func applyMediaDetails(_ details: MediaDetails) {
    mediaArtwork = details.artwork.flatMap(NSImage.init(data:))
    mediaLyrics = mediaKey.flatMap { importedLyrics[$0] } ?? details.lyrics
  }

  var canLoadLyrics: Bool { mediaKey != nil }

  func chooseLyrics() {
    guard let key = mediaKey else { return }
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.plainText] + [UTType(filenameExtension: "lrc")].compactMap { $0 }
    panel.message = "Choose lyrics for this track"
    guard let url = chooseMusicFile(panel) else { return }
    guard let text = Self.readLyricsFile(url) else { status = "Could not read lyrics from this file"; return }
    importedLyrics[key] = text
    if mediaKey == key { mediaLyrics = text }
  }

  private func chooseMusicFile(_ panel: NSOpenPanel) -> URL? {
    return DropPopupController.shared.runModal(panel.runModal) == .OK ? panel.url : nil
  }

  func controlMedia(_ action: MediaAction) {
    guard let source = mediaSource else { toggleAudio(); refreshMedia(); return }
    let command: String
    switch action {
    case .previous: command = "previous track"
    case .toggle: command = "playpause"
    case .next: command = "next track"
    }
    status = "Sending to \(source)…"
    Task {
      let succeeded = await Task.detached(priority: .userInitiated) {
        Self.runAppleScript("tell application \"\(source)\" to \(command)", timeout: 1) != nil
      }.value
      status = succeeded ? (action == .toggle ? "Playback changed" : "Track changed")
        : "\(source) did not accept that control"
      refreshMedia()
    }
  }

  private struct SystemTrack: Sendable {
    let source: String
    let playing: Bool
    let title: String
    let artist: String
    let id: String
    var key: String { source + ":" + id }
  }

  private struct MediaDetails: Sendable {
    var artwork: Data?
    var lyrics: String?
  }

  private nonisolated static func readMedia(from applications: [String]) -> SystemTrack? {
    var paused: SystemTrack?
    for application in applications {
      let identity = application == "Music" ? "persistent ID" : "id"
      let script = """
      tell application "\(application)" to set bits to {(player state as text), name of current track, artist of current track, (\(identity) of current track as text)}
      set AppleScript's text item delimiters to ASCII character 31
      return bits as text
      """
      guard let output = runAppleScript(script, timeout: 0.7) else { continue }
      let values = output.components(separatedBy: "\u{1F}")
      guard values.count == 4, !values[3].isEmpty else { continue }
      let track = SystemTrack(source: application, playing: values[0].lowercased() == "playing",
        title: values[1].isEmpty ? "Unknown track" : values[1], artist: values[2].isEmpty ? application : values[2], id: values[3])
      if track.playing { return track }
      if paused == nil { paused = track }
    }
    return paused
  }

  private nonisolated static func readSystemMediaDetails(_ track: SystemTrack) async -> MediaDetails {
    if track.source == "Music" {
      return await Task.detached(priority: .utility) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("skippy-cover-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let path = file.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        set lyricText to ""
        tell application "Music"
          set skippyTrack to current track
          set trackID to (persistent ID of skippyTrack as text)
          try
            set lyricText to (lyrics of skippyTrack as text)
            if length of lyricText > 8000 then set lyricText to text 1 thru 8000 of lyricText
          end try
          try
            set artBytes to raw data of artwork 1 of skippyTrack
          end try
        end tell
        try
          set handle to open for access (POSIX file "\(path)") with write permission
          try
            write artBytes to handle
          end try
          close access handle
        end try
        return trackID & (ASCII character 31) & lyricText
        """
        guard let output = runAppleScript(script, timeout: 2),
              let separator = output.firstIndex(of: "\u{1F}"), output[..<separator] == track.id else { return MediaDetails() }
        let art = (try? Data(contentsOf: file)).flatMap { $0.count <= 8_000_000 ? $0 : nil }
        return MediaDetails(artwork: art, lyrics: cleanLyrics(String(output[output.index(after: separator)...])))
      }.value
    }
    let result = await Task.detached(priority: .utility) {
      runAppleScript("""
        tell application "Spotify" to set bits to {(id of current track as text), (artwork url of current track as text)}
        set AppleScript's text item delimiters to ASCII character 31
        return bits as text
        """, timeout: 1)
    }.value
    let fields = result?.components(separatedBy: "\u{1F}") ?? []
    guard fields.count == 2, fields[0] == track.id, let url = URL(string: fields[1]),
          url.scheme == "https", url.host == "i.scdn.co",
          let (data, response) = try? await URLSession.shared.data(from: url),
          let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 8_000_000 else { return MediaDetails() }
    return MediaDetails(artwork: data)
  }

  private nonisolated static func readLocalMedia(at url: URL) async -> MediaDetails {
    let asset = AVURLAsset(url: url)
    let metadata = (try? await asset.load(.commonMetadata)) ?? []
    let artwork = AVMetadataItem.metadataItems(from: metadata, filteredByIdentifier: .commonIdentifierArtwork).first
    let image = try? await artwork?.load(.dataValue)
    let sidecar = url.deletingPathExtension()
    let lyrics = (try? await asset.load(.lyrics)).flatMap(cleanLyrics)
      ?? readLyricsFile(sidecar.appendingPathExtension("lrc"))
      ?? readLyricsFile(sidecar.appendingPathExtension("txt"))
    return MediaDetails(artwork: image, lyrics: lyrics)
  }

  nonisolated static func cleanLyrics(_ text: String) -> String? {
    let lyrics = text.replacingOccurrences(of: #"\[(?:\d{1,3}:\d{2}(?:[.:]\d+)?)\]"#, with: "", options: .regularExpression)
      .replacingOccurrences(of: #"(?m)^\[[A-Za-z]+:[^\]]*\]\s*$"#, with: "", options: .regularExpression)
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return lyrics.isEmpty ? nil : lyrics
  }

  private nonisolated static func readLyricsFile(_ url: URL) -> String? {
    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 256_000,
          let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
    return cleanLyrics(text)
  }

  private nonisolated static func runAppleScript(_ source: String, timeout: TimeInterval) -> String? {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = ["-e", source]
    process.standardOutput = output
    process.standardError = Pipe()
    do { try process.run() } catch { return nil }
    let deadline = Date().addingTimeInterval(timeout)
    while process.isRunning, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
    guard !process.isRunning else { process.terminate(); return nil }
    guard process.terminationStatus == 0 else { return nil }
    return String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    Task { @MainActor in self.isPlaying = false; self.status = "Finished" }
  }

  func copyText(_ value: String, label: String) {
    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string)
    Toaster.shared.copied(label)
  }

  func summarizeWithAppleIntelligence(_ text: String) {
    let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !input.isEmpty, !intelligenceWorking else { return }
    intelligenceResult = ""
    intelligenceWorking = true
    status = "Summarising on this Mac…"
    Task {
      defer { intelligenceWorking = false }
      let result = await Self.appleSummary(for: input)
      guard ocrText.trimmingCharacters(in: .whitespacesAndNewlines) == input else { return }
      switch result {
      case .ready(let text): intelligenceResult = text; status = "Summary ready"
      case .failed(let message): status = message
      case .idle, .working: break
      }
    }
  }

  func summarizeNote() {
    let input = note.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !input.isEmpty, noteSummary != .working else { return }
    noteSummary = .working
    Task { noteSummary = await Self.appleSummary(for: input) }
  }

  private static func appleSummary(for input: String) async -> ToolTextSummary {
    #if canImport(FoundationModels)
    guard #available(macOS 26.0, *) else { return .failed("Apple Intelligence needs macOS 26 or later.") }
    guard SystemLanguageModel.default.isAvailable else { return .failed("Apple Intelligence is not available on this Mac.") }
    do {
      let session = LanguageModelSession(model: SystemLanguageModel.default,
        instructions: "Summarize user-provided text clearly and briefly. Do not invent facts.")
      let response = try await session.respond(to: "Summarize this in at most five bullets:\n\n\(String(input.prefix(12_000)))")
      let summary = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
      return summary.isEmpty ? .failed("No summary was returned. Try again.") : .ready(summary)
    } catch { return .failed("Apple Intelligence could not finish: \(error.localizedDescription)") }
    #else
    return .failed("Apple Intelligence is unavailable in this build.")
    #endif
  }
}

struct LauncherPinButton: View {
  let module: NotchModule
  @ObservedObject private var pins = QuickPinStore.shared

  var body: some View {
    let pinned = pins.contains(module.id)
    let title = pinned ? "Unpin from Scout" : "Pin to Scout"
    Button {
      SkippyQuiver.shared.toggleQuickPin(module.id)
    } label: {
      Image(systemName: pinned ? "star.fill" : "star")
        .frame(width: 23, height: 22)
    }.buttonStyle(.plain).help(title).accessibilityLabel(title)
  }
}

struct ToolPanelDraft {
  var qrInput = ""
  var scanningQR = false
  var webQuery = ""
  var showingMacros = false
  var macroName = ""
  var macroCommand = ""
  var documentFonts = ""
  var deliveredAlerts = ""
  let fileAction = ShelfFileActionState()
  let shelfSelection = ShelfPanelSelection()
}

struct ToolWindowPinButton: View {
  @ObservedObject var shelf: DropPopupController
  var draft = ToolPanelDraft()

  var body: some View {
    let title = shelf.keepArrowOpen ? "Unpin and close window" : "Pin as a movable window"
    Button {
      shelf.toggleArrowRetention(draft: draft)
    } label: {
      Image(systemName: shelf.keepArrowOpen ? "pin.fill" : "pin")
        .frame(width: 23, height: 22)
    }.buttonStyle(.plain).help(title).accessibilityLabel(title)
  }
}

#if DEBUG
// XCTest reads the native hit areas after the real tool window completes layout.
private struct ToolControlLayoutProbe: NSViewRepresentable {
  let name: String

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    view.identifier = NSUserInterfaceItemIdentifier("skippy.tool." + name)
    return view
  }

  func updateNSView(_ view: NSView, context: Context) {}
}
#endif

private extension View {
  @ViewBuilder func markToolControl(_ name: String) -> some View {
    #if DEBUG
    background { ToolControlLayoutProbe(name: name).allowsHitTesting(false).accessibilityHidden(true) }
    #else
    self
    #endif
  }
}

struct ToolWindowGrip: View {
  let shelf: DropPopupController
  var draft = ToolPanelDraft()

  var body: some View {
    VStack(spacing: 2) {
      ForEach(0..<3) { _ in
        HStack(spacing: 2) {
          Circle().frame(width: 2.5, height: 2.5)
          Circle().frame(width: 2.5, height: 2.5)
        }
      }
    }
    .foregroundStyle(.primary.opacity(0.72))
    .frame(width: 24, height: 24)
    .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
    .contentShape(Rectangle())
    .markToolControl("move")
    .overlay { CourierMoveHandle { shelf.moveTool(with: $0, draft: draft) } }
    .fixedSize()
    .help("Drag to move window")
    .accessibilityLabel("Move window")
    .accessibilityHint(shelf.keepArrowOpen ? "Drag the handle to move this window" : "Activating detaches this tool from Scout")
    .accessibilityAddTraits(shelf.keepArrowOpen ? [] : .isButton)
    .accessibilityAction {
      if !shelf.keepArrowOpen { shelf.toggleArrowRetention(draft: draft) }
    }
  }
}

struct ToolWindowClose: View {
  let title: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: "xmark")
        .font(.system(size: 11, weight: .semibold))
        .frame(width: 24, height: 24)
        .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .fixedSize()
    .help("Close " + title)
    .accessibilityLabel("Close " + title)
    .markToolControl("close")
  }
}

struct DetachedToolView: View {
  @ObservedObject var shelf: DropPopupController
  let draft: ToolPanelDraft
  @ObservedObject private var skins = SkinStore.shared

  var body: some View {
    let shape = SkippyNotchShape(attachedToMenuBar: false)
    NotchToolsView(shelf: shelf, skin: skins.skin, draft: draft)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .background(skins.skin.palette.paper, in: shape)
      .clipShape(shape)
      .overlay { shape.stroke(skins.skin.palette.line, lineWidth: 0.8).allowsHitTesting(false) }
      .overlay(alignment: .bottomTrailing) {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
          .font(.system(size: 9, weight: .semibold))
          .foregroundStyle(.secondary)
          .frame(width: PinnedToolResizeEdge.gripSize, height: PinnedToolResizeEdge.gripSize)
          .padding([.bottom, .trailing], 2)
          .allowsHitTesting(false)
          .accessibilityHidden(true)
      }
      .preferredColorScheme(skins.skin == .night ? .dark : .light)
  }
}

struct NotchToolsView: View {
  @ObservedObject var shelf: DropPopupController
  @ObservedObject private var tools = NotchToolStore.shared
  @ObservedObject private var clipboard = ClipboardHistoryStore.shared
  @ObservedObject private var recent = RecentActionStore.shared
  @EnvironmentObject private var store: ShelfStore
  var skin: SkippySkin
  @ObservedObject private var shortcuts = CourierShortcutStore.shared
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var feedback: String?
  @State private var feedbackRevision = 0
  @State private var macReadings: MacReadings?
  @State private var clipboardPreview: String?

  @State private var draft: ToolPanelDraft

  init(shelf: DropPopupController, skin: SkippySkin, draft: ToolPanelDraft = .init()) {
    self.shelf = shelf
    self.skin = skin
    _draft = State(initialValue: draft)
  }

  var body: some View {
    VStack(spacing: 7) {
      if !shelf.choosingArrow && shelf.activeModule != .dashboard && shelf.activeModule != .calculator {
        header.fixedSize(horizontal: false, vertical: true).layoutPriority(1)
      }
      GeometryReader { space in
        Group {
          if shelf.choosingArrow || shelf.activeModule == .dashboard { ArrowFinder(shelf: shelf) }
          else { moduleBody }
        }
        .id(shelf.choosingArrow || shelf.activeModule == .dashboard ? "finder" : shelf.activeModule.rawValue)
        .frame(width: space.size.width, height: space.size.height, alignment: .topLeading)
        .clipped()
        .transition(.opacity.combined(with: .offset(y: 4)))
      }
      if !shelf.choosingArrow && !usesCompactHeader && shelf.activeModule != .calculator && shelf.activeModule != .dashboard {
        HStack {
          if let feedback {
            Text(feedback).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
          }
          Spacer()
          Button { shelf.chooseArrow() } label: {
            Label("Find a tool", systemImage: "magnifyingglass")
            Text(shortcuts.binding(for: .chooseArrow).displayName).monospaced()
          }
          .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(.secondary)
          .accessibilityLabel("Find a tool")
          NotchIconButton(symbol: "gearshape", help: "Settings", action: AppController.shared.openPreferences)
        }
      }
    }
    .padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 9)
    .animation(reduceMotion ? nil : .smooth(duration: 0.23), value: shelf.activeModule)
    .onChange(of: shelf.activeModule) { _, module in
      feedback = nil
      if module != .launcher { draft.showingMacros = false }
    }
    .onReceive(tools.$status.dropFirst()) { status in
      feedback = status
      feedbackRevision += 1
    }
    .task(id: feedbackRevision) {
      guard feedback != nil else { return }
      do { try await Task.sleep(for: .seconds(3)) } catch { return }
      feedback = nil
    }
    .task(id: shelf.activeModule.rawValue + (shelf.isArrowPreview ? "-preview" : "-open")) {
      if shelf.activeModule == .system {
        var last: MacReadings.Sample?
        while !Task.isCancelled {
          let current = MacReadings.Sample()
          macReadings = MacReadings(current, previous: last)
          last = current
          try? await Task.sleep(for: .seconds(2))
        }
        return
      }
      if shelf.activeModule == .downloads { await tools.refreshDownloads() }
      if shelf.activeModule == .calendar, EKEventStore.authorizationStatus(for: .event) == .fullAccess {
        tools.refreshCalendar()
      }
      guard !shelf.isArrowPreview, shelf.activeModule == .music else { return }
      while !Task.isCancelled {
        tools.refreshMedia()
        try? await Task.sleep(for: .seconds(2))
      }
    }
  }

  private var usesCompactHeader: Bool {
    [.launcher, .color, .timer, .clipboard, .music, .fileShelf, .qr, .draw, .screenshot, .system].contains(shelf.activeModule)
  }

  private var header: some View {
    HStack(spacing: 6) {
      ToolWindowGrip(shelf: shelf, draft: draft)
      ToolTile(module: shelf.activeModule, size: 20)
      VStack(alignment: .leading, spacing: 1) {
        Text(shelf.activeModule.title).font(.system(size: 13, weight: .semibold))
        if !usesCompactHeader {
          Text(headerSubtitle).font(.system(size: 10)).foregroundStyle(.secondary)
        } else if shelf.activeModule == .color, let feedback {
          Text(feedback).font(.caption2).foregroundStyle(.secondary)
        }
      }.lineLimit(1)
      Spacer(minLength: 0)
      if !shelf.isArrowPreview {
        switch shelf.activeModule {
        case .music:
          Button(action: shelf.toggleMusicLyrics) {
            Image(systemName: "music.note.list")
          }.buttonStyle(.plain).fixedSize()
            .help(shelf.musicLyricsExpanded ? "Hide lyrics" : "Show lyrics")
            .accessibilityLabel(shelf.musicLyricsExpanded ? "Hide lyrics" : "Show lyrics")
        case .launcher:
          Button {
            draft.showingMacros.toggle()
            shelf.setQuickLaunchCommands(draft.showingMacros)
          } label: { Image(systemName: draft.showingMacros ? "macwindow.on.rectangle" : "terminal") }
            .buttonStyle(.plain).fixedSize()
            .help(draft.showingMacros ? "Show apps" : "Show commands")
            .accessibilityLabel(draft.showingMacros ? "Show apps" : "Show commands")
        default:
          EmptyView()
        }
        LauncherPinButton(module: shelf.activeModule).fixedSize()
        ToolWindowPinButton(shelf: shelf, draft: draft).fixedSize()
      }
      ToolWindowClose(title: shelf.activeModule.title, action: shelf.dismiss)
    }
    .font(.system(size: 12, weight: .medium))
    .frame(minHeight: 26)
  }

  private var headerSubtitle: String {
    switch shelf.activeModule {
    case .dashboard: "Find a tool"
    case .fileShelf: "Everything ready to move"
    case .clipboard: "Your recent copies"
    case .extract: "Private, on-device OCR"
    case .color: "Sample any pixel"
    case .timer: tools.timerEnd == nil ? "Start a focus session" : "Focus session running"
    case .notes: "Saved automatically"
    case .qr: "Create or read a code"
    case .search: "Search without opening a browser first"
    case .launcher: " "
    case .music: tools.mediaSource ?? "Local and system playback"
    case .downloads: "Recent files, ready to open"
    case .awake: tools.isKeepingAwake ? "Sleep is paused" : "Keep long tasks running"
    case .recent: "Recall what you just did"
    case .system: "A quick Mac glance"
    case .calendar: "Upcoming events"
    case .calculator: "Calculate privately on your Mac"
    case .screenshot: "Capture and combine regions"
    case .draw: "Annotate your screen"
    case .convert, .compress, .extractArchive: "Save results to the File Shelf"
    }
  }

  @ViewBuilder private var moduleBody: some View {
    switch shelf.activeModule {
    case .dashboard: EmptyView()
    case .fileShelf: collectionSummary
    case .clipboard: clipboardView
    case .extract: extractView
    case .color: colourView
    case .timer: timerView
    case .notes: notesView
    case .qr: qrView
    case .search: searchView
    case .launcher:
      if draft.showingMacros { macroView }
      else { WorkspaceQuickLaunch(shelf: shelf) }
    case .music: musicView
    case .downloads: downloadsView
    case .awake: awakeView
    case .recent: recentView
    case .system: ScrollView { systemView.padding(.vertical, 2) }
    case .calendar: calendarView
    case .calculator: WorkspaceCalculatorView(shelf: shelf, skin: skin)
    case .screenshot: screenshotView
    case .draw: drawView
    case .convert: ShelfFileActionView(store: store, operation: .convert, skin: skin, state: draft.fileAction)
    case .compress: ShelfFileActionView(store: store, operation: .compress, skin: skin, state: draft.fileAction)
    case .extractArchive: ShelfFileActionView(store: store, operation: .extract, skin: skin, state: draft.fileAction)
    }
  }

  private var collectionSummary: some View {
    FileShelfContents(shelf: shelf, store: store, skin: skin, selection: draft.shelfSelection)
  }

  private var clipboardView: some View {
    VStack(spacing: 6) {
      HStack(spacing: 7) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Search text, images and files", text: $clipboard.search).textFieldStyle(.plain)
      }.padding(.horizontal, 10).frame(height: 30)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
      ScrollView {
        LazyVStack(spacing: 4) {
          if clipboard.filtered.isEmpty {
            VStack(spacing: 5) {
              Image(systemName: "list.clipboard").font(.system(size: 17)).foregroundStyle(.secondary)
                .accessibilityHidden(true)
              Text(clipboard.search.isEmpty ? (clipboard.captureEnabled ? "Clipboard is empty" : "Capture is paused")
                                            : "No matching copies")
                .font(.system(size: 12, weight: .semibold))
              Text(clipboard.search.isEmpty ? (clipboard.captureEnabled ? "Copy text, an image or a file to see it here."
                                                                       : "Resume clipboard capture in Settings.")
                                            : "Try a different search.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(12).frame(maxWidth: .infinity)
          }
          ForEach(clipboard.filtered) { entry in
            ClipboardHistoryRow(entry: entry, history: clipboard, skin: skin,
                                addToCollection: shelf.addClipboardEntry, processImage: shelf.processClipboardImage)
          }
        }
      }
    }
  }

  private var extractView: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 6) { extractActions }
          VStack(alignment: .leading, spacing: 6) { extractActions }
        }
        .disabled(tools.extractingText)

        NotchCard(tint: skin.palette.accent) {
          VStack(alignment: .leading, spacing: 8) {
            HStack {
              NotchSectionTitle(title: tools.ocrIsClipboardText || showsClipboardPreview ? "Clipboard text" : "Extracted text",
                                symbol: "text.alignleft")
              Spacer(minLength: 4)
              if !tools.ocrText.isEmpty {
                NotchIconButton(symbol: "doc.on.doc", help: "Copy text") {
                  tools.copyText(tools.ocrText, label: "Text")
                }
              }
            }
            if tools.extractingText {
              ProgressView("Reading text…").controlSize(.small)
            } else if tools.captureFailed {
              CaptureFeedback(tools: tools)
            } else if showsClipboardPreview, let clipboardPreview {
              Text(clipboardPreview).font(.system(size: 13)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if tools.ocrText.isEmpty && tools.ocrMessage == nil {
              Text("Select part of the screen, open a file, or read text or an image from the clipboard.")
                .font(.caption).foregroundStyle(.secondary)
            }
            if !tools.ocrText.isEmpty {
              Text(tools.ocrText).font(.system(size: 13)).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
              if !tools.intelligenceResult.isEmpty {
                Divider()
                NotchSectionTitle(title: "Summary", symbol: "apple.intelligence")
                Text(tools.intelligenceResult).font(.system(size: 13)).textSelection(.enabled)
              }
              NotchActionButton(title: "Summarise", symbol: "apple.intelligence", tint: skin.palette.accent) {
                tools.summarizeWithAppleIntelligence(tools.ocrText)
              }.disabled(tools.intelligenceWorking)
            }
            if let message = tools.ocrMessage {
              Text(message).font(.caption).foregroundStyle(.secondary)
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }

        Button("Inspect fonts in a PDF…", action: inspectFonts)
          .buttonStyle(.link).disabled(tools.extractingText)
        if !draft.documentFonts.isEmpty {
          Text(draft.documentFonts).font(.caption).textSelection(.enabled)
        }
      }.padding(.bottom, 3)
    }
    .task(id: shelf.isArrowPreview) {
      clipboardPreview = nil
      guard !shelf.isArrowPreview else { return }
      let board = NSPasteboard.general
      var lastChange: Int?
      while !Task.isCancelled {
        if board.changeCount != lastChange {
          lastChange = board.changeCount
          clipboardPreview = ClipboardHistoryStore.canRead(board) && board.types?.contains(.fileURL) != true
            ? board.string(forType: .string).flatMap { $0.isEmpty ? nil : String($0.prefix(4_000)) }
            : nil
        }
        do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
      }
    }
  }

  private var showsClipboardPreview: Bool {
    tools.ocrText.isEmpty && tools.ocrMessage == nil && !tools.extractingText && !tools.captureFailed && clipboardPreview != nil
  }

  @ViewBuilder private var extractActions: some View {
    NotchActionButton(title: "Select screen area", symbol: "viewfinder", tint: skin.palette.accent,
                      action: tools.extractFromScreen).fixedSize()
    NotchActionButton(title: "Clipboard", symbol: "clipboard", tint: skin.palette.accent) {
      Task { await tools.extractFromClipboard() }
    }.fixedSize()
    NotchActionButton(title: "Open file…", symbol: "photo", tint: skin.palette.accent) {
      tools.chooseImageForOCR(using: shelf)
    }.fixedSize()
  }

  private func inspectFonts() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.pdf]
    guard shelf.runModal(panel.runModal) == .OK, let url = panel.url else { return }
    Task {
      draft.documentFonts = await Task.detached(priority: .userInitiated) {
        guard let document = PDFDocument(url: url), !document.isLocked else { return "The PDF could not be read." }
        var names = Set<String>()
        for page in 0..<document.pageCount {
          guard let text = document.page(at: page)?.attributedString else { continue }
          text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, _, _ in
            if let font = value as? NSFont { names.insert(font.fontName) }
          }
        }
        return names.isEmpty ? "No selectable text with font information." : names.sorted().joined(separator: ", ")
      }.value
    }
  }

  private var colourView: some View {
    VStack(spacing: 9) {
      HStack(spacing: 8) {
        ForEach(Array((tools.recentColours.isEmpty ? [tools.pickedColour] : tools.recentColours).prefix(4)), id: \.self) { hex in
          Button { tools.copyColour(hex) } label: {
            Circle().fill(Color(nsColor: NSColor(hex: hex) ?? .gray)).frame(width: 23, height: 23)
              .overlay { Circle().strokeBorder(Color.primary.opacity(0.14)) }
          }.buttonStyle(.plain).help("Copy " + hex).accessibilityLabel("Copy " + hex)
        }
        Spacer(minLength: 0)
        Text(tools.pickedColour).font(.system(size: 18, weight: .medium, design: .monospaced))
          .lineLimit(1).minimumScaleFactor(0.72)
        Button { tools.copyColour(tools.pickedColour) } label: { Image(systemName: "doc.on.doc") }
          .buttonStyle(.plain).help("Copy current colour").accessibilityLabel("Copy current colour")
      }.padding(.vertical, 8)
      NotchActionButton(title: "Pick a pixel", symbol: "eyedropper.halffull", tint: skin.palette.accent,
        action: tools.pickColour)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var timerView: some View {
    VStack(spacing: 7) {
      Text(timerLabel).font(.system(size: 40, weight: .light).monospacedDigit())
        .accessibilityLabel("Time remaining " + timerLabel)
      HStack(spacing: 5) {
        Button("−5") { tools.adjustTimer(by: -5) }.help("Subtract five minutes").accessibilityLabel("Subtract five minutes")
        Button("+5") { tools.adjustTimer(by: 5) }.help("Add five minutes").accessibilityLabel("Add five minutes")
        if tools.timerEnd != nil || tools.timerPaused {
          Button(tools.timerPaused ? "Resume" : "Pause", action: tools.toggleTimerPause)
          Button(action: tools.stopTimer) { Image(systemName: "stop.fill") }.help("Stop").accessibilityLabel("Stop")
        } else {
          Button("Start", action: tools.startTimer)
        }
      }.buttonStyle(.bordered).tint(skin.palette.accent)
      Toggle("Keep Mac awake", isOn: $tools.keepAwakeDuringTimer).font(.system(size: 11))
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var timerLabel: String {
    let value = (tools.timerEnd == nil && !tools.timerPaused) ? TimeInterval(tools.timerMinutes * 60) : tools.remaining
    let seconds = Int(ceil(value))
    return String(format: "%02d:%02d", seconds / 60, seconds % 60)
  }

  private var notesView: some View {
    VStack(alignment: .leading, spacing: 7) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 6) { noteActions }
        VStack(alignment: .leading, spacing: 5) { noteActions }
      }
      if shelf.notesSummaryVisible {
        ToolColumns(minimumHorizontalWidth: 395, spacing: 10) { narrow in
          if narrow {
            noteSummaryCard(stacked: true)
            noteEditor.frame(height: 164)
          } else {
            noteEditor.frame(maxWidth: .infinity)
            noteSummaryCard(stacked: false).frame(minWidth: 175, maxWidth: 255)
          }
        }
      } else {
        noteEditor
      }
    }
  }

  @ViewBuilder private var noteActions: some View {
    let isEmpty = tools.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    NotchActionButton(title: "Summarise", symbol: "apple.intelligence", tint: skin.palette.accent) {
      shelf.setNotesSummaryVisible(true)
      tools.summarizeNote()
    }.disabled(isEmpty || tools.noteSummary == .working)
    NotchActionButton(title: "Copy note", symbol: "doc.on.doc", tint: skin.palette.accent) {
      tools.copyText(tools.note, label: "Note")
    }.disabled(isEmpty)
  }

  private var noteEditor: some View {
    VStack(alignment: .leading, spacing: 6) {
      NotchSectionTitle(title: "Quick note", symbol: "note.text")
      TextEditor(text: $tools.note).accessibilityLabel("Quick note").font(.body)
        .scrollContentBackground(.hidden)
        .padding(9).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }
  }

  private func noteSummaryCard(stacked: Bool) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack(spacing: 7) {
        Text("Summary").font(.system(size: 13, weight: .semibold)).accessibilityAddTraits(.isHeader)
        Spacer(minLength: 2)
        if case .ready(let text) = tools.noteSummary {
          Button { tools.copyText(text, label: "Summary") } label: { Image(systemName: "doc.on.doc") }
            .buttonStyle(.plain).help("Copy summary").accessibilityLabel("Copy summary")
        }
        ToolWindowClose(title: "summary") { shelf.setNotesSummaryVisible(false) }
      }
      if stacked {
        noteSummaryContent
      } else {
        ScrollView { noteSummaryContent }
          .frame(maxHeight: .infinity)
      }
    }
    .padding(10)
    .frame(maxWidth: .infinity, alignment: .topLeading)
    .background(skin.palette.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
  }

  @ViewBuilder private var noteSummaryContent: some View {
    switch tools.noteSummary {
    case .idle, .working:
      ProgressView("Summarising on this Mac…")
        .controlSize(.small).frame(maxWidth: .infinity, alignment: .leading)
    case .ready(let summary):
      Text(summary).textSelection(.enabled)
        .font(.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("skippy.notes.summaryText")
    case .failed(let message):
      Text(message).font(.body).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
  }

  private var qrView: some View {
    ToolColumns(minimumHorizontalWidth: 310, spacing: 11) { narrow in
      VStack(alignment: .leading, spacing: 7) {
        HStack(spacing: 6) {
          qrMode("Create", selected: !draft.scanningQR) { draft.scanningQR = false }
          qrMode("Scan", selected: draft.scanningQR) { draft.scanningQR = true }
        }
        if draft.scanningQR {
          NotchActionButton(title: "Scan screen", symbol: "viewfinder", tint: skin.palette.accent,
            action: tools.scanScreenQR)
          HStack(spacing: 5) {
            NotchActionButton(title: "Scan clipboard", symbol: "doc.on.clipboard", tint: skin.palette.accent,
              action: tools.scanClipboardQR)
            Button(action: tools.scanQR) { Image(systemName: "photo") }
              .help("Scan an image").accessibilityLabel("Scan an image")
          }
          if !tools.qrText.isEmpty {
            Text(tools.qrText).font(.system(size: 11)).lineLimit(2).textSelection(.enabled)
          }
        } else {
          TextField("Text or a link", text: $draft.qrInput).textFieldStyle(.plain)
            .padding(.horizontal, 8).frame(height: 30)
            .background(Color.primary.opacity(0.075), in: RoundedRectangle(cornerRadius: 8))
          NotchActionButton(title: "Copy QR", symbol: "doc.on.doc", tint: skin.palette.accent) { tools.copyQR(draft.qrInput) }
            .disabled(draft.qrInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        if draft.scanningQR, tools.captureFailed { CaptureFeedback(tools: tools) }
        else if let feedback { Text(feedback).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2) }
      }.frame(maxWidth: .infinity, alignment: .leading)
      ZStack {
        RoundedRectangle(cornerRadius: 10).fill(.white)
        if !draft.scanningQR, let image = tools.generateQR(draft.qrInput) {
          Image(nsImage: image).interpolation(.none).resizable().padding(9).accessibilityLabel("Generated QR code")
        } else {
          Image(systemName: draft.scanningQR ? "qrcode.viewfinder" : "qrcode").font(.system(size: 49))
            .foregroundStyle(.black.opacity(0.27)).accessibilityHidden(true)
        }
      }.frame(width: 118, height: 118)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .onChange(of: draft.scanningQR) { _, _ in feedback = nil; tools.resetCaptureFeedback() }
  }

  private func qrMode(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Text(title).font(.system(size: 12, weight: .semibold)).padding(.horizontal, 11).padding(.vertical, 4)
        .background((selected ? skin.palette.accent : Color.primary).opacity(selected ? 0.18 : 0.07), in: Capsule())
    }.buttonStyle(WorkspaceKeyStyle()).accessibilityAddTraits(selected ? .isSelected : [])
  }

  private var searchView: some View {
    VStack(spacing: 13) {
      Spacer()
      HStack(spacing: 9) {
        Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .semibold)).foregroundStyle(skin.palette.accent)
        TextField("Search Google", text: $draft.webQuery).textFieldStyle(.plain).font(.system(size: 14, weight: .medium))
          .onSubmit { tools.searchGoogle(draft.webQuery) }
        if !draft.webQuery.isEmpty {
          Button { draft.webQuery = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary)
        }
        Text("↩").font(.system(size: 10, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
      }.padding(.horizontal, 14).frame(height: 46)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(skin.palette.accent.opacity(0.22), lineWidth: 1))
      HStack(spacing: 6) {
        suggestion("file workflows"); suggestion("convert PDF on Mac"); suggestion("share files securely")
      }
      Text("Your query opens in the default browser. Skippy never records it.").font(.system(size: 8.5)).foregroundStyle(.secondary)
      Spacer()
    }.frame(maxWidth: 390)
      .frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var macroView: some View {
    VStack(spacing: 6) {
      HStack {
        TextField("Name", text: $draft.macroName).textFieldStyle(.roundedBorder).frame(width: 95)
        TextField("Shell command", text: $draft.macroCommand).textFieldStyle(.roundedBorder)
        Button("Add") {
          guard !draft.macroName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            !draft.macroCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
          tools.addMacro(name: draft.macroName, command: draft.macroCommand)
          draft.macroName = ""; draft.macroCommand = ""
        }
      }
      ScrollView {
        LazyVStack(spacing: 5) {
          ForEach(tools.macros) { macro in
            HStack {
              VStack(alignment: .leading) {
                Text(macro.name).font(.system(size: 10, weight: .semibold))
                Text(macro.command).font(.system(size: 9, design: .monospaced)).lineLimit(1).foregroundStyle(.secondary)
              }
              Spacer()
              LauncherItemControls(id: macro.shortcutID, name: macro.name) {
                tools.launcherPins.add(macro.shortcutID)
              }
              Button("Run") { tools.runMacro(macro) }
              Button { tools.removeMacro(macro) } label: { Image(systemName: "trash") }
                .help("Remove command")
            }.padding(7).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9))
          }
        }
      }
      Text("Commands run with your account permissions after confirmation.")
        .font(.system(size: 8)).foregroundStyle(.secondary)
    }
  }

  private var musicView: some View {
    VStack(alignment: .leading, spacing: 9) {
      musicPlayback
      if shelf.musicLyricsExpanded && !shelf.isArrowPreview {
        Divider()
        if let lyrics = tools.mediaLyrics {
          ScrollView {
            Text(lyrics).font(.system(size: 12)).lineSpacing(4).textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
          }.accessibilityLabel("Song lyrics")
        } else {
          Text(tools.canLoadLyrics ? "No lyrics available from this player for this track." : "Play a song to see its lyrics.")
            .font(.system(size: 11)).foregroundStyle(.secondary)
          Spacer(minLength: 0)
        }
        if tools.canLoadLyrics {
          Button("Load Lyrics…", action: tools.chooseLyrics)
            .buttonStyle(.plain).font(.system(size: 10, weight: .medium)).foregroundStyle(skin.palette.accent)
        }
      }
    }.padding(.horizontal, 4)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: shelf.musicLyricsExpanded ? .topLeading : .center)
  }

  private var musicPlayback: some View {
    HStack(spacing: 10) {
      ZStack {
        RoundedRectangle(cornerRadius: 9).fill(
          LinearGradient(colors: [skin.palette.accentSoft, skin.palette.accent], startPoint: .bottomLeading, endPoint: .topTrailing))
        if let artwork = tools.mediaArtwork {
          Image(nsImage: artwork).resizable().scaledToFit().accessibilityLabel("Album artwork")
        } else {
          Image(systemName: tools.mediaIsPlaying || tools.isPlaying ? "waveform" : "music.note")
            .font(.system(size: 22, weight: .medium)).foregroundStyle(.white)
            .symbolEffect(.variableColor.iterative, isActive: !reduceMotion && (tools.mediaIsPlaying || tools.isPlaying))
            .accessibilityHidden(true)
        }
      }.frame(width: 53, height: 53).clipShape(RoundedRectangle(cornerRadius: 9))
      VStack(alignment: .leading, spacing: 2) {
        Text(tools.mediaTitle).font(.system(size: 12, weight: .semibold)).lineLimit(1)
        Text(tools.mediaArtist).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
        HStack(spacing: 12) {
          Button { tools.controlMedia(.previous) } label: { Image(systemName: "backward.fill") }
            .accessibilityLabel("Previous track").disabled(tools.mediaSource == nil)
          Button { tools.controlMedia(.toggle) } label: {
            Image(systemName: tools.mediaIsPlaying || tools.isPlaying ? "pause.fill" : "play.fill")
              .frame(width: 24, height: 24).background(skin.palette.accent.opacity(0.16), in: Circle())
          }.accessibilityLabel(tools.mediaIsPlaying || tools.isPlaying ? "Pause" : "Play")
          Button { tools.controlMedia(.next) } label: { Image(systemName: "forward.fill") }
            .accessibilityLabel("Next track").disabled(tools.mediaSource == nil)
          Spacer(minLength: 2)
          Button {
            tools.chooseAudio()
            shelf.focusForKeyboard()
          } label: {
            Image(systemName: "folder").help("Play a local file")
          }.accessibilityLabel("Play a local file")
        }.buttonStyle(.plain).font(.system(size: 11, weight: .medium))
      }.frame(maxWidth: .infinity, alignment: .leading)
    }.frame(maxWidth: .infinity)
  }

  private var downloadsView: some View {
    VStack(spacing: 8) {
      HStack {
        NotchSectionTitle(title: "Recent downloads", symbol: "arrow.down.circle")
        Spacer()
        Button("Open Downloads", action: tools.openDownloads)
          .buttonStyle(.plain).font(.system(size: 9, weight: .semibold)).foregroundStyle(skin.palette.accent)
      }
      if tools.downloads.isEmpty {
        ContentUnavailableView("No recent downloads", systemImage: "arrow.down.circle")
      } else {
        ScrollView {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
            ForEach(tools.downloads.prefix(8), id: \.self) { url in
              Button { NSWorkspace.shared.open(url) } label: {
                VStack(spacing: 5) {
                  DownloadFileIcon(url: url, tint: skin.palette.accent)
                  Text(url.lastPathComponent).font(.system(size: 10, weight: .medium))
                    .lineLimit(2, reservesSpace: true).truncationMode(.middle)
                }.multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(7)
                  .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                  .contentShape(Rectangle())
              }.buttonStyle(.plain).help(url.lastPathComponent).accessibilityLabel(url.lastPathComponent)
            }
          }
        }
      }
    }
  }

  private var awakeView: some View {
    let timerKeepsAwake = tools.timerEnd != nil && tools.keepAwakeDuringTimer
    return ScrollView {
      VStack(spacing: 14) {
        Image(systemName: tools.isKeepingAwake || timerKeepsAwake ? "sun.max.fill" : "moon.zzz.fill")
          .font(.system(size: 48, weight: .medium)).foregroundStyle(skin.palette.accent)
        Text(tools.isKeepingAwake ? "Your Mac will stay awake" : timerKeepsAwake ? "The timer is keeping your Mac awake" : "Normal sleep is active")
          .font(.system(size: 15, weight: .semibold))
        Text("Useful during uploads, renders and long-running automations.")
          .font(.system(size: 9.5)).foregroundStyle(.secondary)
        NotchActionButton(title: tools.isKeepingAwake ? (timerKeepsAwake ? "Stay awake for timer only" : "Allow sleep") : "Stay awake",
          symbol: tools.isKeepingAwake ? "moon.zzz" : "cup.and.saucer.fill",
          tint: skin.palette.accent, action: tools.toggleStayAwake)
      }.frame(maxWidth: .infinity)
    }
  }

  private var recentView: some View {
    ScrollView {
      VStack(spacing: 6) {
        if recent.actions.isEmpty {
          ContentUnavailableView("No recent actions", systemImage: "clock.arrow.circlepath")
        } else {
          ForEach(recent.actions.prefix(6)) { action in
            HStack(spacing: 8) {
              Image(systemName: action.symbol).foregroundStyle(skin.palette.accent).frame(width: 24)
              Text(action.title).font(.system(size: 10, weight: .medium)).lineLimit(1)
              Spacer()
            }.padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 31)
              .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
          }
        }
      }
    }
  }

  private var drawView: some View {
    VStack(spacing: 12) {
      NotchActionButton(title: "Start drawing", symbol: "pencil.tip", tint: skin.palette.accent) {
        if !shelf.keepArrowOpen { shelf.dismiss() }
        ScreenMarkupController.shared.open()
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
  }

  private var calendarView: some View {
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text(tools.calendarMessage).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
        Spacer()
        Button("Connect") { tools.connectCalendar() }.buttonStyle(.bordered)
        Button { tools.refreshCalendar() } label: { Image(systemName: "arrow.clockwise") }
          .buttonStyle(.borderless).help("Refresh events")
      }
      ScrollView {
        LazyVStack(spacing: 6) {
          ForEach(tools.calendarEvents, id: \.eventIdentifier) { event in
            HStack(spacing: 9) {
              Image(systemName: "calendar").foregroundStyle(skin.palette.accent)
              VStack(alignment: .leading, spacing: 2) {
                Text(event.title ?? "Untitled event").font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Text(event.startDate, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                  .font(.system(size: 9)).foregroundStyle(.secondary)
              }
              Spacer()
              if let url = event.url {
                Button("Open") { NSWorkspace.shared.open(url) }.buttonStyle(.bordered)
              }
            }.padding(9).frame(maxWidth: .infinity, alignment: .leading)
              .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
          }
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private var screenshotView: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text(tools.captures.count == 1 ? "1 region" : "\(tools.captures.count) regions").font(.headline)
          Spacer()
          Menu("Capture") {
            ForEach(WorkspaceCaptureMode.allCases) { mode in
              Button(mode.rawValue) { tools.captureWorkspace(mode) }
            }
          }.fixedSize()
          Button("Add region", action: tools.captureAnother)
        }
        HStack(spacing: 6) {
          Picker("Layout", selection: $tools.captureColumns) {
            Text("Stack").tag(1)
            Text("Grid").tag(2)
          }.pickerStyle(.segmented).labelsHidden().frame(width: 117)
          Spacer(minLength: 0)
          ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
              Button("Copy joined", action: tools.copyCombinedCaptures)
              Button("Save PNG…", action: tools.saveCombinedCaptures)
              Button("Clear", action: tools.clearCaptures)
            }.fixedSize()
            HStack(spacing: 5) {
              Button(action: tools.copyCombinedCaptures) { Image(systemName: "doc.on.doc") }
                .accessibilityLabel("Copy joined").help("Copy joined")
              Button(action: tools.saveCombinedCaptures) { Image(systemName: "square.and.arrow.down") }
                .accessibilityLabel("Save PNG").help("Save PNG")
              Button(action: tools.clearCaptures) { Image(systemName: "trash") }
                .accessibilityLabel("Clear captures").help("Clear captures")
            }
          }.disabled(tools.captures.isEmpty)
        }
        if !tools.captures.isEmpty {
          CapturePreview(images: tools.captures, columns: tools.captureColumns).frame(height: 115)
          ScrollView(.horizontal) {
            HStack(spacing: 8) {
              ForEach(Array(tools.captures.enumerated()), id: \.offset) { index, capture in
                VStack(spacing: 4) {
                  Image(nsImage: capture).resizable().scaledToFit().frame(width: 75, height: 38)
                  HStack {
                    Button { tools.moveCapture(index, by: -1) } label: { Image(systemName: "arrow.left") }
                      .accessibilityLabel("Move region \(index + 1) earlier").disabled(index == 0)
                    Button { tools.removeCapture(index) } label: { Image(systemName: "xmark") }
                      .accessibilityLabel("Remove region \(index + 1)")
                    Button { tools.moveCapture(index, by: 1) } label: { Image(systemName: "arrow.right") }
                      .accessibilityLabel("Move region \(index + 1) later").disabled(index == tools.captures.count - 1)
                  }.buttonStyle(.borderless)
                }.padding(5).background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
              }
            }
          }
        }
        Button("Search with Lens", action: tools.captureForLens).buttonStyle(.borderless)
          .help("Copies the selected area, then opens Google Lens for you to paste it")
        CaptureFeedback(tools: tools)
      }.frame(maxWidth: .infinity, alignment: .topLeading)
    }
  }

  private var systemView: some View {
    let info = ProcessInfo.processInfo
    return VStack(spacing: 8) {
      HStack(spacing: 10) {
        metric("Memory", ByteCountFormatter.string(fromByteCount: Int64(info.physicalMemory), countStyle: .memory), "memorychip")
        metric("Cores", "\(info.activeProcessorCount)", "cpu")
        metric("Uptime", uptime(info.systemUptime), "clock.arrow.circlepath")
      }
      HStack(spacing: 7) {
        metric("CPU use", macReadings?.cpu ?? "…", "cpu")
        metric("Memory in use", macReadings?.memory ?? "…", "memorychip")
        metric("Disk available", macReadings?.availableDisk ?? "…", "internaldrive")
      }
      Text(macReadings?.network ?? "Sampling network…").font(.caption).monospacedDigit()
      Button("Show Skippy notifications") {
        Task {
          let alerts = await UNUserNotificationCenter.current().deliveredNotifications()
          draft.deliveredAlerts = alerts.isEmpty ? "No delivered Skippy alerts." : alerts.map { $0.request.content.title }.joined(separator: " · ")
        }
      }
      if !draft.deliveredAlerts.isEmpty { Text(draft.deliveredAlerts).font(.caption).lineLimit(2) }
      HStack { NotchSectionTitle(title: "Recent Skippy activity", symbol: "clock.arrow.circlepath"); Text(info.operatingSystemVersionString).font(.system(size: 8)).foregroundStyle(.secondary) }
      if recent.actions.isEmpty { Text("Your recent conversions, copies and packs appear here.").font(.system(size: 9)).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity) }
      else {
        ForEach(recent.actions.prefix(3)) { action in
          Label(action.title, systemImage: action.symbol).font(.system(size: 9.5, weight: .medium))
            .padding(.horizontal, 9).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
        }
      }
    }
  }

  private func metric(_ title: String, _ value: String, _ symbol: String) -> some View {
    VStack(spacing: 5) {
      Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(skin.palette.accent)
      Text(value).font(.system(size: 11, weight: .semibold, design: .rounded)).lineLimit(1)
      Text(title.uppercased()).font(.system(size: 7.5, weight: .bold)).tracking(0.5).foregroundStyle(.secondary)
    }.frame(maxWidth: .infinity).padding(9)
      .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }

  private func quickTile(_ module: NotchModule, detail: String) -> some View {
    Button { shelf.showModule(module) } label: {
      VStack(alignment: .leading, spacing: 6) {
        ToolTile(module: module, size: 22)
        Spacer(minLength: 0)
        Text(module.title).font(.system(size: 10, weight: .semibold)).lineLimit(1)
        Text(detail).font(.system(size: 8)).foregroundStyle(.secondary).lineLimit(1)
      }.padding(9).frame(maxWidth: .infinity, minHeight: 75, alignment: .leading)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.primary.opacity(0.055), lineWidth: 0.75))
    }.buttonStyle(.plain)
  }

  private func suggestion(_ text: String) -> some View {
    Button(text) { draft.webQuery = text; tools.searchGoogle(text) }
      .buttonStyle(.plain).font(.system(size: 8.5, weight: .medium)).foregroundStyle(.secondary)
      .padding(.horizontal, 9).frame(height: 24).background(Color.primary.opacity(0.05), in: Capsule())
  }

  private func mediaButton(_ symbol: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
    Button(action: action) {
      Image(systemName: symbol).font(.system(size: prominent ? 13 : 10, weight: .bold))
        .foregroundStyle(prominent ? skin.palette.paper : skin.palette.text)
        .frame(width: prominent ? 38 : 30, height: prominent ? 38 : 30)
        .background(prominent ? skin.palette.accent : Color.primary.opacity(0.06), in: Circle())
    }.buttonStyle(.plain)
  }

  private func uptime(_ seconds: TimeInterval) -> String {
    let hours = Int(seconds) / 3600
    return hours >= 24 ? "\(hours / 24)d" : "\(hours)h"
  }
}

private extension NSColor {
  convenience init?(hex: String) {
    let value = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
    guard value.count == 6, let number = Int(value, radix: 16) else { return nil }
    self.init(srgbRed: CGFloat((number >> 16) & 0xff) / 255,
      green: CGFloat((number >> 8) & 0xff) / 255, blue: CGFloat(number & 0xff) / 255, alpha: 1)
  }
}

private struct DownloadFileIcon: View {
  let url: URL
  let tint: Color
  @State private var image: NSImage?

  var body: some View {
    Image(nsImage: image ?? FileIcons.placeholder(url))
      .resizable().scaledToFit().frame(width: 44, height: 44)
      .overlay(alignment: .bottomTrailing) {
        if !url.pathExtension.isEmpty {
          Text(url.pathExtension.prefix(7).uppercased())
            .font(.system(size: 7, weight: .bold, design: .monospaced))
            .foregroundStyle(tint).padding(.horizontal, 4).padding(.vertical, 2)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 3))
        }
      }
      .accessibilityHidden(true)
      .task(id: url) {
        image = nil
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 44, height: 44),
          scale: NSScreen.main?.backingScaleFactor ?? 2, representationTypes: .thumbnail)
        let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        if !Task.isCancelled { image = representation?.nsImage }
      }
  }
}

private struct ToolColumns<Content: View>: View {
  let minimumHorizontalWidth: CGFloat
  let spacing: CGFloat
  @ViewBuilder var content: (Bool) -> Content

  var body: some View {
    GeometryReader { space in
      if space.size.width < minimumHorizontalWidth || space.size.height < 165 {
        ScrollView {
          VStack(alignment: .leading, spacing: spacing) { content(true) }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
      } else {
        HStack(spacing: spacing) { content(false) }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
  }
}

struct FileShelfDragPreview: View {
  @ObservedObject var shelf: DropPopupController
  @ObservedObject var store: ShelfStore
  let beginDrop: () -> FileDropHandler?
  @ObservedObject private var skins = SkinStore.shared

  var body: some View {
    let shape = SkippyNotchShape(attachedToMenuBar: false)
    VStack(alignment: .leading, spacing: 7) {
      HStack(spacing: 7) {
        ToolTile(module: .fileShelf, size: 20)
        Text("File Shelf").font(.system(size: 13, weight: .semibold))
        Spacer()
        Label("Drop here", systemImage: "arrow.down").font(.caption.weight(.semibold))
          .foregroundStyle(skins.skin.palette.accent)
      }
      FileShelfContents(shelf: shelf, store: store, skin: skins.skin, acceptsDrops: false)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
    .padding(12)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(skins.skin.palette.paper, in: shape)
    .clipShape(shape)
    .overlay { shape.stroke(skins.skin.palette.accent, lineWidth: 1.4).allowsHitTesting(false) }
    .overlay {
      FileDropSurface(enabled: !store.busy, receive: { _ in }, receiving: { _ in }, hover: { _ in },
        failure: { _ in }, beginDrop: beginDrop)
    }
  }
}

final class ShelfPanelSelection: ObservableObject {
  @Published var selecting = false
  @Published var openStack: UUID?
  @Published var stackRename = ""
  @Published var renamingStack = false
}

struct FileShelfContents: View {
  @ObservedObject var shelf: DropPopupController
  @ObservedObject var store: ShelfStore
  var skin: SkippySkin
  var highlighted: [URL] = []
  var acceptsDrops = true
  @ObservedObject var selection = ShelfPanelSelection()

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      if let box = shelf.primaryBox {
        CourierSearchBar(focusRequest: shelf.fileSearchFocusRequest)
        ViewThatFits(in: .horizontal) {
          HStack(spacing: 5) {
            fileActions(in: box)
            Spacer(minLength: 0)
            selectionAction(in: box)
          }
          VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) { fileActions(in: box) }
            selectionAction(in: box)
          }
        }
        if let openStack = selection.openStack, box.items.contains(where: { $0.stackID == openStack }) {
          stackDetails(openStack, in: box)
        } else {
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
              let items = store.compactItems(store.filteredItems(in: box))
              ForEach(items) { item in
                shelfIcon(item, in: box)
              }
              if items.isEmpty {
                Label(store.isSearching ? "No matching files" : "Drop or paste files here",
                      systemImage: store.isSearching ? "magnifyingglass" : "arrow.down.doc")
                  .font(.caption).foregroundStyle(.secondary).padding(15)
              }
            }.frame(maxWidth: .infinity, alignment: .topLeading)
          }
        }
        HStack(spacing: 7) {
          fileOperation(.convert, symbol: "arrow.trianglehead.clockwise", in: box)
          fileOperation(.compress, symbol: "archivebox", in: box)
          Spacer()
        }
      }
    }
    .padding(5)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background {
      if acceptsDrops {
        FileDropSurface(enabled: !store.busy, receive: { _ in }, receiving: { _ in }, hover: { _ in },
          failure: { _ in }, beginDrop: shelf.beginPrimaryDrop, dragHover: shelf.dragHoverFileShelf)
      }
    }
  }

  @ViewBuilder private func fileActions(in box: ShelfBox) -> some View {
    NotchActionButton(title: "Add", symbol: "plus", tint: skin.palette.accent) {
      store.selectBox(box.id)
      store.addFilesPanel()
    }.fixedSize()
    NotchActionButton(title: "Paste", symbol: "doc.on.clipboard", tint: skin.palette.accent, action: shelf.pasteFiles)
      .fixedSize()
  }

  @ViewBuilder private func selectionAction(in box: ShelfBox) -> some View {
    if store.selectedItems.count > 1 {
      Button("Stack") { store.stackSelected(); selection.selecting = false }
        .accessibilityLabel("Stack selected files").help("Stack selected files").fixedSize()
    } else {
      Button(selection.selecting ? "Done" : "Select") {
        if !selection.selecting { store.selectBox(box.id) }
        selection.selecting.toggle()
      }.fixedSize()
    }
  }

  private func fileOperation(_ operation: ShelfFileOperation, symbol: String, in box: ShelfBox) -> some View {
    NotchActionButton(title: operation.rawValue, symbol: symbol, tint: skin.palette.accent) {
      let selected = box.items.filter { store.selectedItems.contains($0.id) || $0.stackID == selection.openStack && selection.openStack != nil }
      let items = operation == .compress && selected.isEmpty ? box.items : selected
      let urls = Set(items.flatMap { store.stackMembers(of: $0, in: box) }.map(\.effectiveURL))
      ShelfFileActions.shared.open(operation, urls: urls.sorted { $0.path < $1.path })
    }
  }

  private func shelfIcon(_ item: ShelfItem, in box: ShelfBox) -> some View {
    let members = store.stackMembers(of: item, in: box)
    let available = members.filter { FileManager.default.fileExists(atPath: $0.effectiveURL.path) }
    let grouped = members.count > 1
    let title = grouped ? item.stackName ?? "Stack" : item.effectiveName
    let open = {
      if selection.selecting || NSEvent.modifierFlags.contains(.command) {
        if store.selectedBox != box.id { store.selectBox(box.id) }
        store.toggleSelection(item.id)
      } else if grouped { selection.openStack = item.stackID }
      else if let first = available.first { NSWorkspace.shared.open(first.effectiveURL) }
    }
    let row = HStack(spacing: 9) {
      ZStack {
        if grouped {
          RoundedRectangle(cornerRadius: 4).fill(skin.palette.accent.opacity(0.2))
            .frame(width: 27, height: 21).rotationEffect(.degrees(-10)).offset(x: 3, y: -4)
        }
        FileTypeIcon(url: item.effectiveURL, size: 29)
      }.frame(width: 34)
      VStack(alignment: .leading, spacing: 2) {
        Text(title).font(.system(size: 12, weight: .medium)).lineLimit(1)
        if grouped { Text("\(members.count) items").font(.caption2).foregroundStyle(.secondary) }
      }
      Spacer(minLength: 5)
      if available.count != members.count {
        Text("\(members.count - available.count) missing").font(.caption2).foregroundStyle(.orange)
      } else if highlighted.contains(item.effectiveURL) {
        Image(systemName: "checkmark.circle.fill").foregroundStyle(skin.palette.accent).accessibilityLabel("Ready")
      } else if grouped {
        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
      }
    }.padding(.horizontal, 8).frame(height: 38)
      .background(skin.palette.accent.opacity(store.selectedItems.contains(item.id) || highlighted.contains(item.effectiveURL) ? 0.16 : 0.045),
        in: RoundedRectangle(cornerRadius: 7))
      .overlay {
        DragOutSurface(urls: available.map(\.effectiveURL), tap: open, menu: { _ in
          shelf.fileContextMenu(for: item)
        }, label: title, stackTitle: grouped ? title : nil)
      }
      .accessibilityLabel(title)
      .help(grouped ? "Open stack · Drag all items · Command-click to select" : "Open file · Command-click to select")
    return HStack(spacing: 5) {
      row
      if acceptsDrops {
        Button {
          shelf.removeItems(Set(members.map(\.id)), from: box.id)
        } label: {
          Image(systemName: "trash").frame(width: 24, height: 28)
        }
        .buttonStyle(.borderless)
        .foregroundStyle(.secondary)
        .disabled(store.busy || shelf.receiving)
        .accessibilityLabel("Remove \(title) from File Shelf")
        .help("Remove from File Shelf. Original files stay in place.")
      }
    }
  }

  private func stackDetails(_ id: UUID, in box: ShelfBox) -> some View {
    let members = box.items.filter { $0.stackID == id }
    return VStack(alignment: .leading, spacing: 5) {
      HStack {
        Button("Back") { selection.openStack = nil }
        Text(members.first?.stackName ?? "Stack").font(.headline)
        Spacer()
        Button("Rename…") {
          selection.stackRename = members.first?.stackName ?? ""
          selection.renamingStack = true
        }
        Button("Ungroup") {
          if let first = members.first {
            if store.selectedBox != box.id { store.selectBox(box.id) }
            store.unstack(first.id)
            selection.openStack = nil
          }
        }
      }
      ScrollView {
        ForEach(Array(members.enumerated()), id: \.element.id) { index, member in
          HStack {
            Text(member.effectiveName).lineLimit(1)
            if !FileManager.default.fileExists(atPath: member.effectiveURL.path) {
              Text("Missing").foregroundStyle(.orange)
            }
            Spacer()
            Button { store.moveStackMember(member.id, in: box.id, by: -1) } label: { Image(systemName: "arrow.up") }
              .accessibilityLabel("Move \(member.effectiveName) up").disabled(index == 0)
            Button { store.moveStackMember(member.id, in: box.id, by: 1) } label: { Image(systemName: "arrow.down") }
              .accessibilityLabel("Move \(member.effectiveName) down").disabled(index == members.count - 1)
          }.buttonStyle(.borderless).font(.caption)
        }
      }
    }
    .alert("Rename Stack", isPresented: $selection.renamingStack) {
      TextField("Stack name", text: $selection.stackRename)
      Button("Save") { store.renameStack(id, in: box.id, to: selection.stackRename) }
      Button("Cancel", role: .cancel) {}
    }
  }

}

private struct ArrowFinder: View {
  @ObservedObject var shelf: DropPopupController
  @ObservedObject private var tools = NotchToolStore.shared
  @ObservedObject private var quickPins = QuickPinStore.shared
  @ObservedObject private var shortcuts = GlobalShortcutManager.shared

  private enum Entry: Identifiable {
    case tool(NotchModule), app(PinnedNotchApp)
    var id: String {
      switch self { case .tool(let module): module.id; case .app(let app): app.id }
    }
    var title: String {
      switch self { case .tool(let module): module.title; case .app(let app): app.name }
    }

    var searchTerms: String {
      switch self {
      case .tool(.fileShelf): return "File Shelf files archive"
      case .tool(.timer): return "Temporal Timer"
      case .tool(.launcher): return "Quick Launch Apps"
      case .tool(.color): return "Pick colour Colour Picker Color Picker"
      case .tool(.qr): return "QR tools QR code"
      case .tool(.screenshot): return "Screenshots Screen Capture"
      case .tool(.draw): return "Draw on screen Markup"
      default: return title
      }
    }
  }

  @ObservedObject private var skin = SkinStore.shared
  @FocusState private var focused: String?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var matches: [Entry] {
    let catalogue = NotchModule.allCases.filter { $0 != .dashboard }.map(Entry.tool) + tools.launcherApps.map(Entry.app)
    let query = shelf.arrowQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    if !query.isEmpty {
      return catalogue.filter { $0.searchTerms.localizedCaseInsensitiveContains(query) }
    }
    // Pins first, then tools by function group and colour, then Mac apps.
    let grouped = NotchModule.allCases.filter { $0 != .dashboard }.sorted { a, b in
      let ga = ToolGroup.allCases.firstIndex(of: a.group) ?? 0, gb = ToolGroup.allCases.firstIndex(of: b.group) ?? 0
      return ga == gb ? a.hue.hue < b.hue.hue : ga < gb
    }
    let ids = quickPins.pins.map(\.id) + grouped.map(\.id)
    var seen = Set<String>()
    return (ids.compactMap { id in catalogue.first { $0.id == id } } + catalogue).filter { seen.insert($0.id).inserted }
  }

  var body: some View {
    let selected = matches.indices.contains(shelf.arrowIndex) ? matches[shelf.arrowIndex] : nil
    VStack(spacing: 6) {
      HStack(spacing: 8) {
        ToolWindowGrip(shelf: shelf)
        ToolTile(module: .dashboard, size: 22)
        Text("Tool Drawer").font(.system(size: 15, weight: .semibold))
        Spacer()
        ToolWindowPinButton(shelf: shelf)
        ToolWindowClose(title: "Tool Drawer", action: shelf.cancelChoosingArrow)
      }.frame(height: 25)
      ArrowSearchField(query: $shelf.arrowQuery, focusRequest: shelf.arrowFocusRequest, move: { direction in
        if let index = direction.nextInGrid(from: shelf.arrowIndex, count: matches.count, columns: Self.columns) {
          shelf.arrowIndex = index
        }
      }, submit: {
        if matches.indices.contains(shelf.arrowIndex) { select(matches[shelf.arrowIndex]) }
      }, cancel: shelf.cancelChoosingArrow, columnCount: Self.columns,
      mayFocus: { shelf.choosingArrow || shelf.activeModule == .dashboard })
      .frame(height: 29)
      if matches.isEmpty {
        Text("No matching tools").foregroundStyle(.secondary).frame(maxHeight: .infinity)
      } else {
        ScrollViewReader { scroll in
          ScrollView {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: Self.columns), spacing: 4) {
              ForEach(Array(matches.enumerated()), id: \.element.id) { index, entry in
                tile(entry, highlighted: entry.id == selected?.id, order: index).id(entry.id)
              }
            }.padding(3)
          }
          .onChange(of: shelf.arrowIndex, initial: true) { _, i in
            if matches.indices.contains(i) { scroll.scrollTo(matches[i].id) }
          }
        }
      }
      HStack {
        if let selected {
          Text("← → ↑ ↓  Select    ↩  Open").font(.system(size: 10)).foregroundStyle(.secondary)
          Spacer()
          if case .tool(let module) = selected {
            Text(shortcuts.binding(for: .arrow(module)).displayName).font(.system(size: 11).monospaced())
              .foregroundStyle(.secondary)
          }
          let pinned = quickPins.contains(selected.id)
          Button { togglePin(selected.id) } label: {
            Image(systemName: pinned ? "star.fill" : "star").frame(width: 22, height: 20)
          }.buttonStyle(.plain).help(pinned ? "Remove shortcut from Scout" : "Add shortcut to Scout")
            .accessibilityLabel(pinned ? "Remove " + selected.title + " from Scout" : "Add " + selected.title + " to Scout")
        } else { Spacer() }
      }.frame(height: 20)
    }
    .onChange(of: shelf.arrowQuery) { _, _ in shelf.arrowIndex = 0 }
    .onChange(of: focused) { _, id in
      if let index = matches.firstIndex(where: { $0.id == id }) { shelf.arrowIndex = index }
    }
    .onChange(of: matches.map(\.id)) { _, ids in
      if !ids.indices.contains(shelf.arrowIndex) { shelf.arrowIndex = 0 }
    }
  }

  static let columns = 4

  private func tile(_ entry: Entry, highlighted: Bool, order: Int) -> some View {
    let tint: Color = {
      if case .tool(let module) = entry { return module.hue.color }
      return skin.skin.palette.accent
    }()
    return Button { select(entry) } label: {
      VStack(spacing: 5) {
        ZStack(alignment: .topTrailing) {
          switch entry {
          case .tool(let module): ToolTile(module: module, size: 38)
          case .app(let app): Image(nsImage: tools.icon(for: app)).resizable().scaledToFit().frame(width: 40, height: 40)
          }
          if quickPins.contains(entry.id) {
            Image(systemName: "star.fill").font(.system(size: 7.5, weight: .bold)).foregroundStyle(.white)
              .frame(width: 15, height: 15).background(Circle().fill(Color.black.opacity(0.55)))
              .offset(x: 4, y: -3).accessibilityHidden(true)
          }
        }
        .scaleEffect(highlighted ? 1.08 : 1)
        Text(entry.title).font(.system(size: 10, weight: highlighted ? .semibold : .medium))
          .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
          .frame(maxWidth: .infinity, minHeight: 24, alignment: .top)
      }
      .padding(.top, 8).padding(.horizontal, 3).padding(.bottom, 4)
      .frame(maxWidth: .infinity)
      .background(highlighted ? tint.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
      .overlay {
        if highlighted { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.55), lineWidth: 1) }
      }
      .contentShape(Rectangle())
      .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.7), value: highlighted)
      .modifier(DrawerEntrance(order: order, reduceMotion: reduceMotion))
    }.buttonStyle(WorkspaceKeyStyle()).help(entry.title).accessibilityLabel(entry.title)
      .focused($focused, equals: entry.id)
      .contextMenu {
        Button(quickPins.contains(entry.id) ? "Remove shortcut from Scout" : "Add shortcut to Scout") { togglePin(entry.id) }
      }
  }

  private func togglePin(_ id: String) {
    let current = matches
    let selected = current.indices.contains(shelf.arrowIndex) ? current[shelf.arrowIndex].id : id
    SkippyQuiver.shared.toggleQuickPin(id)
    shelf.arrowIndex = matches.firstIndex { $0.id == selected } ?? 0
  }

  private func select(_ entry: Entry) {
    switch entry {
    case .tool(let module): shelf.openArrow(module, at: SkippyQuiver.shared.anchor)
    case .app(let app):
      if !shelf.keepArrowOpen { shelf.dismiss() }
      tools.launch(app)
    }
  }
}

/// Tiles rise into place in reading order the first time the drawer appears.
private struct DrawerEntrance: ViewModifier {
  let order: Int
  let reduceMotion: Bool
  @State private var shown = false
  func body(content: Content) -> some View {
    content
      .opacity(shown || reduceMotion ? 1 : 0)
      .offset(y: shown || reduceMotion ? 0 : 10)
      .scaleEffect(shown || reduceMotion ? 1 : 0.86)
      .onAppear {
        guard !reduceMotion, !shown else { return }
        withAnimation(.spring(response: 0.36, dampingFraction: 0.72).delay(min(Double(order), 24) * 0.014)) { shown = true }
      }
  }
}

private struct ArrowSearchField: NSViewRepresentable {
  @Binding var query: String
  let focusRequest: Int
  var move: (ToolNavigationDirection) -> Void
  var submit: () -> Void
  var cancel: () -> Void
  let columnCount: Int
  let mayFocus: () -> Bool

  final class Field: NSSearchField {
    var mayFocus: () -> Bool = { false }
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      requestFocus()
    }

    func requestFocus() {
      guard window != nil else { return }
      DispatchQueue.main.async { [weak self] in self?.focusIfVisible() }
    }

    private func focusIfVisible() {
      guard mayFocus(), let window, window.isVisible, window.isKeyWindow, !isHiddenOrHasHiddenAncestor else { return }
      if let editor = currentEditor(), window.firstResponder === editor { return }
      window.makeFirstResponder(self)
    }
  }

  final class Coordinator: NSObject, NSSearchFieldDelegate {
    var parent: ArrowSearchField
    var lastFocusRequest: Int?
    init(_ parent: ArrowSearchField) { self.parent = parent }
    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSSearchField else { return }
      parent.query = field.stringValue
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
      switch command {
      case #selector(NSResponder.moveDown(_:)): parent.move(.down)
      case #selector(NSResponder.moveUp(_:)): parent.move(.up)
      // In the grid, ← and → move the selection once the caret is at that end of the query.
      case #selector(NSResponder.moveLeft(_:)) where parent.columnCount > 1
        && textView.selectedRange().length == 0 && textView.selectedRange().location == 0: parent.move(.left)
      case #selector(NSResponder.moveRight(_:)) where parent.columnCount > 1
        && textView.selectedRange().length == 0 && textView.selectedRange().location >= (textView.string as NSString).length: parent.move(.right)
      case #selector(NSResponder.insertNewline(_:)): parent.submit()
      case #selector(NSResponder.cancelOperation(_:)): parent.cancel()
      default: return false
      }
      return true
    }
  }
  func makeCoordinator() -> Coordinator { Coordinator(self) }
  func makeNSView(context: Context) -> Field {
    let field = Field()
    field.placeholderString = "Find a tool"
    field.setAccessibilityLabel("Find a tool")
    field.delegate = context.coordinator
    field.mayFocus = mayFocus
    return field
  }
  func updateNSView(_ field: Field, context: Context) {
    context.coordinator.parent = self
    field.mayFocus = mayFocus
    if field.stringValue != query { field.stringValue = query }
    if context.coordinator.lastFocusRequest != focusRequest {
      context.coordinator.lastFocusRequest = focusRequest
      field.requestFocus()
    }
  }
}
