import AppKit

@MainActor final class SkippyFileService: NSObject {
  static let shared = SkippyFileService()
  private weak var store: ShelfStore?
  func install(store: ShelfStore) {
    self.store = store
    NSApp.servicesProvider = self
    NSUpdateDynamicServices()
  }
  static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
    if let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
      !urls.isEmpty { return urls.filter(\.isFileURL) }
    let paths = pasteboard.propertyList(forType: NSPasteboard.PasteboardType("NSFilenamesPboardType")) as? [String] ?? []
    return paths.map { URL(fileURLWithPath: $0) }
  }
  @objc func prepareInSkippy(_ pasteboard: NSPasteboard, userData: String?,
    error: AutoreleasingUnsafeMutablePointer<NSString?>) {
    let urls = Self.fileURLs(from: pasteboard)
    guard let store, !store.needsLibraryRecovery, !store.busy, store.phase != .receiving, !urls.isEmpty,
      let value = userData, let operation = ShelfFileOperation(rawValue: value) else {
      error.pointee = "Choose files when the File Shelf is ready."
      return
    }
    ShelfFileActions.shared.open(operation, urls: urls)
  }

  @objc func sendToSkippy(_ pasteboard: NSPasteboard, userData: String?,
    error: AutoreleasingUnsafeMutablePointer<NSString?>) {
    let urls = Self.fileURLs(from: pasteboard)
    guard !urls.isEmpty else { error.pointee = "Select files or folders to send to Skippy."; return }
    guard let store else {
      error.pointee = "Open Skippy Beta and try again."; return
    }
    guard !store.busy, store.phase != .receiving, !store.needsLibraryRecovery else {
      error.pointee = "Skippy is busy or its library needs recovery. Try again when it is ready."; return
    }
    let shelf = DropPopupController.shared
    shelf.showModule(.fileShelf)
    guard let handler = shelf.beginPrimaryDrop() else { error.pointee = "Skippy could not accept these files."; return }
    handler.receive(urls)
  }
}
