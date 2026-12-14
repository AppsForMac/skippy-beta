import AppKit
import SkippyCore
import SwiftUI
import UniformTypeIdentifiers
import ZIPFoundation

enum ShelfFileOperation: String, CaseIterable, Identifiable {
  case convert = "Convert", compress = "Compress", extract = "Extract"
  var id: Self { self }
}

enum ShelfArchivePipeline {
  static func compress(_ urls: [URL], format: PackFormat, strength: PackStrength, token: CancellationToken,
                       progress: @escaping @Sendable (Double, String) -> Void) throws -> QuickConversionResult {
    let name = urls.count == 1 ? urls[0].deletingPathExtension().lastPathComponent : "Skippy files"
    return try prepare(name: name, extension: format.fileExtension) { destination in
      var options = PackagingOptions()
      options.includeManifest = false
      options.format = format
      options.strength = strength
      let inputs = urls.map { PackageInput(url: $0, desiredName: $0.lastPathComponent) }
      _ = try PackageBuilder.build(inputs: inputs, title: name, destination: destination,
        options: options, token: token, progress: progress)
    }
  }

  static func extractZIP(_ url: URL, token: CancellationToken) throws -> QuickConversionResult {
    try prepare(name: url.deletingPathExtension().lastPathComponent, extension: "") { destination in
      let archive = try Archive(url: url, accessMode: .read)
      let fm = FileManager.default
      try fm.createDirectory(at: destination, withIntermediateDirectories: true)
      var total: UInt64 = 0
      var paths = Set<String>()
      for entry in archive {
        try token.check()
        let components = entry.path.split(separator: "/", omittingEmptySubsequences: false)
        guard !entry.path.hasPrefix("/"), !entry.path.contains("\\"),
          !components.contains(".."), !components.contains("."),
          entry.type == .file || entry.type == .directory else {
          throw SkippyError.storageError("The ZIP contains a link or an unsafe path.")
        }
        let target = destination.appendingPathComponent(entry.path).standardizedFileURL
        guard target.path.hasPrefix(destination.path + "/"),
          paths.insert(target.path.precomposedStringWithCanonicalMapping.lowercased()).inserted else {
          throw SkippyError.storageError("The ZIP contains duplicate or unsafe paths.")
        }
        let size = UInt64(entry.uncompressedSize)
        guard paths.count <= 20_000, size <= 4_000_000_000 - total else {
          throw SkippyError.storageError("The ZIP exceeds Skippy’s extraction limit.")
        }
        total += size
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let progress = Progress(totalUnitCount: 0)
        token.track(progress)
        if entry.type == .directory {
          try fm.createDirectory(at: target, withIntermediateDirectories: true)
        } else {
          let checksum = try archive.extract(entry, to: target, progress: progress)
          guard checksum == entry.checksum else { throw SkippyError.storageError("The ZIP failed its integrity check.") }
        }
      }
      try token.check()
      guard !paths.isEmpty else { throw SkippyError.storageError("The ZIP is empty.") }
    }
  }

  private static func prepare(name: String, extension fileExtension: String,
                              work: (URL) throws -> Void) throws -> QuickConversionResult {
    let root = StoragePaths.prepared.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let name = NamePolicy.safeArchiveStem(name)
    let destination = root.appendingPathComponent(fileExtension.isEmpty ? name : name + "." + fileExtension)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    do {
      try work(destination)
      return .init(url: destination, ownedRoot: root)
    } catch {
      _ = StoragePaths.deleteOwned(root)
      throw error
    }
  }
}

@MainActor final class ShelfFileActions {
  static let shared = ShelfFileActions()
  private var window: NSWindow?
  private var shelfWindow: NSPanel?

  private func resultShelf() -> NSPanel {
    if let shelfWindow { return shelfWindow }
    let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 330, height: 330),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    panel.title = "Skippy File Shelf"
    panel.level = .skippyTool
    panel.isReleasedWhenClosed = false
    panel.hidesOnDeactivate = false
    panel.appearance = NSAppearance(named: .aqua)
    shelfWindow = panel
    return panel
  }

  func showResults(_ urls: [URL], beside anchor: NSWindow? = nil) {
    let panel = resultShelf()
    let store = SkippyRuntime.store
    panel.contentView = NSHostingView(rootView: FileShelfContents(shelf: .shared,
      store: store, skin: .slate, highlighted: urls).background(Ink.paper).environmentObject(store))
    if !panel.isVisible {
      let visible = anchor?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
      if let anchor, let visible {
        let frame = QuiverSurface.companionPanel(at: anchor.frame, within: visible, size: panel.frame.size)
        panel.setFrame(frame, display: true)
      } else {
        panel.center()
      }
    }
    panel.orderFrontRegardless()
  }

  func open(_ operation: ShelfFileOperation, urls: [URL] = []) {
    if let existing = window, existing.isVisible, SkippyRuntime.store.busy {
      existing.makeKeyAndOrderFront(nil)
      return
    }
    window?.orderOut(nil)
    let panel = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 372, height: 298),
      styleMask: [.titled, .closable], backing: .buffered, defer: false)
    panel.title = operation.rawValue + " in Skippy"
    panel.isReleasedWhenClosed = false
    panel.level = .skippyTool
    panel.hidesOnDeactivate = false
    let skin = SkinStore.shared.skin
    panel.contentView = NSHostingView(rootView: ShelfFileActionView(store: SkippyRuntime.store,
      operation: operation, skin: skin, urls: urls, presentResults: { [weak self, weak panel] urls in
        self?.showResults(urls, beside: panel)
      }))
    panel.appearance = NSAppearance(named: skin == .night ? .darkAqua : .aqua)
    panel.center()
    if !urls.isEmpty, let bounds = panel.screen?.visibleFrame {
      panel.setFrameOrigin(NSPoint(x: max(bounds.minX + 12, bounds.midX - 353), y: panel.frame.minY))
    }
    window = panel
    panel.makeKeyAndOrderFront(nil)
    if !urls.isEmpty { showResults([], beside: panel) }
    NSApp.activate(ignoringOtherApps: true)
  }
}

final class ShelfFileActionState: ObservableObject {
  @Published var urls: [URL]
  @Published var conversion: QuickConvertAction?
  @Published var format = PackFormat.zip
  @Published var strength = PackStrength.balanced
  @Published var result: [URL] = []
  @Published var message: String?
  @Published var running = false
  @Published var sourceIdentity: SourceIdentity?
  var resultIdentity: SourceIdentity?

  var canChangeOriginal: Bool {
    guard urls.count == 1, result.count == 1, let original = sourceIdentity,
      let output = resultIdentity, output.size > 0, original.identifier != output.identifier,
      original == SourceIdentity(urls[0]), output == SourceIdentity(result[0]) else { return false }
    return true
  }
  @Published var confirmDiscard = false
  @Published var confirmReplace = false

  init(urls: [URL] = []) {
    self.urls = urls
    self.conversion = QuickConvertAction.available(for: urls).first
  }

  struct SourceIdentity: Equatable {
    let size: Int
    let modified: Date
    let identifier: NSObject
    init?(_ url: URL) {
      let fresh = URL(fileURLWithPath: url.path)
      guard url.isFileURL, let values = try? fresh.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
        .contentModificationDateKey, .fileResourceIdentifierKey]),
        values.isRegularFile == true, values.isSymbolicLink != true,
        let size = values.fileSize, let modified = values.contentModificationDate,
        let identifier = values.fileResourceIdentifier as? NSObject else { return nil }
      self.size = size; self.modified = modified; self.identifier = identifier
    }
  }
}

struct ShelfFileActionView: View {
  @ObservedObject var store: ShelfStore
  let operation: ShelfFileOperation
  let skin: SkippySkin
  private var palette: SkinPalette { skin.palette }
  @StateObject private var state: ShelfFileActionState
  private let presentResults: (([URL]) -> Void)?

  init(store: ShelfStore, operation: ShelfFileOperation, skin: SkippySkin = .slate, urls: [URL] = [],
       state: ShelfFileActionState? = nil, presentResults: (([URL]) -> Void)? = nil) {
    self.store = store
    self.operation = operation
    self.skin = skin
    self.presentResults = presentResults
    _state = StateObject(wrappedValue: state ?? ShelfFileActionState(urls: urls))
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 11) {
        HStack {
          Image(systemName: "doc.badge.plus").foregroundStyle(palette.accent).accessibilityHidden(true)
          Spacer()
          Button("Paste files") {
            let files = SkippyFileService.fileURLs(from: .general)
            if files.isEmpty { state.message = "Copy files in Finder before pasting." } else { updateFiles(files) }
          }.disabled(state.running)
          Button("Choose files…", action: choose).disabled(state.running)
        }
        Text(state.urls.isEmpty ? "Choose or drop files" : state.urls.map(\.lastPathComponent).joined(separator: ", "))
          .lineLimit(2).font(.callout)
          .frame(maxWidth: .infinity, alignment: .leading).padding(9)
          .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
          .dropDestination(for: URL.self) { files, _ in
            guard !state.running else { return false }
            updateFiles(files.filter(\.isFileURL)); return !state.urls.isEmpty
          }
        if operation == .convert {
          Picker("Convert to", selection: $state.conversion) {
            if state.conversion == nil { Text("Choose a compatible file").tag(nil as QuickConvertAction?) }
            ForEach(QuickConvertAction.available(for: state.urls)) { action in Text(action.label).tag(Optional(action)) }
          }.disabled(state.running || state.conversion == nil)
          if state.conversion == .numbersExcel {
            Text("Requires Apple Numbers and macOS Automation access.").font(.caption).foregroundStyle(.secondary)
          }
        } else if operation == .compress {
          Picker("Archive format", selection: $state.format) {
            ForEach(PackFormat.allCases, id: \.self) {
              Text($0.label + ($0.isUsable ? "" : " (tool required)")).tag($0)
            }
          }.disabled(state.running)
          Picker("Compression", selection: $state.strength) {
            ForEach(PackStrength.allCases, id: \.self) { Text($0.label).tag($0) }
          }.disabled(state.running)
        } else {
          Text("Select ZIP archives to expand into the File Shelf.").font(.caption)
        }
        LabeledContent { Label("File Shelf", systemImage: "tray") }
          label: { Text("Save to") }
        if operation == .convert && state.result.isEmpty {
          LabeledContent("Original", value: "Keep original").foregroundStyle(.secondary)
        }
        if state.running { ProgressView(store.progressLabel, value: store.progress) }
        if let message = state.message { Text(message).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
        if !state.result.isEmpty {
          VStack(alignment: .leading, spacing: 6) {
            HStack {
              Button("Copy result") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects(state.result.map { $0 as NSURL })
              }.fixedSize()
              Button("Show in File Shelf") {
                if let presentResults { presentResults(state.result) }
                else { ShelfFileActions.shared.showResults(state.result, beside: NSApp.keyWindow) }
              }.fixedSize()
            }
            HStack {
              Menu("Export") {
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting(state.result) }
                Button("Save Copy…", action: saveCopies)
              }.fixedSize()
              if state.sourceIdentity != nil && operation == .convert {
                Menu("Original") {
                  if state.urls.first?.pathExtension.lowercased() == state.result.first?.pathExtension.lowercased() && state.result.count == 1 {
                    Button("Replace Original…", role: .destructive) { state.confirmReplace = true }
                  }
                  Button("Move Original to Trash…", role: .destructive) { state.confirmDiscard = true }
                }.fixedSize()
              }
            }
          }
        }
        HStack {
          Spacer()
          if state.running { Button("Cancel") { store.cancel() } }
          else {
            Button(action: start) {
              Text(operation.rawValue).foregroundStyle(skin == .night ? palette.paper : .white)
            }
              .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(palette.accent)
              .disabled(state.urls.isEmpty || store.busy || (operation == .convert && state.conversion == nil) ||
                (operation == .compress && !state.format.isUsable) ||
                (operation == .extract && !state.urls.allSatisfy { $0.pathExtension.lowercased() == "zip" }))
          }
        }
      }.padding(15)
    }
    .foregroundStyle(palette.text)
    .background(palette.paper)
    .tint(palette.accent)
    .preferredColorScheme(skin == .night ? .dark : .light)
    .confirmationDialog("Move the original to Trash?", isPresented: $state.confirmDiscard) {
      Button("Move to Trash", role: .destructive) { changeOriginal(replace: false) }
    } message: { Text("The completed conversion stays in the File Shelf.") }
    .confirmationDialog("Replace the original?", isPresented: $state.confirmReplace) {
      Button("Replace Original", role: .destructive) { changeOriginal(replace: true) }
    } message: { Text("Skippy keeps a backup next to the original.") }
  }

  private func saveCopies() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.prompt = "Save Here"
    guard DropPopupController.shared.runModal(panel.runModal) == .OK, let folder = panel.url else { return }
    let files = state.result
    let state = state
    Task {
      do {
        try await Task.detached(priority: .userInitiated) {
          let fm = FileManager.default
          var names = Set(try fm.contentsOfDirectory(atPath: folder.path).map(NamePolicy.key))
          for source in files {
            let name = try NamePolicy.unique(source.lastPathComponent, used: &names)
            try fm.copyItem(at: source, to: folder.appendingPathComponent(name))
          }
        }.value
        state.message = "Saved \(files.count) " + (files.count == 1 ? "copy." : "copies.")
      } catch { state.message = error.localizedDescription }
    }
  }

  private func choose() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = true
    panel.canChooseDirectories = operation == .compress
    panel.allowsMultipleSelection = true
    if operation == .extract { panel.allowedContentTypes = [.zip] }
    if DropPopupController.shared.runModal(panel.runModal) == .OK { updateFiles(panel.urls) }
  }

  private func updateFiles(_ files: [URL]) {
    guard !state.running else { return }
    state.resultIdentity = nil
    state.urls = files
    state.conversion = QuickConvertAction.available(for: files).first
    state.result = []; state.message = nil; state.sourceIdentity = nil
  }

  private func start() {
    let state = state
    state.resultIdentity = nil
    state.running = true; state.result = []; state.message = nil
    state.sourceIdentity = state.urls.count == 1 ? ShelfFileActionState.SourceIdentity(state.urls[0]) : nil
    let completion: ([URL], String?) -> Void = { output, error in
      state.result = output
      state.running = false
      state.message = error ?? (output.isEmpty ? "Cancelled." : "Ready in the File Shelf. Originals kept.")
      if error == nil, output.count == 1 {
        state.resultIdentity = ShelfFileActionState.SourceIdentity(output[0])
      }
      if !state.canChangeOriginal { state.sourceIdentity = nil }
      if !output.isEmpty { presentResults?(output) }
    }
    if operation == .convert, let conversion = state.conversion {
      store.quickConvert(state.urls, action: conversion, outputs: { output in state.result = output }) { _, error in
        completion(state.result, error)
      }
    } else {
      store.prepareShelfArchive(state.urls, operation: operation, format: state.format, strength: state.strength, completion: completion)
    }
  }

  private func changeOriginal(replace: Bool) {
    guard state.urls.count == 1, state.result.count == 1, let source = state.urls.first, let output = state.result.first,
      state.canChangeOriginal else {
      state.message = "The source or result changed. The original was kept."
      return
    }
    let fm = FileManager.default
    do {
      if replace {
        guard source.pathExtension.lowercased() == output.pathExtension.lowercased() else { return }
        let staged = source.deletingLastPathComponent().appendingPathComponent(".skippy-\(UUID().uuidString)")
        let backup = ".skippy-backup-" + String(UUID().uuidString.prefix(8)) + "-" + source.lastPathComponent
        defer { try? fm.removeItem(at: staged) }
        try fm.copyItem(at: output, to: staged)
        guard state.canChangeOriginal else { throw SkippyError.sourceChanged(source.lastPathComponent) }
        _ = try fm.replaceItemAt(source, withItemAt: staged, backupItemName: String(backup),
          options: [.withoutDeletingBackupItem])
        state.message = "Original replaced. Backup: \(backup)"
      } else {
        guard state.canChangeOriginal else { throw SkippyError.sourceChanged(source.lastPathComponent) }
        try fm.trashItem(at: source, resultingItemURL: nil)
        state.message = "Original moved to Trash."
      }
      state.sourceIdentity = nil
    } catch { state.message = error.localizedDescription }
  }
}
