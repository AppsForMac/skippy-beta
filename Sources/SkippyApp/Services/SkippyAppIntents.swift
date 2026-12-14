import AppIntents
import Foundation
import SkippyCore

private enum SkippyIntentError: LocalizedError {
  case unavailable(String)
  var errorDescription: String? {
    switch self { case .unavailable(let message): return message }
  }
}

struct OpenSkippyIntent: AppIntent {
  static let title: LocalizedStringResource = "Open Skippy"
  static let description = IntentDescription("Opens the Skippy Tool Drawer next to Scout.")
  static var openAppWhenRun = false

  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    DropPopupController.shared.summon()
    return .result(dialog: "Skippy is open.")
  }
}

struct AddFilesToShelfIntent: AppIntent {
  static let title: LocalizedStringResource = "Add Files to File Shelf"
  static let description = IntentDescription("Adds files to your collection.")
  static var openAppWhenRun = false

  @Parameter(title: "Files") var files: [IntentFile]

  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    let store = SkippyRuntime.store
    guard !store.needsLibraryRecovery, !store.busy, store.phase != .receiving else {
      throw SkippyIntentError.unavailable("The File Shelf is busy or needs recovery.")
    }
    let urls = files.compactMap(\.fileURL)
    guard !urls.isEmpty else { throw SkippyIntentError.unavailable("Choose at least one local file.") }
    guard let destination = store.current?.id ?? store.boxes.first?.id else {
      throw SkippyIntentError.unavailable("Your collection is unavailable.")
    }
    store.error = nil
    let before = store.boxes.first(where: { $0.id == destination })?.items.count ?? 0
    store.ingest(urls, into: destination)
    if let error = store.error { throw SkippyIntentError.unavailable(error) }
    let after = store.boxes.first(where: { $0.id == destination })?.items.count ?? before
    let added = max(0, after - before)
    return .result(dialog: "Added \(added) file\(added == 1 ? "" : "s") to File Shelf.")
  }
}

struct PackCollectionIntent: AppIntent {
  static let title: LocalizedStringResource = "Pack Collection"
  static let description = IntentDescription("Packs your collection and returns the archive.")
  static var openAppWhenRun = false

  @MainActor func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> & ProvidesDialog {
    let store = SkippyRuntime.store
    if let collection = store.current?.id ?? store.boxes.first?.id, store.selectedBox != collection { store.selectBox(collection) }
    guard !store.items.isEmpty else { throw SkippyIntentError.unavailable("The collection is empty.") }
    let archive = await withCheckedContinuation { continuation in
      store.seal(finished: { continuation.resume(returning: $0) })
    }
    guard let archive else { throw SkippyIntentError.unavailable(store.error ?? "The collection could not be packed.") }
    return .result(value: IntentFile(fileURL: archive), dialog: "Collection packed and ready.")
  }
}

struct SearchCollectionsIntent: AppIntent {
  static let title: LocalizedStringResource = "Search Skippy"
  static let description = IntentDescription("Searches files and file metadata in the Skippy File Shelf.")
  static var openAppWhenRun = true

  @Parameter(title: "Search") var query: String

  @MainActor func perform() async throws -> some IntentResult & ProvidesDialog {
    SkippyRuntime.store.searchText = query
    DropPopupController.shared.summon()
    DropPopupController.shared.showSearch()
    return .result(dialog: "Searching Skippy for \(query).")
  }
}

struct SkippyShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: OpenSkippyIntent(),
      phrases: ["Open \(.applicationName)", "Show \(.applicationName) tools"],
      shortTitle: "Open Skippy", systemImageName: "square.grid.2x2")
    AppShortcut(
      intent: AddFilesToShelfIntent(),
      phrases: ["Add files to \(.applicationName)", "Put files in my \(.applicationName) collection"],
      shortTitle: "Add Files", systemImageName: "doc.badge.plus")
    AppShortcut(
      intent: PackCollectionIntent(),
      phrases: ["Pack my \(.applicationName) collection", "Seal my collection with \(.applicationName)"],
      shortTitle: "Pack Collection", systemImageName: "archivebox")
    AppShortcut(
      intent: SearchCollectionsIntent(),
      phrases: ["Search my \(.applicationName) collections", "Find files in \(.applicationName)"],
      shortTitle: "Search Skippy", systemImageName: "magnifyingglass")
  }

  static var shortcutTileColor: ShortcutTileColor { .orange }
}
